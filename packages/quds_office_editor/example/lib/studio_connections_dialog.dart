import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';

import 'credentials/secure_storage_macos_keychain.dart';

import 'studio_credential_storage.dart';
import 'studio_credential_vault_unlock.dart';
import 'studio_mail_account_navigation.dart';
import 'studio_mail_local_accounts.dart';
import 'studio_organizer_exchange.dart';
import 'studio_productivity_accounts.dart';
import 'studio_strings.dart';

Future<void> showStudioConnections(
  BuildContext context, {
  StudioLanguage language = StudioLanguage.en,
}) => showDialog<void>(
  context: context,
  builder: (_) => _ConnectionsDialog(language),
);

class _ConnectionsDialog extends StatefulWidget {
  const _ConnectionsDialog(this.language);
  final StudioLanguage language;

  @override
  State<_ConnectionsDialog> createState() => _ConnectionsDialogState();
}

class _ConnectionsDialogState extends State<_ConnectionsDialog> {
  final _storage = StudioCredentialStorage.instance;
  late var _accounts = _load();
  late final _strings = StudioStrings(widget.language);
  bool _saving = false;
  String? _error;

  final _defaults = <StudioProductivityService, String?>{};
  bool _savedAccountsUnavailable = false;

  Future<List<StudioProductivityAccount>> _load() async {
    final revision = _storage.revision;
    final directory = <StudioMailAccountNavigationTarget>[];
    try {
      final native = await NativeStudioMailLocalAccountStore.instance.load();
      directory.addAll(
        StudioMailAccountNavigationTarget.targetsFromRecords(native),
      );
    } on Object {
      // The vault-backed account catalog can still be available.
    }
    final local = {for (final target in directory) target.record.id: target};
    var saved = <StudioProductivityAccount>[];
    _savedAccountsUnavailable = false;
    try {
      saved = await withoutStudioKeychainPrompt(() async {
        final vault = await _storage.storage;
        final groups = await loadStudioProductivityAccounts(vault);
        return [for (final group in groups) ...group.connections];
      });
    } on Object {
      _savedAccountsUnavailable = true;
    }
    final defaults = {
      for (final service in StudioProductivityService.values)
        service: await studioOrganizerDefault(service),
    };
    if (_storage.revision != revision) {
      throw StateError('Credential storage changed.');
    }
    _defaults
      ..clear()
      ..addAll(defaults);
    final represented = {
      for (final account in saved)
        if (account.mailId != null) account.mailId,
    };
    return [
      for (final row in local.values)
        if (!represented.contains(row.record.id))
          (
            label: row.choiceLabel,
            id: row.provider == MailProviderKind.ews
                ? StudioOrganizerExchangeRoute.taskIdFor(row.identity)
                : null,
            mailId: row.record.id,
            protocol: row.providerLabel(StudioStrings(widget.language)),
            services: {
              StudioProductivityService.mail,
              if (row.provider == MailProviderKind.ews) ...[
                StudioProductivityService.calendar,
                StudioProductivityService.tasks,
              ],
            },
            available: const <StudioProductivityService>{},
          ),
      for (final account in saved)
        if (account.id != null ||
            !local.values.any(
              (row) =>
                  row.provider == MailProviderKind.imap &&
                  row.identity.sender == account.label,
            ))
          account,
    ];
  }

  String? _preferenceId(
    StudioProductivityAccount row,
    StudioProductivityService service,
  ) => service == StudioProductivityService.mail
      ? row.mailId
      : row.id == null
      ? null
      : studioOrganizerTaskPreference(row.id!);

  Future<void> _toggleDefault(
    StudioProductivityAccount row,
    StudioProductivityService service,
  ) async {
    final id = _preferenceId(row, service);
    if (id == null) return;
    final next = _defaults[service] == id ? null : id;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await setStudioOrganizerDefault(service, next);
      if (mounted) setState(() => _defaults[service] = next);
    } on Object {
      if (mounted) {
        setState(
          () => _error = _strings.productivity(
            'The default account could not be saved.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _name(StudioProductivityService service) {
    final strings = StudioStrings(widget.language);
    return switch (service) {
      StudioProductivityService.mail => strings.mail,
      StudioProductivityService.tasks => strings.productivity('Tasks'),
      StudioProductivityService.calendar => switch (widget.language) {
        StudioLanguage.en => 'Calendar',
        StudioLanguage.de => 'Kalender',
        StudioLanguage.ar => 'التقويم',
      },
    };
  }

  Future<void> _edit(StudioProductivityAccount row) async {
    final id = row.id;
    if (_saving || id == null) return;
    final revision = _storage.revision;
    final selected = {...row.services};
    final request = await showDialog<Set<StudioProductivityService>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(row.label),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final service in row.available)
                CheckboxListTile(
                  title: Text(_name(service)),
                  value: selected.contains(service),
                  onChanged: (use) => update(() {
                    if (use == true) {
                      selected.add(service);
                    } else {
                      selected.remove(service);
                    }
                  }),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                StudioStrings(widget.language).productivity('Cancel'),
              ),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(context, selected),
              child: Text(StudioStrings(widget.language).save),
            ),
          ],
        ),
      ),
    );
    if (request == null || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final vault = await _storage.storage;
      if (revision != _storage.revision) {
        throw StateError('Credential storage changed.');
      }
      await saveStudioAccountServices(vault, id, request);
      if (mounted) {
        final accounts = _load();
        setState(() {
          _accounts = accounts;
        });
      }
    } on Object {
      if (mounted) {
        setState(
          () => _error = _strings.productivity(
            'The service settings could not be saved.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _unlockSavedAccounts() async {
    if (_saving || _storage.mode != StudioCredentialMode.encryptedVault) return;
    final strings = StudioStrings(widget.language);
    setState(() => _saving = true);
    try {
      final unlocked = await unlockStudioCredentialVault(
        context,
        manager: _storage,
        strings: strings,
      );
      if (!mounted || unlocked == StudioVaultUnlockOutcome.cancelled) return;
      final accounts = _load();
      setState(() => _accounts = accounts);
      studioProductivityAccountChanges.value++;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _discoverServer() async {
    final emailCtrl = TextEditingController();
    final email = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_strings.productivity('Auto-detect server settings')),
        content: TextField(
          key: const ValueKey('studio-discover-email-field'),
          controller: emailCtrl,
          decoration: InputDecoration(
            labelText: _strings.productivity('Email address'),
            hintText: 'name@example.org',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_strings.productivity('Cancel')),
          ),
          FilledButton(
            key: const ValueKey('studio-discover-submit'),
            onPressed: () => Navigator.pop(context, emailCtrl.text.trim()),
            child: Text(_strings.productivity('Detect')),
          ),
        ],
      ),
    );
    emailCtrl.dispose();
    if (email == null || email.isEmpty || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await discoverMailServer(
        emailAddress: email,
        queryAutoconfig: true,
        queryAutodiscover: true,
      );
      if (!mounted) return;
      switch (result) {
        case MailFailure(:final problem):
          setState(
            () => _error = _strings.filled('Auto-detect failed ({}).', [
              problem.code.name,
            ]),
          );
        case MailSuccess(:final value):
          await showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(value.displayName ?? value.domain),
              content: SizedBox(
                width: 420,
                child: value.endpoints.isEmpty
                    ? Text(
                        _strings.filled(
                          'No HTTPS/TLS endpoints found for {}.',
                          [value.emailAddress],
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _strings.productivity(
                              'Review these discovered endpoints before entering credentials:',
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final ep in value.endpoints)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '${ep.protocol.name.toUpperCase()} · ${ep.url ?? '${ep.host}:${ep.port}'}',
                              ),
                              subtitle: Text(
                                '${ep.tlsMode.name} · ${ep.source.name}',
                              ),
                            ),
                        ],
                      ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(_strings.productivity('Close')),
                ),
              ],
            ),
          );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addCardDavOrJmap(String provider) async {
    final isJmap = provider == 'jmap';
    final isPop3 = provider == 'pop3';
    final urlCtrl = TextEditingController();
    final portCtrl = TextEditingController(text: '995');
    final loginCtrl = TextEditingController();
    final secretCtrl = TextEditingController();
    final labelCtrl = TextEditingController();
    var includeJmapCalendar = true;
    var includeJmapContacts = true;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(
            isJmap
                ? _strings.productivity('Add JMAP account')
                : isPop3
                ? _strings.productivity('Add POP3 mail account')
                : _strings.productivity('Add CardDAV contacts'),
          ),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  TextField(
                    controller: urlCtrl,
                    decoration: InputDecoration(
                      labelText: isJmap
                          ? _strings.productivity('JMAP session URL')
                          : isPop3
                          ? _strings.productivity('POP3 host')
                          : _strings.productivity('CardDAV URL'),
                      hintText: isJmap
                          ? 'https://api.fastmail.com/jmap/session'
                          : isPop3
                          ? 'pop3.mailbox.org'
                          : 'https://dav.mailbox.org/',
                    ),
                  ),
                  if (isPop3)
                    TextField(
                      controller: portCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: _strings.productivity(
                          'Port (995 TLS / 110 STARTTLS)',
                        ),
                      ),
                    ),
                  TextField(
                    controller: loginCtrl,
                    decoration: InputDecoration(
                      labelText: _strings.productivity('Username / Email'),
                    ),
                  ),
                  TextField(
                    controller: secretCtrl,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: isJmap
                          ? _strings.productivity('API Token / Password')
                          : _strings.productivity('Password'),
                    ),
                  ),
                  TextField(
                    controller: labelCtrl,
                    decoration: InputDecoration(
                      labelText: _strings.productivity('Label (optional)'),
                    ),
                  ),
                  if (isJmap) ...[
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: includeJmapCalendar,
                      title: Text(
                        _strings.productivity('Enable JMAP calendars'),
                      ),
                      onChanged: (v) => setDialogState(
                        () => includeJmapCalendar = v ?? false,
                      ),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: includeJmapContacts,
                      title: Text(
                        _strings.productivity('Enable JMAP contacts'),
                      ),
                      onChanged: (v) => setDialogState(
                        () => includeJmapContacts = v ?? false,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(_strings.productivity('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_strings.productivity('Save')),
            ),
          ],
        ),
      ),
    );
    final rawUrl = urlCtrl.text.trim();
    final port = int.tryParse(portCtrl.text.trim()) ?? 995;
    final login = loginCtrl.text.trim();
    final secret = secretCtrl.text;
    final label = labelCtrl.text.trim();
    urlCtrl.dispose();
    portCtrl.dispose();
    loginCtrl.dispose();
    secretCtrl.dispose();
    labelCtrl.dispose();
    if (saved != true ||
        rawUrl.isEmpty ||
        login.isEmpty ||
        secret.isEmpty ||
        !mounted) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final vault = await _storage.storage;
      final catalog = await StudioTaskAccountCatalog.load(vault);
      final host = rawUrl.contains('://') ? Uri.parse(rawUrl).host : rawUrl;
      final url = isPop3 ? 'pop3s://$host:$port' : rawUrl;
      final id = sha256
          .convert(
            utf8.encode(
              jsonEncode(
                isPop3
                    ? [provider, host, '$port', login]
                    : [provider, url, login],
              ),
            ),
          )
          .toString();
      final record = <String, Object?>{
        'provider': provider,
        'services': isJmap
            ? [
                'mail',
                if (includeJmapCalendar) 'calendar',
                if (includeJmapContacts) 'contacts',
              ]
            : isPop3
            ? ['mail']
            : ['contacts'],
        if (isJmap && includeJmapCalendar) 'includeCalendar': true,
        if (isJmap && includeJmapContacts) 'includeContacts': true,
        if (label.isNotEmpty) 'label': label,
        'url': url,
        if (isPop3) 'host': host,
        if (isPop3) 'port': port,
        if (isPop3) 'tls': port == 110 ? 'startTls' : 'implicitTls',
        'login': login,
        'secret': secret,
        if (isJmap) 'auth': 'bearer',
        'id': id,
      };
      final next = [
        for (final entry in catalog.records.entries)
          if (!(entry.key.provider == provider && entry.key.value == id))
            entry.value,
        record,
      ];
      await vault.write(
        studioTasksAccountsKey,
        jsonEncode({
          'active': catalog.active == null
              ? [provider, id]
              : [catalog.active!.provider, catalog.active!.value],
          'accounts': next,
        }),
      );
      if (mounted) {
        final refreshed = _load();
        setState(() => _accounts = refreshed);
        studioProductivityAccountChanges.value++;
      }
    } on Object {
      if (mounted) {
        setState(
          () => _error = _strings.filled('Could not save the {} account.', [
            switch (provider) {
              'carddav' => 'CardDAV',
              final name => name.toUpperCase(),
            },
          ]),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      StudioStrings(widget.language).productivity('Account settings'),
    ),
    content: SizedBox(
      width: 460,
      child: FutureBuilder<List<StudioProductivityAccount>>(
        future: _accounts,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Text(
              _strings.productivity('Saved connections could not be read.'),
            );
          }
          final rows = snapshot.data;
          if (rows == null) return const LinearProgressIndicator();

          return ListView(
            shrinkWrap: true,
            children: [
              if (_error case final error?) Text(error),
              if (_savedAccountsUnavailable)
                ListTile(
                  dense: true,
                  title: Text(
                    _strings.productivity(
                      'Saved sign-ins are locked or unavailable.',
                    ),
                  ),
                  trailing:
                      _storage.mode == StudioCredentialMode.encryptedVault &&
                          !_storage.vaultUnlocked
                      ? IconButton(
                          key: const ValueKey('studio-account-settings-unlock'),
                          tooltip: StudioStrings(
                            widget.language,
                          ).productivity('Unlock saved accounts'),
                          onPressed: _saving ? null : _unlockSavedAccounts,
                          icon: const Icon(Icons.lock_open_outlined),
                        )
                      : null,
                ),
              if (rows.isEmpty && !_savedAccountsUnavailable)
                ListTile(
                  dense: true,
                  title: Text(_strings.productivity('No accounts configured.')),
                ),
              for (final row in rows)
                ListTile(
                  dense: true,
                  title: Text(row.label),
                  subtitle: Text(
                    [
                      row.protocol,
                      ...StudioProductivityService.values
                          .where(row.services.contains)
                          .map(_name),
                    ].join(' · '),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (row.available.isNotEmpty)
                        IconButton(
                          tooltip: _strings.productivity('Edit services'),
                          onPressed: _saving ? null : () => _edit(row),
                          icon: const Icon(Icons.settings_outlined),
                        ),
                      if (row.services.any(
                        (service) => _preferenceId(row, service) != null,
                      ))
                        PopupMenuButton<StudioProductivityService>(
                          tooltip: StudioStrings(
                            widget.language,
                          ).productivity('Default account'),
                          enabled: !_saving,
                          icon: Icon(
                            row.services.any(
                                  (service) =>
                                      _defaults[service] != null &&
                                      _defaults[service] ==
                                          _preferenceId(row, service),
                                )
                                ? Icons.star
                                : Icons.star_border,
                          ),
                          onSelected: (service) =>
                              unawaited(_toggleDefault(row, service)),
                          itemBuilder: (_) => [
                            for (final service in row.services)
                              if (_preferenceId(row, service) case final id?)
                                CheckedPopupMenuItem(
                                  value: service,
                                  checked: _defaults[service] == id,
                                  child: Text(_name(service)),
                                ),
                          ],
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    ),
    actions: [
      TextButton.icon(
        key: const ValueKey('studio-connections-discover'),
        onPressed: _saving ? null : _discoverServer,
        icon: const Icon(Icons.travel_explore_outlined, size: 18),
        label: Text(_strings.productivity('Auto-detect')),
      ),
      PopupMenuButton<String>(
        key: const ValueKey('studio-connections-add-more'),
        enabled: !_saving,
        tooltip: _strings.productivity('Add CardDAV, JMAP, or POP3'),
        onSelected: (provider) => unawaited(_addCardDavOrJmap(provider)),
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'carddav',
            child: Text(_strings.productivity('Add CardDAV contacts')),
          ),
          PopupMenuItem(
            value: 'jmap',
            child: Text(
              _strings.productivity('Add JMAP (mail, calendar, contacts)'),
            ),
          ),
          PopupMenuItem(
            value: 'pop3',
            child: Text(_strings.productivity('Add POP3 mail')),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              Icon(
                Icons.add,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
              Flexible(
                child: Text(
                  _strings.productivity('Add another account'),
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: Text(StudioStrings(widget.language).close),
      ),
    ],
  );
}

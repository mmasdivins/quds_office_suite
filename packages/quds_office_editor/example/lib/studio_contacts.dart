import 'dart:async';

import 'package:flutter/material.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import 'credentials/secure_storage_macos_keychain.dart';
import 'credentials/secure_storage_service.dart';
import 'credentials/utils/async_lock.dart';
import 'studio_keyboard_dialog.dart';
import 'studio_chrome.dart';
import 'studio_contact_editor.dart';
import 'studio_contact_suggestions.dart';
import 'studio_contacts_strings.dart';
import 'studio_credential_storage.dart';
import 'studio_ews_credentials.dart';
import 'studio_mail_local_accounts.dart';
import 'studio_mail_recipients.dart';
import 'studio_organizer_exchange.dart';
import 'studio_productivity_accounts.dart';
import 'studio_strings.dart';
import 'studio_sync_progress.dart';

Widget buildStudioContacts(
  WidgetBuilder chromeBuilder,
  VoidCallback openConnections, {
  required ValueChanged<String> writeMail,
  bool active = true,
  StudioLanguage language = StudioLanguage.en,
  required bool compactRibbon,
  required bool showCommandLabels,
  required bool showGroupLabels,
  ValueChanged<VoidCallback?>? registerNewItem,
}) => StudioContactsPage(
  chromeBuilder: chromeBuilder,
  openConnections: openConnections,
  writeMail: writeMail,
  mailAccountStore: NativeStudioMailLocalAccountStore.instance,
  active: active,
  language: language,
  compactRibbon: compactRibbon,
  showCommandLabels: showCommandLabels,
  showGroupLabels: showGroupLabels,
  registerNewItem: registerNewItem,
);

/// One signed-in mailbox. The connection runs one operation at a time.
final class _ContactAccount {
  _ContactAccount(
    this.id,
    this.label,
    this.provider,
    this.session, {
    required this.readOnly,
  });

  final TaskAccountId id;
  final String label;
  final EwsContactProvider provider;
  final MailAccountSession session;
  final bool readOnly;
  final _queue = AsyncLock();

  Future<MailResult<T>> run<T>(
    Future<MailResult<T>> Function(MailOperationLease lease) action,
  ) => _queue.synchronized(() async {
    if (session.isDisposed) {
      return const MailFailure(
        MailProblem(
          MailProblemCode.staleOperation,
          mutationMayHaveOccurred: false,
        ),
      );
    }
    return action(session.begin());
  });
}

final class StudioContactsPage extends StatefulWidget {
  const StudioContactsPage({
    super.key,
    required this.chromeBuilder,
    required this.openConnections,
    required this.writeMail,
    this.active = true,
    this.language = StudioLanguage.en,
    this.compactRibbon = false,
    this.showCommandLabels = true,
    this.showGroupLabels = true,
    this.registerNewItem,
    this.credentialStorage,
    this.mailAccountStore,
    this.providerFactory = createStudioContactProvider,
  });

  final WidgetBuilder chromeBuilder;
  final VoidCallback openConnections;
  final ValueChanged<String> writeMail;
  final bool active;
  final StudioLanguage language;
  final bool compactRibbon;
  final bool showCommandLabels;
  final bool showGroupLabels;
  final ValueChanged<VoidCallback?>? registerNewItem;
  final StudioCredentialStorage? credentialStorage;
  final StudioMailLocalAccountStore? mailAccountStore;
  final StudioContactProviderFactory providerFactory;

  @override
  State<StudioContactsPage> createState() => _StudioContactsPageState();
}

class _StudioContactsPageState extends State<StudioContactsPage> {
  late final _storage =
      widget.credentialStorage ?? StudioCredentialStorage.instance;
  final _search = TextEditingController();
  List<_ContactAccount> _accounts = const [];
  TaskAccountId? _selected;
  List<EwsContact>? _contacts;

  /// The people found in the directory, for the search text they belong to.
  (String, List<EwsContact>)? _directory;
  bool _busy = true;
  bool _searching = false;
  bool _stale = false;
  int _generation = 0;
  String? _error;

  StudioStrings get _strings => StudioStrings(widget.language);

  _ContactAccount? get _account =>
      _accounts.where((account) => account.id == _selected).firstOrNull;

  @override
  void initState() {
    super.initState();
    _storage.addListener(_accountsChanged);
    studioProductivityAccountChanges.addListener(_accountsChanged);
    studioOrganizerExchangeChanges.addListener(_accountsChanged);
    unawaited(_connect());
  }

  @override
  void didUpdateWidget(StudioContactsPage old) {
    super.didUpdateWidget(old);
    if (widget.active && _stale) unawaited(_connect());
  }

  @override
  void dispose() {
    _storage.removeListener(_accountsChanged);
    studioProductivityAccountChanges.removeListener(_accountsChanged);
    studioOrganizerExchangeChanges.removeListener(_accountsChanged);
    _closeAccounts();
    _search.dispose();
    super.dispose();
  }

  void _closeAccounts() {
    for (final account in _accounts) {
      account.session.dispose();
    }
    _accounts = const [];
  }

  /// A hidden page waits until it is shown again.
  void _accountsChanged() {
    if (widget.active) {
      unawaited(_connect());
    } else {
      _stale = true;
    }
  }

  Future<void> _connect() async {
    _stale = false;
    final generation = ++_generation;
    final revision = _storage.revision;
    bool current() =>
        mounted && generation == _generation && revision == _storage.revision;
    _closeAccounts();
    setState(() {
      _busy = true;
      _searching = false;
      _error = null;
    });
    final accounts = <_ContactAccount>[];
    try {
      SecureStorage? vault;
      var catalog = StudioTaskAccountCatalog({}, null);
      var vaultFailed = false;
      try {
        final loaded = await withoutStudioKeychainPrompt(() async {
          final store = await _storage.storage;
          return (store, await StudioTaskAccountCatalog.load(store));
        });
        vault = loaded.$1;
        catalog = loaded.$2;
      } on Object {
        // Keep live Mail Exchange sessions usable when the vault is locked or
        // its custom keychain grant is missing.
        vaultFailed = true;
      }
      final routes = await loadStudioOrganizerExchange(
        _storage,
        catalog,
        directory: widget.mailAccountStore,
      );
      if (!current()) return;
      if (vaultFailed && routes.isEmpty) {
        throw StateError('Credential store unavailable.');
      }
      final records = {
        for (final entry in catalog.records.entries)
          if (entry.key.provider == 'ews' ||
              entry.key.provider == 'carddav' ||
              ((entry.key.provider == 'graph' ||
                      entry.key.provider == 'google' ||
                      entry.key.provider == 'jmap') &&
                  (entry.value['includeContacts'] == true ||
                      ((entry.value['services'] as List?)?.contains(
                            'contacts',
                          ) ??
                          false))))
            entry.key: entry.value,
        for (final entry in routes.entries) entry.key: entry.value.taskRecord,
      };
      for (final MapEntry(key: id, value: record) in records.entries) {
        Future<String?> savedPassword() async {
          if (vault == null) return null;
          final fresh = await StudioTaskAccountCatalog.load(vault);
          final latest = fresh.records[id];
          const route = ['url', 'login', 'domain', 'mailbox'];
          return latest == null ||
                  revision != _storage.revision ||
                  route.any((field) => latest[field] != record[field])
              ? null
              : latest['secret'] as String?;
        }

        try {
          if (id.provider == 'graph' || id.provider == 'google') {
            final opened = await _openCloud(id, record, vault);
            if (opened != null) accounts.add(opened);
          } else {
            accounts.add(
              _open(
                id,
                record,
                routes[id],
                routes[id]?.readPassword ?? savedPassword,
              ),
            );
          }
        } on Object {
          // A damaged saved connection does not hide the other accounts.
        }
      }
    } on Object {
      if (current()) {
        setState(() {
          _busy = false;
          _error = _strings.contactsLoadFailed;
        });
      }
      return;
    }
    if (!current()) {
      for (final account in accounts) {
        account.session.dispose();
      }
      return;
    }
    final previous = _selected;
    _accounts = accounts;
    if (_account == null) _selected = accounts.firstOrNull?.id;
    if (_selected != previous) {
      _contacts = null;
      _directory = null;
    }
    await _load();
  }

  Future<_ContactAccount?> _openCloud(
    TaskAccountId id,
    Map<String, Object?> record,
    SecureStorage? vault,
  ) async {
    if (vault == null) return null;
    final refreshKey = 'crispoffice.tasks.refresh.${id.value}';
    final refreshToken = await withoutStudioKeychainPrompt(
      () => vault.read(refreshKey),
    );
    if (refreshToken == null || refreshToken.isEmpty) return null;
    final microsoft = id.provider == 'graph';
    final account = MailAccountId(
      id.value,
      profile: MailProfileId('contacts', hostId: 'crispoffice'),
    );
    final session = MailAccountSession(account);
    final config = MailOAuthConfiguration(
      service: microsoft
          ? MailCloudService.microsoft365
          : MailCloudService.gmail,
      clientId: record['client'] as String? ?? '',
      clientSecret: record['googleDesktopSecret'] as String?,
      tasksOnly: record['tasksOnly'] != false,
      googleTaskWrites: !microsoft && record['writes'] == true,
      includeCalendar: record['includeCalendar'] == true,
      includeContacts: true,
      includeMailboxSettings:
          microsoft && record['includeMailboxSettings'] == true,
    );
    final tokens = restoreTasksCloud(
      configuration: config,
      account: account,
      refreshToken: refreshToken,
      saveRefreshToken: (next) async {
        await withoutStudioKeychainPrompt(() => vault.write(refreshKey, next));
      },
    );
    final provider = microsoft
        ? createGraphContactProvider(account: account, tokens: tokens)
        : createGoogleContactProvider(account: account, tokens: tokens);
    return _ContactAccount(
      id,
      studioTaskAccountLabel(id, record),
      provider,
      session,
      readOnly: false,
    );
  }

  _ContactAccount _open(
    TaskAccountId id,
    Map<String, Object?> record,
    StudioOrganizerExchangeRoute? route,
    Future<String?> Function() password,
  ) {
    final account = MailAccountId(
      id.value,
      profile: MailProfileId('contacts', hostId: 'crispoffice'),
    );
    final reference = MailCredentialReference(
      account: account,
      key: 'ews-contacts',
    );
    final session = MailAccountSession(account);
    final credentials = StudioEwsCredentials(
      reference,
      () async => session.isDisposed
          ? null
          : await withoutStudioKeychainPrompt(password),
    );
    if (id.provider == 'carddav') {
      final cardDavConfig = CardDavConfiguration(
        account: account,
        endpoint: Uri.parse(record['url'] as String),
        username: record['login'] as String,
        credential: reference,
      );
      return _ContactAccount(
        id,
        studioTaskAccountLabel(id, record),
        createCardDavContactProvider(
          configuration: cardDavConfig,
          credentialStore: credentials,
        ),
        session,
        readOnly: false,
      );
    }
    if (id.provider == 'jmap') {
      final auth =
          (record['auth'] as String? ?? '').toLowerCase() == 'basic'
          ? MailJmapAuthentication.basic
          : MailJmapAuthentication.bearer;
      final jmapConfig = MailJmapConfiguration(
        account: account,
        sessionEndpoint: Uri.parse(record['url'] as String),
        username: record['login'] as String,
        credential: reference,
        authentication: auth,
        mailboxAddress: record['mailbox'] as String?,
      );
      return _ContactAccount(
        id,
        studioTaskAccountLabel(id, record),
        createJmapContactProvider(
          configuration: jmapConfig,
          credentialStore: credentials,
        ),
        session,
        readOnly: false,
      );
    }
    final configuration =
        route?.configuration(reference) ??
        MailEwsConfiguration(
          verifyActiveSyncInactivityLock: verifyStudioExchangeInactivityLock,
          activeSyncStateStore: studioActiveSyncStateStore,
          account: account,
          endpoint: Uri.parse(record['url'] as String),
          username: record['login'] as String,
          domain: record['domain'] as String? ?? '',
          credential: reference,
          mailboxAddress: record['mailbox'] as String?,
        );
    return _ContactAccount(
      id,
      studioTaskAccountLabel(id, record),
      widget.providerFactory(configuration, credentials),
      session,
      readOnly: false,
    );
  }

  Future<void> _load() async {
    final account = _account;
    setState(() {
      _busy = account != null;
      _error = null;
      if (account == null) _contacts = null;
    });
    if (account == null) return;
    final result = await account.run(account.provider.contacts);
    if (!mounted || !identical(account, _account)) return;
    setState(() {
      _busy = false;
      switch (result) {
        case MailSuccess(:final value):
          _contacts = value;
        case MailFailure(:final problem):
          _error = problem.code == MailProblemCode.authenticationRequired
              ? _strings.contactsSignIn
              : _strings.contactsLoadFailed;
      }
    });
  }

  void _select(TaskAccountId id) {
    if (_selected == id) return;
    _selected = id;
    _contacts = null;
    _directory = null;
    _searching = false;
    unawaited(_load());
  }

  Future<void> _searchDirectory() async {
    final account = _account;
    final query = _search.text.trim();
    if (account == null || account.readOnly || query.isEmpty || _searching) {
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
    });
    final result = await account.run(
      (lease) => account.provider.searchDirectory(query, lease),
    );
    if (!mounted || !identical(account, _account)) return;
    setState(() {
      _searching = false;
      switch (result) {
        case MailSuccess(:final value):
          _directory = (query, value);
        case MailFailure():
          _error = _strings.contactsDirectoryFailed;
      }
    });
  }

  String _problem(MailProblem problem) => switch (problem.code) {
    MailProblemCode.conflict => _strings.contactsConflict,
    MailProblemCode.permissionDenied => _strings.contactsDenied,
    MailProblemCode.authenticationRequired => _strings.contactsSignIn,
    _ when problem.mutationMayHaveOccurred != false =>
      _strings.contactsUncertain,
    _ => _strings.contactsSaveFailed,
  };

  /// Shows a confirmed change without reading the whole folder again.
  void _replace(String? id, EwsContact? contact) {
    studioContactsRevision++;
    setState(() {
      _contacts = [
        for (final entry in _contacts ?? const <EwsContact>[])
          if (entry.id != id) entry,
        ?contact,
      ]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    });
  }

  Future<void> _edit([EwsContact? contact]) async {
    final account = _account;
    if (account == null || account.readOnly) return;
    await showStudioKeyboardDialog<void>(
      context: context,
      builder: (_) => StudioContactEditor(
        strings: _strings,
        contact: contact,
        save: (fields) async {
          final result = await account.run(
            (lease) => contact?.id == null
                ? account.provider.createContact(fields, lease)
                : account.provider.updateContact(contact!, fields, lease),
          );
          switch (result) {
            case MailSuccess(:final value):
              if (mounted && identical(account, _account)) {
                _replace(contact?.id, value);
              }
              return null;
            case MailFailure(:final problem):
              return _problem(problem);
          }
        },
      ),
    );
  }

  Future<void> _delete(EwsContact contact) async {
    final account = _account;
    if (account == null || account.readOnly) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(_strings.contactsDeleteQuestion(contact.label)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_strings.contactsCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(_strings.contactsDelete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final result = await account.run(
      (lease) => account.provider.deleteContact(contact, lease),
    );
    if (!mounted || !identical(account, _account)) return;
    switch (result) {
      case MailSuccess():
        _replace(contact.id, null);
      case MailFailure(:final problem):
        setState(() => _error = _problem(problem));
    }
  }

  Future<void> _show(EwsContact contact) => showDialog<void>(
    context: context,
    builder: (dialog) {
      void close(VoidCallback next) {
        Navigator.of(dialog).pop();
        next();
      }

      return AlertDialog(
        title: Text(contact.label),
        content: SizedBox(
          width: 420,
          child: SelectionArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final field in studioContactFields)
                    if (contact[field] case final value?
                        when value != contact.label || field.isEmail)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(value),
                        subtitle: Text(_strings.contactsField(field)),
                        trailing:
                            field.isEmail &&
                                StudioMailRecipients.isSupportedAddress(value)
                            ? IconButton(
                                tooltip: _strings.contactsWriteMail,
                                icon: const Icon(Icons.mail_outline),
                                onPressed: () =>
                                    close(() => widget.writeMail(value)),
                              )
                            : null,
                      ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          if (_account?.readOnly == false) ...[
            if (contact.id == null)
              TextButton(
                onPressed: () => close(() => _edit(contact)),
                child: Text(_strings.contactsAdd),
              )
            else ...[
              TextButton(
                onPressed: () => close(() => _delete(contact)),
                child: Text(_strings.contactsDelete),
              ),
              TextButton(
                onPressed: () => close(() => _edit(contact)),
                child: Text(_strings.contactsChange),
              ),
            ],
          ],
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: Text(_strings.contactsClose),
          ),
        ],
      );
    },
  );

  Widget _tile(EwsContact contact) {
    final email = contact.emails
        .where(StudioMailRecipients.isSupportedAddress)
        .firstOrNull;
    final details = [
      ?contact.emails.firstOrNull,
      ?contact[EwsContactField.company],
      ?contact[EwsContactField.businessPhone] ??
          contact[EwsContactField.mobilePhone] ??
          contact[EwsContactField.homePhone],
    ].where((detail) => detail != contact.label);
    return ListTile(
      leading: Icon(
        contact.id == null ? Icons.badge_outlined : Icons.person_outline,
      ),
      title: Text(contact.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: details.isEmpty
          ? null
          : Text(
              details.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
      trailing: email == null
          ? null
          : IconButton(
              tooltip: _strings.contactsWriteMail,
              icon: const Icon(Icons.mail_outline),
              onPressed: () => widget.writeMail(email),
            ),
      onTap: () => _show(contact),
    );
  }

  Widget _list() {
    final strings = _strings;
    if (_account == null) {
      return _busy || _error != null
          ? const SizedBox.shrink()
          : Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      strings.contactsNoAccount,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: widget.openConnections,
                      child: Text(strings.contactsConnections),
                    ),
                  ],
                ),
              ),
            );
    }
    final query = _search.text.trim();
    final words = query.toLowerCase().split(RegExp(r'\s+'));
    final shown = [
      for (final contact in _contacts ?? const <EwsContact>[])
        if (query.isEmpty ||
            words.every(
              contact.fields.values.join('\n').toLowerCase().contains,
            ))
          contact,
    ];
    final directory = switch (_directory) {
      (final text, final people) when text == query => people,
      _ => null,
    };
    final rows = <Widget>[
      if (_contacts != null && shown.isEmpty)
        ListTile(
          title: Text(
            query.isEmpty ? strings.contactsEmpty : strings.contactsNoMatch,
          ),
        ),
    ];
    final below = <Widget>[
      if (query.isNotEmpty) ...[
        const Divider(height: 1),
        if (directory == null)
          ListTile(
            key: const ValueKey('studio-contacts-directory'),
            leading: const Icon(Icons.travel_explore_outlined),
            title: Text(strings.contactsSearchDirectory(query)),
            enabled: !_searching,
            onTap: _searchDirectory,
          )
        else ...[
          ListTile(
            dense: true,
            title: Text(
              strings.contactsDirectory,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          if (directory.isEmpty)
            ListTile(title: Text(strings.contactsDirectoryEmpty)),
        ],
      ],
    ];
    final people = directory ?? const <EwsContact>[];
    return Material(
      type: MaterialType.transparency,
      child: ListView.builder(
        itemCount: rows.length + shown.length + below.length + people.length,
        itemBuilder: (_, index) {
          var at = index;
          if (at < rows.length) return rows[at];
          at -= rows.length;
          if (at < shown.length) return _tile(shown[at]);
          at -= shown.length;
          if (at < below.length) return below[at];
          return _tile(people[at - below.length]);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final strings = _strings;
    final canCreate = _account?.readOnly == false && _contacts != null;
    widget.registerNewItem?.call(canCreate && widget.active ? _edit : null);
    StudioCmd command(IconData icon, String label, VoidCallback? action) =>
        StudioCmd(
          icon: icon,
          label: label,
          accent: colors.primary,
          foreground: colors.onSurface,
          onPressed: action,
        );
    return Scaffold(
      backgroundColor: colors.surface,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.chromeBuilder(context),
          StudioRibbonSurface(
            child: StudioRibbonStyle(
              compact: widget.compactRibbon,
              showCommandLabels: widget.showCommandLabels,
              showGroupLabels: widget.showGroupLabels,
              child: SizedBox(
                height: StudioRibbonStrip.preferredHeight(
                  context,
                  compact: widget.compactRibbon,
                  showCommandLabels: widget.showCommandLabels,
                  showGroupLabels: widget.showGroupLabels,
                ),
                child: StudioRibbonStrip(
                  showDividers: false,
                  groups: [
                    StudioRibbonGroup(
                      id: 'contacts-contacts',
                      title: strings.contactsTitle,
                      children: [
                        command(
                          Icons.person_add_alt_outlined,
                          strings.contactsNew,
                          canCreate ? _edit : null,
                        ),
                      ],
                    ),
                    StudioRibbonGroup(
                      id: 'contacts-connection',
                      title: strings.contactsAccounts,
                      children: [
                        command(
                          Icons.sync,
                          strings.contactsRefresh,
                          _busy ? null : _connect,
                        ),
                        command(
                          Icons.settings_outlined,
                          strings.contactsConnections,
                          widget.openConnections,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_busy || _searching)
            StudioSyncProgress(
              label: _searching
                  ? strings.contactsDirectory
                  : strings.contactsLoading,
            ),
          if (_accounts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 16,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 320,
                    child: TextField(
                      key: const ValueKey('studio-contacts-search'),
                      controller: _search,
                      maxLength: 255,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _searchDirectory(),
                      decoration: InputDecoration(
                        isDense: true,
                        counterText: '',
                        prefixIcon: const Icon(Icons.search),
                        hintText: strings.contactsSearch,
                        suffixIcon: _search.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: strings.contactsClearSearch,
                                icon: const Icon(Icons.clear),
                                onPressed: () => setState(_search.clear),
                              ),
                      ),
                    ),
                  ),
                  if (_accounts.length > 1)
                    DropdownButton<TaskAccountId>(
                      key: const ValueKey('studio-contacts-account'),
                      value: _selected,
                      onChanged: (id) {
                        if (id != null) _select(id);
                      },
                      items: [
                        for (final account in _accounts)
                          DropdownMenuItem(
                            value: account.id,
                            child: Text(account.label),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Semantics(
                liveRegion: true,
                child: Text(error, style: TextStyle(color: colors.error)),
              ),
            ),
          Expanded(child: _list()),
        ],
      ),
    );
  }
}

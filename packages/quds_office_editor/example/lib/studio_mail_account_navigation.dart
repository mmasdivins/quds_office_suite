import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart' show TaskAccountId;

import 'credentials/secure_storage_macos_keychain.dart';
import 'studio_credential_storage.dart';
import 'studio_mail_account_navigation_strings.dart';
import 'studio_mail_draft_store.dart';
import 'studio_mail_local_accounts.dart';
import 'studio_mail_strings.dart';
import 'studio_productivity_accounts.dart';
import 'studio_strings.dart';

typedef StudioSavedExchangeAccounts = ({
  List<StudioMailAccountNavigationTarget> accounts,
  bool unavailable,
});

/// A selected, non-secret account route. It grants no connection or provider
/// authority; hosts must request sign-in and preserve the selected identity.
final class StudioMailAccountNavigationTarget {
  factory StudioMailAccountNavigationTarget.fromRecord(
    MailLocalAccountRecord record,
  ) => _fromRecord(record);

  static StudioMailAccountNavigationTarget _fromRecord(
    MailLocalAccountRecord record, {
    _SharedExchangeRoute? shared,
  }) {
    final identity = studioMailLocalAccountIdentity(record);
    final endpoint = Uri.parse(identity.endpoint);
    if (!_usableEndpoint(endpoint)) _invalid();
    String? domain;
    String? login;
    String? tenant;
    switch (identity.provider) {
      case MailProviderKind.imap:
        if ((endpoint.scheme != 'imap' && endpoint.scheme != 'imaps') ||
            endpoint.path.isNotEmpty ||
            !endpoint.hasPort ||
            endpoint.port <= 0 ||
            endpoint.port > 65535) {
          // Native account fingerprints include the exact server port. Dart
          // canonicalizes port zero away for these non-HTTP schemes; a missing
          // port must not silently turn that invalid route into a default.
          _invalid();
        }
      case MailProviderKind.ews:
        if (endpoint.scheme != 'https') _invalid();
        final parts = _loginParts(identity.login);
        domain = parts.$1;
        login = parts.$2;
        if (login.isEmpty) _invalid();
      case MailProviderKind.gmail:
        if (identity.endpoint != 'https://gmail.googleapis.com/gmail/v1' ||
            identity.login != identity.sender) {
          _invalid();
        }
      case MailProviderKind.graph:
        if (identity.endpoint != 'https://graph.microsoft.com/v1.0') _invalid();
        final parts = _loginParts(identity.login);
        tenant = parts.$1;
        if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9.-]{0,253}$').hasMatch(tenant) ||
            tenant.contains('..') ||
            parts.$2 != identity.sender) {
          _invalid();
        }
      case MailProviderKind.jmap:
        if (endpoint.scheme != 'https' || identity.login.trim().isEmpty) {
          _invalid();
        }
      case MailProviderKind.pop3:
        if (endpoint.host.trim().isEmpty || identity.login.trim().isEmpty) {
          _invalid();
        }
      default:
        _invalid();
    }
    return StudioMailAccountNavigationTarget._(
      record,
      identity,
      domain,
      login,
      tenant,
      shared,
    );
  }

  const StudioMailAccountNavigationTarget._(
    this.record,
    this.identity,
    this.ewsDomain,
    this.ewsLogin,
    this.graphTenant,
    this._shared,
  );

  final MailLocalAccountRecord record;
  final StudioMailDraftAccount identity;
  final String? ewsDomain;
  final String? ewsLogin;
  final String? graphTenant;

  final _SharedExchangeRoute? _shared;
  TaskAccountId? get sharedExchangeId => _shared?.id;
  String get choiceLabel => _shared?.label ?? identity.sender;

  Future<String> loadSharedExchangePassword() async {
    final shared = _shared;
    if (shared == null) _invalid();
    final vault = await shared.storage.storage;
    final catalog = await StudioTaskAccountCatalog.load(vault);
    final row = catalog.records[shared.id];
    if (row == null ||
        !(await studioAccountServices(
          vault,
          shared.id,
          row,
        )).contains(StudioProductivityService.mail) ||
        shared.storage.revision != shared.revision) {
      throw const StudioMailDraftStoreException(MailProblemCode.conflict);
    }
    if (provider == MailProviderKind.jmap) {
      requireMatches(_jmapIdentity(row));
    } else if (provider == MailProviderKind.pop3) {
      requireMatches(_pop3Identity(row));
    } else {
      requireMatches(_exchangeIdentity(row));
    }
    final password = row['secret'];
    if (password is! String || password.isEmpty) _invalid();
    return password;
  }

  static Future<List<StudioMailAccountNavigationTarget>> savedJmap(
    StudioCredentialStorage? storage, {
    bool allowKeychainPrompt = true,
  }) async => (await savedJmapStatus(
    storage,
    allowKeychainPrompt: allowKeychainPrompt,
  )).accounts;

  static Future<StudioSavedExchangeAccounts> savedJmapStatus(
    StudioCredentialStorage? storage, {
    required bool allowKeychainPrompt,
  }) => allowKeychainPrompt
      ? _readSavedJmap(storage)
      : withoutStudioKeychainPrompt(() => _readSavedJmap(storage));

  static Future<StudioSavedExchangeAccounts> _readSavedJmap(
    StudioCredentialStorage? storage,
  ) async {
    if (storage == null) {
      return (
        accounts: const <StudioMailAccountNavigationTarget>[],
        unavailable: false,
      );
    }
    final revision = storage.revision;
    try {
      final vault = await storage.storage;
      final catalog = await StudioTaskAccountCatalog.load(vault);
      final result = <StudioMailAccountNavigationTarget>[];
      for (final MapEntry(:key, :value) in catalog.records.entries) {
        if (key.provider != 'jmap') continue;
        try {
          final identity = _jmapIdentity(value);
          result.add(
            _fromRecord(
              MailLocalAccountRecord(
                id: identity.account.value,
                provider: identity.provider,
                endpoint: identity.endpoint,
                login: identity.login,
                sender: identity.sender,
                lastConnectedAt: DateTime.fromMillisecondsSinceEpoch(
                  0,
                  isUtc: true,
                ),
              ),
              shared: (
                id: key,
                label: studioTaskAccountLabel(key, value),
                storage: storage,
                revision: revision,
              ),
            ),
          );
        } on FormatException {
          continue;
        } on StudioMailDraftStoreException {
          continue;
        }
      }
      if (revision == storage.revision) {
        return (
          accounts: List<StudioMailAccountNavigationTarget>.unmodifiable(
            result,
          ),
          unavailable: false,
        );
      }
    } on Object {
      // The selected store may be locked or inaccessible.
    }
    return (
      accounts: const <StudioMailAccountNavigationTarget>[],
      unavailable: true,
    );
  }

  static StudioMailDraftAccount _jmapIdentity(Map<String, Object?> row) {
    final endpoint = row['url'];
    final username = row['login'];
    final mailbox = (row['mailbox'] as String?)?.trim();
    if (endpoint is! String ||
        username is! String ||
        username.trim().isEmpty) {
      _invalid();
    }
    final trimmedUser = username.trim();
    final sender = mailbox != null && mailbox.isNotEmpty
        ? mailbox
        : trimmedUser;
    return StudioMailDraftAccount(
      provider: 'jmap',
      endpoint: endpoint,
      login: trimmedUser,
      sender: sender,
    );
  }

  static Future<List<StudioMailAccountNavigationTarget>> savedPop3(
    StudioCredentialStorage? storage, {
    bool allowKeychainPrompt = true,
  }) async => (await savedPop3Status(
    storage,
    allowKeychainPrompt: allowKeychainPrompt,
  )).accounts;

  static Future<StudioSavedExchangeAccounts> savedPop3Status(
    StudioCredentialStorage? storage, {
    required bool allowKeychainPrompt,
  }) => allowKeychainPrompt
      ? _readSavedPop3(storage)
      : withoutStudioKeychainPrompt(() => _readSavedPop3(storage));

  static Future<StudioSavedExchangeAccounts> _readSavedPop3(
    StudioCredentialStorage? storage,
  ) async {
    if (storage == null) {
      return (
        accounts: const <StudioMailAccountNavigationTarget>[],
        unavailable: false,
      );
    }
    final revision = storage.revision;
    try {
      final vault = await storage.storage;
      final catalog = await StudioTaskAccountCatalog.load(vault);
      final result = <StudioMailAccountNavigationTarget>[];
      for (final MapEntry(:key, :value) in catalog.records.entries) {
        if (key.provider != 'pop3') continue;
        try {
          final identity = _pop3Identity(value);
          result.add(
            _fromRecord(
              MailLocalAccountRecord(
                id: identity.account.value,
                provider: identity.provider,
                endpoint: identity.endpoint,
                login: identity.login,
                sender: identity.sender,
                lastConnectedAt: DateTime.fromMillisecondsSinceEpoch(
                  0,
                  isUtc: true,
                ),
              ),
              shared: (
                id: key,
                label: studioTaskAccountLabel(key, value),
                storage: storage,
                revision: revision,
              ),
            ),
          );
        } on FormatException {
          continue;
        } on StudioMailDraftStoreException {
          continue;
        }
      }
      if (revision == storage.revision) {
        return (
          accounts: List<StudioMailAccountNavigationTarget>.unmodifiable(
            result,
          ),
          unavailable: false,
        );
      }
    } on Object {
      // The selected store may be locked or inaccessible.
    }
    return (
      accounts: const <StudioMailAccountNavigationTarget>[],
      unavailable: true,
    );
  }

  static StudioMailDraftAccount _pop3Identity(Map<String, Object?> row) {
    final rawUrl = row['url'] as String?;
    final rawHost = (row['host'] as String?)?.trim();
    final port = (row['port'] as int?) ?? 995;
    final endpoint = (rawUrl != null && rawUrl.trim().isNotEmpty)
        ? rawUrl.trim()
        : (rawHost != null && rawHost.isNotEmpty
              ? 'pop3s://$rawHost:$port'
              : '');
    final username = row['login'];
    final mailbox = (row['mailbox'] as String?)?.trim();
    if (endpoint.isEmpty ||
        username is! String ||
        username.trim().isEmpty) {
      _invalid();
    }
    final trimmedUser = username.trim();
    final sender = mailbox != null && mailbox.isNotEmpty
        ? mailbox
        : trimmedUser;
    return StudioMailDraftAccount(
      provider: 'pop3',
      endpoint: endpoint,
      login: trimmedUser,
      sender: sender,
    );
  }

  static Future<List<StudioMailAccountNavigationTarget>> savedExchange(
    StudioCredentialStorage? storage, {
    bool allowKeychainPrompt = true,
  }) async => (await savedExchangeStatus(
    storage,
    allowKeychainPrompt: allowKeychainPrompt,
  )).accounts;

  static Future<StudioSavedExchangeAccounts> savedExchangeStatus(
    StudioCredentialStorage? storage, {
    required bool allowKeychainPrompt,
  }) => allowKeychainPrompt
      ? _readSavedExchange(storage)
      : withoutStudioKeychainPrompt(() => _readSavedExchange(storage));

  static Future<StudioSavedExchangeAccounts> _readSavedExchange(
    StudioCredentialStorage? storage,
  ) async {
    if (storage == null) {
      return (
        accounts: const <StudioMailAccountNavigationTarget>[],
        unavailable: false,
      );
    }
    final revision = storage.revision;
    try {
      final vault = await storage.storage;
      final catalog = await StudioTaskAccountCatalog.load(vault);
      final result = <StudioMailAccountNavigationTarget>[];
      for (final MapEntry(:key, :value) in catalog.records.entries) {
        if (key.provider != 'ews' ||
            !(await studioAccountServices(
              vault,
              key,
              value,
            )).contains(StudioProductivityService.mail)) {
          continue;
        }
        try {
          final identity = _exchangeIdentity(value);
          // A route snapshot only. The vault owns it until Mail records a
          // successful sign-in in the local directory.
          result.add(
            _fromRecord(
              MailLocalAccountRecord(
                id: identity.account.value,
                provider: identity.provider,
                endpoint: identity.endpoint,
                login: identity.login,
                sender: identity.sender,
                lastConnectedAt: DateTime.fromMillisecondsSinceEpoch(
                  0,
                  isUtc: true,
                ),
              ),
              shared: (
                id: key,
                label: studioTaskAccountLabel(key, value),
                storage: storage,
                revision: revision,
              ),
            ),
          );
        } on FormatException {
          continue;
        } on StudioMailDraftStoreException {
          continue;
        }
      }
      if (revision == storage.revision) {
        return (
          accounts: List<StudioMailAccountNavigationTarget>.unmodifiable(
            result,
          ),
          unavailable: false,
        );
      }
    } on Object {
      // The selected store may be locked or inaccessible.
    }
    return (
      accounts: const <StudioMailAccountNavigationTarget>[],
      unavailable: true,
    );
  }

  static StudioMailDraftAccount _exchangeIdentity(Map<String, Object?> row) {
    final endpoint = row['url'];
    final username = row['login'];
    final domain = row['domain'] ?? '';
    final mailbox = studioExchangeMailbox(row);
    if (endpoint is! String ||
        username is! String ||
        domain is! String ||
        mailbox == null ||
        username.trim().isEmpty) {
      _invalid();
    }
    return StudioMailDraftAccount(
      provider: 'ews',
      endpoint: endpoint,
      login: jsonEncode([domain.trim(), username.trim()]),
      sender: mailbox,
    );
  }

  MailProviderKind get provider => identity.provider;

  String providerLabel(StudioStrings strings) => switch (provider) {
    MailProviderKind.imap => 'IMAP / SMTP',
    MailProviderKind.ews => strings.ewsTitle,
    MailProviderKind.gmail => 'Gmail',
    MailProviderKind.graph => 'Microsoft 365 / Outlook',
    MailProviderKind.jmap => 'JMAP',
    MailProviderKind.pop3 => 'POP3',
    _ => throw const StudioMailDraftStoreException(
      MailProblemCode.invalidInput,
    ),
  };

  /// Full non-secret routing details, without the internal account fingerprint.
  String get description {
    final login = switch (provider) {
      MailProviderKind.ews => [
        if (ewsDomain!.isNotEmpty) ewsDomain!,
        ewsLogin!,
      ].join(' · '),
      MailProviderKind.graph => '$graphTenant · ${identity.sender}',
      _ => identity.login,
    };
    return '${identity.endpoint}\n$login';
  }

  /// Prevents edited setup or a different provider route from silently
  /// reconnecting another account after this target has been selected.
  void requireMatches(StudioMailDraftAccount actual) {
    if (actual.account != identity.account ||
        actual.provider != identity.provider ||
        actual.endpoint != identity.endpoint ||
        actual.login != identity.login ||
        actual.sender != identity.sender) {
      throw const StudioMailDraftStoreException(
        MailProblemCode.permissionDenied,
      );
    }
  }

  /// Returns this route bound to the record revision that
  /// [rememberConnection] just wrote. Later destination checks then compare
  /// against the admitted revision instead of the pre-remember snapshot,
  /// without mutating the caller's target object.
  Future<StudioMailAccountNavigationTarget> refreshed(
    StudioMailLocalAccountStore store,
  ) async {
    if (_shared != null) return this;
    final targets = targetsFromRecords(await store.load());
    final current = targets.where((target) => target.record.id == record.id);
    if (current.length != 1 || !current.single.record.hasSameIdentity(record)) {
      throw const StudioMailDraftStoreException(MailProblemCode.conflict);
    }
    return current.single;
  }

  /// Revalidates the whole bounded catalog before admitting this exact record.
  /// A removed/replaced record, duplicate, or malformed sibling fails closed.
  Future<void> validateCurrent(StudioMailLocalAccountStore store) async {
    if (_shared != null) {
      await loadSharedExchangePassword();
      return;
    }
    final targets = targetsFromRecords(await store.load());
    final current = targets.where((target) => target.record.id == record.id);
    if (current.length != 1 ||
        !current.single.record.hasSameIdentity(record) ||
        current.single.record.revision != record.revision ||
        current.single.record.lastConnectedAt.millisecondsSinceEpoch !=
            record.lastConnectedAt.millisecondsSinceEpoch) {
      throw const StudioMailDraftStoreException(MailProblemCode.conflict);
    }
  }

  /// Refreshes a fulfilled sign-in only if its selected shortcut still exists
  /// unchanged. Older/custom directories without an atomic refresh capability
  /// keep their existing metadata; a read followed by an unconditional remember
  /// could otherwise recreate a shortcut removed during sign-in.
  Future<void> rememberConnection(
    StudioMailLocalAccountStore store,
    StudioMailDraftAccount actual, {
    required bool Function() isCurrent,
  }) async {
    requireMatches(actual);
    void checkCurrent() {
      if (!isCurrent()) {
        throw const StudioMailDraftStoreException(
          MailProblemCode.staleOperation,
        );
      }
    }

    checkCurrent();
    await validateCurrent(store);
    checkCurrent();
    if (_shared != null) {
      await store.remember(actual);
    } else if (store is StudioMailLocalAccountReconnectStore) {
      await (store as StudioMailLocalAccountReconnectStore).rememberSelected(
        actual,
        expectedRecord: record,
      );
    }
    checkCurrent();
  }

  static Never _invalid() =>
      throw const StudioMailDraftStoreException(MailProblemCode.invalidInput);

  static bool _usableEndpoint(Uri uri) =>
      uri.hasAuthority &&
      uri.host.isNotEmpty &&
      !RegExp(r'[\s%/@?#\\]').hasMatch(uri.host) &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      (!uri.hasPort || uri.port > 0 && uri.port <= 65535);

  static (String, String) _loginParts(String value) {
    final Object? decoded;
    try {
      decoded = jsonDecode(value);
    } on FormatException {
      _invalid();
    }
    if (decoded is! List<Object?> ||
        decoded.length != 2 ||
        decoded.any((part) => part is! String)) {
      _invalid();
    }
    final first = decoded[0]! as String;
    final second = decoded[1]! as String;
    for (final part in [first, second]) {
      if (part != part.trim() || RegExp(r'[\x00-\x1f\x7f]').hasMatch(part)) {
        _invalid();
      }
    }
    return (first, second);
  }

  static List<StudioMailAccountNavigationTarget> targetsFromRecords(
    List<MailLocalAccountRecord> records,
  ) {
    if (records.length > 100) {
      throw const StudioMailDraftStoreException(MailProblemCode.quotaExceeded);
    }
    final ids = <String>{};
    final targets = <StudioMailAccountNavigationTarget>[];
    for (final record in records) {
      if (!ids.add(record.id)) {
        throw const StudioMailDraftStoreException(MailProblemCode.conflict);
      }
      targets.add(StudioMailAccountNavigationTarget.fromRecord(record));
    }
    return List.unmodifiable(targets);
  }

  @override
  String toString() => 'StudioMailAccountNavigationTarget(redacted)';
}

typedef _SharedExchangeRoute = ({
  TaskAccountId id,
  String label,
  StudioCredentialStorage storage,
  int revision,
});

/// Choosing or refreshing an account only reads local metadata. The caller
/// owns the subsequent draft-safe transition and explicit provider sign-in.
Future<StudioMailAccountNavigationTarget?> showStudioMailAccountNavigation({
  required BuildContext context,
  required StudioStrings strings,
  required StudioMailLocalAccountStore store,
  required bool Function() isCurrent,
  StudioMailDraftAccount? currentAccount,
  StudioCredentialStorage? sharedCredentialStorage,
  MailProviderKind? provider,
}) async {
  if (!context.mounted || !isCurrent()) return null;
  final target = await showDialog<StudioMailAccountNavigationTarget>(
    context: context,
    barrierDismissible: false,
    builder: (_) => Directionality(
      textDirection: strings.language == StudioLanguage.ar
          ? TextDirection.rtl
          : TextDirection.ltr,
      child: _StudioMailAccountNavigationDialog(
        strings: strings,
        store: store,
        isCurrent: isCurrent,
        currentAccount: currentAccount,
        sharedCredentialStorage: sharedCredentialStorage,
        provider: provider,
      ),
    ),
  );
  return context.mounted && isCurrent() ? target : null;
}

class _StudioMailAccountNavigationDialog extends StatefulWidget {
  const _StudioMailAccountNavigationDialog({
    required this.strings,
    required this.store,
    required this.isCurrent,
    required this.currentAccount,
    required this.sharedCredentialStorage,
    required this.provider,
  });

  final StudioStrings strings;
  final StudioMailLocalAccountStore store;
  final bool Function() isCurrent;
  final StudioMailDraftAccount? currentAccount;
  final StudioCredentialStorage? sharedCredentialStorage;
  final MailProviderKind? provider;

  @override
  State<_StudioMailAccountNavigationDialog> createState() =>
      _StudioMailAccountNavigationDialogState();
}

class _StudioMailAccountNavigationDialogState
    extends State<_StudioMailAccountNavigationDialog> {
  List<StudioMailAccountNavigationTarget> _targets = const [];
  StudioMailAccountNavigationTarget? _selected;
  bool _busy = true;
  bool _checkingSavedSignIns = false;
  bool _savedSignInsUnavailable = false;
  String? _error;
  int _generation = 0;

  bool get _current => mounted && widget.isCurrent();
  bool _isCurrent(int generation) => _current && generation == _generation;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (!_current) return;
    final generation = ++_generation;
    final storage = widget.sharedCredentialStorage;
    setState(() {
      _busy = true;
      _checkingSavedSignIns = storage != null;
      _savedSignInsUnavailable = false;
      _error = null;
      _targets = const [];
      _selected = null;
    });
    bool matchesProvider(StudioMailAccountNavigationTarget target) =>
        widget.provider == null || target.provider == widget.provider;

    try {
      final local = StudioMailAccountNavigationTarget.targetsFromRecords(
        await widget.store.load(),
      );
      if (!_isCurrent(generation)) return;
      setState(() {
        _targets = local.where(matchesProvider).toList(growable: false);
        _busy = false;
      });
      if (storage == null) return;
      final shared =
          await StudioMailAccountNavigationTarget.savedExchangeStatus(
            storage,
            allowKeychainPrompt: false,
          );
      if (!_isCurrent(generation)) return;
      setState(() {
        _savedSignInsUnavailable = shared.unavailable;
        _targets = {
          for (final target in _targets) target.identity.account: target,
          for (final target in shared.accounts.where(matchesProvider))
            target.identity.account: target,
          ?_selected?.identity.account: ?_selected,
        }.values.toList(growable: false);
      });
    } on Object {
      if (_isCurrent(generation)) {
        setState(() => _error = widget.strings.mailAccountNavigationFailed);
      }
    } finally {
      if (_isCurrent(generation)) {
        setState(() {
          _busy = false;
          _checkingSavedSignIns = false;
        });
      }
    }
  }

  Future<void> _continue() async {
    final selected = _selected;
    if (!_current ||
        _busy ||
        _error != null ||
        selected == null ||
        selected.identity.account == widget.currentAccount?.account) {
      return;
    }
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _checkingSavedSignIns = false;
    });
    try {
      await selected.validateCurrent(widget.store);
      if (!mounted ||
          !_isCurrent(generation) ||
          !identical(_selected, selected)) {
        return;
      }
      Navigator.pop(context, selected);
    } on Object catch (error) {
      if (!_isCurrent(generation)) return;
      setState(() {
        _selected = null;
        _error =
            error is StudioMailDraftStoreException &&
                error.code == MailProblemCode.conflict
            ? widget.strings.mailAccountNavigationChanged
            : widget.strings.mailAccountNavigationFailed;
      });
    } finally {
      if (_isCurrent(generation)) setState(() => _busy = false);
    }
  }

  void _cancel() {
    _generation++;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.strings.mailAccountNavigationTitle),
    content: SizedBox(
      width: 580,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.strings.mailAccountNavigationHelp),
            const SizedBox(height: 12),
            if (_busy || _checkingSavedSignIns) const LinearProgressIndicator(),
            if (_savedSignInsUnavailable)
              Text(widget.strings.mailSavedSignInsUnavailable),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (!_busy &&
                !_checkingSavedSignIns &&
                !_savedSignInsUnavailable &&
                _error == null &&
                _targets.isEmpty)
              Text(widget.strings.mailAccountNavigationEmpty),
            for (final target in _targets) _accountTile(target),
          ],
        ),
      ),
    ),
    actions: [
      TextButton.icon(
        key: const ValueKey('studio-mail-account-navigation-refresh'),
        onPressed: _busy || !_current ? null : _refresh,
        icon: const Icon(Icons.refresh),
        label: Text(widget.strings.mailAccountNavigationRefresh),
      ),
      TextButton(
        key: const ValueKey('studio-mail-account-navigation-cancel'),
        onPressed: _cancel,
        child: Text(widget.strings.cancel),
      ),
      FilledButton(
        key: const ValueKey('studio-mail-account-navigation-continue'),
        onPressed: _busy || _selected == null || _error != null || !_current
            ? null
            : _continue,
        child: Text(widget.strings.mailAccountNavigationContinue),
      ),
    ],
  );

  Widget _accountTile(StudioMailAccountNavigationTarget target) {
    final current = target.identity.account == widget.currentAccount?.account;
    return Tooltip(
      message: '${target.identity.sender}\n${target.description}',
      child: ListTile(
        key: ValueKey('studio-mail-navigation-account-${target.record.id}'),
        contentPadding: EdgeInsets.zero,
        enabled: !_busy && _error == null && _current && !current,
        selected: identical(_selected, target),
        leading: Icon(
          current
              ? Icons.account_circle
              : identical(_selected, target)
              ? Icons.radio_button_checked
              : Icons.radio_button_unchecked,
        ),
        title: Text(
          '${target.providerLabel(widget.strings)} · ${target.choiceLabel}',
        ),
        subtitle: Text(
          [
            if (current) widget.strings.mailAccountNavigationCurrent,
            target.description,
          ].join('\n'),
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: _busy || _error != null || !_current || current
            ? null
            : () => setState(() => _selected = target),
      ),
    );
  }
}

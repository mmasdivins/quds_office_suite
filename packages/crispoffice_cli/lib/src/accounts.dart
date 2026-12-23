import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'secret_store.dart';

/// A saved connection in the format of the desktop app's account catalog.
/// Unknown fields are kept, so the app's own settings survive an edit.
final class Account {
  Account(this.record);

  factory Account.ews({
    required String server,
    required String login,
    required String password,
    String domain = '',
    String? mailbox,
    String? label,
    bool allowDeletes = false,
  }) {
    final url = server.contains('://')
        ? server
        : 'https://$server/EWS/Exchange.asmx';
    final address = mailbox == null || mailbox.isEmpty ? null : mailbox;
    return Account({
      'provider': 'ews',
      'services': [
        'tasks',
        'calendar',
        if ((address ?? login).contains('@')) 'mail',
      ],
      'label': ?label,
      'url': url,
      'login': login,
      'secret': password,
      'domain': domain,
      'ewsDeletes': false,
      'ewsCalendarDeletes': allowDeletes,
      'mailbox': ?address,
      'id': _id([url, login, domain, address]),
    });
  }

  factory Account.caldav({
    required String url,
    required String login,
    required String password,
    String profile = 'caldav',
    String? label,
  }) => Account({
    'provider': 'caldav',
    'services': ['tasks', 'calendar'],
    'label': ?label,
    'url': url,
    'login': login,
    'secret': password,
    'davProfile': profile,
    'id': _id([url, login]),
  });

  factory Account.carddav({
    required String url,
    required String login,
    required String password,
    String? label,
  }) => Account({
    'provider': 'carddav',
    'services': ['contacts'],
    'label': ?label,
    'url': url,
    'login': login,
    'secret': password,
    'id': _id(['carddav', url, login]),
  });

  factory Account.jmap({
    required String url,
    required String login,
    required String secret,
    String authentication = 'bearer',
    bool includeCalendar = false,
    bool includeContacts = false,
    String? mailbox,
    String? label,
  }) => Account({
    'provider': 'jmap',
    'services': [
      'mail',
      if (includeCalendar) 'calendar',
      if (includeContacts) 'contacts',
    ],
    if (includeCalendar) 'includeCalendar': true,
    if (includeContacts) 'includeContacts': true,
    'label': ?label,
    'url': url,
    'login': login,
    'secret': secret,
    'auth': authentication,
    'mailbox': ?mailbox,
    'id': _id(['jmap', url, login]),
  });

  factory Account.imap({
    required String host,
    int port = 993,
    String tls = 'implicitTls',
    required String login,
    required String password,
    String authentication = 'password',
    String? mailbox,
    String? label,
    String? sieveHost,
    int? sievePort,
    String? sieveTls,
  }) => Account({
    'provider': 'imap',
    'services': ['mail'],
    'label': ?label,
    'url': 'imaps://$host:$port',
    'host': host,
    'port': port,
    'tls': tls,
    'login': login,
    'secret': password,
    'auth': authentication,
    'mailbox': ?mailbox,
    'sieveHost': ?sieveHost,
    'sievePort': ?sievePort,
    'sieveTls': ?sieveTls,
    'id': _id(['imap', host, '$port', login]),
  });

  factory Account.pop3({
    required String host,
    int port = 995,
    String tls = 'implicitTls',
    required String login,
    required String password,
    String? mailbox,
    String? label,
  }) => Account({
    'provider': 'pop3',
    'services': ['mail'],
    'label': ?label,
    'url': 'pop3s://$host:$port',
    'host': host,
    'port': port,
    'tls': tls,
    'login': login,
    'secret': password,
    'mailbox': ?mailbox,
    'id': _id(['pop3', host, '$port', login]),
  });

  // The desktop app derives the same ID, so adding an account twice updates it.
  static String _id(List<String?> route) =>
      sha256.convert(utf8.encode(jsonEncode(route))).toString();

  final Map<String, Object?> record;

  String get id => record['id']! as String;
  String get shortId => id.length > 8 ? id.substring(0, 8) : id;
  String get provider => record['provider']! as String;
  String get url => record['url'] as String? ?? '';
  String get login => record['login'] as String? ?? '';
  String get domain => record['domain'] as String? ?? '';
  String? get mailbox => record['mailbox'] as String?;
  String? get secret => record['secret'] as String?;
  String get label =>
      record['label'] as String? ??
      mailbox ??
      switch (provider) {
        'google' => 'Google Tasks',
        'graph' => 'Microsoft To Do',
        _ => login.isEmpty ? id : login,
      };
  bool get hasCalendar =>
      provider == 'ews' ||
      provider == 'caldav' ||
      ((provider == 'graph' || provider == 'google' || provider == 'jmap') &&
          (record['includeCalendar'] == true ||
              ((record['services'] as List?)?.contains('calendar') ?? false)));

  bool get hasContacts =>
      provider == 'ews' ||
      provider == 'carddav' ||
      ((provider == 'graph' || provider == 'google' || provider == 'jmap') &&
          (record['includeContacts'] == true ||
              ((record['services'] as List?)?.contains('contacts') ?? false)));

  bool get hasMail =>
      (provider == 'ews' && (mailbox ?? login).contains('@')) ||
      provider == 'imap' ||
      provider == 'pop3' ||
      provider == 'jmap' ||
      provider == 'graph' ||
      provider == 'google';

  Set<String> get availableServices => {
    if (provider != 'carddav' &&
        provider != 'imap' &&
        provider != 'pop3' &&
        provider != 'jmap')
      'tasks',
    if (hasCalendar) 'calendar',
    if (hasContacts) 'contacts',
    if (hasMail) 'mail',
  };

  bool matches(String query) {
    final wanted = query.toLowerCase();
    return (wanted.length >= 6 && id.startsWith(wanted)) ||
        id == wanted ||
        label.toLowerCase() == wanted ||
        login.toLowerCase() == wanted ||
        mailbox?.toLowerCase() == wanted;
  }

  String get _keyPart =>
      base64Url.encode(utf8.encode(jsonEncode([provider, id])));
  String get _servicesKey => 'crispoffice.account.services.$_keyPart';
  String get _tagRulesKey => 'crispoffice.account.tagRules.$_keyPart';
}

/// Maps a tag to the tags that accompany it.
typedef TagRules = Map<String, Set<String>>;

/// Reads and edits the catalog shared with the desktop app.
final class AccountCatalog {
  AccountCatalog(this.store);

  static Future<AccountCatalog> open(
    Future<SecretStore> Function() store,
  ) async => AccountCatalog(await store());

  static const key = 'crispoffice.tasks.accounts.v2';
  static String _refreshKey(Account account) =>
      'crispoffice.tasks.refresh.${account.id}';
  static const _legacyKey = 'crispoffice.tasks.account.v1';
  final SecretStore store;

  Future<({List<Account> accounts, Object? active})> load() async {
    final raw = await store.read(key);
    try {
      if (raw == null) {
        final legacy = await store.read(_legacyKey);
        if (legacy == null) return (accounts: <Account>[], active: null);
        final account = Account(jsonDecode(legacy) as Map<String, Object?>);
        return (
          accounts: [account],
          active: [account.provider, account.id] as Object?,
        );
      }
      final values = jsonDecode(raw) as Map<String, Object?>;
      final accounts = [
        for (final row in values['accounts']! as List<Object?>)
          Account(row! as Map<String, Object?>),
      ];
      for (final account in accounts) {
        (account.id, account.provider);
      }
      return (accounts: accounts, active: values['active']);
    } on Object {
      throw const CliException('The saved account catalog is damaged.');
    }
  }

  Future<Account> find(String? query) async {
    final accounts = (await load()).accounts;
    if (query == null) {
      final calendars = accounts.where((row) => row.hasCalendar).toList();
      if (calendars.length == 1) return calendars.single;
      throw CliException(
        calendars.isEmpty
            ? 'No calendar account is saved. Run "accounts add" first.'
            : 'Several accounts are saved. Choose one with --account.',
      );
    }
    final found = accounts.where((row) => row.matches(query)).toList();
    if (found.length == 1) return found.single;
    throw CliException(
      found.isEmpty
          ? 'No saved account matches "$query".'
          : 'Several accounts match "$query". Use the account ID.',
    );
  }

  Future<Account> findForService(String? query, String service) async {
    final accounts = (await load()).accounts;
    if (query == null) {
      final matching = accounts
          .where(
            (row) => switch (service) {
              'calendar' => row.hasCalendar,
              'contacts' => row.hasContacts,
              'mail' => row.hasMail,
              _ => true,
            },
          )
          .toList();
      if (matching.length == 1) return matching.single;
      throw CliException(
        matching.isEmpty
            ? 'No $service account is saved. Run "accounts add" first.'
            : 'Several $service accounts are saved. Choose one with --account.',
      );
    }
    return find(query);
  }

  /// Adds the account, or updates a saved one with the same route.
  Future<bool> save(Account account, {String? refreshToken}) async {
    final (:accounts, :active) = await load();
    final index = accounts.indexWhere(
      (row) => row.id == account.id && row.provider == account.provider,
    );
    if (index < 0) {
      accounts.add(account);
    } else {
      accounts[index] = Account({...accounts[index].record, ...account.record});
    }
    await _write(accounts, active ?? [account.provider, account.id], {
      account._servicesKey: null,
      _refreshKey(account): ?refreshToken,
    });
    return index < 0;
  }

  Future<String?> refreshToken(Account account) =>
      store.read(_refreshKey(account));

  Future<void> setRefreshToken(Account account, String token) =>
      store.update({_refreshKey(account): token});

  /// Tags that new events get in addition to a tag they have.
  Future<TagRules> tagRules(Account account) async {
    final raw = await store.read(account._tagRulesKey);
    if (raw == null) return {};
    try {
      return {
        for (final MapEntry(:key, :value)
            in (jsonDecode(raw) as Map<String, Object?>).entries)
          key: (value! as List<Object?>).cast<String>().toSet(),
      };
    } on Object {
      throw const CliException('The tag rules of this account are damaged.');
    }
  }

  Future<void> setTagRules(Account account, TagRules rules) => store.update({
    account._tagRulesKey: rules.isEmpty
        ? null
        : jsonEncode({
            for (final MapEntry(:key, :value) in rules.entries)
              key: value.toList(),
          }),
  });

  /// A Google or Microsoft account. Signing in again with the same client and
  /// label renews the saved account.
  Future<Account> cloudAccount({
    required String provider,
    required String clientId,
    String? clientSecret,
    bool writes = false,
    bool includeCalendar = false,
    bool includeContacts = false,
    bool includeMailboxSettings = false,
    String? label,
  }) async {
    final known = (await load()).accounts
        .where(
          (row) =>
              row.provider == provider &&
              row.record['client'] == clientId &&
              row.record['label'] == label,
        )
        .firstOrNull;
    final random = Random.secure();
    String byte(int _) => random.nextInt(256).toRadixString(16).padLeft(2, '0');
    return Account({
      'provider': provider,
      'label': ?label,
      'client': clientId,
      'writes': writes,
      if (includeCalendar) 'includeCalendar': true,
      if (includeContacts) 'includeContacts': true,
      if (includeMailboxSettings) 'includeMailboxSettings': true,
      'googleDesktopSecret': ?clientSecret,
      'id': known?.id ?? List.generate(16, byte).join(),
    });
  }

  /// Everything that belongs to the saved accounts, for another store.
  Future<Map<String, String>> export() async {
    final accounts = (await load()).accounts;
    if (accounts.isEmpty) return {};
    final keys = {
      key,
      for (final account in accounts) ...[
        account._servicesKey,
        account._tagRulesKey,
        _refreshKey(account),
      ],
    };
    return {for (final key in keys) key: ?await store.read(key)};
  }

  Future<void> remove(Account account) async {
    final (:accounts, :active) = await load();
    accounts.removeWhere(
      (row) => row.id == account.id && row.provider == account.provider,
    );
    final wasActive = active is List && active.contains(account.id);
    await _write(
      accounts,
      wasActive
          ? accounts.isEmpty
                ? null
                : [accounts.first.provider, accounts.first.id]
          : active,
      {
        account._servicesKey: null,
        account._tagRulesKey: null,
        if (account.provider == 'google' || account.provider == 'graph')
          _refreshKey(account): null,
      },
    );
  }

  Future<Set<String>> services(Account account) async {
    final raw = await store.read(account._servicesKey);
    final List<Object?>? chosen = raw == null
        ? account.record['services'] as List<Object?>?
        : jsonDecode(raw) as List<Object?>;
    return {
      for (final service in account.availableServices)
        if (chosen?.contains(service) ?? service != 'mail') service,
    };
  }

  Future<void> setServices(Account account, Set<String> services) async {
    final unavailable = services.difference(account.availableServices);
    if (services.isEmpty || unavailable.isNotEmpty) {
      throw CliException(
        'Choose from: ${account.availableServices.join(', ')}.',
      );
    }
    await store.update({account._servicesKey: jsonEncode(services.toList())});
  }

  Future<void> _write(
    List<Account> accounts,
    Object? active,
    Map<String, String?> extra,
  ) => store.update({
    ...extra,
    key: jsonEncode({
      'active': active,
      'accounts': [for (final account in accounts) account.record],
    }),
  });
}

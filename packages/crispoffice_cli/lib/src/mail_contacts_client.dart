import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import 'accounts.dart';
import 'secret_store.dart';

final class _AccountSecretStore implements MailCredentialStore {
  _AccountSecretStore(this._reference, this._secret);
  final MailCredentialReference _reference;
  final String _secret;

  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference reference,
  ) async {
    if (reference != _reference) return const MailSuccess(null);
    return MailSuccess(
      MailCredentialRecord(
        reference: reference,
        opaqueData: MailBytes(Uint8List.fromList(utf8.encode(_secret))),
      ),
    );
  }

  @override
  Future<MailResult<MailUnit>> store(MailCredentialRecord record) async =>
      const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailUnit>> delete(
    MailCredentialReference reference,
  ) async => const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailUnit>> deleteAccount(MailAccountId account) async =>
      const MailSuccess(MailUnit.value);
}

MailAccountId cliMailAccountId(Account account) => MailAccountId(
  account.id,
  profile: MailProfileId(
    account.provider,
    hostId: Uri.tryParse(account.url)?.host.isNotEmpty == true
        ? Uri.parse(account.url).host
        : 'crispoffice',
  ),
);

MailCloudTokenSource _cloudTokenSource(
  Account account,
  MailAccountId mailAccount, {
  required String? refreshToken,
  required Future<void> Function(String) saveRefreshToken,
}) {
  if (refreshToken == null || refreshToken.isEmpty) {
    throw const CliException(
      'Cloud account has no saved refresh token. Run "accounts add" again.',
    );
  }
  final microsoft = account.provider == 'graph';
  final config = MailOAuthConfiguration(
    service: microsoft ? MailCloudService.microsoft365 : MailCloudService.gmail,
    clientId: account.record['client'] as String? ?? '',
    clientSecret: account.record['googleDesktopSecret'] as String?,
    tasksOnly: account.record['tasksOnly'] != false,
    googleTaskWrites: !microsoft && account.record['writes'] == true,
    includeCalendar: account.record['includeCalendar'] == true,
    includeContacts: account.record['includeContacts'] == true,
    includeMailboxSettings:
        microsoft && account.record['includeMailboxSettings'] == true,
  );
  return restoreTasksCloud(
    configuration: config,
    account: mailAccount,
    refreshToken: refreshToken,
    saveRefreshToken: saveRefreshToken,
  );
}

typedef CliMailConnection = ({
  MailProvider provider,
  MailAccountSession session,
  void Function() close,
});

typedef CliContactConnection = ({
  EwsContactProvider provider,
  MailAccountSession session,
  void Function() close,
});

typedef CliSubmissionConnection = ({
  MailSubmissionProvider provider,
  MailAccountSession session,
  String sender,
  void Function() close,
});

/// Opens a native [MailSubmissionProvider] for sending mail across EWS,
/// ActiveSync, JMAP, Microsoft Graph, Gmail, and IMAP/SMTP (`PLAIN`,
/// `XOAUTH2`, or `OAUTHBEARER`).
CliSubmissionConnection openMailSubmissionClient(
  Account account, {
  String? refreshToken,
  Future<void> Function(String)? saveRefreshToken,
  String? smtpHostOverride,
  int? smtpPortOverride,
  bool? smtpStartTlsOverride,
}) {
  final sender = (account.mailbox != null && account.mailbox!.contains('@'))
      ? account.mailbox!
      : account.login;
  if (account.provider == 'imap') {
    final secret = account.secret ?? '';
    if (secret.isEmpty) {
      throw const CliException('The IMAP/SMTP account has no saved secret.');
    }
    final mailAcct = cliMailAccountId(account);
    final session = MailAccountSession(mailAcct);
    final ref = MailCredentialReference(account: mailAcct, key: 'cli-smtp');
    final imapHost =
        account.record['host'] as String? ?? Uri.parse(account.url).host;
    final defaultSmtpHost = imapHost.startsWith('imap.')
        ? 'smtp.${imapHost.substring(5)}'
        : imapHost;
    final host =
        smtpHostOverride ??
        (account.record['smtpHost'] as String?) ??
        defaultSmtpHost;
    final tls = smtpStartTlsOverride != null
        ? (smtpStartTlsOverride
              ? MailTlsMode.startTls
              : MailTlsMode.implicitTls)
        : (account.record['smtpTls'] as String?) == 'startTls'
        ? MailTlsMode.startTls
        : MailTlsMode.implicitTls;
    final port =
        smtpPortOverride ??
        (account.record['smtpPort'] as int?) ??
        (tls == MailTlsMode.startTls ? 587 : 465);
    final auth = switch ((account.record['auth'] as String? ?? '')
        .toLowerCase()) {
      'xoauth2' => MailImapAuthentication.xoauth2,
      'oauthbearer' => MailImapAuthentication.oauthBearer,
      _ => MailImapAuthentication.password,
    };
    final provider = createMailSmtpSubmissionProvider(
      configuration: MailSmtpConfiguration(
        account: mailAcct,
        endpoint: MailServerEndpoint(host: host, port: port, tls: tls),
        username: account.login,
        credential: ref,
        authentication: auth,
      ),
      credentialStore: _AccountSecretStore(ref, secret),
    );
    return (
      provider: provider,
      session: session,
      sender: sender,
      close: session.dispose,
    );
  }
  final mailConn = openMailClient(
    account,
    refreshToken: refreshToken,
    saveRefreshToken: saveRefreshToken,
  );
  if (mailConn.provider is! MailSubmissionProvider) {
    mailConn.close();
    throw CliException(
      '${account.provider} accounts do not support mail submission.',
    );
  }
  return (
    provider: mailConn.provider as MailSubmissionProvider,
    session: mailConn.session,
    sender: sender,
    close: mailConn.close,
  );
}

typedef CliRulesConnection = ({
  MailServerRulesProvider provider,
  MailAccountSession session,
  void Function() close,
});

/// Opens a native [MailServerRulesProvider] for Exchange EWS, Microsoft Graph,
/// or IMAP ManageSieve (RFC 5804).
CliRulesConnection openServerRulesClient(
  Account account, {
  String? refreshToken,
  Future<void> Function(String)? saveRefreshToken,
  String? sieveHostOverride,
  int? sievePortOverride,
  MailTlsMode? sieveTlsOverride,
}) {
  if (account.provider == 'imap') {
    final secret = account.secret ?? '';
    if (secret.isEmpty) {
      throw const CliException('The IMAP account has no saved password.');
    }
    final mailAcct = cliMailAccountId(account);
    final session = MailAccountSession(mailAcct);
    final ref = MailCredentialReference(account: mailAcct, key: 'cli-sieve');
    final imapHost =
        account.record['host'] as String? ?? Uri.parse(account.url).host;
    final host =
        sieveHostOverride ??
        (account.record['sieveHost'] as String?) ??
        imapHost;
    final tls =
        sieveTlsOverride ??
        ((account.record['sieveTls'] as String?) == 'implicitTls'
            ? MailTlsMode.implicitTls
            : MailTlsMode.startTls);
    final port =
        sievePortOverride ?? (account.record['sievePort'] as int?) ?? 4190;
    final client = createMailSieveClient(
      configuration: MailSieveConfiguration(
        account: mailAcct,
        endpoint: MailServerEndpoint(host: host, port: port, tls: tls),
        username: account.login,
        credential: ref,
      ),
      credentialStore: _AccountSecretStore(ref, secret),
    );
    return (provider: client, session: session, close: session.dispose);
  }
  final mailConn = openMailClient(
    account,
    refreshToken: refreshToken,
    saveRefreshToken: saveRefreshToken,
  );
  if (mailConn.provider is! MailServerRulesProvider) {
    mailConn.close();
    throw const CliException(
      'This account does not support server-side inbox rules.',
    );
  }
  return (
    provider: mailConn.provider as MailServerRulesProvider,
    session: mailConn.session,
    close: mailConn.close,
  );
}

/// Builds a [MailEwsConfiguration] for CLI & MCP Exchange operations, picking
/// `basic` auth automatically for ActiveSync endpoints and enabling the CLI
/// inactivity-lock attestation callback.
MailEwsConfiguration cliEwsConfiguration(
  Account account, {
  required MailAccountId mailAccount,
  required MailCredentialReference credential,
}) {
  final endpoint = Uri.parse(account.url);
  final authName = (account.record['auth'] as String? ?? '').toLowerCase();
  final auth = switch (authName) {
    'bearer' => MailEwsAuthentication.bearer,
    'negotiate' => MailEwsAuthentication.negotiate,
    'basic' => MailEwsAuthentication.basic,
    'ntlm' => MailEwsAuthentication.ntlm,
    _ =>
      MailEwsConfiguration.isActiveSyncEndpoint(endpoint)
          ? MailEwsAuthentication.basic
          : MailEwsAuthentication.ntlm,
  };
  return MailEwsConfiguration(
    account: mailAccount,
    endpoint: endpoint,
    username: account.login,
    domain: account.domain,
    mailboxAddress: account.mailbox,
    credential: credential,
    authentication: auth,
    verifyActiveSyncInactivityLock: (_) async => true,
  );
}

/// Opens a native [MailProvider] for an EWS, ActiveSync, IMAP, POP3, JMAP,
/// Graph, or Google account.
CliMailConnection openMailClient(
  Account account, {
  String? refreshToken,
  Future<void> Function(String)? saveRefreshToken,
}) {
  final mailAcct = cliMailAccountId(account);
  final session = MailAccountSession(mailAcct);
  final ref = MailCredentialReference(account: mailAcct, key: 'cli');
  final secret = account.secret ?? '';

  switch (account.provider) {
    case 'ews':
      if (secret.isEmpty) {
        throw const CliException('The Exchange account has no saved password.');
      }
      final provider = createMailEwsProvider(
        configuration: cliEwsConfiguration(
          account,
          mailAccount: mailAcct,
          credential: ref,
        ),
        credentialStore: _AccountSecretStore(ref, secret),
      );
      return (provider: provider, session: session, close: session.dispose);

    case 'imap':
      if (secret.isEmpty) {
        throw const CliException('The IMAP account has no saved password.');
      }
      final host =
          account.record['host'] as String? ?? Uri.parse(account.url).host;
      final port =
          account.record['port'] as int? ??
          (Uri.parse(account.url).hasPort ? Uri.parse(account.url).port : 993);
      final tls = (account.record['tls'] as String?) == 'startTls'
          ? MailTlsMode.startTls
          : MailTlsMode.implicitTls;
      final auth = switch ((account.record['auth'] as String? ?? '')
          .toLowerCase()) {
        'xoauth2' => MailImapAuthentication.xoauth2,
        'oauthbearer' => MailImapAuthentication.oauthBearer,
        _ => MailImapAuthentication.password,
      };
      final provider = createMailImapProvider(
        configuration: MailImapConfiguration(
          account: mailAcct,
          endpoint: MailServerEndpoint(host: host, port: port, tls: tls),
          username: account.login,
          credential: ref,
          authentication: auth,
        ),
        credentialStore: _AccountSecretStore(ref, secret),
        limits: const MailTransportLimits(
          maxDiscoveredUids: 100000,
          boundedSyncDiscovery: true,
          maxProtocolLineBytes: 1024 * 1024,
        ),
      );
      return (provider: provider, session: session, close: session.dispose);

    case 'pop3':
      if (secret.isEmpty) {
        throw const CliException('The POP3 account has no saved password.');
      }
      final host =
          account.record['host'] as String? ?? Uri.parse(account.url).host;
      final port =
          account.record['port'] as int? ??
          (Uri.parse(account.url).hasPort ? Uri.parse(account.url).port : 995);
      final tls = (account.record['tls'] as String?) == 'startTls'
          ? MailTlsMode.startTls
          : MailTlsMode.implicitTls;
      final provider = createMailPop3Provider(
        configuration: MailPop3Configuration(
          account: mailAcct,
          endpoint: MailServerEndpoint(host: host, port: port, tls: tls),
          username: account.login,
          credential: ref,
        ),
        credentialStore: _AccountSecretStore(ref, secret),
      );
      return (provider: provider, session: session, close: session.dispose);

    case 'jmap':
      if (secret.isEmpty) {
        throw const CliException('The JMAP account has no saved token.');
      }
      final auth =
          (account.record['auth'] as String? ?? '').toLowerCase() == 'basic'
          ? MailJmapAuthentication.basic
          : MailJmapAuthentication.bearer;
      final provider = createMailJmapProvider(
        configuration: MailJmapConfiguration(
          account: mailAcct,
          sessionEndpoint: Uri.parse(account.url),
          username: account.login,
          credential: ref,
          authentication: auth,
          mailboxAddress: account.mailbox,
        ),
        credentialStore: _AccountSecretStore(ref, secret),
      );
      return (provider: provider, session: session, close: session.dispose);

    case 'graph':
    case 'google':
      final address = account.mailbox ?? account.login;
      if (address.isEmpty || !address.contains('@')) {
        throw const CliException(
          'Cloud mail requires a mailbox email address on the saved account.',
        );
      }
      final tokens = _cloudTokenSource(
        account,
        mailAcct,
        refreshToken: refreshToken,
        saveRefreshToken: saveRefreshToken ?? (_) async {},
      );
      final provider = createMailCloudProvider(
        configuration: MailCloudConfiguration(
          account: mailAcct,
          service: account.provider == 'graph'
              ? MailCloudService.microsoft365
              : MailCloudService.gmail,
          mailboxAddress: address,
        ),
        tokenSource: tokens,
      );
      return (
        provider: provider,
        session: session,
        close: () {
          provider.dispose();
          tokens.dispose();
          session.dispose();
        },
      );

    default:
      throw CliException('${account.provider} accounts have no mail service.');
  }
}

/// Opens a native [EwsContactProvider] for EWS, ActiveSync, CardDAV, Graph,
/// or Google People accounts.
CliContactConnection openContactClient(
  Account account, {
  String? refreshToken,
  Future<void> Function(String)? saveRefreshToken,
  int? maxContacts,
}) {
  final mailAcct = cliMailAccountId(account);
  final session = MailAccountSession(mailAcct);
  final ref = MailCredentialReference(account: mailAcct, key: 'cli');
  final secret = account.secret ?? '';

  switch (account.provider) {
    case 'ews':
      if (secret.isEmpty) {
        throw const CliException('The Exchange account has no saved password.');
      }
      final provider = createEwsContactProvider(
        configuration: cliEwsConfiguration(
          account,
          mailAccount: mailAcct,
          credential: ref,
        ),
        credentialStore: _AccountSecretStore(ref, secret),
      );
      return (provider: provider, session: session, close: session.dispose);

    case 'carddav':
      if (secret.isEmpty) {
        throw const CliException('The CardDAV account has no saved password.');
      }
      final provider = createCardDavContactProvider(
        configuration: CardDavConfiguration(
          account: mailAcct,
          endpoint: Uri.parse(account.url),
          username: account.login,
          credential: ref,
        ),
        credentialStore: _AccountSecretStore(ref, secret),
        limits: CardDavLimits(
          maxContacts: (maxContacts ?? 500).clamp(1, 50000),
          operationTimeout: const Duration(seconds: 60),
        ),
      );
      return (provider: provider, session: session, close: session.dispose);

    case 'jmap':
      if (secret.isEmpty) {
        throw const CliException('The JMAP account has no saved token.');
      }
      final auth =
          (account.record['auth'] as String? ?? '').toLowerCase() == 'basic'
          ? MailJmapAuthentication.basic
          : MailJmapAuthentication.bearer;
      final provider = createJmapContactProvider(
        configuration: MailJmapConfiguration(
          account: mailAcct,
          sessionEndpoint: Uri.parse(account.url),
          username: account.login,
          credential: ref,
          authentication: auth,
          mailboxAddress: account.mailbox,
        ),
        credentialStore: _AccountSecretStore(ref, secret),
      );
      return (provider: provider, session: session, close: session.dispose);

    case 'graph':
      final tokens = _cloudTokenSource(
        account,
        mailAcct,
        refreshToken: refreshToken,
        saveRefreshToken: saveRefreshToken ?? (_) async {},
      );
      final provider = createGraphContactProvider(
        account: mailAcct,
        tokens: tokens,
      );
      return (
        provider: provider,
        session: session,
        close: () {
          tokens.dispose();
          session.dispose();
        },
      );

    case 'google':
      final tokens = _cloudTokenSource(
        account,
        mailAcct,
        refreshToken: refreshToken,
        saveRefreshToken: saveRefreshToken ?? (_) async {},
      );
      final provider = createGoogleContactProvider(
        account: mailAcct,
        tokens: tokens,
      );
      return (
        provider: provider,
        session: session,
        close: () {
          tokens.dispose();
          session.dispose();
        },
      );

    default:
      throw CliException(
        '${account.provider} accounts have no contacts service.',
      );
  }
}

/// Opens a native Graph, Google, or JMAP [EwsCalendarWriter] for CLI calendar
/// commands.
({EwsCalendarWriter reader, MailAccountSession session, void Function() close})
openCloudCalendarReader(
  Account account, {
  required String? refreshToken,
  required Future<void> Function(String) saveRefreshToken,
}) {
  final mailAcct = cliMailAccountId(account);
  final taskAcct = TaskAccountId(account.id, provider: account.provider);
  final session = MailAccountSession(mailAcct);
  if (account.provider == 'jmap') {
    final secret = account.secret ?? '';
    if (secret.isEmpty) {
      session.dispose();
      throw const CliException('The JMAP account has no saved token.');
    }
    final ref = MailCredentialReference(account: mailAcct, key: 'cli-jmap-cal');
    final auth =
        (account.record['auth'] as String? ?? '').toLowerCase() == 'basic'
        ? MailJmapAuthentication.basic
        : MailJmapAuthentication.bearer;
    final reader = createJmapCalendarReader(
      taskAccount: taskAcct,
      configuration: MailJmapConfiguration(
        account: mailAcct,
        sessionEndpoint: Uri.parse(account.url),
        username: account.login,
        credential: ref,
        authentication: auth,
        mailboxAddress: account.mailbox,
      ),
      credentialStore: _AccountSecretStore(ref, secret),
    );
    return (reader: reader, session: session, close: session.dispose);
  }
  final tokens = _cloudTokenSource(
    account,
    mailAcct,
    refreshToken: refreshToken,
    saveRefreshToken: saveRefreshToken,
  );
  final reader = account.provider == 'graph'
      ? createGraphCalendarReader(
          account: taskAcct,
          mailAccount: mailAcct,
          tokens: tokens,
        )
      : createGoogleCalendarReader(
          account: taskAcct,
          mailAccount: mailAcct,
          tokens: tokens,
          mailboxAddress: account.mailbox ?? account.login,
        );
  return (
    reader: reader,
    session: session,
    close: () {
      tokens.dispose();
      session.dispose();
    },
  );
}

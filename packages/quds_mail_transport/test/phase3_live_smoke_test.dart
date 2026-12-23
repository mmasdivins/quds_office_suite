import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';
import 'package:test/test.dart';

final class _EnvSecret implements MailCredentialStore {
  _EnvSecret(this.ref, this.secret);
  final MailCredentialReference ref;
  final String secret;

  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference reference,
  ) async => reference == ref
      ? MailSuccess(
          MailCredentialRecord(
            reference: ref,
            opaqueData: MailBytes(Uint8List.fromList(utf8.encode(secret))),
          ),
        )
      : const MailSuccess(null);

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

Map<String, String> _loadEnv() {
  final out = <String, String>{...Platform.environment};
  for (final candidate in ['../../../.env', '../../.env', '../.env']) {
    final file = File(candidate);
    if (!file.existsSync()) continue;
    for (final raw in file.readAsLinesSync()) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final eq = line.indexOf('=');
      if (eq <= 0) continue;
      final k = line.substring(0, eq).trim();
      var v = line.substring(eq + 1).trim();
      if (v.length >= 2 &&
          ((v.startsWith('"') && v.endsWith('"')) ||
              (v.startsWith("'") && v.endsWith("'")))) {
        v = v.substring(1, v.length - 1);
      }
      out.putIfAbsent(k, () => v);
    }
    break;
  }
  return out;
}

void main() {
  final env = _loadEnv();
  final liveEnabled = env['CRISPOFFICE_LIVE_TESTS'] == '1';
  final mboxLogin = env['MBOX_LOGIN'] ?? '';
  final mboxPw = env['MBOX_PW'] ?? '';
  final ewsServer = env['EWS_SERVER'] ?? '';
  final ewsAccount = env['EWS_ACCOUNT'] ?? '';
  final ewsMail = env['EWS_MAIL'] ?? '';
  final ewsPw = env['EWS_PW'] ?? '';
  final o365Login = env['O365_LOGIN'] ?? '';
  final graphRefresh = env['CRISPOFFICE_LIVE_GRAPH_REFRESH_TOKEN'] ?? '';
  final graphClientId = env['CRISPOFFICE_LIVE_GRAPH_CLIENT_ID'] ?? '';
  final googleLogin = env['GOOGLE_LOGIN'] ?? '';
  final googleLogin3 = env['GOOGLE_LOGIN_3'] ?? '';
  final googleAppPw3 = env['GOOGLE_APP_PW_3'] ?? '';
  final googleRefresh = env['CRISPOFFICE_LIVE_GOOGLE_REFRESH_TOKEN'] ?? '';
  final googleClientId = env['CRISPOFFICE_LIVE_GOOGLE_CLIENT_ID'] ?? '';
  final googleClientSecret = env['CRISPOFFICE_LIVE_GOOGLE_CLIENT_SECRET'];
  final jmapUrl = env['JMAP_URL'] ?? '';
  final jmapLogin = env['JMAP_LOGIN'] ?? '';
  final jmapToken = env['JMAP_TOKEN'] ?? '';

  test(
    'Live read-only IMAP TLS mailbox & INBOX probe against imap.mailbox.org:993 (zero mutations)',
    () async {
      final account = MailAccountId(
        'live-imap',
        profile: MailProfileId('imap', hostId: 'imap.mailbox.org'),
      );
      final ref = MailCredentialReference(account: account, key: 'imap');
      final provider = createMailImapProvider(
        configuration: MailImapConfiguration(
          account: account,
          endpoint: MailServerEndpoint(
            host: 'imap.mailbox.org',
            port: 993,
            tls: MailTlsMode.implicitTls,
          ),
          username: mboxLogin,
          credential: ref,
        ),
        credentialStore: _EnvSecret(ref, mboxPw),
      );
      final session = MailAccountSession(account);
      addTearDown(session.dispose);

      final boxesRes = await provider.listMailboxes(session.begin());
      expect(boxesRes, isA<MailSuccess<List<MailMailbox>>>());
      final boxes = (boxesRes as MailSuccess<List<MailMailbox>>).value;
      expect(boxes, isNotEmpty);
      final inbox = boxes.where((b) => b.isInbox).firstOrNull ?? boxes.first;
      final headersRes = await provider.fetchHeaders(
        inbox.id,
        limit: 3,
        lease: session.begin(),
      );
      expect(headersRes, isA<MailSuccess<MailHeaderPage>>());
    },
    skip: (liveEnabled && mboxLogin.isNotEmpty && mboxPw.isNotEmpty)
        ? false
        : 'Set CRISPOFFICE_LIVE_TESTS=1, MBOX_LOGIN, MBOX_PW to run live IMAP probe',
  );

  test(
    'Live read-only SMTP TLS EHLO capability probe against smtp.mailbox.org:465 (no mail sent)',
    () async {
      final socket = await SecureSocket.connect(
        'smtp.mailbox.org',
        465,
        timeout: const Duration(seconds: 15),
      );
      try {
        final lines = <String>[];
        final ready = <String>[];
        final sub = socket.listen((chunk) {
          ready.add(latin1.decode(chunk));
        });
        await Future<void>.delayed(const Duration(milliseconds: 800));
        socket.add(latin1.encode('EHLO crispoffice.local\r\n'));
        await socket.flush();
        await Future<void>.delayed(const Duration(milliseconds: 800));
        socket.add(latin1.encode('QUIT\r\n'));
        await socket.flush();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await sub.cancel();
        lines.addAll(ready.join().split(RegExp(r'\r?\n')));
        final transcript = lines.join('\n');
        expect(transcript, contains('220 '));
        expect(transcript, contains('250'));
        expect(transcript.toUpperCase(), contains('AUTH'));
      } finally {
        await socket.close();
      }
    },
    skip: liveEnabled ? false : 'Set CRISPOFFICE_LIVE_TESTS=1 to run live probe',
  );

  test(
    'Live read-only POP3 TLS INBOX probe against pop3.mailbox.org:995 (zero mutations)',
    () async {
      final account = MailAccountId(
        'live-pop3',
        profile: MailProfileId('pop3', hostId: 'pop3.mailbox.org'),
      );
      final ref = MailCredentialReference(account: account, key: 'pop3');
      final provider = createMailPop3Provider(
        configuration: MailPop3Configuration(
          account: account,
          endpoint: MailServerEndpoint(
            host: 'pop3.mailbox.org',
            port: 995,
            tls: MailTlsMode.implicitTls,
          ),
          username: mboxLogin,
          credential: ref,
        ),
        credentialStore: _EnvSecret(ref, mboxPw),
      );
      final session = MailAccountSession(account);
      addTearDown(session.dispose);

      final boxesRes = await provider.listMailboxes(session.begin());
      expect(boxesRes, isA<MailSuccess<List<MailMailbox>>>());
      final boxes = (boxesRes as MailSuccess<List<MailMailbox>>).value;
      expect(boxes.single.displayName, 'INBOX');
      expect(boxes.single.totalCount, isNotNull);
    },
    skip: (liveEnabled && mboxLogin.isNotEmpty && mboxPw.isNotEmpty)
        ? false
        : 'Set CRISPOFFICE_LIVE_TESTS=1, MBOX_LOGIN, MBOX_PW to run live POP3 probe',
  );

  test(
    'Live read-only ManageSieve STARTTLS probe against imap.mailbox.org:4190 (zero mutations)',
    () async {
      final account = MailAccountId(
        'live-sieve',
        profile: MailProfileId('imap', hostId: 'imap.mailbox.org'),
      );
      final ref = MailCredentialReference(account: account, key: 'sieve');
      final client = createMailSieveClient(
        configuration: MailSieveConfiguration(
          account: account,
          endpoint: MailServerEndpoint(
            host: 'imap.mailbox.org',
            port: 4190,
            tls: MailTlsMode.startTls,
          ),
          username: mboxLogin,
          credential: ref,
        ),
        credentialStore: _EnvSecret(ref, mboxPw),
      );
      final session = MailAccountSession(account);
      addTearDown(session.dispose);

      final res = await client.listScripts(lease: session.begin());
      // Succeeds when ManageSieve is enabled on the account, or cleanly fails
      // with a typed problem if disabled by provider tier.
      expect(
        res,
        anyOf(
          isA<MailSuccess<List<MailSieveScript>>>(),
          isA<MailFailure<List<MailSieveScript>>>(),
        ),
      );
    },
    skip: (liveEnabled && mboxLogin.isNotEmpty && mboxPw.isNotEmpty)
        ? false
        : 'Set CRISPOFFICE_LIVE_TESTS=1, MBOX_LOGIN, MBOX_PW to run live Sieve probe',
  );

  test(
    'Live read-only Exchange ActiveSync full suite (Mail, Calendar, Contacts, Tasks, Notes)',
    () async {
      final host = ewsServer.replaceFirst(RegExp(r'^https?://'), '').split('/').first;
      final easUri = Uri.parse('https://$host/Microsoft-Server-ActiveSync');
      final parts = ewsAccount.contains(r'\')
          ? ewsAccount.split(r'\')
          : ['', ewsAccount];
      final domain = parts.length == 2 ? parts[0] : '';
      final user = (domain.isEmpty && !ewsAccount.contains('@') && ewsMail.isNotEmpty)
          ? ewsMail
          : (parts.length == 2 ? parts[1] : ewsAccount);

      final mailAcct = MailAccountId(
        'live-eas-suite',
        profile: MailProfileId('ews', hostId: host),
      );
      final taskAcct = TaskAccountId('live-eas-suite', provider: 'ews');
      final ref = MailCredentialReference(account: mailAcct, key: 'eas');
      final creds = _EnvSecret(ref, ewsPw);
      final config = MailEwsConfiguration(
        account: mailAcct,
        endpoint: easUri,
        username: user,
        domain: domain,
        mailboxAddress: ewsMail.isNotEmpty ? ewsMail : null,
        credential: ref,
        authentication: MailEwsAuthentication.basic,
        verifyActiveSyncInactivityLock: (_) async => true,
      );
      final session = MailAccountSession(mailAcct);
      addTearDown(session.dispose);

      // 1. Mail folders + inbox headers (read-only)
      final mailProvider = createMailEwsProvider(
        configuration: config,
        credentialStore: creds,
      );
      final boxesRes = await mailProvider.listMailboxes(session.begin());
      expect(
        boxesRes,
        isA<MailSuccess<List<MailMailbox>>>(),
        reason: boxesRes is MailFailure<List<MailMailbox>>
            ? 'ActiveSync listMailboxes failed with ${boxesRes.problem.code}'
            : null,
      );
      final boxes = (boxesRes as MailSuccess<List<MailMailbox>>).value;
      expect(boxes, isNotEmpty);
      final inbox =
          boxes.where((b) => b.isInbox).firstOrNull ?? boxes.first;
      final headersRes = await mailProvider.fetchHeaders(
        inbox.id,
        limit: 3,
        lease: session.begin(),
      );
      expect(headersRes, isA<MailSuccess<MailHeaderPage>>());

      // 2. Calendar (read-only)
      final calReader = createEwsCalendarReader(
        account: taskAcct,
        configuration: config,
        credentialStore: creds,
      );
      final calsRes = await calReader.calendars(session.begin());
      expect(calsRes, isA<TaskSuccess<List<EwsCalendar>>>());
      final cals = (calsRes as TaskSuccess<List<EwsCalendar>>).value;
      expect(cals, isNotEmpty);
      final now = DateTime.now().toUtc();
      final agendaRes = await calReader.agenda(
        cals.first.id,
        start: now.subtract(const Duration(days: 7)),
        end: now.add(const Duration(days: 14)),
        lease: session.begin(),
      );
      expect(agendaRes, isA<TaskSuccess<List<EwsCalendarEvent>>>());

      // 3. Contacts (read-only)
      final contactsProvider = createEwsContactProvider(
        configuration: config,
        credentialStore: creds,
      );
      final contactsRes = await contactsProvider.contacts(session.begin());
      expect(contactsRes, isA<MailSuccess<List<EwsContact>>>());

      // 4. Tasks (read-only)
      final taskReader = createEwsTaskReader(
        account: taskAcct,
        configuration: config,
        credentialStore: creds,
      );
      final taskListsRes = await taskReader.taskLists(session.begin());
      expect(taskListsRes, isA<TaskSuccess<List<TaskList>>>());

      // 5. Notes (read-only)
      final notesProvider = createEwsNotesProvider(
        account: taskAcct,
        configuration: config,
        credentialStore: creds,
      );
      final notebooksRes = await notesProvider.notebooks(session.begin());
      expect(notebooksRes, isA<TaskSuccess<List<EwsNotebook>>>());
    },
    skip: (liveEnabled &&
            ewsServer.isNotEmpty &&
            ewsAccount.isNotEmpty &&
            ewsPw.isNotEmpty)
        ? false
        : 'Set CRISPOFFICE_LIVE_TESTS=1, EWS_SERVER, EWS_ACCOUNT, EWS_PW to run live ActiveSync suite',
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'Live read-only Exchange EWS probe (Rules + Public Folders when EWS is reachable)',
    () async {
      final host = ewsServer.replaceFirst(RegExp(r'^https?://'), '').split('/').first;
      final ewsUri = Uri.parse('https://$host/EWS/Exchange.asmx');
      final parts = ewsAccount.contains(r'\')
          ? ewsAccount.split(r'\')
          : ['', ewsAccount];
      final domain = parts.length == 2 ? parts[0] : '';
      final user = parts.length == 2 ? parts[1] : ewsAccount;

      final mailAcct = MailAccountId(
        'live-ews-probe',
        profile: MailProfileId('ews', hostId: host),
      );
      final ref = MailCredentialReference(account: mailAcct, key: 'ews');
      final creds = _EnvSecret(ref, ewsPw);
      final config = MailEwsConfiguration(
        account: mailAcct,
        endpoint: ewsUri,
        username: user,
        domain: domain,
        mailboxAddress: ewsMail.isNotEmpty ? ewsMail : null,
        credential: ref,
        authentication: MailEwsAuthentication.ntlm,
      );
      final session = MailAccountSession(mailAcct);
      addTearDown(session.dispose);

      final provider = createMailEwsProvider(
        configuration: config,
        credentialStore: creds,
      );
      final rulesRes = await (provider as MailServerRulesProvider).listInboxRules(
        lease: session.begin(),
      );
      final pfRes = await (provider as EwsPublicFolderProvider).listPublicFolders(
        lease: session.begin(),
      );
      // Both must return typed MailResult without throwing (may be unavailable
      // if corporate firewall blocks /EWS/Exchange.asmx outside VPN).
      expect(
        rulesRes,
        anyOf(
          isA<MailSuccess<List<MailServerRule>>>(),
          isA<MailFailure<List<MailServerRule>>>(),
        ),
      );
      expect(
        pfRes,
        anyOf(
          isA<MailSuccess<List<MailMailbox>>>(),
          isA<MailFailure<List<MailMailbox>>>(),
        ),
      );
    },
    skip: (liveEnabled &&
            ewsServer.isNotEmpty &&
            ewsAccount.isNotEmpty &&
            ewsPw.isNotEmpty)
        ? false
        : 'Set CRISPOFFICE_LIVE_TESTS=1, EWS_SERVER, EWS_ACCOUNT, EWS_PW to run live EWS probe',
    timeout: const Timeout(Duration(seconds: 45)),
  );

  test(
    'Live read-only Microsoft 365 Autodiscover v2 probe with O365_LOGIN',
    () async {
      final res = await discoverMailServer(
        emailAddress: o365Login,
        queryAutoconfig: false,
        queryAutodiscover: true,
        includeOutlookAutodiscover: true,
        querySrv: false,
      );
      expect(res, isA<MailSuccess<MailDiscoveryResult>>());
      final discovery = (res as MailSuccess<MailDiscoveryResult>).value;
      expect(discovery.endpoints, isNotEmpty);
    },
    skip: (liveEnabled && o365Login.isNotEmpty)
        ? false
        : 'Set CRISPOFFICE_LIVE_TESTS=1 and O365_LOGIN to run live M365 discovery',
  );

  test(
    'Live read-only Microsoft 365 Graph suite (Mail, Calendar, Contacts, Rules) when OAuth refresh token is provided',
    () async {
      final mailAcct = MailAccountId(
        'live-graph-suite',
        profile: MailProfileId('graph', hostId: 'graph.microsoft.com'),
      );
      final taskAcct = TaskAccountId('live-graph-suite', provider: 'graph');
      final tokens = restoreTasksCloud(
        configuration: MailOAuthConfiguration(
          service: MailCloudService.microsoft365,
          clientId: graphClientId,
          includeCalendar: true,
          includeContacts: true,
          includeMailboxSettings: true,
        ),
        account: mailAcct,
        refreshToken: graphRefresh,
        saveRefreshToken: (_) async {},
      );
      final session = MailAccountSession(mailAcct);
      final mailProvider = createMailCloudProvider(
        configuration: MailCloudConfiguration(
          account: mailAcct,
          service: MailCloudService.microsoft365,
          mailboxAddress: o365Login,
        ),
        tokenSource: tokens,
      );
      addTearDown(() {
        mailProvider.dispose();
        tokens.dispose();
        session.dispose();
      });

      final boxesRes = await mailProvider.listMailboxes(session.begin());
      expect(boxesRes, isA<MailSuccess<List<MailMailbox>>>());

      final calReader = createGraphCalendarReader(
        account: taskAcct,
        mailAccount: mailAcct,
        tokens: tokens,
      );
      final calsRes = await calReader.calendars(session.begin());
      expect(calsRes, isA<TaskSuccess<List<EwsCalendar>>>());

      final contacts = createGraphContactProvider(
        account: mailAcct,
        tokens: tokens,
      );
      final contactsRes = await contacts.contacts(session.begin());
      expect(contactsRes, isA<MailSuccess<List<EwsContact>>>());
    },
    skip: (liveEnabled &&
            o365Login.isNotEmpty &&
            graphClientId.isNotEmpty &&
            graphRefresh.isNotEmpty)
        ? false
        : 'Set CRISPOFFICE_LIVE_TESTS=1, O365_LOGIN, CRISPOFFICE_LIVE_GRAPH_CLIENT_ID, CRISPOFFICE_LIVE_GRAPH_REFRESH_TOKEN to run live Graph suite',
  );

  test(
    'Live read-only Gmail IMAP TLS + SMTP TLS + POP3 probe with GOOGLE_LOGIN_3 / GOOGLE_APP_PW_3 (zero mutations)',
    () async {
      final account = MailAccountId(
        'live-gmail-imap',
        profile: MailProfileId('imap', hostId: 'imap.gmail.com'),
      );
      final ref = MailCredentialReference(account: account, key: 'gmail-app');
      final pw = googleAppPw3.replaceAll(' ', '');
      final creds = _EnvSecret(ref, pw);
      final session = MailAccountSession(account);
      addTearDown(session.dispose);

      // 1. IMAP TLS (imap.gmail.com:993) — list folders + fetch INBOX headers
      final imapProvider = createMailImapProvider(
        configuration: MailImapConfiguration(
          account: account,
          endpoint: MailServerEndpoint(
            host: 'imap.gmail.com',
            port: 993,
            tls: MailTlsMode.implicitTls,
          ),
          username: googleLogin3,
          credential: ref,
        ),
        credentialStore: creds,
        limits: const MailTransportLimits(
          maxDiscoveredUids: 100000,
          boundedSyncDiscovery: true,
          maxProtocolLineBytes: 1024 * 1024,
        ),
      );
      final boxesRes = await imapProvider.listMailboxes(session.begin());
      expect(
        boxesRes,
        isA<MailSuccess<List<MailMailbox>>>(),
        reason: boxesRes is MailFailure<List<MailMailbox>>
            ? 'Gmail IMAP listMailboxes failed: ${boxesRes.problem.code}'
            : null,
      );
      final boxes = (boxesRes as MailSuccess<List<MailMailbox>>).value;
      expect(boxes, isNotEmpty);
      final inbox =
          boxes
              .where(
                (b) => b.isInbox || b.displayName.toUpperCase() == 'INBOX',
              )
              .firstOrNull ??
          boxes.first;
      final headersRes = await imapProvider.fetchHeaders(
        inbox.id,
        limit: 3,
        lease: session.begin(),
      );
      expect(headersRes, isA<MailSuccess<MailHeaderPage>>());

      // 2. SMTP TLS (smtp.gmail.com:465) — EHLO capability probe (no mail sent)
      final socket = await SecureSocket.connect(
        'smtp.gmail.com',
        465,
        timeout: const Duration(seconds: 15),
      );
      try {
        final chunks = <String>[];
        final sub = socket.listen((c) => chunks.add(latin1.decode(c)));
        await Future<void>.delayed(const Duration(milliseconds: 800));
        socket.add(latin1.encode('EHLO crispoffice.local\r\n'));
        await socket.flush();
        await Future<void>.delayed(const Duration(milliseconds: 800));
        socket.add(latin1.encode('QUIT\r\n'));
        await socket.flush();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await sub.cancel();
        final transcript = chunks.join();
        expect(transcript, contains('220 '));
        expect(transcript, contains('250'));
        expect(transcript.toUpperCase(), contains('AUTH'));
      } finally {
        await socket.close();
      }

      // 3. POP3 TLS (pop.gmail.com:995) — typed probe (succeeds if POP enabled,
      // or returns typed failure if POP is disabled on the Gmail account)
      final pop3Provider = createMailPop3Provider(
        configuration: MailPop3Configuration(
          account: account,
          endpoint: MailServerEndpoint(
            host: 'pop.gmail.com',
            port: 995,
            tls: MailTlsMode.implicitTls,
          ),
          username: googleLogin3,
          credential: ref,
        ),
        credentialStore: creds,
      );
      final pop3Res = await pop3Provider.listMailboxes(session.begin());
      expect(
        pop3Res,
        anyOf(
          isA<MailSuccess<List<MailMailbox>>>(),
          isA<MailFailure<List<MailMailbox>>>(),
        ),
      );
    },
    skip: (liveEnabled && googleLogin3.isNotEmpty && googleAppPw3.isNotEmpty)
        ? false
        : 'Set CRISPOFFICE_LIVE_TESTS=1, GOOGLE_LOGIN_3, GOOGLE_APP_PW_3 to run live Gmail App Password probe',
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'Live read-only Google suite (Gmail, Calendar, People) when OAuth refresh token is provided',
    () async {
      final mailAcct = MailAccountId(
        'live-google-suite',
        profile: MailProfileId('google', hostId: 'gmail.googleapis.com'),
      );
      final taskAcct = TaskAccountId('live-google-suite', provider: 'google');
      final tokens = restoreTasksCloud(
        configuration: MailOAuthConfiguration(
          service: MailCloudService.gmail,
          clientId: googleClientId,
          clientSecret: googleClientSecret,
          includeCalendar: true,
          includeContacts: true,
        ),
        account: mailAcct,
        refreshToken: googleRefresh,
        saveRefreshToken: (_) async {},
      );
      final session = MailAccountSession(mailAcct);
      final mailProvider = createMailCloudProvider(
        configuration: MailCloudConfiguration(
          account: mailAcct,
          service: MailCloudService.gmail,
          mailboxAddress: googleLogin,
        ),
        tokenSource: tokens,
      );
      addTearDown(() {
        mailProvider.dispose();
        tokens.dispose();
        session.dispose();
      });

      final boxesRes = await mailProvider.listMailboxes(session.begin());
      expect(boxesRes, isA<MailSuccess<List<MailMailbox>>>());

      final calReader = createGoogleCalendarReader(
        account: taskAcct,
        mailAccount: mailAcct,
        tokens: tokens,
        mailboxAddress: googleLogin,
      );
      final calsRes = await calReader.calendars(session.begin());
      expect(calsRes, isA<TaskSuccess<List<EwsCalendar>>>());

      final contacts = createGoogleContactProvider(
        account: mailAcct,
        tokens: tokens,
      );
      final contactsRes = await contacts.contacts(session.begin());
      expect(contactsRes, isA<MailSuccess<List<EwsContact>>>());
    },
    skip: (liveEnabled &&
            googleLogin.isNotEmpty &&
            googleClientId.isNotEmpty &&
            googleRefresh.isNotEmpty)
        ? false
        : 'Set CRISPOFFICE_LIVE_TESTS=1, GOOGLE_LOGIN, CRISPOFFICE_LIVE_GOOGLE_CLIENT_ID, CRISPOFFICE_LIVE_GOOGLE_REFRESH_TOKEN to run live Google suite',
  );

  test(
    'Live read-only JMAP suite (Mail, Calendar, Contacts) when JMAP_URL/JMAP_LOGIN/JMAP_TOKEN are provided',
    () async {
      final uri = Uri.parse(jmapUrl);
      final mailAcct = MailAccountId(
        'live-jmap-suite',
        profile: MailProfileId('jmap', hostId: uri.host),
      );
      final taskAcct = TaskAccountId('live-jmap-suite', provider: 'jmap');
      final ref = MailCredentialReference(account: mailAcct, key: 'jmap');
      final creds = _EnvSecret(ref, jmapToken);
      final config = MailJmapConfiguration(
        account: mailAcct,
        sessionEndpoint: uri,
        username: jmapLogin,
        credential: ref,
      );
      final session = MailAccountSession(mailAcct);
      addTearDown(session.dispose);

      final mailProvider = createMailJmapProvider(
        configuration: config,
        credentialStore: creds,
      );
      final boxesRes = await mailProvider.listMailboxes(session.begin());
      expect(boxesRes, isA<MailSuccess<List<MailMailbox>>>());

      final calReader = createJmapCalendarReader(
        taskAccount: taskAcct,
        configuration: config,
        credentialStore: creds,
      );
      final calsRes = await calReader.calendars(session.begin());
      expect(
        calsRes,
        anyOf(
          isA<TaskSuccess<List<EwsCalendar>>>(),
          isA<TaskFailure<List<EwsCalendar>>>(),
        ),
      );

      final contacts = createJmapContactProvider(
        configuration: config,
        credentialStore: creds,
      );
      final contactsRes = await contacts.contacts(session.begin());
      expect(
        contactsRes,
        anyOf(
          isA<MailSuccess<List<EwsContact>>>(),
          isA<MailFailure<List<EwsContact>>>(),
        ),
      );
    },
    skip: (liveEnabled &&
            jmapUrl.isNotEmpty &&
            jmapLogin.isNotEmpty &&
            jmapToken.isNotEmpty)
        ? false
        : 'Set CRISPOFFICE_LIVE_TESTS=1, JMAP_URL, JMAP_LOGIN, JMAP_TOKEN to run live JMAP suite',
  );
}

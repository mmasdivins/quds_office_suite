import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_cli/crispoffice_cli.dart';
import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';
import 'package:test/test.dart';

final class _MemorySecretStore implements SecretStore {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> update(Map<String, String?> changes) async {
    for (final entry in changes.entries) {
      if (entry.value == null) {
        data.remove(entry.key);
      } else {
        data[entry.key] = entry.value!;
      }
    }
  }
}

final class _FakeMailProvider
    implements MailProvider, MailProviderSearch, MailServerRulesProvider {
  _FakeMailProvider(this.account);

  @override
  final MailAccountId account;

  late final MailMailbox inbox = MailMailbox(
    id: MailMailboxId('INBOX', account: account),
    displayName: 'INBOX',
    isInbox: true,
    totalCount: 1,
  );

  late final MailHeaderRecord header = MailHeaderRecord(
    id: MailMessageId('m-101'),
    remote: MailOpaqueIdentity(
      account: account,
      provider: MailProviderKind.jmap,
      value: 'm-101',
    ),
    envelope: MailEnvelope(
      subject: 'MCP Status Update',
      from: const [MailAddress('alice@example.com')],
      to: const [MailAddress('me@example.com')],
      sentAt: DateTime.utc(2026, 12, 20, 12),
    ),
  );

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async => MailSuccess(MailCapabilities({MailCapability.mail}));

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async => MailSuccess([inbox]);

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => MailSuccess(MailHeaderPage(messages: [header]));

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async => MailSuccess(
    MailMessage(
      localId: header.id,
      remoteIdentity: identity,
      envelope: header.envelope,
      body: const MailBody(plainText: 'Hello via MCP'),
      raw: MailBytes(utf8.encode('Subject: MCP Status Update\r\n\r\nHello via MCP')),
    ),
  );

  @override
  Future<MailResult<MailSyncPage>> pullChanges(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation operation,
    MailOperationLease lease,
  ) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

  @override
  Set<MailProviderSearchField> get searchFields =>
      MailProviderSearchField.values.toSet();

  @override
  Future<MailResult<MailProviderSearchResult>> search(
    MailProviderSearchRequest request, {
    required MailOperationLease lease,
  }) async => MailSuccess(
    MailProviderSearchResult(
      mailbox: request.mailbox,
      hasMore: false,
      messages: [
        if (header.envelope.subject.toLowerCase().contains(
          request.query.toLowerCase(),
        ))
          header,
      ],
    ),
  );

  @override
  Future<MailResult<List<MailServerRule>>> listInboxRules({
    required MailOperationLease lease,
  }) async => MailSuccess([
    MailServerRule(
      id: 'r-1',
      displayName: 'Auto Archive',
      enabled: true,
      sequence: 1,
      senderContains: ['news@'],
      moveToFolderId: 'Archive',
    ),
  ]);

  @override
  Future<MailResult<MailServerRule>> createInboxRule(
    MailServerRule rule, {
    required MailOperationLease lease,
  }) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

  @override
  Future<MailResult<MailUnit>> deleteInboxRule(
    String ruleId, {
    required MailOperationLease lease,
  }) async => const MailFailure(MailProblem(MailProblemCode.unsupported));
}

final class _FakeCalendarClient implements CalendarClient {
  @override
  Future<List<CalendarInfo>> calendars() async => const [
    (id: 'cal-1', name: 'Work', canWrite: true),
  ];

  @override
  Future<List<String>> tags() async => const ['Team'];

  @override
  Future<List<CalendarEntry>> events(
    CalendarInfo calendar,
    DateTime start,
    DateTime end,
  ) async => [
    CalendarEntry(
      'ev-1',
      CalendarDraft(
        title: 'Sprint Review',
        start: DateTime.utc(2026, 12, 21, 9),
        end: DateTime.utc(2026, 12, 21, 10),
        allDay: false,
        location: 'Room A',
      ),
      editable: true,
    ),
  ];

  @override
  Future<void> create(CalendarInfo calendar, CalendarDraft draft) async {}
  @override
  Future<void> update(
    CalendarInfo calendar,
    CalendarEntry entry,
    CalendarDraft draft,
  ) async {}
  @override
  Future<void> delete(CalendarInfo calendar, CalendarEntry entry) async {}
  @override
  void close() {}
}

final class _FakeContactProvider implements EwsContactProvider {
  _FakeContactProvider(this.account);

  @override
  final MailAccountId account;

  final _contacts = [
    EwsContact(
      id: 'c-1',
      fields: const {
        EwsContactField.displayName: 'Ada Lovelace',
        EwsContactField.email1: 'ada@example.com',
      },
    ),
  ];

  @override
  Future<MailResult<List<EwsContact>>> contacts(
    MailOperationLease lease,
  ) async => MailSuccess(_contacts);

  @override
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  ) async => MailSuccess(_contacts);

  @override
  Future<MailResult<EwsContact>> createContact(
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

  @override
  Future<MailResult<EwsContact>> updateContact(
    EwsContact original,
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

  @override
  Future<MailResult<MailUnit>> deleteContact(
    EwsContact contact,
    MailOperationLease lease,
  ) async => const MailFailure(MailProblem(MailProblemCode.unsupported));
}

final class _FakeTasksClient implements CliTasksClient {
  final _list = TaskList(
    id: TaskListId('tl-1', account: TaskAccountId('a', provider: 'caldav')),
    name: 'Inbox Tasks',
    readOnly: false,
  );

  @override
  Future<List<TaskList>> lists() async => [_list];

  @override
  Future<List<RemoteTask>> listTasks(TaskListId list) async => [
    RemoteTask(
      id: TaskId('t-1', list: _list.id),
      fields: const TaskFields(title: 'Ship MCP tools'),
    ),
  ];

  @override
  Future<RemoteTask> createTask(
    TaskListId list, {
    required String title,
    String? notes,
    TaskDateValue? due,
  }) => throw UnimplementedError();

  @override
  Future<RemoteTask> completeTask(TaskListId list, String taskId) =>
      throw UnimplementedError();

  @override
  Future<void> deleteTask(TaskListId list, String taskId) =>
      throw UnimplementedError();

  @override
  void close() {}
}

final class _FakeNotesProvider implements EwsNotesProvider {
  @override
  final TaskAccountId account = TaskAccountId('a', provider: 'ews');

  late final EwsNotebook _book = (
    id: TaskListId('nb-1', account: account),
    name: 'Notes',
  );

  @override
  Future<TaskResult<List<EwsNotebook>>> notebooks(
    MailOperationLease lease,
  ) async => TaskSuccess([_book]);

  @override
  Future<TaskResult<List<EwsNote>>> readNotes(
    TaskListId notebook,
    MailOperationLease lease,
  ) async => const TaskSuccess([
    (
      id: 'n-1',
      subject: 'Release Checklist',
      body: 'All green',
      categories: <String>[],
      lastModified: null,
    ),
  ]);

  @override
  Future<TaskResult<String?>> createNote(
    TaskListId notebook, {
    required String subject,
    required String body,
    List<String> categories = const [],
    required MailOperationLease lease,
  }) async => const TaskFailure(TaskProblem(TaskProblemCode.unsupported));

  @override
  Future<TaskResult<TaskUnit>> updateNote(
    TaskListId notebook, {
    required String id,
    required String subject,
    required String body,
    List<String> categories = const [],
    required MailOperationLease lease,
  }) async => const TaskFailure(TaskProblem(TaskProblemCode.unsupported));

  @override
  Future<TaskResult<TaskUnit>> deleteNote(
    TaskListId notebook, {
    required String id,
    required MailOperationLease lease,
  }) async => const TaskFailure(TaskProblem(TaskProblemCode.unsupported));
}

Map<String, Object?> _decodeToolResult(Map<String, Object?> response) {
  expect(response['isError'], isNot(true), reason: '$response');
  final structured = response['structuredContent'];
  if (structured is Map<String, Object?>) return structured;
  final content = response['content']! as List<Object?>;
  final text = (content.first! as Map<String, Object?>)['text']! as String;
  return jsonDecode(text) as Map<String, Object?>;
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
  test(
    'Productivity MCP tools expose all 16 read-only tools and execute over JSON-RPC 2.0 without leaking secrets',
    () async {
      final root = await Directory.systemTemp.createTemp('crispoffice-mcp-');
      addTearDown(() => root.delete(recursive: true));

      final store = _MemorySecretStore();
      final catalog = AccountCatalog(store);
      final ews = Account.ews(
        server: 'mail.example.com',
        login: 'me@example.com',
        password: 'SUPER-SECRET-PASSWORD',
        mailbox: 'me@example.com',
        label: 'Corporate',
      );
      await catalog.save(ews);

      final mailAcct = cliMailAccountId(ews);
      final fakeMail = _FakeMailProvider(mailAcct);
      final fakeContacts = _FakeContactProvider(mailAcct);
      final fakeNotes = _FakeNotesProvider();

      final tools = buildProductivityMcpTools(
        openStore: () => store,
        connect: (_) => _FakeCalendarClient(),
        connectMail: (a, {refreshToken, saveRefreshToken}) {
          final session = MailAccountSession(mailAcct);
          return (provider: fakeMail, session: session, close: session.dispose);
        },
        connectContacts: (a, {refreshToken, saveRefreshToken}) {
          final session = MailAccountSession(mailAcct);
          return (
            provider: fakeContacts,
            session: session,
            close: session.dispose,
          );
        },
        connectTasks: (a, {refreshToken, saveRefreshToken}) =>
            _FakeTasksClient(),
        connectNotes: (a) {
          final session = MailAccountSession(mailAcct);
          return (
            provider: fakeNotes,
            session: session,
            close: session.dispose,
          );
        },
        discover: ({
          required String emailAddress,
          Duration timeout = const Duration(seconds: 10),
          bool queryAutoconfig = true,
          bool queryAutodiscover = true,
          bool includeOutlookAutodiscover = true,
          bool querySrv = false,
        }) async => MailSuccess(
          MailDiscoveryResult(
            emailAddress: emailAddress,
            domain: 'example.com',
            displayName: 'Example Mail',
            sourcesConsulted: const {MailDiscoverySource.autoconfigXml},
            endpoints: [
              MailDiscoveredEndpoint(
                protocol: MailDiscoveredProtocol.imap,
                tlsMode: MailDiscoveredTlsMode.implicitTls,
                host: 'imap.example.com',
                port: 993,
                source: MailDiscoverySource.autoconfigXml,
              ),
            ],
          ),
        ),
        now: () => DateTime.utc(2026, 12, 20),
      );

      final server = DocMcpServer(root: root.path, extraTools: tools);
      final listed = server.listTools()['tools']! as List<Object?>;
      final names = {
        for (final t in listed) (t! as Map<String, Object?>)['name']! as String,
      };
      expect(
        names,
        containsAll([
          'accounts_list',
          'accounts_discover',
          'mail_folders',
          'mail_list',
          'mail_read',
          'mail_search',
          'mail_rules_list',
          'calendar_list',
          'calendar_events',
          'contacts_list',
          'contacts_search',
          'tasks_lists',
          'tasks_list',
          'notes_notebooks',
          'notes_list',
          'notes_read',
        ]),
      );

      Future<Map<String, Object?>> call(
        String name, [
        Map<String, Object?> args = const {},
      ]) async {
        final raw = await server.callTool(name, args);
        return _decodeToolResult(raw);
      }

      // Secrets must never appear in accounts_list
      final accts = await call('accounts_list');
      expect(jsonEncode(accts), isNot(contains('SUPER-SECRET-PASSWORD')));
      expect((accts['accounts']! as List), hasLength(1));

      final disc = await call('accounts_discover', {
        'email': 'me@example.com',
      });
      expect(disc['displayName'], 'Example Mail');

      final folders = await call('mail_folders');
      expect((folders['folders']! as List), hasLength(1));

      final msgs = await call('mail_list', {'folder': 'INBOX', 'limit': 5});
      expect((msgs['messages']! as List), hasLength(1));

      final read = await call('mail_read', {'messageId': 'm-101'});
      expect(read['plainText'], 'Hello via MCP');

      final search = await call('mail_search', {'query': 'Status'});
      expect((search['messages']! as List), hasLength(1));

      final rules = await call('mail_rules_list');
      expect((rules['rules']! as List), hasLength(1));

      final cals = await call('calendar_list');
      expect((cals['calendars']! as List), hasLength(1));

      final events = await call('calendar_events', {
        'start': '2026-12-20T00:00:00Z',
        'end': '2026-12-28T00:00:00Z',
      });
      expect((events['events']! as List), hasLength(1));

      // Reject excessive >90 day date range
      final badRange = await server.callTool('calendar_events', {
        'start': '2026-01-01T00:00:00Z',
        'end': '2026-12-31T00:00:00Z',
      });
      expect(badRange['isError'], isTrue);

      final contacts = await call('contacts_list');
      expect((contacts['contacts']! as List), hasLength(1));

      final contactSearch = await call('contacts_search', {'query': 'Ada'});
      expect((contactSearch['contacts']! as List), hasLength(1));

      final tLists = await call('tasks_lists');
      expect((tLists['lists']! as List), hasLength(1));

      final tItems = await call('tasks_list');
      expect((tItems['tasks']! as List), hasLength(1));

      final nBooks = await call('notes_notebooks');
      expect((nBooks['notebooks']! as List), hasLength(1));

      final nList = await call('notes_list');
      expect((nList['notes']! as List), hasLength(1));

      final nRead = await call('notes_read', {'noteId': 'n-1'});
      expect(nRead['body'], 'All green');
    },
  );

  final env = _loadEnv();
  final liveEnabled = env['CRISPOFFICE_LIVE_TESTS'] == '1';
  final mboxLogin = env['MBOX_LOGIN'] ?? '';
  final mboxPw = env['MBOX_PW'] ?? '';
  final ewsServer = env['EWS_SERVER'] ?? '';
  final ewsAccount = env['EWS_ACCOUNT'] ?? '';
  final ewsMail = env['EWS_MAIL'] ?? '';
  final ewsPw = env['EWS_PW'] ?? '';

  test(
    'Live read-only MCP productivity smoke test against mailbox.org and Exchange ActiveSync',
    () async {
      final root = await Directory.systemTemp.createTemp('crispoffice-mcp-live-');
      addTearDown(() => root.delete(recursive: true));

      final store = _MemorySecretStore();
      final catalog = AccountCatalog(store);
      final imap = Account.imap(
        host: 'imap.mailbox.org',
        login: mboxLogin,
        password: mboxPw,
        label: 'mbox-imap',
      );
      final carddav = Account.carddav(
        url: 'https://dav.mailbox.org/',
        login: mboxLogin,
        password: mboxPw,
        label: 'mbox-carddav',
      );
      final caldav = Account.caldav(
        url: 'https://dav.mailbox.org/',
        login: mboxLogin,
        password: mboxPw,
        profile: 'mailbox_org',
        label: 'mbox-caldav',
      );
      await catalog.save(imap);
      await catalog.save(carddav);
      await catalog.save(caldav);

      Account? eas;
      if (ewsServer.isNotEmpty && ewsAccount.isNotEmpty && ewsPw.isNotEmpty) {
        final host = ewsServer
            .replaceFirst(RegExp(r'^https?://'), '')
            .split('/')
            .first;
        final parts = ewsAccount.contains(r'\')
            ? ewsAccount.split(r'\')
            : ['', ewsAccount];
        final domain = parts.length == 2 ? parts[0] : '';
        final user =
            (domain.isEmpty && !ewsAccount.contains('@') && ewsMail.isNotEmpty)
                ? ewsMail
                : (parts.length == 2 ? parts[1] : ewsAccount);
        eas = Account.ews(
          server: 'https://$host/Microsoft-Server-ActiveSync',
          login: user,
          password: ewsPw,
          domain: domain,
          mailbox: ewsMail.isNotEmpty ? ewsMail : null,
          label: 'corp-eas',
        );
        await catalog.save(eas);
      }

      final server = DocMcpServer(
        root: root.path,
        extraTools: buildProductivityMcpTools(openStore: () => store),
      );

      final accts = _decodeToolResult(await server.callTool('accounts_list', {}));
      expect((accts['accounts']! as List).length, greaterThanOrEqualTo(3));

      final disc = _decodeToolResult(
        await server.callTool('accounts_discover', {'email': mboxLogin}),
      );
      expect((disc['endpoints']! as List), isNotEmpty);

      final folders = _decodeToolResult(
        await server.callTool('mail_folders', {'account': 'mbox-imap'}),
      );
      expect((folders['folders']! as List), isNotEmpty);

      final msgs = _decodeToolResult(
        await server.callTool('mail_list', {'account': 'mbox-imap', 'limit': 3}),
      );
      expect(msgs['messages'], isA<List<Object?>>());

      final cals = _decodeToolResult(
        await server.callTool('calendar_list', {'account': 'mbox-caldav'}),
      );
      expect((cals['calendars']! as List), isNotEmpty);

      final contacts = _decodeToolResult(
        await server.callTool('contacts_list', {
          'account': 'mbox-carddav',
          'limit': 5,
        }),
      );
      expect(contacts['contacts'], isA<List<Object?>>());

      final tasks = _decodeToolResult(
        await server.callTool('tasks_lists', {'account': 'mbox-caldav'}),
      );
      expect(tasks['lists'], isA<List<Object?>>());

      if (eas != null) {
        final easFolders = _decodeToolResult(
          await server.callTool('mail_folders', {'account': 'corp-eas'}),
        );
        expect((easFolders['folders']! as List), isNotEmpty);

        final easCals = _decodeToolResult(
          await server.callTool('calendar_list', {'account': 'corp-eas'}),
        );
        expect((easCals['calendars']! as List), isNotEmpty);

        final easContacts = _decodeToolResult(
          await server.callTool('contacts_list', {
            'account': 'corp-eas',
            'limit': 5,
          }),
        );
        expect(easContacts['contacts'], isA<List<Object?>>());

        final easTasks = _decodeToolResult(
          await server.callTool('tasks_lists', {'account': 'corp-eas'}),
        );
        expect(easTasks['lists'], isA<List<Object?>>());

        final easNotes = _decodeToolResult(
          await server.callTool('notes_notebooks', {'account': 'corp-eas'}),
        );
        expect(easNotes['notebooks'], isA<List<Object?>>());
      }
    },
    skip: (liveEnabled && mboxLogin.isNotEmpty && mboxPw.isNotEmpty)
        ? false
        : 'Set CRISPOFFICE_LIVE_TESTS=1, MBOX_LOGIN, MBOX_PW to run live MCP smoke test',
    timeout: const Timeout(Duration(seconds: 120)),
  );
}

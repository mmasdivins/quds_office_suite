import 'dart:convert';
import 'dart:typed_data';

import 'package:crispoffice_cli/crispoffice_cli.dart';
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

final class _FakeMailAndSubmitProvider
    implements MailProvider, MailSubmissionProvider {
  _FakeMailAndSubmitProvider(this.account);

  @override
  final MailAccountId account;

  final List<MailPreparedMessage> submitted = [];

  static const _ics =
      'BEGIN:VCALENDAR\r\n'
      'VERSION:2.0\r\n'
      'METHOD:REQUEST\r\n'
      'BEGIN:VEVENT\r\n'
      'UID:cli-evt-1@example.com\r\n'
      'SUMMARY:CLI Sync\r\n'
      'DTSTART:20261223T140000Z\r\n'
      'DTEND:20261223T150000Z\r\n'
      'ORGANIZER;CN=Bob:mailto:bob@example.com\r\n'
      'ATTENDEE:mailto:me@example.com\r\n'
      'END:VEVENT\r\n'
      'END:VCALENDAR\r\n';

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async =>
      MailSuccess(MailCapabilities({MailCapability.mail, MailCapability.send}));

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async => MailSuccess([
    MailMailbox(
      id: MailMailboxId('inbox', account: account),
      displayName: 'INBOX',
      isInbox: true,
    ),
  ]);

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => MailSuccess(
    MailHeaderPage(
      messages: [
        MailHeaderRecord(
          id: MailMessageId('m-1'),
          remote: MailOpaqueIdentity(
            account: account,
            provider: MailProviderKind.jmap,
            value: 'm-1',
          ),
          envelope: MailEnvelope(
            subject: 'Project Sync',
            messageId: '<orig-1@example.com>',
            from: const [MailAddress('bob@example.com', displayName: 'Bob')],
            to: const [MailAddress('me@example.com')],
            cc: const [MailAddress('team@example.com')],
            sentAt: DateTime.utc(2026, 12, 20, 10),
          ),
        ),
      ],
    ),
  );

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async => MailSuccess(
    MailMessage(
      localId: MailMessageId('m-1'),
      remoteIdentity: identity,
      envelope: MailEnvelope(
        subject: 'Project Sync',
        messageId: '<orig-1@example.com>',
        from: const [MailAddress('bob@example.com', displayName: 'Bob')],
        to: const [MailAddress('me@example.com')],
        cc: const [MailAddress('team@example.com')],
        sentAt: DateTime.utc(2026, 12, 20, 10),
      ),
      body: const MailBody(plainText: 'See invite attached.'),
      attachments: [
        MailAttachment(
          partPath: '2',
          displayName: 'invite.ics',
          mediaType: 'text/calendar',
          content: MailBytes(Uint8List.fromList(utf8.encode(_ics))),
        ),
      ],
      raw: MailBytes(
        Uint8List.fromList(utf8.encode('Subject: Project Sync\r\n\r\nHi')),
      ),
    ),
  );

  @override
  Future<MailResult<MailSyncPage>> pullChanges(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => MailSuccess(
    MailSyncPage(
      mailbox: mailbox,
      upserts: const [],
      tombstones: const [],
      next: MailCursor(mailbox: mailbox, value: 's1'),
      hasMore: false,
    ),
  );

  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation operation,
    MailOperationLease lease,
  ) async => const MailSuccess(MailUnit.value);

  @override
  Future<MailSubmissionResult> submit(
    MailPreparedMessage message, {
    required String attemptId,
    required MailOperationLease lease,
  }) async {
    submitted.add(message);
    return MailSubmissionResult(
      attemptId: attemptId,
      outcome: MailSubmissionOutcome.accepted,
      sentCopySaved: true,
    );
  }
}

final class _FakeTasksClient implements CliTasksClient {
  _FakeTasksClient(this.account);
  final TaskAccountId account;
  late final TaskListId listId = TaskListId('list-1', account: account);
  final List<RemoteTask> tasks = [];

  @override
  Future<List<TaskList>> lists() async => [TaskList(id: listId, name: 'Work')];

  @override
  Future<List<RemoteTask>> listTasks(TaskListId list) async =>
      List.unmodifiable(tasks);

  @override
  Future<RemoteTask> createTask(
    TaskListId list, {
    required String title,
    String? notes,
    TaskDateValue? due,
  }) async {
    final created = RemoteTask(
      id: TaskId('t-${tasks.length + 1}', list: list),
      fields: TaskFields(
        title: title,
        notes: notes == null ? null : TaskText(notes),
        due: due,
      ),
      revision: 'rev-1',
    );
    tasks.add(created);
    return created;
  }

  @override
  Future<RemoteTask> completeTask(TaskListId list, String taskId) async {
    final idx = tasks.indexWhere((t) => t.id.value == taskId);
    final old = tasks[idx];
    final updated = RemoteTask(
      id: old.id,
      fields: TaskFields(title: old.fields.title, status: TaskStatus.completed),
      revision: 'rev-2',
    );
    tasks[idx] = updated;
    return updated;
  }

  @override
  Future<void> deleteTask(TaskListId list, String taskId) async {
    tasks.removeWhere((t) => t.id.value == taskId);
  }

  @override
  void close() {}
}

final class _FakeNotesProvider implements EwsNotesProvider {
  _FakeNotesProvider(this.account);

  @override
  final TaskAccountId account;

  late final TaskListId notebookId = TaskListId('nb-1', account: account);
  final List<EwsNote> notes = [];

  @override
  Future<TaskResult<List<EwsNotebook>>> notebooks(
    MailOperationLease lease,
  ) async => TaskSuccess([(id: notebookId, name: 'Notes')]);

  @override
  Future<TaskResult<List<EwsNote>>> readNotes(
    TaskListId notebook,
    MailOperationLease lease,
  ) async => TaskSuccess(List.unmodifiable(notes));

  @override
  Future<TaskResult<String?>> createNote(
    TaskListId notebook, {
    required String subject,
    required String body,
    List<String> categories = const [],
    required MailOperationLease lease,
  }) async {
    final id = 'note-${notes.length + 1}';
    notes.add((
      id: id,
      subject: subject,
      body: body,
      categories: categories,
      lastModified: DateTime.utc(2026, 12, 20),
    ));
    return TaskSuccess(id);
  }

  @override
  Future<TaskResult<TaskUnit>> updateNote(
    TaskListId notebook, {
    required String id,
    required String subject,
    required String body,
    List<String> categories = const [],
    required MailOperationLease lease,
  }) async => const TaskSuccess(TaskUnit.value);

  @override
  Future<TaskResult<TaskUnit>> deleteNote(
    TaskListId notebook, {
    required String id,
    required MailOperationLease lease,
  }) async {
    notes.removeWhere((n) => n.id == id);
    return const TaskSuccess(TaskUnit.value);
  }
}

Future<({_MemorySecretStore store, Account jmap, Account ews})>
_seedAccountStore() async {
  final store = _MemorySecretStore();
  final catalog = AccountCatalog(store);
  final jmap = Account.jmap(
    url: 'https://api.fastmail.com/jmap/session',
    login: 'me@example.com',
    secret: 'tok-123',
    label: 'Work JMAP',
  );
  final ews = Account.ews(
    server: 'https://mail.example.com/EWS/Exchange.asmx',
    login: 'me@example.com',
    mailbox: 'me@example.com',
    password: 'pw-123',
    label: 'Work Exchange',
  );
  await catalog.save(jmap);
  await catalog.save(ews);
  return (store: store, jmap: jmap, ews: ews);
}

void main() {
  test(
    'Task 17: CLI mail send, mail reply --all, and mail rsvp (.ics iTIP)',
    () async {
      final seeded = await _seedAccountStore();
      final store = seeded.store;
      final mailAcct = MailAccountId(
        seeded.jmap.id,
        profile: MailProfileId('jmap', hostId: 'api.fastmail.com'),
      );
      final fake = _FakeMailAndSubmitProvider(mailAcct);

      CliMailConnection connectMail(
        Account a, {
        String? refreshToken,
        Future<void> Function(String)? saveRefreshToken,
      }) {
        final session = MailAccountSession(mailAcct);
        return (provider: fake, session: session, close: session.dispose);
      }

      CliSubmissionConnection connectSub(
        Account a, {
        String? refreshToken,
        Future<void> Function(String)? saveRefreshToken,
        String? smtpHostOverride,
        int? smtpPortOverride,
        bool? smtpStartTlsOverride,
      }) {
        final session = MailAccountSession(mailAcct);
        return (
          provider: fake,
          session: session,
          sender: 'me@example.com',
          close: session.dispose,
        );
      }

      // 1. mail send
      final out1 = StringBuffer();
      final code1 = await runCrispOffice(
        [
          '--json',
          'mail',
          'send',
          '--account',
          seeded.jmap.id,
          '--to',
          'alice@example.com',
          '--subject',
          'Hello CLI',
          '--body',
          'Test body',
        ],
        output: out1,
        openStore: () => store,
        connectMail: connectMail,
        connectSubmission: connectSub,
      );
      expect(code1, 0);
      expect(jsonDecode(out1.toString())['outcome'], 'accepted');
      expect(fake.submitted, hasLength(1));
      expect(
        utf8.decode(fake.submitted.last.wire.bytes),
        contains('Subject: Hello CLI'),
      );

      // 2. mail reply --all
      final out2 = StringBuffer();
      final code2 = await runCrispOffice(
        [
          '--json',
          'mail',
          'reply',
          '--account',
          seeded.jmap.id,
          '--all',
          '--body',
          'Count me in!',
          'm-1',
        ],
        output: out2,
        openStore: () => store,
        connectMail: connectMail,
        connectSubmission: connectSub,
      );
      expect(code2, 0);
      final replyWire = utf8.decode(fake.submitted.last.wire.bytes);
      expect(replyWire, contains('Subject: Re: Project Sync'));
      expect(replyWire, contains('In-Reply-To: <orig-1@example.com>'));
      expect(
        fake.submitted.last.envelope.recipients,
        contains('team@example.com'),
      );

      // 3. mail rsvp (.ics iTIP)
      final out3 = StringBuffer();
      final code3 = await runCrispOffice(
        [
          '--json',
          'mail',
          'rsvp',
          '--account',
          seeded.jmap.id,
          '--response',
          'accept',
          'm-1',
        ],
        output: out3,
        openStore: () => store,
        connectMail: connectMail,
        connectSubmission: connectSub,
      );
      expect(code3, 0);
      final rsvpJson = jsonDecode(out3.toString()) as Map<String, Object?>;
      expect(rsvpJson['mode'], 'itip');
      expect(rsvpJson['organizer'], 'bob@example.com');
      final rsvpWire = utf8.decode(fake.submitted.last.wire.bytes);
      expect(rsvpWire, contains('METHOD:REPLY'));
      expect(rsvpWire, contains('PARTSTAT=ACCEPTED'));
    },
  );

  test(
    'Task 18: CLI tasks (lists/add/list/done/delete) and notes CRUD',
    () async {
      final seeded = await _seedAccountStore();
      final store = seeded.store;
      final taskAcct = TaskAccountId(seeded.ews.id, provider: 'ews');
      final mailAcct = MailAccountId(
        seeded.ews.id,
        profile: MailProfileId('ews', hostId: 'mail.example.com'),
      );
      final fakeTasks = _FakeTasksClient(taskAcct);
      final fakeNotes = _FakeNotesProvider(taskAcct);

      CliTasksClient connectTasks(
        Account a, {
        String? refreshToken,
        Future<void> Function(String)? saveRefreshToken,
      }) => fakeTasks;

      CliNotesConnection connectNotes(Account a) {
        final session = MailAccountSession(mailAcct);
        return (provider: fakeNotes, session: session, close: session.dispose);
      }

      // Tasks CRUD
      final tOut = StringBuffer();
      expect(
        await runCrispOffice(
          [
            '--json',
            'tasks',
            'add',
            '--account',
            seeded.ews.id,
            '--title',
            'Ship Phase 3',
            '--due',
            '2026-12-31',
          ],
          output: tOut,
          openStore: () => store,
          connectTasks: connectTasks,
        ),
        0,
      );
      final createdTask = jsonDecode(tOut.toString()) as Map<String, Object?>;
      expect(createdTask['title'], 'Ship Phase 3');

      final doneOut = StringBuffer();
      expect(
        await runCrispOffice(
          [
            '--json',
            'tasks',
            'done',
            '--account',
            seeded.ews.id,
            createdTask['id'] as String,
          ],
          output: doneOut,
          openStore: () => store,
          connectTasks: connectTasks,
        ),
        0,
      );
      expect(jsonDecode(doneOut.toString())['status'], 'completed');

      expect(
        await runCrispOffice(
          [
            'tasks',
            'delete',
            '--account',
            seeded.ews.id,
            createdTask['id'] as String,
          ],
          output: StringBuffer(),
          openStore: () => store,
          connectTasks: connectTasks,
        ),
        0,
      );
      expect(fakeTasks.tasks, isEmpty);

      // Notes CRUD
      final nOut = StringBuffer();
      expect(
        await runCrispOffice(
          [
            '--json',
            'notes',
            'add',
            '--account',
            seeded.ews.id,
            '--subject',
            'Idea',
            '--body',
            'Details',
          ],
          output: nOut,
          openStore: () => store,
          connectNotes: connectNotes,
        ),
        0,
      );
      final createdNote = jsonDecode(nOut.toString()) as Map<String, Object?>;
      final readOut = StringBuffer();
      expect(
        await runCrispOffice(
          [
            '--json',
            'notes',
            'read',
            '--account',
            seeded.ews.id,
            createdNote['id'] as String,
          ],
          output: readOut,
          openStore: () => store,
          connectNotes: connectNotes,
        ),
        0,
      );
      expect(jsonDecode(readOut.toString())['body'], 'Details');

      expect(
        await runCrispOffice(
          [
            'notes',
            'delete',
            '--account',
            seeded.ews.id,
            createdNote['id'] as String,
          ],
          output: StringBuffer(),
          openStore: () => store,
          connectNotes: connectNotes,
        ),
        0,
      );
      expect(fakeNotes.notes, isEmpty);
    },
  );

  test(
    'Task 19: CLI mail keys generate + mail send --sign/--encrypt + mail read --verify/--decrypt',
    () async {
      final seeded = await _seedAccountStore();
      final store = seeded.store;

      // Generate S/MIME identity (1024-bit for fast test)
      final genOut = StringBuffer();
      expect(
        await runCrispOffice(
          [
            '--json',
            'mail',
            'keys',
            'generate',
            '--type',
            'smime',
            '--email',
            'me@example.com',
            '--name',
            'Me',
            '--bits',
            '1024',
          ],
          output: genOut,
          openStore: () => store,
        ),
        0,
      );
      final genJson = jsonDecode(genOut.toString()) as Map<String, Object?>;
      expect(genJson['type'], 'smime');

      final listOut = StringBuffer();
      expect(
        await runCrispOffice(
          ['--json', 'mail', 'keys', 'list'],
          output: listOut,
          openStore: () => store,
        ),
        0,
      );
      final listed = jsonDecode(listOut.toString()) as Map<String, Object?>;
      expect((listed['smimeIdentities'] as List), hasLength(1));

      final mailAcct = MailAccountId(
        seeded.jmap.id,
        profile: MailProfileId('jmap', hostId: 'api.fastmail.com'),
      );
      final fake = _FakeMailAndSubmitProvider(mailAcct);

      // Send signed & encrypted S/MIME message to self
      expect(
        await runCrispOffice(
          [
            '--json',
            'mail',
            'send',
            '--account',
            seeded.jmap.id,
            '--to',
            'me@example.com',
            '--subject',
            'Encrypted',
            '--body',
            'Secret CLI note',
            '--sign',
            'smime',
            '--encrypt',
            'smime',
          ],
          output: StringBuffer(),
          openStore: () => store,
          connectSubmission:
              (
                a, {
                refreshToken,
                saveRefreshToken,
                smtpHostOverride,
                smtpPortOverride,
                smtpStartTlsOverride,
              }) {
                final session = MailAccountSession(mailAcct);
                return (
                  provider: fake,
                  session: session,
                  sender: 'me@example.com',
                  close: session.dispose,
                );
              },
        ),
        0,
      );
      final sentWire = fake.submitted.single.wire.bytes;
      expect(latin1.decode(sentWire), isNot(contains('Secret CLI note')));

      expect(latin1.decode(sentWire), contains('Message-ID: '));

      // What cannot be protected is not sent at all.
      Future<int> send(List<String> options) => runCrispOffice(
        [
          'mail',
          'send',
          '--account',
          seeded.jmap.id,
          '--subject',
          'Encrypted',
          '--body',
          'Secret CLI note',
          ...options,
        ],
        output: StringBuffer(),
        errors: StringBuffer(),
        openStore: () => store,
        connectSubmission:
            (
              a, {
              refreshToken,
              saveRefreshToken,
              smtpHostOverride,
              smtpPortOverride,
              smtpStartTlsOverride,
            }) {
              final session = MailAccountSession(mailAcct);
              return (
                provider: fake,
                session: session,
                sender: 'me@example.com',
                close: session.dispose,
              );
            },
      );
      for (final options in [
        ['--to', 'me@example.com', '--cc', 'other@example.com'],
        ['--to', 'me@example.com', '--bcc', 'other@example.com'],
        ['--to', 'other@example.com'],
        ['--to', 'e@example.com'],
      ]) {
        expect(await send([...options, '--encrypt', 'smime']), isNot(0));
      }
      expect(
        await send([
          '--to',
          'me@example.com',
          '--from',
          'other@example.com',
          '--sign',
          'smime',
        ]),
        isNot(0),
      );
      expect(fake.submitted, hasLength(1));
      expect(
        await send([
          '--to',
          'me@example.com',
          '--cc',
          'other@example.com',
          '--bcc',
          'hidden@example.com',
          '--sign',
          'smime',
        ]),
        0,
      );
      final signed = latin1.decode(fake.submitted.last.wire.bytes);
      expect(signed, contains('Cc: other@example.com\r\n'));
      expect(signed, isNot(contains('hidden@example.com')));

      // Verify & decrypt via mail read --verify --decrypt on a provider returning that raw wire
      final readOut = StringBuffer();
      expect(
        await runCrispOffice(
          [
            '--json',
            'mail',
            'read',
            '--account',
            seeded.jmap.id,
            '--verify',
            '--decrypt',
            'm-1',
          ],
          output: readOut,
          openStore: () => store,
          connectMail: (a, {refreshToken, saveRefreshToken}) {
            final session = MailAccountSession(mailAcct);
            return (
              provider: _RawWireMailProvider(mailAcct, sentWire),
              session: session,
              close: session.dispose,
            );
          },
        ),
        0,
      );
      final readJson = jsonDecode(readOut.toString()) as Map<String, Object?>;
      final cryptoJson = readJson['crypto'] as Map<String, Object?>;
      expect(cryptoJson['kind'], 'smimeSigned');
      expect(cryptoJson['verified'], isTrue);
      expect(readJson['plainText'] as String, contains('Secret CLI note'));
    },
  );

  test(
    'Task 25: CLI POP3 account, IMAP ManageSieve mail rules create/list/delete, and JMAP contacts/calendar factories',
    () async {
      final store = _MemorySecretStore();
      final catalog = AccountCatalog(store);
      final pop3 = Account.pop3(
        host: 'pop3.example.com',
        login: 'alice@example.com',
        password: 'pw',
        label: 'POP3 Box',
      );
      final imap = Account.imap(
        host: 'imap.example.com',
        login: 'alice@example.com',
        password: 'pw',
        sieveHost: 'sieve.example.com',
        sievePort: 4190,
        label: 'IMAP Box',
      );
      final jmap = Account.jmap(
        url: 'https://api.fastmail.com/jmap/session',
        login: 'alice@example.com',
        secret: 'tok',
        includeCalendar: true,
        includeContacts: true,
        label: 'JMAP Box',
      );
      await catalog.save(pop3);
      await catalog.save(imap);
      await catalog.save(jmap);

      // Verify service flags & native factory wiring
      expect(pop3.hasMail, isTrue);
      expect(pop3.hasCalendar, isFalse);
      expect(jmap.hasCalendar, isTrue);
      expect(jmap.hasContacts, isTrue);

      final pop3Conn = openMailClient(pop3);
      expect(pop3Conn.provider.account.value, pop3.id);
      pop3Conn.close();

      final sieveConn = openServerRulesClient(imap);
      expect(sieveConn.provider, isA<MailSieveClient>());
      sieveConn.close();

      final jmapContacts = openContactClient(jmap);
      jmapContacts.close();

      final jmapCal = openCalendarClient(jmap);
      jmapCal.close();

      // Verify CLI `mail rules` create, list, delete over connectRules hook
      final fakeRules = _FakeRulesProvider();
      CliRulesConnection connectRules(
        Account a, {
        String? refreshToken,
        Future<void> Function(String)? saveRefreshToken,
        String? sieveHostOverride,
        int? sievePortOverride,
        MailTlsMode? sieveTlsOverride,
      }) {
        final session = MailAccountSession(cliMailAccountId(a));
        return (provider: fakeRules, session: session, close: session.dispose);
      }

      final createOut = StringBuffer();
      expect(
        await runCrispOffice(
          [
            '--json',
            'mail',
            'rules',
            '--account',
            imap.id,
            '--create-name',
            'Receipts',
            '--sender',
            'billing@',
            '--move-to',
            'Archive',
            '--mark-read',
          ],
          output: createOut,
          openStore: () => store,
          connectRules: connectRules,
        ),
        0,
      );
      final created = jsonDecode(createOut.toString()) as Map<String, Object?>;
      expect(created['displayName'], 'Receipts');

      final listOut = StringBuffer();
      expect(
        await runCrispOffice(
          ['--json', 'mail', 'rules', '--account', imap.id],
          output: listOut,
          openStore: () => store,
          connectRules: connectRules,
        ),
        0,
      );
      final listed = jsonDecode(listOut.toString()) as List<Object?>;
      expect(listed, hasLength(1));

      expect(
        await runCrispOffice(
          [
            'mail',
            'rules',
            '--account',
            imap.id,
            '--delete',
            created['id'] as String,
          ],
          output: StringBuffer(),
          openStore: () => store,
          connectRules: connectRules,
        ),
        0,
      );
      expect(fakeRules.rules, isEmpty);
    },
  );
}

final class _FakeRulesProvider implements MailServerRulesProvider {
  final List<MailServerRule> rules = [];
  int _nextId = 1;

  @override
  Future<MailResult<List<MailServerRule>>> listInboxRules({
    required MailOperationLease lease,
  }) async => MailSuccess(List.unmodifiable(rules));

  @override
  Future<MailResult<MailServerRule>> createInboxRule(
    MailServerRule rule, {
    required MailOperationLease lease,
  }) async {
    final created = MailServerRule(
      id: 'rule-${_nextId++}',
      displayName: rule.displayName,
      enabled: rule.enabled,
      sequence: rules.length + 1,
      senderContains: rule.senderContains,
      subjectContains: rule.subjectContains,
      moveToFolderId: rule.moveToFolderId,
      markAsRead: rule.markAsRead,
    );
    rules.add(created);
    return MailSuccess(created);
  }

  @override
  Future<MailResult<MailUnit>> deleteInboxRule(
    String ruleId, {
    required MailOperationLease lease,
  }) async {
    rules.removeWhere((r) => r.id == ruleId);
    return const MailSuccess(MailUnit.value);
  }
}

final class _RawWireMailProvider extends _FakeMailAndSubmitProvider {
  _RawWireMailProvider(super.account, this.rawWire);
  final Uint8List rawWire;

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async => MailSuccess(
    MailMessage(
      localId: MailMessageId('m-1'),
      remoteIdentity: identity,
      envelope: MailEnvelope(
        subject: 'Encrypted',
        from: const [MailAddress('me@example.com')],
        to: const [MailAddress('me@example.com')],
        sentAt: DateTime.utc(2026, 12, 20),
      ),
      raw: MailBytes(rawWire),
    ),
  );
}

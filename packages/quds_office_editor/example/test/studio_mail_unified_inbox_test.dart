import 'dart:async';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_mail_ui/quds_mail_ui.dart';
import 'package:quds_office_studio/studio_mail_mailbox_store.dart';
import 'package:quds_office_studio/studio_mail_unified_inbox.dart';
import 'package:quds_office_studio/studio_strings.dart';

class _Cache extends Fake implements StudioMailMailboxStore {
  final reads = <MailHeaderRecord>[];
  final reply = Completer<MailMessage?>();

  @override
  Future<MailMessage?> loadMessage(MailHeaderRecord header) {
    reads.add(header);
    return reply.future;
  }
}

class _HistoryCache extends _Cache implements StudioMailSavedFolderHeaderStore {
  final requests = <MailMailboxId>[];
  List<MailHeaderRecord> headers = const [];
  bool unavailable = true;

  @override
  Future<MailSavedFolderHeaderPage> listSavedFolderHeaders(
    MailMailboxId mailbox, {
    MailSavedFolderHeaderCursor? cursor,
    int limit = 50,
  }) async {
    requests.add(mailbox);
    if (unavailable) {
      throw const StudioMailMailboxStoreException(
        MailProblemCode.storageFailure,
      );
    }
    return MailSavedFolderHeaderPage(headers, null);
  }
}

MailMailboxId _inbox(String name) => MailMailboxId(
  'INBOX',
  account: MailAccountId(
    name,
    profile: MailProfileId('local', hostId: 'unified-fixture'),
  ),
);

MailHeaderRecord _header(
  MailMailboxId mailbox,
  String subject,
  int day, {
  int uid = 3,
}) => MailHeaderRecord(
  id: MailMessageId('provider-reuses-id'),
  remote: MailImapIdentity(mailbox: mailbox, uidValidity: 2, uid: uid),
  envelope: MailEnvelope(subject: subject, sentAt: DateTime.utc(2026, 12, day)),
);

T _value<T>(MailResult<T> result) => (result as MailSuccess<T>).value;

void main() {
  test(
    'handoff accepts only the captured account and current connection',
    () async {
      final workBox = _inbox('work');
      final homeBox = _inbox('home');
      final source = StudioMailUnifiedInboxSource();
      addTearDown(source.dispose);
      final calls = <MailRemoteIdentity>[];
      bool Function()? stillCurrent;
      source.attach(
        workBox,
        label: 'Work',
        store: null,
        refresh: () async {},
        openAccountMessage: (identity, current) async {
          calls.add(identity);
          stillCurrent = current;
        },
      );
      final selected = _header(workBox, 'Selected', 3);
      source.update(workBox, [selected], hasOlder: false);
      final row = StudioMailUnifiedInboxSource.merge([source]).single;
      await source.openInAccount(row, () => false);
      await source.openInAccount((
        source: source,
        connection: row.connection,
        account: 'Other',
        header: _header(homeBox, 'Other', 3),
      ), () => true);
      expect(calls, isEmpty);
      await source.openInAccount(row, () => true);
      expect(calls, [selected.remote]);
      expect(stillCurrent!(), isTrue);
      source.detach();
      expect(stillCurrent!(), isFalse);
      await source.openInAccount(row, () => true);
      expect(calls, [selected.remote]);
    },
  );

  test(
    'aggregate scheduler serializes checks and drops obsolete queued work',
    () async {
      var active = true;
      final schedule = StudioMailUnifiedInboxScheduler(isActive: () => active);
      final first = StudioMailUnifiedInboxSource();
      final second = StudioMailUnifiedInboxSource();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final work = _inbox('work');
      final home = _inbox('home');
      final gate = Completer<void>();
      final started = <String>[];
      first.attach(
        work,
        label: 'Work',
        store: null,
        refresh: () async {},
        scheduledRefresh: () async {
          started.add('work');
          await gate.future;
        },
      );
      second.attach(
        home,
        label: 'Home',
        store: null,
        refresh: () async {},
        scheduledRefresh: () async => started.add('home'),
      );
      expect(schedule.schedule(first), isTrue);
      expect(schedule.schedule(first), isTrue);
      expect(schedule.schedule(second), isTrue);
      final obsoleteManual = schedule.runManual(
        () async => started.add('obsolete'),
      );
      expect(started, ['work']);
      active = false;
      schedule.cancelPending();
      expect(schedule.schedule(second), isFalse);
      active = true;
      gate.complete();
      await obsoleteManual;
      expect(started, ['work']);

      expect(schedule.schedule(second), isTrue);
      await schedule.runManual(() async => started.add('manual'));
      expect(started, ['work', 'home', 'manual']);
    },
  );

  testWidgets(
    'uses SQLite continuations before releasing another account’s older rows',
    (tester) async {
      final workBox = _inbox('retained-work');
      final homeBox = _inbox('retained-home');
      final work = StudioMailUnifiedInboxSource();
      final home = StudioMailUnifiedInboxSource();
      addTearDown(work.dispose);
      addTearDown(home.dispose);
      MailHeaderRecord at(MailMailboxId box, int index) =>
          studioMailCachedHeader(
            _header(box, 'Inbox row $index', 3, uid: index + 1).copyWith(
              envelope: MailEnvelope(
                subject: 'Inbox row $index',
                sentAt: DateTime.utc(
                  2026,
                  12,
                  3,
                ).subtract(Duration(minutes: index)),
              ),
            ),
          );
      final recent = [
        for (var index = 0; index < 102; index++) at(workBox, index),
      ];
      final older = [at(homeBox, 102), at(homeBox, 103)];
      await tester.runAsync(() async {
        final repository = _value(
          await SqliteMailRepository.open(
            executor: NativeDatabase.memory(),
            profile: workBox.account.profile,
          ),
        );
        addTearDown(repository.close);
        Future<SqliteStudioMailMailboxStore> save(
          MailMailboxId inbox,
          List<MailHeaderRecord> headers,
        ) async {
          final session = MailAccountSession(inbox.account);
          addTearDown(session.dispose);
          _value(
            await repository.createAccount(
              MailStoreAccount(
                id: inbox.account,
                provider: MailProviderKind.imap,
                displayName: inbox.account.value,
              ),
            ),
          );
          final store = SqliteStudioMailMailboxStore(
            repository: repository,
            account: inbox.account,
            serialize: <T>(Future<T> Function() task) => task(),
          );
          await store.saveView(
            MailMailbox(id: inbox, displayName: 'Inbox', isInbox: true),
            headers,
            hasMore: false,
            lease: session.begin(),
          );
          return store;
        }

        Future<void> unexpectedRefresh() async {
          fail('A saved history click must read the local cache');
        }

        work.attach(
          workBox,
          label: 'Work account',
          refresh: unexpectedRefresh,
          store: await save(workBox, recent),
        );
        home.attach(
          homeBox,
          label: 'Home account',
          refresh: unexpectedRefresh,
          store: await save(homeBox, older),
        );
      });
      work.update(workBox, recent.take(50), hasOlder: false);
      home.update(homeBox, [], hasOlder: false);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StudioMailUnifiedInbox(
              strings: const StudioStrings(StudioLanguage.en),
              active: true,
              accounts: [
                (source: work, fallback: 'Work', openAccount: () {}),
                (source: home, fallback: 'Home', openAccount: () {}),
              ],
              accountMenu: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      List<StudioMailUnifiedInboxRow> rows() =>
          StudioMailUnifiedInboxSource.merge([work, home]);
      Future<void> loadTo(int count) async {
        await tester.tap(find.byTooltip('Load saved Inbox messages'));
        final wait = Stopwatch()..start();
        while (rows().length < count &&
            wait.elapsed < const Duration(seconds: 30)) {
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pumpAndSettle();
      }

      await loadTo(100);
      expect(
        rows().map((row) => row.header.remote),
        recent.take(100).map((header) => header.remote),
      );
      await loadTo(104);
      expect(
        rows().map((row) => row.header.remote),
        [...recent, ...older].map((header) => header.remote),
      );
      await tester.scrollUntilVisible(find.text('Inbox row 103'), 500);
      expect(find.text('Inbox row 103'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'loads saved history locally and retries without losing live rows',
    (tester) async {
      final inbox = _inbox('work');
      final work = StudioMailUnifiedInboxSource();
      addTearDown(work.dispose);
      final cache = _HistoryCache();
      var refreshes = 0;
      work.attach(
        inbox,
        label: 'Work account',
        refresh: () async {
          refreshes++;
        },
        store: cache,
      );
      final recent = _header(inbox, 'Recent Inbox message', 3);
      final earlier = studioMailCachedHeader(
        _header(inbox, 'Saved Inbox message', 1, uid: 1),
      );
      work.update(inbox, [recent], hasOlder: false);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StudioMailUnifiedInbox(
              strings: const StudioStrings(StudioLanguage.en),
              active: true,
              accounts: [(source: work, fallback: 'Work', openAccount: () {})],
              accountMenu: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      final history = find.byTooltip('Load saved Inbox messages');
      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(find.text('Recent Inbox message'), findsOneWidget);
      expect(cache.requests, [inbox]);
      await tester.tap(find.byTooltip('Inbox coverage'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Saved history could not be loaded'),
        findsOneWidget,
      );
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      cache.unavailable = false;
      cache.headers = [studioMailCachedHeader(recent), earlier];
      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(find.text('Recent Inbox message'), findsOneWidget);
      expect(find.text('Saved Inbox message'), findsOneWidget);
      expect(cache.requests, [inbox, inbox]);
      expect(refreshes, 0);
      final historyButton = find.ancestor(
        of: history,
        matching: find.byType(IconButton),
      );
      expect(tester.widget<IconButton>(historyButton).onPressed, isNull);

      await tester.tap(find.text('Saved Inbox message'));
      await tester.pump();
      expect(cache.reads.single.id, earlier.id);
      expect(cache.reads.single.remote, earlier.remote);
      cache.reply.complete(null);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pages the next 50 saved rows globally and waits for a failed cache',
    (tester) async {
      final workBox = _inbox('work');
      final homeBox = _inbox('home');
      final work = StudioMailUnifiedInboxSource();
      final home = StudioMailUnifiedInboxSource();
      addTearDown(work.dispose);
      addTearDown(home.dispose);

      MailHeaderRecord at(MailMailboxId box, int order) =>
          studioMailCachedHeader(
            _header(box, 'History $order', 3, uid: order + 1).copyWith(
              envelope: MailEnvelope(
                subject: 'History $order',
                sentAt: DateTime.utc(
                  2026,
                  12,
                  3,
                ).subtract(Duration(minutes: order)),
              ),
            ),
          );
      final history = [
        for (var index = 0; index < 80; index++)
          at(index.isEven ? workBox : homeBox, index),
      ];
      final workCache = _HistoryCache()
        ..headers = history
            .where((row) => row.remote.account == workBox.account)
            .toList()
        ..unavailable = false;
      final homeCache = _HistoryCache()
        ..headers = history
            .where((row) => row.remote.account == homeBox.account)
            .toList();
      work.attach(
        workBox,
        label: 'Work account',
        refresh: () async {},
        store: workCache,
      );
      home.attach(
        homeBox,
        label: 'Home account',
        refresh: () async {},
        store: homeCache,
      );
      work.update(workBox, [], hasOlder: false);
      home.update(homeBox, [], hasOlder: false);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StudioMailUnifiedInbox(
              strings: const StudioStrings(StudioLanguage.en),
              active: true,
              accounts: [
                (source: work, fallback: 'Work', openAccount: () {}),
                (source: home, fallback: 'Home', openAccount: () {}),
              ],
              accountMenu: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      final load = find.byTooltip('Load saved Inbox messages');
      Iterable<MailRemoteIdentity> shown() =>
          StudioMailUnifiedInboxSource.merge([
            work,
            home,
          ]).map((row) => row.header.remote);

      await tester.tap(load);
      await tester.pumpAndSettle();
      expect(shown(), isEmpty);
      expect(workCache.requests, [workBox]);
      expect(homeCache.requests, [homeBox]);

      homeCache.unavailable = false;
      await tester.tap(load);
      await tester.pumpAndSettle();
      expect(shown(), history.take(50).map((header) => header.remote));
      expect(workCache.requests, [workBox]);
      expect(homeCache.requests, [homeBox, homeBox]);

      await tester.tap(load);
      await tester.pumpAndSettle();
      expect(shown(), history.map((header) => header.remote));
      expect(workCache.requests, [workBox]);
      expect(homeCache.requests, [homeBox, homeBox]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('opens a conversation member from its own account cache', (
    tester,
  ) async {
    final workBox = _inbox('work');
    final homeBox = _inbox('home');
    final work = StudioMailUnifiedInboxSource();
    final home = StudioMailUnifiedInboxSource();
    addTearDown(work.dispose);
    addTearDown(home.dispose);
    final workCache = _Cache();
    final homeCache = _Cache();
    work.attach(
      workBox,
      label: 'Work account',
      refresh: () async {},
      store: workCache,
    );
    home.attach(
      homeBox,
      label: 'Home account',
      refresh: () async {},
      store: homeCache,
    );
    final parent = _header(homeBox, 'Original message', 1).copyWith(
      envelope: MailEnvelope(
        subject: 'Original message',
        sentAt: DateTime.utc(2026, 12, 1),
        messageId: '<original@example.test>',
      ),
    );
    final reply = _header(workBox, 'A reply', 2).copyWith(
      envelope: MailEnvelope(
        subject: 'A reply',
        sentAt: DateTime.utc(2026, 12, 2),
        inReplyTo: '<original@example.test>',
      ),
    );
    work.update(workBox, [reply], hasOlder: false);
    home.update(homeBox, [parent], hasOlder: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioMailUnifiedInbox(
            strings: const StudioStrings(StudioLanguage.en),
            active: true,
            accounts: [
              (source: work, fallback: 'Work', openAccount: () {}),
              (source: home, fallback: 'Home', openAccount: () {}),
            ],
            accountMenu: const SizedBox.shrink(),
          ),
        ),
      ),
    );

    expect(find.text('Original message'), findsOneWidget);
    await tester.tap(find.byTooltip('Conversations'));
    await tester.pumpAndSettle();
    expect(find.text('2 messages'), findsOneWidget);
    expect(find.text('Original message'), findsNothing);
    await tester.tap(find.text('A reply'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Home account'), findsOneWidget);
    await tester.tap(find.text('Original message'));
    await tester.pump();
    expect(homeCache.reads.single.remote, parent.remote);
    expect(workCache.reads, isEmpty);
    homeCache.reply.complete(null);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps an uncertain flag change unconfirmed in Unified Inbox', (
    tester,
  ) async {
    final inbox = _inbox('work');
    final source = StudioMailUnifiedInboxSource();
    addTearDown(source.dispose);
    final header = _header(
      inbox,
      'Unconfirmed flag test',
      3,
    ).copyWith(flags: const MailMessageFlags(isFlagged: false, isRead: true));
    final plan = MailBulkFlagPlan(
      id: 'uncertain-unified-flag',
      mailbox: inbox,
      messages: [header.remote],
      action: MailBulkFlagAction.flag,
    );
    source.attach(
      inbox,
      label: 'Work account',
      store: null,
      refresh: () async {},
      flagCommand: (identity, action) async {
        expect(identity, header.remote);
        expect(action, MailBulkFlagAction.flag);
        return MailBulkFlagReport.restore(
          plan: plan,
          stopReason: MailBulkFlagStopReason.uncertain,
          results: [
            MailBulkFlagItemResult(
              operation: plan.operationAt(0),
              outcome: MailBulkFlagOutcome.uncertain,
              problem: const MailProblem(MailProblemCode.providerFailure),
            ),
          ],
        );
      },
    );
    source.update(inbox, [header], hasOlder: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioMailUnifiedInbox(
            strings: const StudioStrings(StudioLanguage.en),
            active: true,
            accounts: [(source: source, fallback: 'Work', openAccount: () {})],
            accountMenu: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Unconfirmed flag test'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Message actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Flag'));
    await tester.pumpAndSettle();
    expect(
      find.text('Refresh the account Inbox to confirm the change.'),
      findsOneWidget,
    );
    final flags = StudioMailUnifiedInboxSource.merge([
      source,
    ]).single.header.flags!;
    expect(flags.isFlagged, isFalse);
    expect(flags.isRead, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opening an unread message in Unified Inbox marks it read', (
    tester,
  ) async {
    final inbox = _inbox('work');
    final source = StudioMailUnifiedInboxSource();
    addTearDown(source.dispose);
    final header = _header(
      inbox,
      'Unread test',
      3,
    ).copyWith(flags: const MailMessageFlags(isFlagged: false, isRead: false));
    final cache = _Cache();
    final actions = <MailBulkFlagAction>[];
    source.attach(
      inbox,
      label: 'Work account',
      store: cache,
      refresh: () async {},
      flagCommand: (identity, action) async {
        expect(identity, header.remote);
        actions.add(action);
        final plan = MailBulkFlagPlan(
          id: 'opened-unified',
          mailbox: inbox,
          messages: [header.remote],
          action: action,
        );
        return MailBulkFlagReport.restore(
          plan: plan,
          stopReason: null,
          results: [
            MailBulkFlagItemResult(
              operation: plan.operationAt(0),
              outcome: MailBulkFlagOutcome.confirmed,
            ),
          ],
        );
      },
    );
    source.update(inbox, [header], hasOlder: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioMailUnifiedInbox(
            strings: const StudioStrings(StudioLanguage.en),
            active: true,
            accounts: [(source: source, fallback: 'Work', openAccount: () {})],
            accountMenu: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Unread test'));
    await tester.pump();
    expect(actions, isEmpty);
    cache.reply.complete(
      MailMessage(
        raw: MailBytes(Uint8List(0)),
        envelope: header.envelope,
        body: const MailBody(plainText: 'Opened body'),
        localId: StudioMailUnifiedInboxSource.merge([source]).single.header.id,
        remoteIdentity: header.remote,
      ),
    );
    await tester.pumpAndSettle();
    expect(actions, [MailBulkFlagAction.markRead]);
    await tester.tap(find.byTooltip('Message actions'));
    await tester.pumpAndSettle();
    expect(find.text('Mark as unread'), findsOneWidget);
  });

  testWidgets('merges scoped Inbox rows and reads from their own caches', (
    tester,
  ) async {
    final workInbox = _inbox('work');
    final homeInbox = _inbox('home');
    final workCache = _Cache();
    final homeCache = _Cache();
    final work = StudioMailUnifiedInboxSource();
    final home = StudioMailUnifiedInboxSource();
    addTearDown(work.dispose);
    addTearDown(home.dispose);
    work.attach(
      workInbox,
      label: 'Work account',
      refresh: () async {},
      store: workCache,
    );
    home.attach(
      homeInbox,
      label: 'Home account',
      refresh: () async {},
      store: homeCache,
    );
    final homeHeader = _header(homeInbox, 'Newer home message', 3);
    final workHeader = _header(workInbox, 'Older work message', 2);
    work.update(workInbox, [
      homeHeader,
      _header(
        MailMailboxId('Archive', account: workInbox.account),
        'Archived message',
        4,
      ),
      workHeader,
    ], hasOlder: true);
    home.update(homeInbox, [homeHeader], hasOlder: false);
    final rows = StudioMailUnifiedInboxSource.merge([work, home]);
    expect(rows.map((row) => row.account), ['Home account', 'Work account']);
    expect(rows.first.header.id, rows.last.header.id);
    expect(rows.first.header.remote, isNot(rows.last.header.remote));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioMailUnifiedInbox(
            strings: const StudioStrings(StudioLanguage.en),
            active: true,
            accounts: [
              (source: work, fallback: 'Work', openAccount: () {}),
              (source: home, fallback: 'Home', openAccount: () {}),
            ],
            accountMenu: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    final homeRow = find.text(homeHeader.envelope.subject);
    final workRow = find.text(workHeader.envelope.subject);
    expect(
      tester.getTopLeft(homeRow).dy,
      lessThan(tester.getTopLeft(workRow).dy),
    );
    expect(find.text('Archived message'), findsNothing);

    await tester.tap(homeRow);
    await tester.pump();
    expect(homeCache.reads.single.remote, homeHeader.remote);
    expect(workCache.reads, isEmpty);
    home.detach();
    homeCache.reply.complete(
      MailMessage(
        raw: MailBytes(Uint8List(0)),
        envelope: homeHeader.envelope,
        localId: rows.first.header.id,
        remoteIdentity: homeHeader.remote,
        body: const MailBody(plainText: 'Retired home body'),
      ),
    );
    await tester.pumpAndSettle();
    expect(homeRow, findsNothing);
    expect(find.byType(MailMessageView), findsNothing);

    await tester.tap(workRow);
    await tester.pump();
    expect(workCache.reads.single.remote, workHeader.remote);
    workCache.reply.complete(
      MailMessage(
        raw: MailBytes(Uint8List(0)),
        envelope: workHeader.envelope,
        localId: rows.last.header.id,
        remoteIdentity: workHeader.remote,
        body: const MailBody(plainText: 'Saved work body'),
      ),
    );
    await tester.pumpAndSettle();
    final view = tester.widget<MailMessageView>(find.byType(MailMessageView));
    expect(view.controller.decodedText, contains('Saved work body'));
    expect(view.controller.result.message?.remoteIdentity, workHeader.remote);
    expect(tester.takeException(), isNull);
  });
}

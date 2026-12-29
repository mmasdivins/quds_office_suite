@TestOn('vm')
library;

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_office_engine/quds_office_engine.dart'
    show PdfCanvas, PdfDocument, PdfPage, ZipWriter;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:test/test.dart';

final _profile = MailProfileId('cached-search', hostId: 'test-office');
final _account = MailAccountId('account', profile: _profile);
final _inbox = MailMailboxId('inbox', account: _account);
final _now = DateTime.utc(2026, 11, 21, 12);

T _value<T>(MailResult<T> result) {
  expect(result, isA<MailSuccess<T>>());
  return (result as MailSuccess<T>).value;
}

void _problem<T>(MailResult<T> result, MailProblemCode code) {
  expect(result, isA<MailFailure<T>>());
  expect((result as MailFailure<T>).problem.code, code);
}

MailHeaderRecord _header(
  int uid, {
  MailMailboxId? mailbox,
  String? subject,
  MailMessageFlags? flags,
  DateTime? sentAt,
}) => MailHeaderRecord(
  id: MailMessageId('id-${uid.toString().padLeft(4, '0')}'),
  remote: MailImapIdentity(
    mailbox: mailbox ?? _inbox,
    uidValidity: 7,
    uid: uid,
  ),
  envelope: MailEnvelope(
    subject: subject ?? 'Report $uid',
    from: const [MailAddress('alice@example.test', displayName: 'Älice')],
    to: const [MailAddress('team@example.test', displayName: 'Team')],
    cc: const [MailAddress('manager@example.test')],
    bcc: const [MailAddress('private@example.test')],
    sentAt: sentAt,
  ),
  flags: flags,
);

final class _ReadProbe extends QueryInterceptor {
  bool bodyRead = false;
  bool oversizedTransferred = false;
  int attachmentBlobReads = 0;

  void reset() {
    bodyRead = false;
    oversizedTransferred = false;
    attachmentBlobReads = 0;
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (statement.contains('SELECT b.data FROM blobs b JOIN blob_refs r')) {
      attachmentBlobReads++;
    }
    bodyRead |=
        RegExp(r'\bblobs\b|\bdrafts\b|\boutbox\b').hasMatch(statement) ||
        (statement.contains('cached_messages') &&
            RegExp(r'\bdata\b|\braw_hash\b').hasMatch(statement));
    final rows = await super.runSelect(executor, statement, args);
    oversizedTransferred |= rows.any(
      (row) =>
          row.values.any((value) => value is String && value.length > 32768),
    );
    return rows;
  }
}

void main() {
  late sqlite.Database database;
  late SqliteMailRepository store;
  late _ReadProbe probe;
  var failCommit = false;

  Future<SqliteMailRepository> open({
    MailStoreLimits limits = const MailStoreLimits(),
  }) async => _value(
    await SqliteMailRepository.open(
      executor: NativeDatabase.opened(
        database,
        closeUnderlyingOnClose: false,
      ).interceptWith(probe),
      profile: _profile,
      limits: limits,
      clock: () => _now,
      faultInjector: (point) {
        if (point == MailStoreCheckpoint.beforeCommit && failCommit) {
          throw const MailStoreStorageException(MailProblemCode.storageFailure);
        }
      },
    ),
  );

  Future<void> saveView(
    List<MailHeaderRecord> headers, {
    MailMailboxId? mailbox,
    int? revision,
    bool more = false,
  }) async {
    final target = mailbox ?? _inbox;
    _value(
      await store.saveMailboxView(
        MailMailbox(id: target, displayName: 'Folder ${target.value}'),
        headers,
        expectedRevision: revision,
        hasMore: more,
        lease: MailAccountSession(target.account).begin(),
      ),
    );
  }

  Future<void> sync(
    MailMailboxId mailbox,
    List<MailHeaderRecord> headers, {
    bool more = false,
  }) async {
    _value(
      await store.commitSyncPage(
        MailSyncPage(
          mailbox: mailbox,
          upserts: headers,
          tombstones: const [],
          next: MailCursor(mailbox: mailbox, value: 'next'),
          hasMore: more,
        ),
        expectedCursor: null,
        lease: MailAccountSession(mailbox.account).begin(),
      ),
    );
  }

  Future<void> account(MailAccountId id, MailProviderKind provider) async {
    _value(
      await store.createAccount(
        MailStoreAccount(id: id, provider: provider, displayName: 'Account'),
      ),
    );
  }

  Map<String, List<Map<String, Object?>>> snapshot() => {
    for (final table
        in database
            .select("SELECT name FROM sqlite_master WHERE type='table'")
            .map((row) => row['name']! as String))
      table: [
        for (final row in database.select('SELECT * FROM "$table"'))
          Map<String, Object?>.from(row),
      ],
  };

  setUp(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    database = sqlite.sqlite3.openInMemory();
    probe = _ReadProbe();
    failCommit = false;
    store = await open();
    await account(_account, MailProviderKind.imap);
  });

  tearDown(() async {
    await store.close();
    database.close();
  });

  test(
    'recent contacts use retained senders, sent headers and accepted Outbox metadata',
    () async {
      final sent = MailMailboxId('sent', account: _account);
      final drafts = MailMailboxId('drafts', account: _account);
      final other = MailAccountId('alt-account', profile: _profile);
      await account(other, MailProviderKind.imap);
      await saveView([
        _header(1, sentAt: _now),
        _header(2, flags: const MailMessageFlags(isDeleted: true)),
      ]);
      await saveView([_header(3, mailbox: sent, sentAt: _now)], mailbox: sent);
      await saveView([
        _header(4, mailbox: drafts, sentAt: _now),
      ], mailbox: drafts);
      final otherBox = MailMailboxId('other-inbox', account: other);
      await saveView([
        MailHeaderRecord(
          id: MailMessageId('different-account'),
          remote: MailImapIdentity(mailbox: otherBox, uidValidity: 7, uid: 13),
          envelope: MailEnvelope(
            from: const [MailAddress('other@example.test')],
          ),
        ),
      ], mailbox: otherBox);

      final queued = MailOutboxEntry.queued(
        id: 'recent-send',
        prepared: MailPreparedMessage(
          account: _account,
          draftId: 'draft',
          draftRevision: 1,
          wire: MailBytes(Uint8List.fromList([65])),
          envelope: MailTransportEnvelope(
            sender: 'owner@example.test',
            recipients: ['accepted@example.test', 'unknown@example.test'],
          ),
        ),
        now: _now,
      );
      _value(
        await store.saveOutbox(
          queued,
          expectedState: null,
          expectedAttemptId: null,
        ),
      );
      final sending = queued.beginAttempt(attemptId: 'try-1', now: _now);
      _value(
        await store.saveOutbox(
          sending,
          expectedState: MailOutboxState.queued,
          expectedAttemptId: null,
        ),
      );
      final finished = sending.complete(
        MailSubmissionResult(
          attemptId: 'try-1',
          outcome: MailSubmissionOutcome.accepted,
          recipients: const [
            MailRecipientResponse(
              recipient: 'accepted@example.test',
              acceptance: MailRecipientAcceptance.accepted,
            ),
            MailRecipientResponse(
              recipient: 'unknown@example.test',
              acceptance: MailRecipientAcceptance.unknown,
            ),
          ],
        ),
        now: _now.add(const Duration(seconds: 1)),
      );
      _value(
        await store.saveOutbox(
          finished,
          expectedState: MailOutboxState.submitting,
          expectedAttemptId: 'try-1',
        ),
      );
      probe.reset();
      final contacts = _value(
        await store.recentCorrespondents(
          _account,
          sentMailboxes: [sent],
          excludedMailboxes: [drafts],
        ),
      );
      final addresses = contacts
          .map((contact) => contact.mailbox.address)
          .toList();
      expect(addresses.first, 'accepted@example.test');
      expect(
        addresses,
        unorderedEquals([
          'accepted@example.test',
          'alice@example.test',
          'team@example.test',
          'manager@example.test',
          'private@example.test',
        ]),
      );
      expect(probe.attachmentBlobReads, 0);
      database.execute(
        'UPDATE messages SET envelope=? WHERE account=? AND id=?',
        ['{broken', _account.value, _header(1).id.value],
      );
      final surviving = _value(
        await store.recentCorrespondents(
          _account,
          sentMailboxes: [sent],
          excludedMailboxes: [drafts],
        ),
      );
      expect(
        surviving.map((entry) => entry.mailbox.address),
        isNot(contains('alice@example.test')),
      );
      expect(
        surviving.map((entry) => entry.mailbox.address),
        contains('accepted@example.test'),
      );
      _problem(
        await store.recentCorrespondents(_account, sentMailboxes: [otherBox]),
        MailProblemCode.permissionDenied,
      );
    },
  );

  test(
    'cache policies persist per account and reject excess writes atomically',
    () async {
      final other = MailAccountId('other', profile: _profile);
      await account(other, MailProviderKind.imap);
      final first = _header(1);
      final second = _header(2);
      await saveView([first, second]);

      Future<MailResult<MailUnit>> cache(MailHeaderRecord header) =>
          store.cacheMessage(
            _account,
            header.id,
            MailMessage(
              raw: MailBytes(Uint8List.fromList([1, 2, 3])),
              envelope: header.envelope,
              body: const MailBody(plainText: 'Retained payload'),
              localId: header.id,
              remoteIdentity: header.remote,
            ),
          );

      _value(
        await store.saveCachePolicy(
          _account,
          const MailCachePolicy(
            maxMessages: 1,
            maxBytes: 1024 * 1024,
            automaticDownload: false,
          ),
        ),
      );
      expect(
        _value(await store.loadCachePolicy(other)).automaticDownload,
        isTrue,
      );
      _value(await cache(first));
      final usage = _value(await store.loadCacheUsage(_account));
      expect(usage.messages, 1);
      expect(usage.bytes, greaterThan(3));
      expect(_value(await store.loadCacheUsage(other)).bytes, 0);

      _problem(await cache(second), MailProblemCode.quotaExceeded);
      expect(
        _value(await store.loadCachedMessage(_account, second.id)),
        isNull,
      );
      expect(_value(await store.loadCacheUsage(_account)).bytes, usage.bytes);
      _value(await cache(first));

      _value(
        await store.saveCachePolicy(
          _account,
          const MailCachePolicy(maxMessages: 100, maxBytes: 1),
        ),
      );
      _problem(await cache(second), MailProblemCode.quotaExceeded);
      expect(
        _value(await store.loadCachedMessage(_account, first.id)),
        isNotNull,
      );
      _value(
        await store.saveCachePolicy(
          _account,
          const MailCachePolicy(
            maxMessages: 100,
            maxBytes: 1024,
            retainBodies: false,
          ),
        ),
      );
      await store.close();
      store = await open();
      expect(
        _value(await store.loadCachePolicy(_account)).retainBodies,
        isFalse,
      );
      _problem(await cache(second), MailProblemCode.permissionDenied);
      expect(_value(await store.evictCache(_account)), 1);
      expect(_value(await store.loadCacheUsage(_account)).messages, 0);
    },
  );

  test(
    'exact folder sets constrain counts, hits and cursor ownership',
    () async {
      final archive = MailMailboxId('archive', account: _account);
      await saveView([_header(1), _header(2)]);
      await saveView([
        _header(3, mailbox: archive),
        _header(4, mailbox: archive),
      ], mailbox: archive);
      // A duplicate observation of inbox membership must not duplicate a hit.
      await sync(_inbox, [_header(1), _header(2)]);

      final all = _value(await store.searchCachedHeaders(_account, ''));
      expect(all.totalCount, 4);
      expect(all.hits.map((hit) => hit.header.id.value), [
        'id-0001',
        'id-0002',
        'id-0003',
        'id-0004',
      ]);
      final inbox = _value(
        await store.searchCachedHeaders(
          _account,
          '',
          folderIds: ['inbox'],
          limit: 1,
        ),
      );
      expect(inbox.totalCount, 2);
      expect(inbox.scannedCount, 1);
      expect(inbox.hits.single.header.id.value, 'id-0001');
      expect(inbox.hits.single.folders.map((folder) => folder.id.value), [
        'inbox',
      ]);
      expect(inbox.nextCursor, isNotNull);

      _problem(
        await store.searchCachedHeaders(
          _account,
          '',
          folderIds: ['archive'],
          cursor: inbox.nextCursor,
        ),
        MailProblemCode.conflict,
      );
      _problem(
        await store.searchCachedHeaders(_account, '', cursor: inbox.nextCursor),
        MailProblemCode.conflict,
      );
      final next = _value(
        await store.searchCachedHeaders(
          _account,
          '',
          folderIds: ['inbox'],
          cursor: inbox.nextCursor,
          limit: 1,
        ),
      );
      expect(next.hits.single.header.id.value, 'id-0002');
      expect(next.nextCursor, isNull);
      expect(next.totalCount, 2);

      final archived = _value(
        await store.searchCachedHeaders(_account, '', folderIds: ['archive']),
      );
      expect(archived.totalCount, 2);
      expect(archived.hits.map((hit) => hit.header.id.value), [
        'id-0003',
        'id-0004',
      ]);
      expect(
        archived.hits.every(
          (hit) => hit.folders.every((folder) => folder.id == archive),
        ),
        isTrue,
      );
      final both = _value(
        await store.searchCachedHeaders(
          _account,
          '',
          folderIds: ['inbox', 'archive'],
        ),
      );
      expect(both.totalCount, 4);
      expect(both.hits.map((hit) => hit.header.id.value).toSet(), hasLength(4));
    },
  );

  test(
    'missing or malformed folders fail without a broader fallback',
    () async {
      await saveView([_header(1), _header(2)]);
      for (final bad in [
        <String>[],
        ['inbox', 'inbox'],
        [''],
        ['invalid\nfolder'],
        ['x' * 1025],
        List.generate(201, (index) => 'folder-$index'),
      ]) {
        _problem(
          await store.searchCachedHeaders(_account, '', folderIds: bad),
          MailProblemCode.invalidInput,
        );
      }
      for (final missing in ['archive', "' OR 1=1 --"]) {
        _problem(
          await store.searchCachedHeaders(_account, '', folderIds: [missing]),
          MailProblemCode.unavailable,
        );
      }
      final observed = _value(
        await store.searchCachedHeaders(_account, '', folderIds: ['inbox']),
      );
      expect(observed.hits, hasLength(2));
      expect(
        _value(await store.searchCachedHeaders(_account, '')).totalCount,
        2,
      );
    },
  );

  test('empty saved coverage is a successful empty local search', () async {
    final page = _value(await store.searchCachedHeaders(_account, ''));
    expect(page.hits, isEmpty);
    expect(page.totalCount, 0);
    expect(page.scannedCount, 0);
    expect(page.nextCursor, isNull);
    expect(page.browsed, isEmpty);
    expect(page.synchronized, isEmpty);
  });

  test(
    'finds matches after empty scan pages without truncating scope',
    () async {
      await saveView([
        for (var index = 1; index <= 8; index++)
          _header(index, subject: index == 8 ? 'Needle' : 'Unrelated'),
      ], more: true);
      var page = _value(
        await store.searchCachedHeaders(
          _account,
          'subject:needle',
          scanLimit: 3,
        ),
      );
      expect(page.hits, isEmpty);
      expect(page.scannedCount, 3);
      expect(page.totalCount, 8);
      expect(page.nextCursor, isNotNull);
      expect(page.browsed.single.hasMore, isTrue);
      page = _value(
        await store.searchCachedHeaders(
          _account,
          'subject:needle',
          scanLimit: 3,
          cursor: page.nextCursor,
        ),
      );
      expect(page.hits, isEmpty);
      expect(page.scannedCount, 3);
      expect(page.nextCursor, isNotNull);
      page = _value(
        await store.searchCachedHeaders(
          _account,
          'subject:needle',
          scanLimit: 3,
          cursor: page.nextCursor,
        ),
      );
      expect(page.hits.single.header.id.value, 'id-0008');
      expect(page.scannedCount, 2);
      expect(page.nextCursor, isNull);
    },
  );

  test(
    'hit limits continue after consumed rows rather than prefetched rows',
    () async {
      await saveView([_header(3), _header(1), _header(4), _header(2)]);
      var page = _value(
        await store.searchCachedHeaders(_account, '', limit: 1, scanLimit: 4),
      );
      final ids = <String>[];
      while (true) {
        ids.addAll(page.hits.map((hit) => hit.header.id.value));
        expect(page.scannedCount, 1);
        if (page.nextCursor == null) break;
        page = _value(
          await store.searchCachedHeaders(
            _account,
            '',
            limit: 1,
            scanLimit: 4,
            cursor: page.nextCursor,
          ),
        );
      }
      expect(ids, ['id-0001', 'id-0002', 'id-0003', 'id-0004']);
    },
  );

  test('searches beyond the first thousand saved headers', () async {
    final archive = MailMailboxId('archive', account: _account);
    await saveView([
      for (var uid = 1; uid <= 1000; uid++) _header(uid, subject: 'Ordinary'),
    ]);
    await saveView([
      _header(1001, mailbox: archive, subject: 'Ordinary'),
      _header(1002, mailbox: archive, subject: 'Final needle'),
    ], mailbox: archive);
    var page = _value(await store.searchCachedHeaders(_account, 'needle'));
    expect(page.totalCount, 1002);
    expect(page.hits, isEmpty);
    expect(page.scannedCount, 500);
    page = _value(
      await store.searchCachedHeaders(
        _account,
        'needle',
        cursor: page.nextCursor,
      ),
    );
    expect(page.hits, isEmpty);
    expect(page.scannedCount, 500);
    page = _value(
      await store.searchCachedHeaders(
        _account,
        'needle',
        cursor: page.nextCursor,
      ),
    );
    expect(page.hits.single.header.id.value, 'id-1002');
    expect(page.scannedCount, 2);
    expect(page.nextCursor, isNull);
  });

  test(
    'indexed body search reads matching headers without decoding the saved corpus',
    () async {
      final target = _header(601, subject: 'Latest delivery');
      await saveView([
        for (var uid = 1; uid <= 600; uid++) _header(uid),
        target,
      ]);
      _value(
        await store.cacheMessage(
          _account,
          target.id,
          MailMessage(
            raw: MailBytes(Uint8List.fromList([1, 2, 3])),
            envelope: target.envelope,
            remoteIdentity: target.remote,
            body: MailBody(plainText: 'Rare nebula coordinates'),
          ),
        ),
      );
      probe.reset();
      final page = _value(
        await store.searchCachedHeaders(
          _account,
          'nebula coordinates',
          indexedWords: true,
          scanLimit: 10,
        ),
      );
      expect(page.hits.single.header.id, target.id);
      expect(page.hits.single.hasCachedBody, isTrue);
      expect(page.scannedCount, 1);
      expect(page.totalCount, 1);
      expect(page.nextCursor, isNull);
      expect(page.indexedCoverage, (
        savedHeaders: 601,
        indexedHeaders: 601,
        cachedBodies: 1,
      ));
      expect(probe.bodyRead, isFalse);
      final verifiedScan = _value(
        await store.searchCachedHeaders(
          _account,
          'body:nebula',
          scanLimit: 500,
        ),
      );
      expect(verifiedScan.scannedCount, 500);
      expect(verifiedScan.hits, isEmpty);
      expect(verifiedScan.nextCursor, isNotNull);
      final partialWord = _value(
        await store.searchCachedHeaders(_account, 'neb', indexedWords: true),
      );
      expect(partialWord.hits, isEmpty);
    },
  );

  test(
    'indexed Sent search covers recipients and retained body text',
    () async {
      final sent = MailMailboxId('Sent', account: _account);
      final target = _header(42, mailbox: sent, subject: 'Design review');
      await saveView([target], mailbox: sent);
      await saveView([_header(43, subject: 'Team logo')]);

      Future<MailCachedHeaderSearchPage> search(String query) async => _value(
        await store.searchCachedHeaders(
          _account,
          query,
          indexedWords: true,
          mailboxIds: [sent],
        ),
      );

      expect((await search('team')).hits.single.header.id, target.id);
      expect((await search('logo')).hits, isEmpty);
      _value(
        await store.cacheMessage(
          _account,
          target.id,
          MailMessage(
            raw: MailBytes(Uint8List.fromList([1, 2, 3])),
            envelope: target.envelope,
            remoteIdentity: target.remote,
            body: MailBody(plainText: 'Please update the logo.'),
          ),
        ),
      );
      expect((await search('logo')).hits.single.header.id, target.id);
    },
  );

  test(
    'indexed search deduplicates memberships and binds continuations to the folder scope',
    () async {
      final gmail = MailAccountId('indexed-gmail', profile: _profile);
      await account(gmail, MailProviderKind.gmail);
      final inbox = MailMailboxId('INBOX', account: gmail);
      final work = MailMailboxId('Work', account: gmail);
      final archive = MailMailboxId('Archive', account: gmail);
      final missing = MailMailboxId('Unavailable', account: gmail);
      MailHeaderRecord record(String id, String subject) => MailHeaderRecord(
        id: MailMessageId(id),
        remote: MailOpaqueIdentity(
          account: gmail,
          provider: MailProviderKind.gmail,
          value: id,
        ),
        envelope: MailEnvelope(subject: subject),
      );
      final shared = record('shared', 'Café approved');
      final workOnly = record('work', 'Cafe');
      final archived = record('archive', 'Cafe');
      final legacy = record('legacy', 'Cafe imported');
      await sync(inbox, [shared]);
      await saveView([shared, workOnly, legacy], mailbox: work);
      await saveView([archived], mailbox: archive);
      await saveView([_header(42, subject: 'Cafe approved')]);
      database.execute('DELETE FROM mail_fts WHERE account=? AND message=?', [
        gmail.value,
        legacy.id.value,
      ]);
      database.execute(
        'DELETE FROM index_state WHERE account=? AND message=?',
        [gmail.value, legacy.id.value],
      );
      final first = _value(
        await store.searchCachedHeaders(
          gmail,
          'cafe',
          indexedWords: true,
          mailboxIds: [inbox, work, missing],
          limit: 1,
        ),
      );
      expect(first.indexedCoverage, (
        savedHeaders: 3,
        indexedHeaders: 2,
        cachedBodies: 0,
      ));
      expect(first.missingMailboxIds, [missing]);
      expect(first.totalCount, 2);
      expect(first.hits.single.header.id, shared.id);
      expect(first.hits.single.folders.map((folder) => folder.id), [
        inbox,
        work,
      ]);

      final next = _value(
        await store.searchCachedHeaders(
          gmail,
          'cafe',
          indexedWords: true,
          mailboxIds: [missing, work, inbox],
          cursor: first.nextCursor,
          limit: 1,
        ),
      );
      expect(next.hits.single.header.id, workOnly.id);
      expect(next.nextCursor, isNull);
      _problem(
        await store.searchCachedHeaders(
          gmail,
          'cafe',
          indexedWords: true,
          mailboxIds: [archive],
          cursor: first.nextCursor,
        ),
        MailProblemCode.conflict,
      );
      _problem(
        await store.searchCachedHeaders(
          gmail,
          'cafe',
          mailboxIds: [inbox, work, missing],
          cursor: first.nextCursor,
        ),
        MailProblemCode.conflict,
      );
      final all = _value(
        await store.searchCachedHeaders(gmail, 'cafe', indexedWords: true),
      );
      expect(all.hits.map((hit) => hit.header.id), [
        archived.id,
        shared.id,
        workOnly.id,
      ]);
      expect(all.indexedCoverage, (
        savedHeaders: 4,
        indexedHeaders: 3,
        cachedBodies: 0,
      ));
    },
  );

  test(
    'deduplicates sync and browse labels with complete provenance',
    () async {
      final gmail = MailAccountId('gmail', profile: _profile);
      await account(gmail, MailProviderKind.gmail);
      final inbox = MailMailboxId('INBOX', account: gmail);
      final label = MailMailboxId('Work', account: gmail);
      final header = MailHeaderRecord(
        id: MailMessageId('shared'),
        remote: MailOpaqueIdentity(
          account: gmail,
          provider: MailProviderKind.gmail,
          value: 'provider-id',
        ),
        envelope: MailEnvelope(subject: 'Shared report'),
      );
      await sync(inbox, [header], more: true);
      await saveView([header], mailbox: inbox);
      await saveView([header], mailbox: label);
      final page = _value(await store.searchCachedHeaders(gmail, 'report'));
      expect(page.totalCount, 1);
      expect(page.scannedCount, 1);
      expect(page.hits.single.folders.map((folder) => folder.id.value), [
        'INBOX',
        'Work',
      ]);
      expect(page.browsed.length, 2);
      expect(page.synchronized.single.hasMore, isTrue);
      expect(page.synchronized.single.updatedAt, _now);
      expect(() => page.hits.clear(), throwsUnsupportedError);
      expect(() => page.hits.single.folders.clear(), throwsUnsupportedError);
      expect(() => page.browsed.clear(), throwsUnsupportedError);
      expect(() => page.synchronized.clear(), throwsUnsupportedError);
    },
  );

  test(
    'covers other folders and excludes old unreferenced cached headers',
    () async {
      final archive = MailMailboxId('archive', account: _account);
      await saveView([_header(1), _header(2)]);
      await sync(archive, [_header(3, mailbox: archive)]);
      await saveView([_header(2)], revision: 1);
      expect(database.select('SELECT id FROM messages').length, 3);
      final page = _value(await store.searchCachedHeaders(_account, ''));
      expect(page.hits.map((hit) => hit.header.id.value), [
        'id-0002',
        'id-0003',
      ]);
      expect(page.totalCount, 2);
      expect(page.browsed.single.headerCount, 1);
      expect(page.synchronized.single.headerCount, 1);
    },
  );

  test(
    'known and unknown Boolean state uses shared three-valued semantics',
    () async {
      await saveView([
        _header(1, subject: 'Invoice'),
        _header(2, subject: 'Report'),
        _header(3, subject: 'Invoice', flags: const MailMessageFlags()),
        _header(
          4,
          subject: 'Invoice',
          flags: const MailMessageFlags(isRead: true),
        ),
      ]);
      var page = _value(
        await store.searchCachedHeaders(_account, 'NOT is:read'),
      );
      expect(page.hits.map((hit) => hit.header.id.value), ['id-0003']);
      page = _value(
        await store.searchCachedHeaders(
          _account,
          'NOT (is:read AND subject:invoice)',
        ),
      );
      expect(page.hits.map((hit) => hit.header.id.value), [
        'id-0002',
        'id-0003',
      ]);
      page = _value(
        await store.searchCachedHeaders(
          _account,
          '(subject:report OR is:read) from:älice',
        ),
      );
      expect(page.hits.map((hit) => hit.header.id.value), [
        'id-0002',
        'id-0004',
      ]);
    },
  );

  test(
    'body: searches only retained plain text and bare terms stay header-only',
    () async {
      final first = _header(1);
      await saveView([first, _header(2)]);
      _value(
        await store.cacheMessage(
          _account,
          first.id,
          MailMessage(
            raw: MailBytes(Uint8List.fromList([1, 2, 3])),
            envelope: first.envelope,
            body: const MailBody(plainText: 'Your parcel is ready'),
            localId: first.id,
            remoteIdentity: first.remote,
          ),
        ),
      );
      probe.reset();
      final page = _value(
        await store.searchCachedHeaders(_account, 'body:parcel'),
      );
      expect(page.hits.single.header.id, first.id);
      expect(probe.bodyRead, isTrue);
      probe.reset();
      expect(
        _value(await store.searchCachedHeaders(_account, 'parcel')).hits,
        isEmpty,
      );
      expect(probe.bodyRead, isFalse);
      expect(
        _value(
          await store.searchCachedHeaders(
            _account,
            'subject:report AND NOT body:parcel',
          ),
        ).hits.map((hit) => hit.header.id.value),
        ['id-0002'],
      );
    },
  );

  test('searches attachment names and text in current and older caches', () async {
    final header = _header(1);
    await saveView([header, _header(2)]);
    MailAttachment part(String name, String type, String content) =>
        MailAttachment(
          partPath: name,
          displayName: name,
          mediaType: type,
          content: MailBytes(Uint8List.fromList(content.codeUnits)),
        );
    Future<void> cache(int revision, List<MailAttachment> attachments) async {
      _value(
        await store.cacheMessage(
          _account,
          header.id,
          MailMessage(
            raw: MailBytes(Uint8List.fromList([revision])),
            envelope: header.envelope,
            body: const MailBody(plainText: 'Body marker'),
            localId: header.id,
            remoteIdentity: header.remote,
            attachments: attachments,
          ),
        ),
      );
    }

    Future<List<String>> matches(String query) async => _value(
      await store.searchCachedHeaders(_account, query),
    ).hits.map((hit) => hit.header.id.value).toList();

    final zip = ZipWriter()
      ..addFile(
        'word/document.xml',
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
                '<w:body><w:p><w:r><w:t>Office contract clause</w:t></w:r></w:p></w:body></w:document>'
            .codeUnits,
      );
    final canvas = PdfCanvas(612, 792)
      ..showLatin(
        x: 20,
        y: 30,
        fontSize: 12,
        text: 'Ledger PDF reference',
        color: '000000',
      )
      ..endText();
    final pdf = PdfDocument()
      ..addPage(PdfPage(width: 612, height: 792, content: canvas.toStream()));
    await cache(1, [
      part('Budget.csv', 'text/csv', 'Operations Aurora'),
      part(
        'Readme.html',
        'text/html',
        '<script>Invisible</script>Written &amp; ready',
      ),
      MailAttachment(
        partPath: '5',
        displayName: 'Ledger.pdf',
        mediaType: 'application/octet-stream',
        content: MailBytes(pdf.save()),
      ),
      part('Broken.pdf', 'application/pdf', 'Unindexedbroken'),
      part('Photo.png', 'image/png', 'Binarysecret'),
      MailAttachment(
        partPath: '4',
        displayName: 'Contract.docx',
        mediaType:
            'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        content: MailBytes(zip.close()),
      ),
    ]);
    expect(await matches('filename:budget'), [header.id.value]);
    expect(await matches('filename:ledger.pdf'), [header.id.value]);
    expect(await matches('filename:broken.pdf'), [header.id.value]);
    expect(await matches('attachment:"ledger pdf reference"'), [
      header.id.value,
    ]);
    expect(await matches('attachment:unindexedbroken'), isEmpty);
    expect(await matches('filename:photo.png'), [header.id.value]);
    expect(await matches('attachment:"office contract clause"'), [
      header.id.value,
    ]);
    expect(
      await matches('attachment:"operations aurora" AND filename:budget'),
      [header.id.value],
    );
    expect(await matches('attachment:"written & ready"'), [header.id.value]);
    expect(
      await matches('attachment:invisible OR attachment:binarysecret'),
      isEmpty,
    );
    expect(await matches('aurora OR body:aurora OR filename:aurora'), isEmpty);
    expect(
      database.select('SELECT message FROM cached_attachment_search'),
      hasLength(1),
    );

    // A projection from the previous build still restores PDF matches.
    database.execute(
      "UPDATE cached_attachment_search SET raw_hash=substr(raw_hash,4), content=''",
    );
    expect(await matches('filename:ledger.pdf'), [header.id.value]);
    expect(await matches('attachment:"ledger pdf reference"'), [
      header.id.value,
    ]);
    database.execute('DELETE FROM cached_attachment_search');
    await store.close();
    store = await open();
    probe.reset();
    expect(await matches('filename:budget'), [header.id.value]);
    expect(probe.attachmentBlobReads, 0);
    expect(await matches('attachment:aurora'), [header.id.value]);
    expect(probe.attachmentBlobReads, greaterThan(0));
    probe.reset();
    expect(await matches('attachment:"office contract clause"'), [
      header.id.value,
    ]);
    expect(probe.attachmentBlobReads, 0);
    expect(
      database.select('SELECT message FROM cached_attachment_search'),
      isEmpty,
    );
    await saveView([header, _header(2)], revision: 1);
    probe.reset();
    expect(await matches('attachment:aurora'), [header.id.value]);
    expect(probe.attachmentBlobReads, greaterThan(0));

    await cache(2, [part('Replacement.txt', 'text/plain', 'New content')]);
    expect(await matches('filename:budget OR attachment:aurora'), isEmpty);
    expect(await matches('filename:replacement AND attachment:"new content"'), [
      header.id.value,
    ]);
    database.execute('DELETE FROM cached_messages');
    expect(
      database.select('SELECT message FROM cached_attachment_search'),
      isEmpty,
    );
    expect(await matches('attachment:"new content"'), isEmpty);
  });

  test('OCR is opt-in, searchable and expires with its cached input', () async {
    final other = MailAccountId('ocr-off', profile: _profile);
    await account(other, MailProviderKind.imap);
    final otherBox = MailMailboxId('inbox', account: other);
    await saveView([_header(1, mailbox: otherBox)], mailbox: otherBox);
    final header = _header(1);
    await saveView([header]);
    final raw = MailBytes(Uint8List.fromList([1]));
    final image = MailBytes(Uint8List.fromList([2]));
    Future<void> cache(MailBytes bytes) async {
      _value(
        await store.cacheMessage(
          _account,
          header.id,
          MailMessage(
            raw: bytes,
            envelope: header.envelope,
            body: const MailBody(plainText: 'Body marker'),
            remoteIdentity: header.remote,
            attachments: [
              MailAttachment(
                partPath: '2',
                displayName: 'scan.png',
                mediaType: 'image/png',
                content: image,
              ),
            ],
          ),
        ),
      );
    }

    Future<MailResult<MailUnit>> recognize({
      MailBytes? message,
      MailBytes? attachment,
      int version = 2,
      String text = 'recognized invoice',
    }) => store.saveCachedAttachmentOcr(
      _account,
      header.id,
      rawHash: (message ?? raw).sha256,
      attachmentHash: (attachment ?? image).sha256,
      extractorVersion: version,
      text: text,
    );

    Future<List<MailCachedHeaderSearchHit>> search(String query) async =>
        _value(await store.searchCachedHeaders(_account, query)).hits;

    await cache(raw);
    final before = _value(await store.loadCacheUsage(_account));
    expect(_value(await store.loadAttachmentOcrEnabled(_account)), isFalse);
    expect(
      _value(await store.listCachedOcrMessages(_account, limit: 1)),
      isEmpty,
    );
    _problem(await recognize(), MailProblemCode.permissionDenied);
    _value(await store.setAttachmentOcrEnabled(_account, true));
    probe.reset();
    final scanMessage = _value(
      await store.listCachedOcrMessages(_account, limit: 1),
    ).single;
    expect(scanMessage.id, header.id);
    expect(scanMessage.rawHash, raw.sha256);
    expect(
      _value(
        await store.listCachedOcrMessages(
          _account,
          after: scanMessage.id,
          limit: 1,
        ),
      ),
      isEmpty,
    );
    expect(probe.attachmentBlobReads, 0);
    final part = _value(
      await store.loadNextCachedOcrPart(
        _account,
        scanMessage,
        extractorVersion: 2,
        attempted: const {},
      ),
    );
    expect(part?.hash, image.sha256);
    expect(part?.bytes.bytes, [2]);
    expect(probe.attachmentBlobReads, 1);
    expect(
      _value(
        await store.loadNextCachedOcrPart(
          _account,
          scanMessage,
          extractorVersion: 2,
          attempted: {image.sha256},
        ),
      ),
      isNull,
    );
    expect(probe.attachmentBlobReads, 1);
    expect(_value(await store.loadAttachmentOcrEnabled(other)), isFalse);
    _problem(await recognize(attachment: raw), MailProblemCode.conflict);
    _problem(await recognize(text: 'x' * 4097), MailProblemCode.invalidInput);
    _value(
      await store.saveCachePolicy(
        _account,
        MailCachePolicy(maxMessages: 10, maxBytes: before.bytes),
      ),
    );
    _problem(await recognize(), MailProblemCode.quotaExceeded);
    expect(await search('attachment:recognized'), isEmpty);
    _value(
      await store.saveCachePolicy(
        _account,
        MailCachePolicy(maxMessages: 10, maxBytes: before.bytes + 4096),
      ),
    );
    _value(await recognize());
    _problem(await recognize(version: 1), MailProblemCode.conflict);
    await store.close();
    store = await open();
    expect(_value(await store.loadAttachmentOcrEnabled(_account)), isTrue);
    expect(await search('attachment:"recognized invoice"'), hasLength(1));
    expect(await search('filename:recognized OR body:recognized'), isEmpty);
    _value(await store.setAttachmentOcrEnabled(other, true));
    expect(
      _value(
        await store.searchCachedHeaders(other, 'attachment:recognized'),
      ).hits,
      isEmpty,
    );
    _value(await store.setAttachmentOcrEnabled(other, false));
    expect(
      _value(await store.loadCacheUsage(_account)).attachmentIndexBytes,
      before.attachmentIndexBytes + 'recognized invoice'.length,
    );

    _value(await store.setAttachmentOcrEnabled(_account, false));
    _problem(await recognize(), MailProblemCode.permissionDenied);
    _value(await store.setAttachmentOcrEnabled(_account, true));
    expect(await search('attachment:recognized'), isEmpty);
    _value(await recognize());
    final replacement = MailBytes(Uint8List.fromList([3]));
    await cache(replacement);
    expect(
      _value(
        await store.loadNextCachedOcrPart(
          _account,
          scanMessage,
          extractorVersion: 2,
          attempted: const {},
        ),
      ),
      isNull,
    );
    expect(await search('attachment:recognized'), isEmpty);
    _problem(await recognize(), MailProblemCode.conflict);
    _value(await recognize(message: replacement));
    expect(await search('attachment:recognized'), hasLength(1));
    expect(_value(await store.evictCache(_account)), 1);
    expect(database.select('SELECT * FROM cached_attachment_ocr'), isEmpty);
    expect(await search('attachment:recognized'), isEmpty);
    _value(await store.removeLocalAccount(_account));
    expect(database.select('SELECT * FROM account_attachment_ocr'), isEmpty);
  });

  test(
    'searches public address fields and local dates without Bcc or bodies',
    () async {
      final date = DateTime(2026, 11, 21, 0, 30);
      final first = _header(1, sentAt: date);
      await saveView([first, _header(2)]);
      _value(
        await store.cacheMessage(
          _account,
          first.id,
          MailMessage(
            raw: MailBytes(Uint8List.fromList([1, 2, 3])),
            envelope: first.envelope,
            body: const MailBody(plainText: 'bodyneedle'),
            localId: first.id,
            remoteIdentity: first.remote,
          ),
        ),
      );
      final before = snapshot();
      probe.reset();
      final page = _value(
        await store.searchCachedHeaders(
          _account,
          'to:team cc:manager on:2026-11-21',
        ),
      );
      expect(page.hits.single.header.id, first.id);
      expect(page.hits.single.hasCachedBody, isTrue);
      for (final query in ['private@example.test', 'NOT on:2026-11-21']) {
        expect(
          _value(await store.searchCachedHeaders(_account, query)).hits,
          isEmpty,
        );
      }
      expect(probe.bodyRead, isFalse);
      expect(snapshot(), before);
    },
  );

  test(
    'people queries match public headers without body reads or Bcc matches',
    () async {
      final first = _header(1);
      await saveView([first, _header(2)]);
      _value(
        await store.cacheMessage(
          _account,
          first.id,
          MailMessage(
            raw: MailBytes(Uint8List.fromList([1, 2, 3])),
            envelope: first.envelope,
            body: const MailBody(plainText: 'bodyneedle'),
            localId: first.id,
            remoteIdentity: first.remote,
          ),
        ),
      );
      final before = snapshot();
      probe.reset();
      for (final query in [
        'recipient:team',
        'recipient:manager',
        'participant:älice',
        'participant:team',
        'participant:manager',
      ]) {
        final page = _value(await store.searchCachedHeaders(_account, query));
        expect(page.hits.map((hit) => hit.header.id.value), [
          'id-0001',
          'id-0002',
        ], reason: query);
      }
      for (final query in [
        'recipient:älice',
        'participant:private@example.test',
        'recipient:private@example.test',
        'participant:bodyneedle',
        'recipient:bodyneedle',
      ]) {
        expect(
          _value(await store.searchCachedHeaders(_account, query)).hits,
          isEmpty,
          reason: query,
        );
      }
      expect(probe.bodyRead, isFalse);
      expect(snapshot(), before);
    },
  );

  test(
    'profiles and accounts cannot leak through query or cursor reuse',
    () async {
      final other = MailAccountId('other', profile: _profile);
      final otherBox = MailMailboxId('inbox', account: other);
      await account(other, MailProviderKind.imap);
      await saveView([_header(1), _header(2)]);
      await saveView([
        _header(9, mailbox: otherBox, subject: 'Other'),
      ], mailbox: otherBox);
      final page = _value(
        await store.searchCachedHeaders(_account, '', limit: 1),
      );
      expect(
        _value(
          await store.searchCachedHeaders(other, ''),
        ).hits.single.header.remote.account,
        other,
      );
      _problem(
        await store.searchCachedHeaders(other, '', cursor: page.nextCursor),
        MailProblemCode.conflict,
      );
      _problem(
        await store.searchCachedHeaders(
          MailAccountId(
            'account',
            profile: MailProfileId('foreign', hostId: 'test-office'),
          ),
          '',
        ),
        MailProblemCode.permissionDenied,
      );
    },
  );

  test('cursor is query-bound, repeatable and content-redacted', () async {
    await saveView([_header(1), _header(2), _header(3)]);
    final first = _value(
      await store.searchCachedHeaders(_account, 'report', limit: 1),
    );
    expect(
      first.nextCursor.toString(),
      'MailCachedHeaderSearchCursor(redacted)',
    );
    for (var repeat = 0; repeat < 2; repeat++) {
      final next = _value(
        await store.searchCachedHeaders(
          _account,
          'report',
          cursor: first.nextCursor,
          limit: 1,
        ),
      );
      expect(next.hits.single.header.id.value, 'id-0002');
    }
    _problem(
      await store.searchCachedHeaders(
        _account,
        'subject:report',
        cursor: first.nextCursor,
      ),
      MailProblemCode.conflict,
    );
  });

  test(
    'committed changes invalidate continuation but failed writes do not',
    () async {
      await saveView([_header(1), _header(2)]);
      final first = _value(
        await store.searchCachedHeaders(_account, '', limit: 1),
      );
      failCommit = true;
      _problem(
        await store.saveMailbox(
          MailMailbox(id: _inbox, displayName: 'Rejected'),
        ),
        MailProblemCode.storageFailure,
      );
      failCommit = false;
      expect(
        _value(
          await store.searchCachedHeaders(
            _account,
            '',
            cursor: first.nextCursor,
          ),
        ).hits.single.header.id.value,
        'id-0002',
      );
      _value(
        await store.saveMailbox(
          MailMailbox(id: _inbox, displayName: 'Changed'),
        ),
      );
      _problem(
        await store.searchCachedHeaders(_account, '', cursor: first.nextCursor),
        MailProblemCode.conflict,
      );
    },
  );

  test(
    'reopen preserves search results and rejects the retired owner cursor',
    () async {
      await saveView([_header(1), _header(2)]);
      final first = _value(
        await store.searchCachedHeaders(_account, '', limit: 1),
      );
      await store.close();
      _problem(
        await store.searchCachedHeaders(_account, ''),
        MailProblemCode.unavailable,
      );
      store = await open();
      _problem(
        await store.searchCachedHeaders(_account, '', cursor: first.nextCursor),
        MailProblemCode.conflict,
      );
      expect(
        _value(await store.searchCachedHeaders(_account, '')).totalCount,
        2,
      );
    },
  );

  test(
    'malformed expressions and excessive work bounds fail explicitly',
    () async {
      for (final query in [
        'a OR',
        'from:',
        'bcc:private',
        'x' * 1025,
        'NOT (is:read',
      ]) {
        _problem(
          await store.searchCachedHeaders(_account, query),
          MailProblemCode.invalidInput,
        );
      }
      for (final limit in [0, -1, 201]) {
        _problem(
          await store.searchCachedHeaders(_account, '', limit: limit),
          MailProblemCode.invalidInput,
        );
      }
      for (final scan in [0, -1, 1001]) {
        _problem(
          await store.searchCachedHeaders(_account, '', scanLimit: scan),
          MailProblemCode.invalidInput,
        );
      }
    },
  );

  test(
    'unknown legacy checkpoint does not hide authoritative local headers',
    () async {
      await sync(_inbox, [_header(1)]);
      database.execute('DELETE FROM mailbox_sync_state');
      final page = _value(await store.searchCachedHeaders(_account, ''));
      expect(page.hits.single.folders.single.id, _inbox);
      expect(page.synchronized, isEmpty);
      expect(page.browsed, isEmpty);
      expect(page.totalCount, 1);
    },
  );

  test('oversized candidate metadata is rejected before transfer', () async {
    await saveView([_header(1)]);
    database.execute('UPDATE messages SET envelope=?', [
      'x' * (9 * 1024 * 1024),
    ]);
    probe.reset();
    _problem(
      await store.searchCachedHeaders(_account, ''),
      MailProblemCode.quotaExceeded,
    );
    expect(probe.oversizedTransferred, isFalse);
  });

  test(
    'corrupt selected header metadata never becomes a successful empty result',
    () async {
      await saveView([_header(1)]);
      database.execute('UPDATE messages SET envelope=?', ['{bad-json']);
      _problem(
        await store.searchCachedHeaders(_account, 'unmatched'),
        MailProblemCode.storageFailure,
      );
    },
  );

  test(
    'corrupt view count and foreign IMAP folder membership fail closed',
    () async {
      await saveView([_header(1)]);
      database.execute('UPDATE mailbox_views SET header_count=2');
      _problem(
        await store.searchCachedHeaders(_account, ''),
        MailProblemCode.storageFailure,
      );
      database.execute('UPDATE mailbox_views SET header_count=1');
      final other = MailMailboxId('other', account: _account);
      _value(
        await store.saveMailbox(MailMailbox(id: other, displayName: 'Other')),
      );
      database.execute(
        'INSERT INTO memberships(account,mailbox,message) VALUES(?,?,?)',
        [_account.value, other.value, 'id-0001'],
      );
      _problem(
        await store.searchCachedHeaders(_account, ''),
        MailProblemCode.storageFailure,
      );
      _problem(
        await store.searchCachedHeaders(_account, 'unmatched'),
        MailProblemCode.storageFailure,
      );
    },
  );

  test(
    'orphaned browse membership cannot appear as current saved mail',
    () async {
      await saveView([_header(1)]);
      database.execute('PRAGMA foreign_keys=OFF');
      database.execute('DELETE FROM mailbox_views');
      database.execute('PRAGMA foreign_keys=ON');
      expect(database.select('SELECT * FROM mailbox_view_members').length, 1);
      _problem(
        await store.searchCachedHeaders(_account, ''),
        MailProblemCode.storageFailure,
      );
    },
  );

  test(
    'lowered per-account and metadata budgets preserve quota errors',
    () async {
      await saveView([_header(1), _header(2)]);
      await store.close();
      store = await open(
        limits: const MailStoreLimits(maxMessagesPerAccount: 1),
      );
      _problem(
        await store.searchCachedHeaders(_account, ''),
        MailProblemCode.quotaExceeded,
      );
      await store.close();
      store = await open(
        limits: const MailStoreLimits(maxMetadataCodeUnits: 32),
      );
      _problem(
        await store.searchCachedHeaders(_account, ''),
        MailProblemCode.quotaExceeded,
      );
    },
  );

  test(
    'words are found however they are marked, in older indexes, too',
    () async {
      final arabic = _header(1, subject: 'رسالة إلى مُحَمَّد');
      await saveView([
        arabic,
        _header(2, subject: 'שָׁלוֹם רַב'),
        _header(3, subject: 'Über λόγος'),
        _header(4, subject: 'Uber alles'),
      ]);
      Future<List<String>> found(String query, {required bool words}) async => [
        for (final hit in _value(
          await store.searchCachedHeaders(_account, query, indexedWords: words),
        ).hits)
          hit.header.id.value,
      ];
      Future<void> check() async {
        for (final words in [true, false]) {
          expect(await found('محمد', words: words), ['id-0001']);
          expect(await found('مُحَمَّد', words: words), ['id-0001']);
          expect(await found('שלום', words: words), ['id-0002']);
          expect(await found('λογος', words: words), ['id-0003']);
          expect(await found('ΛΟΓΟΣ', words: words), ['id-0003']);
          expect(await found('محمود', words: words), isEmpty);
        }
        // Accents on Latin letters are for SQLite to compare, or count.
        expect(await found('über', words: false), ['id-0003']);
      }

      await check();
      final now = database.select(
        'SELECT content FROM mail_fts ORDER BY rowid',
      );

      // As an older version has left it
      for (final (id, subject) in [
        ('id-0001', 'رسالة إلى مُحَمَّد'),
        ('id-0002', 'שָׁלוֹם רַב'),
        ('id-0003', 'Über λόγος'),
      ]) {
        final row =
            database.select('SELECT content FROM mail_fts WHERE message=?', [
                  id,
                ]).single['content']!
                as String;
        database.execute('UPDATE mail_fts SET content=? WHERE message=?', [
          '$subject ${row.substring(row.indexOf('Älice'))}',
          id,
        ]);
      }
      database.execute('DROP TABLE mail_fts_letters');
      await store.close();
      store = await open();
      // Other searches leave the index alone.
      await found('Uber', words: true);
      expect(
        database.select(
          "SELECT 1 FROM sqlite_master WHERE name='mail_fts_letters'",
        ),
        isEmpty,
      );
      await check();
      expect(
        database.select('SELECT content FROM mail_fts ORDER BY rowid').rows,
        now.rows,
      );
      expect(database.select('SELECT * FROM mail_fts_letters'), hasLength(1));
      // The messages keep their marks.
      expect(
        _value(
          await store.searchCachedHeaders(_account, 'محمد'),
        ).hits.single.header.envelope.subject,
        arabic.envelope.subject,
      );
    },
  );

  test('a search works if the older index cannot be changed', () async {
    await saveView([_header(1, subject: 'محمد'), _header(2)]);
    Future<int> hits() async => _value(
      await store.searchCachedHeaders(_account, 'محمد', indexedWords: true),
    ).hits.length;
    List<Object?> done() => database.select(
      "SELECT 1 FROM sqlite_master WHERE name='mail_fts_letters'",
    );
    failCommit = true;
    expect(await hits(), 1);
    expect(done(), isEmpty);
    failCommit = false;
    expect(await hits(), 1);
    expect(done(), hasLength(1));
  });
}

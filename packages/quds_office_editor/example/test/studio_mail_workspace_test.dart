import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' as mail;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_mail_ui/quds_mail_ui.dart';
import 'package:quds_office_studio/studio_mail_draft_store.dart';
import 'package:quds_office_studio/studio_mail_draft_store_native.dart';
import 'package:quds_office_studio/studio_mail_mailbox_store.dart';
import 'package:quds_office_studio/studio_mail_message_loader.dart';
import 'package:quds_office_studio/studio_mail_bulk_status.dart';
import 'package:quds_office_studio/studio_mail_native.dart';
import 'package:quds_office_studio/studio_mail_remote_images.dart';
import 'package:quds_office_studio/studio_mail_credentials.dart';
import 'package:quds_office_studio/studio_mail_strings.dart';
import 'package:quds_office_studio/studio_mail_workspace_strings.dart';
import 'package:quds_office_studio/studio_strings.dart';

import 'support/mail_draft_store.dart';
import 'support/mail_outbox_store.dart' show awaitOutboxOperation;

const _flagActions = [
  MailBulkFlagAction.markRead,
  MailBulkFlagAction.markUnread,
  MailBulkFlagAction.flag,
  MailBulkFlagAction.unflag,
];

const _strings = StudioStrings(StudioLanguage.en);

mail.MimeMessage _header(
  int uid,
  String subject, {
  bool read = false,
  bool flagged = false,
  DateTime? date,
  List<mail.MailAddress> to = const [],
  List<mail.MailAddress> cc = const [],
}) => mail.MimeMessage.fromEnvelope(
  mail.Envelope(
    subject: subject,
    from: [mail.MailAddress('Writer', 'writer@example.test')],
    to: to,
    cc: cc,
    bcc: [mail.MailAddress('Hidden', 'hidden@example.test')],
    date: date,
  ),
  uid: uid,
  flags: [
    if (read) mail.MessageFlags.seen,
    if (flagged) mail.MessageFlags.flagged,
  ],
);

final class _Incoming extends mail.ImapClient {
  @override
  Future<void> abort() async {}
}

final class _Outgoing extends mail.SmtpClient {
  _Outgoing() : super('fixture.test');
  @override
  Future<void> abort() async {}
}

final class _Client extends Fake implements mail.MailClient {
  final boxes = [
    mail.Mailbox(
      encodedName: 'Inbox',
      encodedPath: 'Inbox',
      pathSeparator: '/',
      flags: [mail.MailboxFlag.inbox],
    )..uidValidity = 91,
    mail.Mailbox(
      encodedName: 'Archive',
      encodedPath: 'Archive',
      pathSeparator: '/',
      flags: [],
    )..uidValidity = 92,
  ];
  final _incoming = _Incoming();
  final _outgoing = _Outgoing();
  mail.Mailbox? _selected;
  Completer<void>? selectGate;
  int legacyFetches = 0;

  @override
  mail.Mailbox? get selectedMailbox => _selected;
  @override
  mail.ImapClient get lowLevelIncomingMailClient => _incoming;
  @override
  mail.SmtpClient get lowLevelOutgoingMailClient => _outgoing;
  @override
  Future<void> connect({
    Duration timeout = const Duration(seconds: 20),
  }) async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<List<mail.Mailbox>> listMailboxes({
    List<mail.MailboxFlag>? order,
  }) async => boxes;
  @override
  Future<mail.Mailbox> selectMailbox(
    mail.Mailbox mailbox, {
    bool enableCondStore = false,
    mail.QResyncParameters? qresync,
  }) async {
    if (selectGate case final gate?) await gate.future;
    _selected = mailbox;
    return mailbox;
  }

  @override
  Future<List<mail.MimeMessage>> fetchMessages({
    mail.Mailbox? mailbox,
    int count = 20,
    int page = 1,
    mail.FetchPreference fetchPreference =
        mail.FetchPreference.fullWhenWithinSize,
  }) async {
    legacyFetches++;
    throw StateError('The bounded browser must own the header list.');
  }
}

final class _HistoryProvider extends Fake
    implements MailProvider, MailImapHeaderBrowser {
  _HistoryProvider(this.account, this.history, this.started);
  @override
  final MailAccountId account;
  final Future<MailResult<MailSyncPage>> history;
  final void Function(MailMailboxId) started;

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async => const MailSuccess(MailCapabilities.none());

  @override
  Future<MailResult<MailHeaderPage>> fetchNewestHeaders(
    MailMailboxId mailbox, {
    required int uidValidity,
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => MailSuccess(
    MailHeaderPage(
      messages: [
        MailHeaderRecord(
          id: MailMessageId('foreground'),
          remote: MailImapIdentity(
            mailbox: mailbox,
            uidValidity: uidValidity,
            uid: 300,
          ),
          envelope: MailEnvelope(subject: 'Recent IMAP message'),
        ),
      ],
    ),
  );

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async => const MailFailure(MailProblem(MailProblemCode.quotaExceeded));

  @override
  Future<MailResult<MailSyncPage>> pullChanges(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) {
    expect(limit, 24);
    started(mailbox);
    return history;
  }
}

final class _Browser
    implements
        StudioMailMessageLoader,
        StudioMailMailboxBrowser,
        StudioMailMessageActions {
  final account = MailAccountId(
    'fixture',
    profile: MailProfileId('fixture', hostId: 'tests'),
  );
  final requests = <(String, MailCursor?, int)>[];
  final changes = <(String, int?, bool)>[];
  int reads = 0;
  int disposals = 0;
  int cancellations = 0;
  Future<void> Function(int)? mutationHandler;
  Completer<void>? mutationGate;
  bool failMutation = false;
  Future<StudioMailHeaderPage> Function(mail.Mailbox, MailCursor?, int)? pages;

  MailCursor cursor(String token, [String folder = 'Inbox']) => MailCursor(
    mailbox: MailMailboxId(folder, account: account),
    value: token,
  );

  @override
  Future<StudioMailHeaderPage> fetchHeaders(
    mail.Mailbox mailbox, {
    MailCursor? cursor,
    int limit = 50,
  }) async {
    requests.add((mailbox.path, cursor, limit));
    if (pages case final handler?) return handler(mailbox, cursor, limit);
    if (mailbox.path == 'Archive') {
      return StudioMailHeaderPage(messages: [_header(50, 'Archived message')]);
    }
    return cursor == null
        ? StudioMailHeaderPage(
            messages: [
              _header(300, 'Newest message'),
              _header(200, 'Read message', read: true),
            ],
            next: this.cursor('next-page'),
          )
        : StudioMailHeaderPage(
            messages: [_header(100, 'Older flagged message', flagged: true)],
          );
  }

  @override
  Future<Uint8List> fetch(mail.Mailbox mailbox, mail.MimeMessage header) async {
    reads++;
    return Uint8List.fromList(
      utf8.encode(
        'From: Writer <writer@example.test>\r\nSubject: ${header.decodeSubject()}\r\n'
        'Content-Type: text/plain; charset=utf-8\r\n\r\nBody for UID ${header.uid}.\r\n',
      ),
    );
  }

  @override
  Future<void> markRead(mail.Mailbox mailbox, mail.MimeMessage header) =>
      setRead(mailbox, header, read: true);
  @override
  Future<void> setRead(
    mail.Mailbox mailbox,
    mail.MimeMessage header, {
    required bool read,
  }) async {
    changes.add(('read', header.uid, read));
    await mutationHandler?.call(changes.length);
    await mutationGate?.future;
    if (failMutation) {
      throw const StudioMailMessageLoadException(
        MailProblemCode.providerFailure,
      );
    }
  }

  @override
  Future<void> setFlagged(
    mail.Mailbox mailbox,
    mail.MimeMessage header, {
    required bool flagged,
  }) async {
    changes.add(('flagged', header.uid, flagged));
    await mutationHandler?.call(changes.length);
    await mutationGate?.future;
    if (failMutation) {
      throw const StudioMailMessageLoadException(
        MailProblemCode.providerFailure,
      );
    }
  }

  @override
  void cancel() {
    cancellations++;
  }

  @override
  void dispose() {
    disposals++;
  }
}

final class _ImageBrowser extends _Browser {
  @override
  Future<Uint8List> fetch(mail.Mailbox mailbox, mail.MimeMessage header) async {
    reads++;
    return Uint8List.fromList(
      utf8.encode(
        'From: Writer <writer@example.test>\r\nSubject: ${header.decodeSubject()}\r\n'
        'Content-Type: text/html; charset=utf-8\r\n\r\n'
        '<p>Message ${header.uid}</p><img src="https://images.example.test/one.png" alt="Remote">',
      ),
    );
  }
}

final class _ImageClient extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  Completer<http.StreamedResponse>? pending;
  bool closed = false;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    return pending?.future ?? response();
  }

  http.StreamedResponse response() => http.StreamedResponse(
    Stream.value(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGMwaDjwHwAExAJwNooHGQAAAABJRU5ErkJggg==',
      ),
    ),
    200,
    headers: {'content-type': 'image/png'},
  );

  @override
  void close() => closed = true;
}

final class _BulkBrowser extends _Browser implements StudioMailMailboxRecords {
  final _observed = Map<mail.MimeMessage, MailHeaderRecord>.identity();
  mail.Mailbox? lastObservedMailbox;
  MailAccountId? reportedAccount;

  @override
  MailAccountId get account => reportedAccount ?? super.account;

  @override
  Future<StudioMailHeaderPage> fetchHeaders(
    mail.Mailbox mailbox, {
    MailCursor? cursor,
    int limit = 50,
  }) async {
    final page = await super.fetchHeaders(
      mailbox,
      cursor: cursor,
      limit: limit,
    );
    lastObservedMailbox = mailbox;
    for (final message in page.messages) {
      _observed[message] = MailHeaderRecord(
        id: MailMessageId(
          '${mailbox.path}:${mailbox.uidValidity}:${message.uid}',
        ),
        remote: MailImapIdentity(
          mailbox: MailMailboxId(mailbox.path, account: account),
          uidValidity: mailbox.uidValidity!,
          uid: message.uid!,
        ),
        envelope: MailEnvelope(subject: message.decodeSubject() ?? ''),
        flags: message.flags == null
            ? null
            : MailMessageFlags(
                isRead: message.isSeen,
                isFlagged: message.isFlagged,
                isAnswered: message.isAnswered,
                isDraft: message.hasFlag(mail.MessageFlags.draft),
                isDeleted: message.isDeleted,
              ),
      );
    }
    return page;
  }

  @override
  MailHeaderRecord observedHeader(
    mail.Mailbox mailbox,
    mail.MimeMessage header,
  ) => _observed[header]!;

  @override
  Future<MailMessage> fetchMessage(
    mail.Mailbox mailbox,
    mail.MimeMessage header,
  ) async {
    final record = observedHeader(mailbox, header);
    return MailMessage(
      raw: MailBytes(await fetch(mailbox, header)),
      envelope: record.envelope,
      localId: record.id,
      remoteIdentity: record.remote,
    );
  }
}

final class _RefreshCache extends Fake
    implements StudioMailDraftStore, StudioMailMailboxStoreOwner {
  _RefreshCache(MailAccountId account, {required bool cacheHit})
    : mailboxStore = _RefreshMailbox(account, cacheHit: cacheHit);

  @override
  final _RefreshMailbox mailboxStore;

  @override
  Future<StudioMailStoredDraft?> load() async => null;

  @override
  Future<void> close() async {}
}

final class _RefreshMailbox extends Fake implements StudioMailMailboxStore {
  _RefreshMailbox(this.account, {required this.cacheHit});

  @override
  final MailAccountId account;
  final bool cacheHit;
  int loads = 0;
  Completer<void>? readGate;
  MailCachedMailboxView? view;

  @override
  Future<MailCachedMailboxView?> loadView(MailMailboxId mailbox) async =>
      view?.mailbox.id == mailbox ? view : null;

  @override
  Future<MailCachedMailboxView> saveView(
    MailMailbox mailbox,
    List<MailHeaderRecord> headers, {
    required bool hasMore,
    required MailOperationLease lease,
  }) async => view = MailCachedMailboxView(
    mailbox: mailbox,
    revision: (view?.revision ?? 0) + 1,
    capturedAt: DateTime.utc(2026, 12, 4),
    headers: headers,
    hasMore: hasMore,
  );

  @override
  Future<MailMessage?> loadMessage(MailHeaderRecord header) async {
    loads++;
    await readGate?.future;
    if (!cacheHit) return null;
    return MailMessage(
      raw: MailBytes(Uint8List.fromList(utf8.encode('Local cached body.'))),
      envelope: header.envelope,
      body: const MailBody(plainText: 'Local cached body.'),
      localId: header.id,
      remoteIdentity: header.remote,
    );
  }

  @override
  Future<void> cacheMessage(
    MailHeaderRecord header,
    MailMessage message, {
    required MailOperationLease lease,
  }) async {}
}

Future<void> _waitForMailIdle(WidgetTester tester) async {
  for (var frame = 0; frame < 60 && _bulkList(tester).busy; frame++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(_bulkList(tester).busy, isFalse);
}

MailMessageList _bulkList(WidgetTester tester) =>
    tester.widget<MailMessageList>(find.byType(MailMessageList));

List<mail.MimeMessage> _bulkHeaders() => [
  _header(300, 'First bulk message'),
  _header(200, 'Second bulk message'),
  _header(100, 'Third bulk message'),
];

final class _SessionCredentials extends Fake
    implements StudioMailCredentialStore {
  @override
  Future<StudioMailCredentials?> load() async => null;
  @override
  Future<bool> save(StudioMailCredentials credentials) async => true;
  @override
  Future<bool> clear() async => true;
}

Finder _key(String name) => find.byKey(ValueKey(name));
Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);
Finder _button(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == tooltip,
);

Future<void> _pump(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<_Client> _show(
  WidgetTester tester,
  _Browser? browser, {
  StudioMailMessageLoader Function(mail.MailAccount)? loaderFactory,
  StudioMailDraftStoreFactory? draftStoreFactory,
  bool compact = false,
  _Browser? reconnectBrowser,
  http.Client Function()? remoteImageClientFactory,
}) async {
  final client = _Client();
  var connections = 0;
  final drafts = MemoryStudioMailDrafts();
  tester.view
    ..physicalSize = compact ? const Size(600, 1000) : const Size(1300, 1000)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: StudioMailDialog(
        strings: _strings,
        credentialStore: _SessionCredentials(),
        clientFactory: (_) => client,
        messageLoaderFactory:
            loaderFactory ??
            (_) => connections++ == 0 ? browser! : reconnectBrowser ?? browser!,
        draftStoreFactory: draftStoreFactory ?? drafts.open,
        remoteImageLoaderFactory: remoteImageClientFactory == null
            ? null
            : () => StudioMailRemoteImageLoader(
                clientFactory: remoteImageClientFactory,
              ),
      ),
    ),
  );
  await _pump(tester);
  await tester.enterText(_field(_strings.emailAddress), 'reader@example.test');
  await tester.enterText(_field(_strings.password), 'fixture-password');
  await tester.tap(find.widgetWithText(SwitchListTile, _strings.manualServers));
  await tester.pump();
  await tester.enterText(_field(_strings.imapHost), 'imap.example.test');
  await tester.enterText(_field(_strings.smtpHost), 'smtp.example.test');
  await tester.ensureVisible(find.text(_strings.connect));
  await tester.tap(find.text(_strings.connect));
  await _pump(tester);
  return client;
}

Future<void> _showFilters(WidgetTester tester) async {
  if (find.byKey(const ValueKey('mail-list-unread')).evaluate().isNotEmpty) {
    return;
  }
  await tester.tap(find.byKey(const ValueKey('mail-list-filters')));
  await tester.pumpAndSettle();
}

Future<void> _tapFilter(WidgetTester tester, Finder finder) async {
  await _showFilters(tester);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void _expectCounts(WidgetTester tester, int shown, int loaded) {
  expect(
    tester
        .widget<Text>(find.byKey(const ValueKey('mail-list-shown-count')))
        .data,
    '$shown',
  );
  expect(
    tester
        .widget<Text>(find.byKey(const ValueKey('mail-list-loaded-count')))
        .data,
    '$loaded',
  );
}

void _testImapHistory({required bool unopened}) {
  testWidgets(
    'IMAP refresh keeps the Inbox visible while saving offline history '
    '${unopened ? 'for an unopened folder' : 'for the open folder'}',
    (tester) async {
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('imap-history-ui-'),
      ))!;
      final identity = StudioMailDraftAccount(
        provider: 'imap',
        endpoint: 'imaps://imap.example.test:993',
        login: 'reader@example.test',
        sender: 'reader@example.test',
      );
      final folder = MailMailboxId(
        unopened ? 'Archive' : 'Inbox',
        account: identity.account,
      );
      final uidValidity = unopened ? 92 : 91;
      final response = Completer<MailResult<MailSyncPage>>();
      MailMailboxId? historyScope;
      StudioMailMailboxStore? store;
      StudioMailDraftStore? openedOwner;
      addTearDown(() async {
        if (!response.isCompleted) {
          response.complete(
            const MailFailure(MailProblem(MailProblemCode.cancelled)),
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        if (openedOwner case final owner?) {
          await awaitOutboxOperation(tester, owner.close());
        }
        await tester.runAsync(() => directory.delete(recursive: true));
      });
      Future<void> waitFor(bool Function() condition) async {
        final timeout = Stopwatch()..start();
        while (!condition() && timeout.elapsed < const Duration(seconds: 45)) {
          await tester.pump(const Duration(milliseconds: 10));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        expect(condition(), isTrue);
      }

      await _show(
        tester,
        null,
        loaderFactory: (account) => NativeStudioMailMessageLoader(
          account,
          persistentAccount: identity.account,
          providerFactory:
              ({
                required configuration,
                required credentialStore,
                required limits,
              }) => _HistoryProvider(
                configuration.account,
                response.future,
                (mailbox) => historyScope = mailbox,
              ),
        ),
        draftStoreFactory: (account) async {
          expect(account.account, identity.account);
          final owner = await openStudioMailDraftStore(
            account,
            appDirectory: directory,
          );
          openedOwner = owner;
          store = (owner as StudioMailMailboxStoreOwner).mailboxStore;
          await (store as StudioMailFolderOfflineStore)
              .saveFolderOfflineSettings(
                const MailCachePolicy(
                  maxMessages: 50,
                  maxBytes: 16 * 1024 * 1024,
                ),
                folder,
                MailFolderOfflinePolicy.allDates,
              );
          return owner;
        },
      );
      await waitFor(
        () => _button(_strings.refresh).evaluate().any(
          (element) => (element.widget as IconButton).onPressed != null,
        ),
      );
      expect(_mailList(tester).items.single.subject, 'Recent IMAP message');
      expect(historyScope, isNull);

      await tester.tap(_button(_strings.refresh));
      await waitFor(() => historyScope != null);
      expect(historyScope, folder);
      expect(_mailList(tester).items.single.subject, 'Recent IMAP message');
      response.complete(
        MailSuccess(
          MailSyncPage(
            mailbox: folder,
            upserts: [
              MailHeaderRecord(
                id: MailMessageId('history'),
                remote: MailImapIdentity(
                  mailbox: folder,
                  uidValidity: uidValidity,
                  uid: 1,
                ),
                envelope: MailEnvelope(subject: 'Older IMAP message'),
              ),
            ],
            tombstones: [],
            next: MailCursor(mailbox: folder, value: 'history-checkpoint'),
            hasMore: false,
            imapRange: MailImapSyncRange(
              mailbox: folder,
              uidValidity: uidValidity,
              firstUid: 1,
              lastUid: 1,
            ),
          ),
        ),
      );
      MailMailboxSyncSnapshot? saved;
      final sync = store as StudioMailSyncStore;
      final timeout = Stopwatch()..start();
      while (saved == null && timeout.elapsed < const Duration(seconds: 45)) {
        await tester.pump(const Duration(milliseconds: 10));
        final result = await awaitOutboxOperation(
          tester,
          sync.loadSyncMailbox(folder),
        );
        saved = (result as MailSuccess<MailMailboxSyncSnapshot?>).value;
      }
      expect(saved?.headers.single.envelope.subject, 'Older IMAP message');
      expect(_mailList(tester).items.single.subject, 'Recent IMAP message');
    },
  );
}

void main() {
  _testImapHistory(unopened: false);
  _testImapHistory(unopened: true);
  _bulkWorkspaceTests();
  _peerBulkWorkspaceTests();
  for (final fail in [false, true]) {
    testWidgets('IMAP manual refresh retains the workspace (failed: $fail)', (
      tester,
    ) async {
      final browser = _Browser();
      await _show(tester, browser);
      _mailList(tester).onOpen(_mailList(tester).items.first.id);
      await _pump(tester);
      final readerFinder = find.byType(MailMessageView);
      final reader = tester.widget<MailMessageView>(readerFinder).controller;
      final scope = _mailList(tester).selectionScopeId;
      final pending = Completer<StudioMailHeaderPage>();
      browser.pages = (_, _, _) => pending.future;

      await tester.tap(_button(_strings.refresh));
      await _pump(tester);
      expect(_mailList(tester).items.map((item) => item.subject), [
        'Newest message',
        'Read message',
      ]);
      expect(find.widgetWithText(ListTile, 'Archive'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Inbox'), findsOneWidget);
      expect(
        tester.widget<MailMessageView>(readerFinder).controller,
        same(reader),
      );
      expect(reader.presentation.text, contains('Body for UID 300'));
      expect(
        _mailList(tester).fetchStatus!.value!.stage,
        MailMessageFetchStage.checkingInbox,
      );
      expect(browser.requests, hasLength(2));

      if (fail) {
        pending.completeError(
          const StudioMailMessageLoadException(MailProblemCode.providerFailure),
        );
      } else {
        pending.complete(
          StudioMailHeaderPage(
            messages: [
              _header(400, 'New arrival'),
              _header(300, 'Newest message'),
            ],
          ),
        );
      }
      await _pump(tester);
      expect(
        tester.widget<MailMessageView>(readerFinder).controller,
        same(reader),
      );
      expect(reader.presentation.text, contains('Body for UID 300'));
      expect(_mailList(tester).selectedId, 'imap-message-91:300');
      expect(_mailList(tester).fetchStatus!.value, isNull);
      expect(browser.reads, 1);
      expect(
        _mailList(tester).items.map((item) => item.subject),
        fail
            ? ['Newest message', 'Read message']
            : ['New arrival', 'Newest message'],
      );
      expect(
        find.text(_strings.mailMailboxRefreshFailed),
        fail ? findsOneWidget : findsNothing,
      );
      expect(_mailList(tester).selectionScopeId, fail ? scope : isNot(scope));
    });
  }

  testWidgets(
    'IMAP manual refresh verifies retained older rows on the next page',
    (tester) async {
      final browser = _Browser();
      await _show(tester, browser);
      _mailList(tester).onLoadMore!();
      await _pump(tester);
      expect(_mailList(tester).items.last.subject, 'Older flagged message');
      final next = browser.cursor('refresh-older');
      browser.pages = (_, cursor, _) async => cursor == null
          ? StudioMailHeaderPage(
              messages: [
                _header(400, 'New arrival'),
                _header(300, 'Newest message'),
              ],
              next: next,
            )
          : StudioMailHeaderPage(
              messages: [_header(200, 'Read message', read: true)],
            );
      await tester.tap(_button(_strings.refresh));
      await _pump(tester);
      expect(_mailList(tester).items.map((item) => item.subject), [
        'New arrival',
        'Newest message',
        'Read message',
        'Older flagged message',
      ]);
      _mailList(tester).onLoadMore!();
      await _pump(tester);
      expect(_mailList(tester).items.map((item) => item.subject), [
        'New arrival',
        'Newest message',
        'Read message',
      ]);
      expect(browser.requests.last.$2, next);
      expect(_mailList(tester).hasMore, isFalse);
    },
  );

  for (final cacheHit in [true, false]) {
    testWidgets('IMAP opens from cache during a verified refresh ($cacheHit)', (
      tester,
    ) async {
      final browser = _BulkBrowser();
      late _RefreshCache cache;
      final client = await _show(
        tester,
        browser,
        draftStoreFactory: (account) async =>
            cache = _RefreshCache(account.account, cacheHit: cacheHit),
      );
      await _waitForMailIdle(tester);
      final selecting = client.selectGate = Completer<void>();
      final fetching = Completer<StudioMailHeaderPage>();
      browser.pages = (_, _, _) => fetching.future;
      await tester.tap(_button(_strings.refresh));
      await _pump(tester);
      expect(_bulkList(tester).allowOpenWhileBusy, isFalse);
      await tester.tap(_key('imap-message-91:300'));
      await _pump(tester);
      expect(cache.mailboxStore.loads, 0);

      selecting.complete();
      await _pump(tester);
      expect(_bulkList(tester).busy, isTrue);
      expect(_bulkList(tester).allowOpenWhileBusy, isTrue);
      await tester.tap(_key('imap-message-91:300'));
      await _pump(tester);
      expect(cache.mailboxStore.loads, 1);
      expect(browser.reads, 0);
      expect(fetching.isCompleted, isFalse);
      expect(
        find.byType(MailMessageView),
        cacheHit ? findsOneWidget : findsNothing,
      );
      if (cacheHit) {
        expect(
          tester
              .widget<MailMessageView>(find.byType(MailMessageView))
              .controller
              .presentation
              .bodyText,
          'Local cached body.',
        );
      }

      fetching.complete(
        StudioMailHeaderPage(messages: [_header(300, 'Newest message')]),
      );
      await _pump(tester);
      await _waitForMailIdle(tester);
      expect(find.byType(MailMessageView), findsOneWidget);
      expect(_bulkList(tester).selectedId, 'imap-message-91:300');
      expect(browser.reads, cacheHit ? 0 : 1);
      expect(browser.changes, [('read', 300, true)]);
    });
  }

  testWidgets('IMAP refresh rejects cache opening after UIDVALIDITY changes', (
    tester,
  ) async {
    final browser = _BulkBrowser();
    late _RefreshCache cache;
    final client = await _show(
      tester,
      browser,
      draftStoreFactory: (account) async =>
          cache = _RefreshCache(account.account, cacheHit: true),
    );
    await _waitForMailIdle(tester);
    final fetching = Completer<StudioMailHeaderPage>();
    client.boxes.first.uidValidity = 99;
    browser.pages = (_, _, _) => fetching.future;
    await tester.tap(_button(_strings.refresh));
    await _pump(tester);
    expect(_bulkList(tester).allowOpenWhileBusy, isFalse);
    await tester.tap(_key('imap-message-91:300'));
    await _pump(tester);
    expect(cache.mailboxStore.loads, 0);
    expect(find.byType(MailMessageView), findsNothing);
    fetching.complete(
      StudioMailHeaderPage(messages: [_header(300, 'Message in new epoch')]),
    );
    await _pump(tester);
    await _waitForMailIdle(tester);
    expect(_key('imap-message-99:300'), findsOneWidget);
    expect(find.byType(MailMessageView), findsNothing);
    expect(browser.reads, 0);
  });

  testWidgets(
    'IMAP drops a pending cache read when a later refresh reuses a UID',
    (tester) async {
      final browser = _BulkBrowser();
      late _RefreshCache cache;
      final client = await _show(
        tester,
        browser,
        draftStoreFactory: (account) async =>
            cache = _RefreshCache(account.account, cacheHit: true),
      );
      await _waitForMailIdle(tester);
      final cacheRead = cache.mailboxStore.readGate = Completer<void>();
      final first = Completer<StudioMailHeaderPage>();
      browser.pages = (_, _, _) => first.future;
      await tester.tap(_button(_strings.refresh));
      await _pump(tester);
      await tester.tap(_key('imap-message-91:300'));
      await _pump(tester);
      expect(cache.mailboxStore.loads, 1);
      first.complete(
        StudioMailHeaderPage(messages: [_header(300, 'Newest message')]),
      );
      await _pump(tester);
      await _waitForMailIdle(tester);

      client.boxes.first.uidValidity = 99;
      browser.pages = (_, _, _) async => StudioMailHeaderPage(
        messages: [_header(300, 'Message in new epoch')],
      );
      await tester.tap(_button(_strings.refresh));
      await _pump(tester);
      await _waitForMailIdle(tester);
      expect(_key('imap-message-99:300'), findsOneWidget);
      cacheRead.complete();
      await _pump(tester);
      expect(find.byType(MailMessageView), findsNothing);
      expect(_bulkList(tester).selectedId, isNull);
      expect(browser.reads, 0);
    },
  );

  testWidgets('IMAP revisits show retained headers before fetch completes', (
    tester,
  ) async {
    final browser = _Browser();
    await _show(tester, browser);
    await tester.tap(_key('imap-load-more'));
    await _pump(tester);
    final list = tester.element(find.byType(MailMessageList));
    final archive = find.widgetWithText(ListTile, 'Archive');
    final sidebar = tester.element(archive);
    await tester.tap(archive);
    await _pump(tester);
    expect(_key('imap-message-92:50'), findsOneWidget);

    final pending = Completer<StudioMailHeaderPage>();
    browser.pages = (_, _, _) => pending.future;
    await tester.tap(find.widgetWithText(ListTile, 'Inbox'));
    await _pump(tester);
    expect(browser.requests.last, ('Inbox', null, 50));
    expect(pending.isCompleted, isFalse);
    expect(tester.element(find.byType(MailMessageList)), same(list));
    expect(tester.element(archive), same(sidebar));
    expect(_key('imap-message-91:300'), findsOneWidget);
    expect(_key('imap-message-91:100'), findsOneWidget);
    expect(_key('imap-message-92:50'), findsNothing);
    expect(_key('mail-list-fetch-status'), findsOneWidget);
    expect(_mailList(tester).busy, isTrue);
    expect(_mailList(tester).bulkActionsEnabled, isFalse);

    pending.completeError(
      const StudioMailMessageLoadException(MailProblemCode.unavailable),
    );
    await _pump(tester);
    expect(_key('imap-message-91:300'), findsOneWidget);
    expect(_key('mail-list-fetch-status'), findsNothing);
    expect(find.text(_strings.mailMailboxRefreshFailed), findsOneWidget);
    _mailList(tester).onOpen('imap-message-91:300');
    await _pump(tester);
    expect(browser.reads, 0);
    expect(browser.changes, isEmpty);

    browser.pages = (_, _, _) async =>
        StudioMailHeaderPage(messages: [_header(400, 'New arrival')]);
    await tester.tap(_button(_strings.refresh));
    await _pump(tester);
    expect(_key('imap-message-91:400'), findsOneWidget);
    expect(_key('imap-message-91:300'), findsNothing);
    expect(_mailList(tester).busy, isFalse);
    expect(_mailList(tester).bulkActionsEnabled, isTrue);
  });

  testWidgets('IMAP UIDVALIDITY change drops a preview before fetching rows', (
    tester,
  ) async {
    final browser = _Browser();
    final client = await _show(tester, browser);
    final oldScope = _mailList(tester).scopeId;
    await tester.tap(find.widgetWithText(ListTile, 'Archive'));
    await _pump(tester);
    final selecting = client.selectGate = Completer<void>();
    final fetching = Completer<StudioMailHeaderPage>();
    browser.pages = (_, _, _) => fetching.future;
    await tester.tap(find.widgetWithText(ListTile, 'Inbox'));
    await _pump(tester);
    expect(_key('imap-message-91:300'), findsOneWidget);
    expect(_mailList(tester).scopeId, oldScope);
    expect(browser.requests.last.$1, 'Archive');

    client.boxes.first.uidValidity = 99;
    selecting.complete();
    await _pump(tester);
    expect(browser.requests.last.$1, 'Inbox');
    expect(fetching.isCompleted, isFalse);
    expect(_key('imap-message-91:300'), findsNothing);
    expect(_mailList(tester).items, isEmpty);
    expect(_key('mail-list-fetch-status'), findsOneWidget);

    fetching.complete(
      StudioMailHeaderPage(
        messages: [_header(300, 'Different message after mailbox reset')],
      ),
    );
    await _pump(tester);
    expect(_key('imap-message-99:300'), findsOneWidget);
    expect(_mailList(tester).scopeId, isNot(oldScope));
    expect(_mailList(tester).selectedId, isNull);
    expect(browser.reads, 0);
    expect(browser.changes, isEmpty);
  });

  testWidgets('IMAP manual refresh never attaches a reader to a reused UID', (
    tester,
  ) async {
    final browser = _Browser();
    final client = await _show(tester, browser);
    _mailList(tester).onOpen(_mailList(tester).items.first.id);
    await _pump(tester);
    expect(find.byType(MailMessageView), findsOneWidget);
    client.boxes.first.uidValidity = 99;
    browser.pages = (_, _, _) async => StudioMailHeaderPage(
      messages: [_header(300, 'Different message after mailbox reset')],
    );
    await tester.tap(_button(_strings.refresh));
    await _pump(tester);
    expect(find.byType(MailMessageView), findsNothing);
    expect(_mailList(tester).selectedId, isNull);
    expect(_mailList(tester).items.single.id, 'imap-message-99:300');
    expect(browser.reads, 1);
  });

  testWidgets(
    'remote images require the explicit action and resume keeps the reader',
    (tester) async {
      final browser = _ImageBrowser();
      final images = _ImageClient();
      await _show(tester, browser, remoteImageClientFactory: () => images);
      _mailList(tester).onOpen(_mailList(tester).items.first.id);
      await _pump(tester);
      final reader = tester
          .widget<MailMessageView>(find.byType(MailMessageView))
          .controller;
      expect(reader.presentation.images, isEmpty);
      expect(images.requests, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _pump(tester);
      expect(
        tester.widget<MailMessageView>(find.byType(MailMessageView)).controller,
        same(reader),
      );
      expect(browser.reads, 1);
      expect(browser.requests, hasLength(1));
      await tester.tap(_key('studio-mail-show-images'));
      await _pump(tester);
      expect(images.requests, hasLength(1));
      expect(images.closed, isTrue);
      expect(reader.presentation.images, hasLength(1));
      expect(
        reader.decodedText,
        isNot(contains('[External image blocked: Remote]')),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'changing mailbox closes remote image work and ignores its late response',
    (tester) async {
      final browser = _ImageBrowser();
      final images = _ImageClient()
        ..pending = Completer<http.StreamedResponse>();
      await _show(tester, browser, remoteImageClientFactory: () => images);
      _mailList(tester).onOpen(_mailList(tester).items.first.id);
      await _pump(tester);
      await tester.tap(_key('studio-mail-show-images'));
      await tester.pump();
      expect(images.requests, hasLength(1));
      await tester.tap(find.widgetWithText(ListTile, 'Archive'));
      await _pump(tester);
      expect(images.closed, isTrue);
      _mailList(tester).onOpen(_mailList(tester).items.first.id);
      await _pump(tester);
      final current = tester
          .widget<MailMessageView>(find.byType(MailMessageView))
          .controller;
      var bodyCancelled = false;
      // An explicit test-zone cancellation future lets fake async observe the
      // stale response's cleanup, unlike Stream.value's root-zone future.
      final lateBody = StreamController<List<int>>(
        onCancel: () async {
          bodyCancelled = true;
        },
      );
      images.pending!.complete(
        http.StreamedResponse(
          lateBody.stream,
          200,
          headers: {'content-type': 'image/png'},
        ),
      );
      await _pump(tester);
      expect(bodyCancelled, isTrue);
      expect(current.presentation.images, isEmpty);
      expect(current.decodedText, contains('Message 50'));
      expect(current.decodedText, contains('[External image blocked: Remote]'));
      expect(images.requests, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('IMAP bulk commands require immutable record capability', (
    tester,
  ) async {
    final browser = _Browser();
    await _show(tester, browser);
    expect(_bulkList(tester).onBulkAction, isNull);
    expect(browser.changes, isEmpty);
    expect(browser.reads, 0);
  });

  testWidgets(
    'IMAP bulk commands target checked identities and preserve the open message',
    (tester) async {
      final headers = _bulkHeaders();
      final browser = _BulkBrowser()
        ..pages = (mailbox, cursor, limit) async =>
            StudioMailHeaderPage(messages: headers);
      await _show(tester, browser);
      _bulkList(tester).onOpen('imap-message-91:300');
      await _pump(tester);
      expect(browser.reads, 1);
      final selection = ['imap-message-91:200', 'imap-message-91:100'];
      _bulkList(tester).onBulkAction!(MailBulkFlagAction.flag, selection);
      selection.clear();
      await _pump(tester);
      expect(browser.changes, [
        ('read', 300, true),
        ('flagged', 200, true),
        ('flagged', 100, true),
      ]);
      expect(_bulkList(tester).selectedId, 'imap-message-91:300');
      expect(_bulkList(tester).items.map((item) => item.isFlagged), [
        false,
        true,
        true,
      ]);
      expect(browser.reads, 1);
      expect(browser.requests, hasLength(1));
      expect(
        find.textContaining(
          '2 confirmed · 0 failed · 0 uncertain · 0 not attempted',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('IMAP bulk confirmations preserve unknown and unrelated flags', (
    tester,
  ) async {
    final unknown = _header(300, 'Unknown')..flags = null;
    final known = _header(200, 'Known', read: true)
      ..setFlag(mail.MessageFlags.answered, true)
      ..setFlag(mail.MessageFlags.draft, true)
      ..setFlag(mail.MessageFlags.deleted, true);
    final browser = _BulkBrowser()
      ..pages = (mailbox, cursor, limit) async =>
          StudioMailHeaderPage(messages: [unknown, known]);
    await _show(tester, browser);
    _bulkList(tester).onBulkAction!(MailBulkFlagAction.flag, [
      'imap-message-91:300',
      'imap-message-91:200',
    ]);
    await _pump(tester);
    expect(_bulkList(tester).items.map((item) => item.isRead), [null, true]);
    expect(_bulkList(tester).items.map((item) => item.isFlagged), [true, true]);
    expect(known.isAnswered, isTrue);
    expect(known.hasFlag(mail.MessageFlags.draft), isTrue);
    expect(known.isDeleted, isTrue);
    _bulkList(tester).onBulkAction!(MailBulkFlagAction.markUnread, [
      'imap-message-91:200',
    ]);
    await _pump(tester);
    _bulkList(tester).onBulkAction!(MailBulkFlagAction.unflag, [
      'imap-message-91:300',
    ]);
    await _pump(tester);
    expect(_bulkList(tester).items.map((item) => item.isRead), [null, false]);
    expect(_bulkList(tester).items.map((item) => item.isFlagged), [
      false,
      true,
    ]);
    expect(browser.reads, 0);
  });

  testWidgets(
    'IMAP bulk stops on uncertain confirmation and requires explicit refresh',
    (tester) async {
      final headers = _bulkHeaders();
      final browser = _BulkBrowser()
        ..mutationHandler = (index) async {
          if (index == 2) throw StateError('private-server-text');
        }
        ..pages = (mailbox, cursor, limit) async =>
            StudioMailHeaderPage(messages: headers);
      await _show(tester, browser);
      _bulkList(tester).onBulkAction!(MailBulkFlagAction.markRead, [
        'imap-message-91:300',
        'imap-message-91:200',
        'imap-message-91:100',
      ]);
      await _pump(tester);
      expect(browser.changes, [('read', 300, true), ('read', 200, true)]);
      expect(_bulkList(tester).items.map((item) => item.isRead), [
        true,
        false,
        false,
      ]);
      expect(_bulkList(tester).bulkActionsEnabled, isFalse);
      expect(
        find.textContaining(
          '1 confirmed · 0 failed · 1 uncertain · 1 not attempted',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(_strings.mailWorkspaceRefreshRequired),
        findsOneWidget,
      );
      expect(find.textContaining('private-server-text'), findsNothing);
      _bulkList(tester).onBulkAction!(MailBulkFlagAction.markRead, [
        'imap-message-91:100',
      ]);
      await _pump(tester);
      expect(browser.changes, hasLength(2));
      expect(browser.requests, hasLength(1));
      expect(browser.reads, 0);
      await tester.tap(_button(_strings.refresh));
      await _pump(tester);
      expect(_bulkList(tester).bulkActionsEnabled, isTrue);
      expect(browser.requests, hasLength(2));
    },
  );

  for (final problem in [
    MailProblemCode.permissionDenied,
    MailProblemCode.cancelled,
    MailProblemCode.staleOperation,
  ]) {
    testWidgets(
      'IMAP bulk distinguishes explicit no-mutation $problem evidence',
      (tester) async {
        final stops = problem != MailProblemCode.permissionDenied;
        final refreshRequired = problem == MailProblemCode.staleOperation;
        final browser = _BulkBrowser()
          ..mutationHandler = (index) async {
            if (index == 1) {
              throw StudioMailMessageLoadException(
                problem,
                mutationMayHaveOccurred: false,
              );
            }
          }
          ..pages = (mailbox, cursor, limit) async =>
              StudioMailHeaderPage(messages: _bulkHeaders());
        await _show(tester, browser);
        _bulkList(tester).onBulkAction!(MailBulkFlagAction.markRead, [
          'imap-message-91:300',
          'imap-message-91:200',
          'imap-message-91:100',
        ]);
        await _pump(tester);
        expect(browser.changes, hasLength(stops ? 1 : 3));
        expect(_bulkList(tester).items.map((item) => item.isRead), [
          false,
          !stops,
          !stops,
        ]);
        expect(_bulkList(tester).bulkActionsEnabled, !refreshRequired);
        expect(
          find.text(
            stops
                ? '0 confirmed · 1 failed · 0 uncertain · 2 not attempted'
                : '2 confirmed · 1 failed · 0 uncertain · 0 not attempted',
          ),
          findsOneWidget,
        );
        expect(
          find.text(_strings.mailWorkspaceRefreshRequired),
          refreshRequired ? findsOneWidget : findsNothing,
        );
        expect(browser.reads, 0);
        expect(browser.requests, hasLength(1));
        expect(_bulkList(tester).busy, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final mayHaveOccurred in <bool?>[null, true]) {
    testWidgets(
      'IMAP typed failure with mutation certainty $mayHaveOccurred remains uncertain',
      (tester) async {
        final browser = _BulkBrowser()
          ..mutationHandler = (_) async {
            throw StudioMailMessageLoadException(
              MailProblemCode.permissionDenied,
              mutationMayHaveOccurred: mayHaveOccurred,
            );
          }
          ..pages = (mailbox, cursor, limit) async =>
              StudioMailHeaderPage(messages: _bulkHeaders());
        await _show(tester, browser);
        _bulkList(tester).onBulkAction!(MailBulkFlagAction.flag, [
          'imap-message-91:300',
          'imap-message-91:200',
          'imap-message-91:100',
        ]);
        await _pump(tester);
        expect(browser.changes, hasLength(1));
        expect(
          _bulkList(tester).items.every((item) => !item.isFlagged!),
          isTrue,
        );
        expect(_bulkList(tester).bulkActionsEnabled, isFalse);
        expect(
          find.text('0 confirmed · 0 failed · 1 uncertain · 2 not attempted'),
          findsOneWidget,
        );
        expect(
          find.text(_strings.mailWorkspaceRefreshRequired),
          findsOneWidget,
        );
        expect(browser.reads, 0);
        expect(browser.requests, hasLength(1));
      },
    );
  }

  testWidgets(
    'IMAP bulk cancellation waits for the in-flight confirmation without cancelling transport',
    (tester) async {
      final gate = Completer<void>();
      final browser = _BulkBrowser()
        ..mutationGate = gate
        ..pages = (mailbox, cursor, limit) async =>
            StudioMailHeaderPage(messages: _bulkHeaders());
      await _show(tester, browser);
      _bulkList(tester).onBulkAction!(MailBulkFlagAction.flag, [
        'imap-message-91:300',
        'imap-message-91:200',
        'imap-message-91:100',
      ]);
      await _pump(tester);
      expect(browser.changes, hasLength(1));
      _bulkList(tester).onCancelBulk!();
      await _pump(tester);
      expect(_bulkList(tester).busy, isTrue);
      expect(browser.cancellations, 0);
      gate.complete();
      await _pump(tester);
      expect(browser.changes, hasLength(1));
      expect(_bulkList(tester).items.map((item) => item.isFlagged), [
        true,
        false,
        false,
      ]);
      expect(_bulkList(tester).bulkActionsEnabled, isTrue);
      expect(_bulkList(tester).onCancelBulk, isNull);
      expect(
        find.textContaining(
          '1 confirmed · 0 failed · 0 uncertain · 2 not attempted',
        ),
        findsOneWidget,
      );
    },
  );

  for (final changed in ['uid', 'uidValidity']) {
    testWidgets(
      'IMAP bulk rejects a mutated $changed before the next dispatch and publication',
      (tester) async {
        final headers = _bulkHeaders();
        final gate = Completer<void>();
        final browser = _BulkBrowser()
          ..mutationGate = gate
          ..pages = (mailbox, cursor, limit) async =>
              StudioMailHeaderPage(messages: headers);
        await _show(tester, browser);
        _bulkList(tester).onBulkAction!(MailBulkFlagAction.markRead, [
          'imap-message-91:300',
          'imap-message-91:200',
        ]);
        await _pump(tester);
        if (changed == 'uid') {
          headers[1].uid = 999;
        } else {
          browser.lastObservedMailbox!.uidValidity = 999;
        }
        gate.complete();
        await _pump(tester);
        expect(browser.changes, [('read', 300, true)]);
        expect(
          _bulkList(tester).items.every((item) => item.isRead == false),
          isTrue,
        );
        expect(_bulkList(tester).bulkActionsEnabled, isFalse);
        expect(_bulkList(tester).busy, isFalse);
        expect(
          find.textContaining(_strings.mailWorkspaceRefreshRequired),
          findsOneWidget,
        );
        expect(browser.reads, 0);
      },
    );
  }

  testWidgets('IMAP legacy records cannot substitute another account', (
    tester,
  ) async {
    final browser = _BulkBrowser();
    await _show(tester, browser);
    final header = browser._observed.keys.first;
    final record = browser._observed[header]!;
    final remote = record.remote as MailImapIdentity;
    browser._observed[header] = MailHeaderRecord(
      id: record.id,
      remote: MailImapIdentity(
        mailbox: MailMailboxId(
          remote.mailbox.value,
          account: MailAccountId(
            'other-account',
            profile: browser.account.profile,
          ),
        ),
        uidValidity: remote.uidValidity,
        uid: remote.uid,
      ),
      envelope: record.envelope,
      flags: record.flags,
    );
    _bulkList(tester).onBulkAction!(MailBulkFlagAction.flag, [
      'imap-message-91:300',
    ]);
    await _pump(tester);
    expect(browser.changes, isEmpty);
    expect(_bulkList(tester).bulkActionsEnabled, isFalse);
    expect(_bulkList(tester).busy, isFalse);
    expect(browser.reads, 0);
  });

  testWidgets('IMAP legacy account retirement stops an acknowledged batch', (
    tester,
  ) async {
    final gate = Completer<void>();
    final browser = _BulkBrowser()
      ..mutationGate = gate
      ..pages = (mailbox, cursor, limit) async =>
          StudioMailHeaderPage(messages: _bulkHeaders());
    await _show(tester, browser);
    _bulkList(tester).onBulkAction!(MailBulkFlagAction.markRead, [
      'imap-message-91:300',
      'imap-message-91:200',
    ]);
    await _pump(tester);
    browser.reportedAccount = MailAccountId(
      'replacement-account',
      profile: browser.account.profile,
    );
    gate.complete();
    await _pump(tester);
    expect(browser.changes, [('read', 300, true)]);
    expect(
      _bulkList(tester).items.every((item) => item.isRead == false),
      isTrue,
    );
    final report =
        (_bulkList(tester).bulkStatus! as StudioMailBulkStatus).report;
    expect(report.confirmedCount, 1);
    expect(report.unattemptedCount, 1);
    expect(_bulkList(tester).bulkActionsEnabled, isFalse);
    expect(_bulkList(tester).busy, isFalse);
    expect(browser.reads, 0);
    expect(
      find.textContaining(_strings.mailWorkspaceRefreshRequired),
      findsOneWidget,
    );
  });

  testWidgets(
    'IMAP stale bulk callback cannot mutate a later visit to the same folder',
    (tester) async {
      final browser = _BulkBrowser();
      await _show(tester, browser);
      final stale = _bulkList(tester).onBulkAction!;
      await tester.tap(find.widgetWithText(ListTile, 'Archive'));
      await _pump(tester);
      await tester.tap(find.widgetWithText(ListTile, 'Inbox'));
      await _pump(tester);
      stale(MailBulkFlagAction.flag, ['imap-message-91:300']);
      await _pump(tester);
      expect(browser.changes, isEmpty);
      expect(_bulkList(tester).items.first.isFlagged, isFalse);
      expect(browser.reads, 0);
    },
  );

  testWidgets(
    'IMAP refresh retains discovery but rejects the old bulk selection scope',
    (tester) async {
      final browser = _BulkBrowser();
      await _show(tester, browser);
      await tester.enterText(_key('mail-list-search'), 'message');
      await _pump(tester);
      final old = _bulkList(tester);
      await tester.tap(_button(_strings.refresh));
      await _pump(tester);
      final refreshed = _bulkList(tester);
      expect(refreshed.scopeId, old.scopeId);
      expect(refreshed.selectionScopeId, isNot(old.selectionScopeId));
      expect(
        tester.widget<TextField>(_key('mail-list-search')).controller!.text,
        'message',
      );
      old.onBulkAction!(MailBulkFlagAction.markRead, ['imap-message-91:300']);
      await _pump(tester);
      expect(browser.changes, isEmpty);
      expect(browser.reads, 0);
    },
  );

  testWidgets(
    'IMAP stale bulk callback cannot reach a reconnected identical account adapter',
    (tester) async {
      final browser = _BulkBrowser();
      await _show(tester, browser);
      final stale = _bulkList(tester).onBulkAction!;
      await tester.tap(_button(_strings.disconnect));
      await _pump(tester);
      await tester.enterText(_field(_strings.password), 'fixture-password');
      await tester.ensureVisible(find.text(_strings.connect));
      await tester.tap(find.text(_strings.connect));
      await _pump(tester);
      expect(find.byType(MailMessageList), findsOneWidget);
      stale(MailBulkFlagAction.markRead, ['imap-message-91:300']);
      await _pump(tester);
      expect(browser.changes, isEmpty);
      expect(_bulkList(tester).items.first.isRead, isFalse);
      expect(browser.reads, 0);
    },
  );

  testWidgets('IMAP disposed bulk callback never dispatches or changes state', (
    tester,
  ) async {
    final browser = _BulkBrowser();
    await _show(tester, browser);
    final stale = _bulkList(tester).onBulkAction!;
    await tester.pumpWidget(const SizedBox.shrink());
    stale(MailBulkFlagAction.flag, ['imap-message-91:300']);
    await _pump(tester);
    expect(browser.changes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'IMAP late bulk confirmation after disposal has no view side effects',
    (tester) async {
      final gate = Completer<void>();
      final browser = _BulkBrowser()..mutationGate = gate;
      await _show(tester, browser);
      _bulkList(tester).onBulkAction!(MailBulkFlagAction.markRead, [
        'imap-message-91:300',
        'imap-message-91:200',
      ]);
      await _pump(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      gate.complete();
      await _pump(tester);
      expect(browser.changes, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('IMAP searches visible header fields without provider work', (
    tester,
  ) async {
    final date = DateTime(2026, 11, 20, 12);
    final browser = _Browser()
      ..pages = (mailbox, cursor, limit) async => StudioMailHeaderPage(
        messages: [
          _header(
            300,
            'Quarterly report',
            flagged: true,
            date: date,
            to: [mail.MailAddress('Project Team', 'team@example.test')],
            cc: [mail.MailAddress('Reviewer', 'reviewer@example.test')],
          ),
          _header(200, 'Quarterly report', read: true),
        ],
      );
    await _show(tester, browser);
    final rows = tester
        .widget<MailMessageList>(find.byType(MailMessageList))
        .items;
    expect(rows.first.date, date);
    expect(rows.first.to, contains('Project Team <team@example.test>'));
    expect(rows.first.cc, contains('reviewer@example.test'));
    await tester.enterText(
      _key('mail-list-search'),
      'from:writer to:"Project Team" cc:reviewer subject:"Quarterly report" '
      'on:2026-11-20 is:unread is:flagged',
    );
    await _pump(tester);
    expect(_key('imap-message-91:300'), findsOneWidget);
    expect(_key('imap-message-91:200'), findsNothing);
    _expectCounts(tester, 1, 2);
    await tester.enterText(_key('mail-list-search'), 'to:hidden@example.test');
    await _pump(tester);
    expect(
      find.text(_strings.mailMessageListStrings.noMatches),
      findsOneWidget,
    );
    await tester.enterText(_key('mail-list-search'), 'bcc:hidden@example.test');
    await _pump(tester);
    expect(
      find.text(
        _strings.mailMessageListStrings.searchError(
          MailHeaderSearchError.unknownField,
        ),
      ),
      findsOneWidget,
    );
    expect(browser.requests, hasLength(1));
    expect(browser.reads, 0);
    expect(browser.changes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('IMAP uses bounded pages and keeps no-match pagination visible', (
    tester,
  ) async {
    final browser = _Browser();
    final client = await _show(tester, browser);
    expect(client.legacyFetches, 0);
    expect(browser.requests.single.$3, 50);
    await tester.enterText(_key('mail-list-search'), 'Older');
    await _tapFilter(tester, _key('mail-list-flagged'));
    await _pump(tester);
    expect(
      find.text(_strings.mailMessageListStrings.noMatches),
      findsOneWidget,
    );
    expect(browser.reads, 0);
    expect(browser.requests, hasLength(1));
    await tester.tap(_key('imap-load-more'));
    await _pump(tester);
    expect(_key('imap-message-91:100'), findsOneWidget);
    expect(browser.requests.last.$2!.value, 'next-page');
    _expectCounts(tester, 1, 3);
    expect(_key('imap-load-more'), findsNothing);
    expect(browser.reads, 0);
  });

  testWidgets('IMAP keyboard movement never reads until Enter', (tester) async {
    final browser = _Browser();
    await _show(tester, browser);
    tester.widget<Focus>(_key('mail-list-focus')).focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(browser.reads, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _pump(tester);
    expect(browser.reads, 1);
    expect(browser.changes, isEmpty);
    expect(
      tester
          .widget<MailMessageView>(find.byType(MailMessageView))
          .controller
          .result
          .message!
          .body
          .plainText,
      contains('Body for UID 200'),
    );
  });

  testWidgets('IMAP follow-up drafts use headers and leave mail unchanged', (
    tester,
  ) async {
    final browser = _Browser()
      ..pages = (_, _, _) async =>
          StudioMailHeaderPage(messages: [_header(300, 'Confirm delivery')]);
    await _show(tester, browser);
    await tester.tap(_key('imap-message-91:300'));
    await _pump(tester);

    await tester.tap(find.byTooltip('Create follow-up task'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Confirm delivery'), findsOneWidget);
    expect(
      find.widgetWithText(TextField, 'Sender: writer@example.test'),
      findsOneWidget,
    );
    expect(find.text('On this device'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(MailMessageView), findsOneWidget);
    expect(browser.reads, 1);
    expect(browser.changes, [('read', 300, true)]);
  });

  testWidgets('IMAP compact Back preserves query filters and selected row', (
    tester,
  ) async {
    final browser = _Browser();
    await _show(tester, browser, compact: true);
    await tester.enterText(_key('mail-list-search'), 'Newest');
    await _tapFilter(tester, _key('mail-list-unread'));
    await _pump(tester);
    await tester.tap(_key('imap-message-91:300'));
    await _pump(tester);
    expect(_key('mail-list-search'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _pump(tester);
    expect(
      browser.reads,
      1,
      reason: 'Hidden list must not retain keyboard activation',
    );
    await tester.tap(_button(_strings.backToMessages));
    await _pump(tester);
    expect(
      tester.widget<TextField>(_key('mail-list-search')).controller!.text,
      'Newest',
    );
    await _showFilters(tester);
    expect(
      tester.widget<FilterChip>(_key('mail-list-unread')).selected,
      isTrue,
    );
    expect(
      tester.widget<Semantics>(_key('imap-message-91:300')).properties.selected,
      isTrue,
    );
  });

  testWidgets('IMAP folder change resets filters and continuation scope', (
    tester,
  ) async {
    final browser = _Browser();
    await _show(tester, browser);
    await tester.enterText(_key('mail-list-search'), 'missing');
    await _tapFilter(tester, _key('mail-list-unread'));
    await _pump(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Archive'));
    await _pump(tester);
    expect(_key('imap-message-92:50'), findsOneWidget);
    expect(
      tester.widget<TextField>(_key('mail-list-search')).controller!.text,
      isEmpty,
    );
    await _showFilters(tester);
    expect(
      tester.widget<FilterChip>(_key('mail-list-unread')).selected,
      isFalse,
    );
    expect(browser.requests.last.$1, 'Archive');
    expect(browser.requests.last.$2, isNull);
    expect(_key('imap-load-more'), findsNothing);
  });

  testWidgets('IMAP read and flag filters update only on confirmed actions', (
    tester,
  ) async {
    final browser = _Browser();
    await _show(tester, browser);
    await _tapFilter(tester, _key('mail-list-unread'));
    await tester.pump();
    bool? read() => tester
        .widget<MailMessageList>(find.byType(MailMessageList))
        .items
        .first
        .isRead;
    browser.mutationGate = Completer<void>();
    await tester.tap(_key('imap-message-91:300'));
    await _pump(tester);
    expect(browser.changes.single, ('read', 300, true));
    expect(read(), isFalse);
    browser.mutationGate!.complete();
    await _pump(tester);
    expect(read(), isTrue);
    // The open message keeps its row until another one is opened.
    expect(_key('imap-message-91:300'), findsOneWidget);
    browser.mutationGate = null;
    await tester.tap(_button(_strings.ewsMarkUnread));
    await _pump(tester);
    expect(_key('imap-message-91:300'), findsOneWidget);
    await _tapFilter(tester, _key('mail-list-flagged'));
    await _pump(tester);
    expect(_key('imap-message-91:300'), findsNothing);
    await tester.tap(_button(_strings.ewsFlag));
    await _pump(tester);
    expect(_key('imap-message-91:300'), findsOneWidget);
    await tester.tap(_button(_strings.ewsUnflag));
    await _pump(tester);
    expect(_key('imap-message-91:300'), findsNothing);
    expect(browser.changes, [
      ('read', 300, true),
      ('read', 300, false),
      ('flagged', 300, true),
      ('flagged', 300, false),
    ]);
  });

  testWidgets(
    'IMAP confirmed target flags never invent the other unknown flag',
    (tester) async {
      final browser = _Browser();
      browser.pages = (_, _, _) async => StudioMailHeaderPage(
        messages: [_header(300, 'Unknown flags')..flags = null],
      );
      await _show(tester, browser);
      await tester.tap(_key('imap-message-91:300'));
      await _pump(tester);
      await tester.tap(_button(_strings.ewsFlag));
      await _pump(tester);
      var row = tester
          .widget<MailMessageList>(find.byType(MailMessageList))
          .items
          .single;
      expect(row.isFlagged, isTrue);
      expect(row.isRead, isNull);
      await _tapFilter(tester, _key('mail-list-unread'));
      await _pump(tester);
      expect(_key('imap-message-91:300'), findsNothing);
      await tester.tap(_button(_strings.markRead));
      await _pump(tester);
      row = tester
          .widget<MailMessageList>(find.byType(MailMessageList))
          .items
          .single;
      expect(row.isRead, isTrue);
      expect(row.isFlagged, isTrue);
      await tester.tap(_button(_strings.ewsMarkUnread));
      await _pump(tester);
      expect(_key('imap-message-91:300'), findsOneWidget);
      browser.pages = (_, _, _) async => StudioMailHeaderPage(
        messages: [_header(300, 'Server snapshot', read: true)],
      );
      await tester.tap(_button(_strings.refresh));
      await _pump(tester);
      row = tester
          .widget<MailMessageList>(find.byType(MailMessageList))
          .items
          .single;
      expect(row.isRead, isTrue);
      expect(row.isFlagged, isFalse);
    },
  );

  testWidgets('IMAP read confirmation retains unknown flagged state', (
    tester,
  ) async {
    final browser = _Browser();
    browser.pages = (_, _, _) async => StudioMailHeaderPage(
      messages: [_header(300, 'Unknown flags')..flags = null],
    );
    await _show(tester, browser);
    await tester.tap(_key('imap-message-91:300'));
    await _pump(tester);
    await tester.tap(_button(_strings.markRead));
    await _pump(tester);
    final row = tester
        .widget<MailMessageList>(find.byType(MailMessageList))
        .items
        .single;
    expect(row.isRead, isTrue);
    expect(row.isFlagged, isNull);
  });

  testWidgets(
    'IMAP unconfirmed mutation requires refresh without retry or optimistic flags',
    (tester) async {
      final browser = _Browser();
      await _show(tester, browser);
      await tester.tap(_key('imap-message-91:300'));
      await _pump(tester);
      browser
        ..changes.clear()
        ..failMutation = true;
      await tester.tap(_button(_strings.ewsFlag));
      await _pump(tester);
      expect(browser.changes, hasLength(1));
      expect(find.text(_strings.mailWorkspaceRefreshRequired), findsOneWidget);
      expect(
        tester.widget<IconButton>(_button(_strings.ewsFlag)).onPressed,
        isNull,
      );
      expect(
        tester.widget<TextButton>(_key('imap-load-more')).onPressed,
        isNull,
      );
      await tester.tap(_button(_strings.refresh));
      await _pump(tester);
      expect(browser.requests.last.$2, isNull);
      expect(browser.changes, hasLength(1));
      expect(
        tester.widget<TextButton>(_key('imap-load-more')).onPressed,
        isNotNull,
      );
    },
  );

  for (final failure in [
    'repeated',
    'cross-folder',
    'duplicate',
    'oversized',
  ]) {
    testWidgets(
      'IMAP rejects $failure continuation without losing loaded rows',
      (tester) async {
        final browser = _Browser();
        await _show(tester, browser);
        browser.pages = (mailbox, cursor, limit) async => switch (failure) {
          'repeated' => StudioMailHeaderPage(
            messages: [_header(100, 'Rejected row')],
            next: cursor,
          ),
          'cross-folder' => StudioMailHeaderPage(
            messages: [_header(100, 'Rejected row')],
            next: browser.cursor('elsewhere', 'Archive'),
          ),
          'duplicate' => StudioMailHeaderPage(
            messages: [
              _header(100, 'Rejected row'),
              _header(100, 'Rejected row'),
            ],
          ),
          _ => StudioMailHeaderPage(
            messages: [
              for (var i = 0; i <= limit; i++) _header(100 - i, 'Rejected row'),
            ],
          ),
        };
        await tester.tap(_key('imap-load-more'));
        await _pump(tester);
        expect(_key('imap-message-91:300'), findsOneWidget);
        expect(_key('imap-message-91:200'), findsOneWidget);
        expect(find.text('Rejected row'), findsNothing);
        expect(browser.requests, hasLength(2));
        expect(browser.reads, 0);
      },
    );
  }

  testWidgets('IMAP failed next page can be explicitly retried', (
    tester,
  ) async {
    final browser = _Browser();
    await _show(tester, browser);
    browser.pages = (_, _, _) async =>
        throw const StudioMailMessageLoadException(
          MailProblemCode.providerFailure,
        );
    await tester.tap(_key('imap-load-more'));
    await _pump(tester);
    expect(find.text(_strings.mailMailboxFailed), findsOneWidget);
    expect(_key('imap-message-91:300'), findsOneWidget);
    browser.pages = null;
    await tester.tap(_key('imap-load-more'));
    await _pump(tester);
    expect(_key('imap-message-91:100'), findsOneWidget);
    expect(browser.requests[1].$2, same(browser.requests[2].$2));
  });

  testWidgets('IMAP discards a late page after disconnect', (tester) async {
    final browser = _Browser();
    await _show(tester, browser);
    final gate = Completer<StudioMailHeaderPage>();
    browser.pages = (_, _, _) => gate.future;
    await tester.tap(_key('imap-load-more'));
    await tester.pump();
    await tester.tap(_button(_strings.disconnect));
    await _pump(tester);
    gate.complete(
      StudioMailHeaderPage(messages: [_header(100, 'Late private row')]),
    );
    await _pump(tester);
    expect(browser.disposals, 1);
    expect(find.text('Late private row'), findsNothing);
    expect(_key('mail-list-search'), findsNothing);
  });

  testWidgets('IMAP stops at 1000 loaded messages with an explicit limit', (
    tester,
  ) async {
    final browser = _Browser();
    browser.pages = (mailbox, cursor, limit) async {
      final offset = cursor == null ? 0 : int.parse(cursor.value);
      return StudioMailHeaderPage(
        messages: [
          for (var i = 0; i < limit; i++)
            _header(2000 - offset - i, 'Message ${offset + i}'),
        ],
        next: browser.cursor('${offset + limit}'),
      );
    };
    await _show(tester, browser);
    for (var i = 1; i < 20; i++) {
      await tester.tap(_key('imap-load-more'));
      await _pump(tester);
    }
    expect(browser.requests, hasLength(20));
    expect(browser.requests.every((request) => request.$3 == 50), isTrue);
    for (final key in ['mail-list-shown-count', 'mail-list-loaded-count']) {
      expect(tester.widget<Text>(_key(key)).data, '1k');
    }
    expect(
      find.byTooltip(_strings.mailMessageListStrings.count(1000, 1000)),
      findsWidgets,
    );
    expect(find.text(_strings.mailWorkspaceLimit), findsOneWidget);
    expect(_key('imap-load-more'), findsNothing);
    expect(browser.reads, 0);
  });

  test('mailbox workspace feedback is supplied for all Studio languages', () {
    for (final language in StudioLanguage.values) {
      final strings = StudioStrings(language);
      final labels = strings.mailMessageListStrings;
      expect(labels.searchLoaded, isNotEmpty);
      expect(labels.unread, isNotEmpty);
      expect(labels.flagged, isNotEmpty);
      expect(labels.noMatches, isNotEmpty);
      expect(labels.loadedScope, isNotEmpty);
      expect(labels.searchHelpText, contains('subject:'));
      expect(labels.searchHelpText, contains('before:'));
      expect(labels.searchHelp, isNotEmpty);
      expect(labels.clearSearch, isNotEmpty);
      expect(labels.sort, isNotEmpty);
      expect(labels.providerOrder, isNotEmpty);
      expect(labels.newestFirst, isNotEmpty);
      expect(labels.oldestFirst, isNotEmpty);
      expect(labels.senderAscending, isNotEmpty);
      expect(labels.subjectAscending, isNotEmpty);
      for (final error in MailHeaderSearchError.values) {
        expect(labels.searchError(error), isNotEmpty);
        if (language != StudioLanguage.en) {
          expect(
            labels.searchError(error),
            isNot(_strings.mailMessageListStrings.searchError(error)),
          );
        }
      }
      expect(labels.count(3, 7), contains('3'));
      expect(labels.count(3, 7), contains('7'));
      expect(strings.mailWorkspaceLimit, isNotEmpty);
      expect(strings.mailWorkspaceRefreshRequired, isNotEmpty);
    }
  });
}

final class _TypedBulkBrowser extends _BulkBrowser
    implements StudioMailBulkMessageActions {
  final bulkCommands = <MailOperation>[];
  Future<MailResult<MailUnit>> Function(MailOperation)? bulkAnswer;
  mail.Mailbox? capturedMailbox;

  @override
  MailHeaderRecord observedHeader(
    mail.Mailbox mailbox,
    mail.MimeMessage header,
  ) {
    capturedMailbox = mailbox;
    return super.observedHeader(mailbox, header);
  }

  @override
  MailImapIdentity bulkIdentity(
    mail.Mailbox mailbox,
    mail.MimeMessage header,
  ) => observedHeader(mailbox, header).remote as MailImapIdentity;

  @override
  Future<MailResult<MailUnit>> applyBulkFlag(
    MailOperation command,
    MailOperationLease lease,
  ) {
    lease.checkCurrent();
    bulkCommands.add(command);
    return bulkAnswer?.call(command) ??
        Future.value(const MailSuccess(MailUnit.value));
  }
}

MailMessageList _mailList(WidgetTester tester) =>
    tester.widget<MailMessageList>(find.byType(MailMessageList));

StudioMailBulkStatus _bulkStatus(WidgetTester tester) =>
    _mailList(tester).bulkStatus! as StudioMailBulkStatus;

// Preserve distinct scenarios from work/mail-bulk-actions-20261120 at
// b60c0ec26f2a80c984076fb1d480eb2e641b542e, through the accepted typed bulk
// adapter/status API. Reconnect is an additional positive/negative control for
// the session-capture difference found during the concurrent source review.
void _peerBulkWorkspaceTests() {
  testWidgets(
    'certified native quota stops the tail and keeps retry guidance without refresh',
    (tester) async {
      final browser = _TypedBulkBrowser();
      browser.pages = (_, _, _) async => StudioMailHeaderPage(
        messages: [
          for (final uid in [300, 200, 100]) _header(uid, 'Message $uid'),
        ],
      );
      browser.bulkAnswer = (_) async => const MailFailure(
        MailProblem(
          MailProblemCode.quotaExceeded,
          retryAfter: Duration(milliseconds: 1250),
          mutationMayHaveOccurred: false,
        ),
      );
      await _show(tester, browser);
      _mailList(tester).onBulkAction!(MailBulkFlagAction.flag, [
        'imap-message-91:300',
        'imap-message-91:200',
        'imap-message-91:100',
      ]);
      await _pump(tester);
      expect(browser.bulkCommands, hasLength(1));
      expect(browser.changes, isEmpty);
      final report = _bulkStatus(tester).report;
      expect(report.stopReason, MailBulkFlagStopReason.rateLimited);
      expect(report.confirmedCount, 0);
      expect(report.failedCount, 1);
      expect(report.uncertainCount, 0);
      expect(report.unattemptedCount, 2);
      expect(report.requiresRefresh, isFalse);
      expect(_mailList(tester).bulkEnabled, isTrue);
      expect(_mailList(tester).busy, isFalse);
      expect(_mailList(tester).items.map((row) => row.isFlagged), [
        false,
        false,
        false,
      ]);
      expect(find.text(_strings.mailWorkspaceRefreshRequired), findsNothing);
      expect(find.textContaining('Request limit reached.'), findsOneWidget);
      expect(
        find.text('Wait at least 2 seconds before trying again.'),
        findsOneWidget,
      );
      await tester.ensureVisible(_key('studio-mail-bulk-details'));
      await tester.tap(_key('studio-mail-bulk-details'));
      await _pump(tester);
      expect(
        find.descendant(
          of: _key('studio-mail-bulk-result-0'),
          matching: find.text('Wait at least 2 seconds before trying again.'),
        ),
        findsOneWidget,
      );
      expect(browser.bulkCommands, hasLength(1));
      expect(browser.reads, 0);
      expect(browser.requests, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );
  group('IMAP reconciled bulk scenarios', () {
    testWidgets('legacy action capability does not imply safe bulk identity', (
      tester,
    ) async {
      final browser = _Browser();
      await _show(tester, browser);
      expect(_mailList(tester).onBulkAction, isNull);
      expect(browser.reads, 0);
      expect(browser.changes, isEmpty);
    });

    for (final action in _flagActions) {
      testWidgets(
        '$action freezes reverse subset and keeps the opened reader',
        (tester) async {
          final headers = [
            _header(300, 'Opened message'),
            _header(200, 'Known selected', read: true, flagged: true),
            _header(100, 'Unknown selected')..flags = null,
          ];
          final browser = _TypedBulkBrowser()
            ..pages = (_, _, _) async =>
                StudioMailHeaderPage(messages: headers);
          await _show(tester, browser);
          _mailList(tester).onOpen('imap-message-91:300');
          await _pump(tester);
          expect(browser.reads, 1);
          final reader = tester.widget<MailMessageView>(
            find.byType(MailMessageView),
          );
          final selection = ['imap-message-91:100', 'imap-message-91:200'];
          _mailList(tester).onBulkAction!(action, selection);
          selection
            ..clear()
            ..add('imap-message-91:300');
          await _pump(tester);
          expect(
            browser.bulkCommands.map(
              (command) => (command.message as MailImapIdentity).uid,
            ),
            [100, 200],
          );
          expect(_mailList(tester).selectedId, 'imap-message-91:300');
          expect(
            tester
                .widget<MailMessageView>(find.byType(MailMessageView))
                .controller,
            same(reader.controller),
          );
          expect(browser.reads, 1);
          expect(browser.requests, hasLength(1));
          expect(browser.changes, [('read', 300, true)]);
          expect(_bulkStatus(tester).report.confirmedCount, 2);
          expect(_bulkStatus(tester).report.unattemptedCount, 0);
          final rows = _mailList(tester).items;
          expect(rows.first.isRead, isTrue);
          expect(rows.first.isFlagged, isFalse);
          if (action == MailBulkFlagAction.markRead ||
              action == MailBulkFlagAction.markUnread) {
            expect(rows.skip(1).map((row) => row.isRead), [
              action == MailBulkFlagAction.markRead,
              action == MailBulkFlagAction.markRead,
            ]);
            expect(rows.skip(1).map((row) => row.isFlagged), [true, null]);
          } else {
            expect(rows.skip(1).map((row) => row.isFlagged), [
              action == MailBulkFlagAction.flag,
              action == MailBulkFlagAction.flag,
            ]);
            expect(rows.skip(1).map((row) => row.isRead), [true, null]);
          }
        },
      );
    }

    testWidgets(
      'answered draft and deleted flags survive confirmed bulk edits',
      (tester) async {
        final unknown = _header(300, 'Unknown')..flags = null;
        final known = _header(200, 'Known', read: true)
          ..setFlag(mail.MessageFlags.answered, true)
          ..setFlag(mail.MessageFlags.draft, true)
          ..setFlag(mail.MessageFlags.deleted, true);
        final browser = _TypedBulkBrowser()
          ..pages = (_, _, _) async =>
              StudioMailHeaderPage(messages: [unknown, known]);
        await _show(tester, browser);
        _mailList(tester).onBulkAction!(MailBulkFlagAction.flag, [
          'imap-message-91:300',
          'imap-message-91:200',
        ]);
        await _pump(tester);
        _mailList(tester).onBulkAction!(MailBulkFlagAction.markUnread, [
          'imap-message-91:200',
        ]);
        await _pump(tester);
        _mailList(tester).onBulkAction!(MailBulkFlagAction.unflag, [
          'imap-message-91:300',
        ]);
        await _pump(tester);
        expect(_mailList(tester).items.map((row) => row.isRead), [null, false]);
        expect(_mailList(tester).items.map((row) => row.isFlagged), [
          false,
          true,
        ]);
        expect(known.isAnswered, isTrue);
        expect(known.hasFlag(mail.MessageFlags.draft), isTrue);
        expect(known.isDeleted, isTrue);
        expect(browser.reads, 0);
      },
    );

    testWidgets('a later selected UID change retires dispatch and projection', (
      tester,
    ) async {
      final headers = [
        _header(300, 'First selected'),
        _header(200, 'Later selected'),
      ];
      final gate = Completer<MailResult<MailUnit>>();
      final browser = _TypedBulkBrowser()
        ..pages = ((_, _, _) async => StudioMailHeaderPage(messages: headers))
        ..bulkAnswer = (_) => gate.future;
      await _show(tester, browser);
      _mailList(tester).onBulkAction!(MailBulkFlagAction.markRead, [
        'imap-message-91:300',
        'imap-message-91:200',
      ]);
      await tester.pump();
      headers[1].uid = 999;
      gate.complete(const MailSuccess(MailUnit.value));
      await _pump(tester);
      expect(browser.bulkCommands, hasLength(1));
      expect(
        (browser.bulkCommands.single.message as MailImapIdentity).uid,
        300,
      );
      expect(
        _mailList(tester).items.every((row) => row.isRead == false),
        isTrue,
      );
      expect(_mailList(tester).bulkActionsEnabled, isFalse);
      expect(_mailList(tester).busy, isFalse);
      expect(_bulkStatus(tester).report.confirmedCount, 1);
      expect(_bulkStatus(tester).report.unattemptedCount, 1);
      expect(find.text(_strings.mailWorkspaceRefreshRequired), findsOneWidget);
      expect(browser.reads, 0);
    });

    testWidgets('folder A to B to A rejects an old host callback', (
      tester,
    ) async {
      final browser = _TypedBulkBrowser();
      await _show(tester, browser);
      final old = _mailList(tester);
      await tester.tap(find.widgetWithText(ListTile, 'Archive'));
      await _pump(tester);
      await tester.tap(find.widgetWithText(ListTile, 'Inbox'));
      await _pump(tester);
      old.onBulkAction!(MailBulkFlagAction.flag, [old.items.first.id]);
      await _pump(tester);
      expect(browser.bulkCommands, isEmpty);
      expect(_mailList(tester).items.first.isFlagged, isFalse);
      expect(browser.reads, 0);
      final current = _mailList(tester);
      current.onBulkAction!(MailBulkFlagAction.flag, [current.items.first.id]);
      await _pump(tester);
      expect(browser.bulkCommands, hasLength(1));
      expect(_mailList(tester).items.first.isFlagged, isTrue);
    });

    testWidgets('reconnect rejects old callback despite overlapping row IDs', (
      tester,
    ) async {
      final first = _TypedBulkBrowser();
      final second = _TypedBulkBrowser();
      await _show(tester, first, reconnectBrowser: second);
      final old = _mailList(tester);
      await tester.tap(_button(_strings.disconnect));
      await _pump(tester);
      await tester.enterText(
        _field(_strings.password),
        'second-fixture-password',
      );
      await tester.ensureVisible(find.text(_strings.connect));
      await tester.tap(find.text(_strings.connect));
      await _pump(tester);
      final current = _mailList(tester);
      expect(current.items.first.id, old.items.first.id);
      old.onBulkAction!(MailBulkFlagAction.flag, [old.items.first.id]);
      await _pump(tester);
      expect(first.bulkCommands, isEmpty);
      expect(second.bulkCommands, isEmpty);
      expect(first.disposals, 1);
      current.onBulkAction!(MailBulkFlagAction.flag, [current.items.first.id]);
      await _pump(tester);
      expect(second.bulkCommands, hasLength(1));
      expect(_mailList(tester).items.first.isFlagged, isTrue);
      expect(first.reads, 0);
      expect(second.reads, 0);
    });

    testWidgets('disposed bulk callback cannot dispatch or change state', (
      tester,
    ) async {
      final browser = _TypedBulkBrowser();
      await _show(tester, browser);
      final stale = _mailList(tester).onBulkAction!;
      await tester.pumpWidget(const SizedBox.shrink());
      stale(MailBulkFlagAction.flag, ['imap-message-91:300']);
      await _pump(tester);
      expect(browser.bulkCommands, isEmpty);
      expect(browser.changes, isEmpty);
      expect(browser.reads, 0);
      expect(tester.takeException(), isNull);
    });

    // The peer's final 639ea75 revision added certified provider outcomes.
    // Exercise them through the accepted typed adapter, with no legacy writes.
    for (final problem in [
      MailProblemCode.permissionDenied,
      MailProblemCode.cancelled,
      MailProblemCode.staleOperation,
    ]) {
      testWidgets('explicit no-mutation $problem evidence stays definite', (
        tester,
      ) async {
        final stops = problem != MailProblemCode.permissionDenied;
        final refreshRequired = problem == MailProblemCode.staleOperation;
        final browser = _TypedBulkBrowser()
          ..pages = ((_, _, _) async => StudioMailHeaderPage(
            messages: [
              for (final uid in [300, 200, 100]) _header(uid, 'Message $uid'),
            ],
          ))
          ..bulkAnswer = (command) async =>
              (command.message as MailImapIdentity).uid == 300
              ? MailFailure(
                  MailProblem(problem, mutationMayHaveOccurred: false),
                )
              : const MailSuccess(MailUnit.value);
        await _show(tester, browser);
        _mailList(tester).onBulkAction!(MailBulkFlagAction.markRead, [
          'imap-message-91:300',
          'imap-message-91:200',
          'imap-message-91:100',
        ]);
        await _pump(tester);
        expect(browser.bulkCommands, hasLength(stops ? 1 : 3));
        expect(_mailList(tester).items.map((row) => row.isRead), [
          false,
          !stops,
          !stops,
        ]);
        expect(_mailList(tester).bulkEnabled, !refreshRequired);
        final report = _bulkStatus(tester).report;
        expect(report.confirmedCount, stops ? 0 : 2);
        expect(report.failedCount, 1);
        expect(report.uncertainCount, 0);
        expect(report.unattemptedCount, stops ? 2 : 0);
        expect(
          find.text(_strings.mailWorkspaceRefreshRequired),
          refreshRequired ? findsOneWidget : findsNothing,
        );
        expect(browser.changes, isEmpty);
        expect(browser.reads, 0);
        expect(browser.requests, hasLength(1));
        expect(_mailList(tester).busy, isFalse);
        expect(tester.takeException(), isNull);
      });
    }

    for (final mayHaveOccurred in <bool?>[null, true]) {
      testWidgets('uncertified $mayHaveOccurred failure remains uncertain', (
        tester,
      ) async {
        final browser = _TypedBulkBrowser()
          ..pages = ((_, _, _) async => StudioMailHeaderPage(
            messages: [
              for (final uid in [300, 200, 100]) _header(uid, 'Message $uid'),
            ],
          ))
          ..bulkAnswer = (_) async => MailFailure(
            MailProblem(
              MailProblemCode.permissionDenied,
              mutationMayHaveOccurred: mayHaveOccurred,
            ),
          );
        await _show(tester, browser);
        _mailList(tester).onBulkAction!(MailBulkFlagAction.flag, [
          'imap-message-91:300',
          'imap-message-91:200',
          'imap-message-91:100',
        ]);
        await _pump(tester);
        expect(browser.bulkCommands, hasLength(1));
        expect(
          _mailList(tester).items.every((row) => row.isFlagged == false),
          isTrue,
        );
        expect(_mailList(tester).bulkEnabled, isFalse);
        final report = _bulkStatus(tester).report;
        expect(report.confirmedCount, 0);
        expect(report.failedCount, 0);
        expect(report.uncertainCount, 1);
        expect(report.unattemptedCount, 2);
        expect(
          find.text(_strings.mailWorkspaceRefreshRequired),
          findsOneWidget,
        );
        expect(browser.changes, isEmpty);
        expect(browser.reads, 0);
        expect(browser.requests, hasLength(1));
      });
    }
  });
}

void _bulkWorkspaceTests() {
  group('IMAP foreground bulk flags', () {
    for (final action in _flagActions) {
      testWidgets('$action changes only the confirmed target flag', (
        tester,
      ) async {
        final browser = _TypedBulkBrowser()
          ..pages = (_, _, _) async => StudioMailHeaderPage(
            messages: [
              _header(300, 'First unknown')..flags = null,
              _header(200, 'Second unknown')..flags = null,
            ],
          );
        await _show(tester, browser);
        final list = _mailList(tester);
        list.onBulkAction!(action, list.items.map((item) => item.id).toList());
        await _pump(tester);
        final report = _bulkStatus(tester).report;
        expect(report.confirmedCount, 2);
        expect(report.failedCount, 0);
        expect(report.uncertainCount, 0);
        expect(report.unattemptedCount, 0);
        expect(
          browser.bulkCommands.map(
            (command) => (command.message as MailImapIdentity).uid,
          ),
          [300, 200],
        );
        for (final row in _mailList(tester).items) {
          if (action == MailBulkFlagAction.markRead ||
              action == MailBulkFlagAction.markUnread) {
            expect(row.isRead, action == MailBulkFlagAction.markRead);
            expect(row.isFlagged, isNull);
          } else {
            expect(row.isFlagged, action == MailBulkFlagAction.flag);
            expect(row.isRead, isNull);
          }
        }
        expect(browser.reads, 0);
        expect(browser.changes, isEmpty);
        expect(browser.requests, hasLength(1));
      });
    }

    testWidgets('mixed results stop uncertainty and require explicit refresh', (
      tester,
    ) async {
      final browser = _TypedBulkBrowser();
      browser.pages = (_, _, _) async => StudioMailHeaderPage(
        messages: [
          for (var uid = 1; uid <= 5; uid++) _header(uid, 'Message $uid'),
        ],
      );
      browser.bulkAnswer = (command) async {
        final uid = (command.message as MailImapIdentity).uid;
        if (uid == 2) {
          return const MailFailure(
            MailProblem(
              MailProblemCode.permissionDenied,
              mutationMayHaveOccurred: false,
            ),
          );
        }
        if (uid == 4) {
          return const MailFailure(
            MailProblem(
              MailProblemCode.conflict,
              mutationMayHaveOccurred: true,
            ),
          );
        }
        return const MailSuccess(MailUnit.value);
      };
      await _show(tester, browser);
      final list = _mailList(tester);
      list.onBulkAction!(
        MailBulkFlagAction.flag,
        list.items.map((item) => item.id).toList(),
      );
      await _pump(tester);
      final report = _bulkStatus(tester).report;
      expect(report.items.map((result) => result.outcome), [
        MailBulkFlagOutcome.confirmed,
        MailBulkFlagOutcome.failed,
        MailBulkFlagOutcome.confirmed,
        MailBulkFlagOutcome.uncertain,
        MailBulkFlagOutcome.unattempted,
      ]);
      expect(browser.bulkCommands, hasLength(4));
      expect(_mailList(tester).items.map((row) => row.isFlagged), [
        true,
        false,
        true,
        false,
        false,
      ]);
      expect(_mailList(tester).bulkActionsEnabled, isFalse);
      _mailList(tester).onBulkAction!(MailBulkFlagAction.unflag, [
        'imap-message-91:1',
      ]);
      await _pump(tester);
      expect(browser.bulkCommands, hasLength(4));
      await tester.tap(_button(_strings.refresh));
      await _pump(tester);
      expect(_mailList(tester).bulkActionsEnabled, isTrue);
      expect(_mailList(tester).bulkStatus, isNull);
      expect(browser.reads, 0);
    });

    testWidgets(
      'Stop waits for current confirmation and leaves the rest untouched',
      (tester) async {
        final gate = Completer<MailResult<MailUnit>>();
        final browser = _TypedBulkBrowser()..bulkAnswer = (_) => gate.future;
        await _show(tester, browser);
        final list = _mailList(tester);
        list.onBulkAction!(
          MailBulkFlagAction.flag,
          list.items.map((item) => item.id).toList(),
        );
        await tester.pump();
        expect(browser.bulkCommands, hasLength(1));
        _bulkStatus(tester).onStop!();
        gate.complete(const MailSuccess(MailUnit.value));
        await _pump(tester);
        final status = _bulkStatus(tester);
        expect(status.running, isFalse);
        expect(status.report.confirmedCount, 1);
        expect(status.report.unattemptedCount, 1);
        expect(status.report.stopReason, MailBulkFlagStopReason.cancelled);
        expect(status.report.requiresRefresh, isFalse);
        expect(browser.bulkCommands, hasLength(1));
        expect(_mailList(tester).busy, isFalse);
        expect(_mailList(tester).items.first.isFlagged, isTrue);
        expect(_mailList(tester).items.last.isFlagged, isFalse);
      },
    );

    testWidgets(
      'refresh invalidates saved callbacks even with repeated row IDs',
      (tester) async {
        final browser = _TypedBulkBrowser();
        await _show(tester, browser);
        await tester.enterText(_key('mail-list-search'), 'message');
        await _pump(tester);
        final old = _mailList(tester);
        await tester.tap(_button(_strings.refresh));
        await _pump(tester);
        expect(_mailList(tester).selectionScopeId, isNot(old.selectionScopeId));
        expect(_mailList(tester).scopeId, old.scopeId);
        expect(
          _mailList(tester).selectionRevision,
          isNot(old.selectionRevision),
        );
        expect(
          tester.widget<TextField>(_key('mail-list-search')).controller!.text,
          'message',
        );
        old.onBulkAction!(MailBulkFlagAction.flag, [old.items.first.id]);
        await _pump(tester);
        expect(browser.bulkCommands, isEmpty);
        final current = _mailList(tester);
        current.onBulkAction!(MailBulkFlagAction.flag, [
          current.items.first.id,
          'unknown-row',
        ]);
        current.onBulkAction!(MailBulkFlagAction.flag, [
          current.items.first.id,
          current.items.first.id,
        ]);
        await _pump(tester);
        expect(browser.bulkCommands, isEmpty);
        expect(browser.reads, 0);
      },
    );

    testWidgets(
      'mutable UIDVALIDITY retires the batch without wrong-scope flags',
      (tester) async {
        final gate = Completer<MailResult<MailUnit>>();
        final browser = _TypedBulkBrowser()..bulkAnswer = (_) => gate.future;
        await _show(tester, browser);
        final list = _mailList(tester);
        list.onBulkAction!(
          MailBulkFlagAction.flag,
          list.items.map((item) => item.id).toList(),
        );
        await tester.pump();
        browser.capturedMailbox!.uidValidity = 999;
        gate.complete(const MailSuccess(MailUnit.value));
        await _pump(tester);
        expect(browser.bulkCommands, hasLength(1));
        expect(
          (browser.bulkCommands.single.message as MailImapIdentity).uidValidity,
          91,
        );
        expect(
          _mailList(tester).items.every((row) => row.isFlagged == false),
          isTrue,
        );
        expect(_mailList(tester).bulkActionsEnabled, isFalse);
        expect(_mailList(tester).busy, isFalse);
        expect(_bulkStatus(tester).report.confirmedCount, 1);
        expect(_bulkStatus(tester).report.unattemptedCount, 1);
        expect(
          find.text(_strings.mailWorkspaceRefreshRequired),
          findsOneWidget,
        );
      },
    );

    testWidgets('old status callbacks cannot stop or hide a later batch', (
      tester,
    ) async {
      final firstGate = Completer<MailResult<MailUnit>>();
      final browser = _TypedBulkBrowser()..bulkAnswer = (_) => firstGate.future;
      await _show(tester, browser);
      var list = _mailList(tester);
      list.onBulkAction!(
        MailBulkFlagAction.flag,
        list.items.map((item) => item.id).toList(),
      );
      await tester.pump();
      final oldStop = _bulkStatus(tester).onStop!;
      firstGate.complete(const MailSuccess(MailUnit.value));
      await _pump(tester);
      final oldDismiss = _bulkStatus(tester).onDismiss!;
      final secondGate = Completer<MailResult<MailUnit>>();
      browser.bulkAnswer = (_) => secondGate.future;
      list = _mailList(tester);
      list.onBulkAction!(
        MailBulkFlagAction.unflag,
        list.items.map((item) => item.id).toList(),
      );
      await tester.pump();
      final currentStop = _bulkStatus(tester).onStop!;
      oldStop();
      oldDismiss();
      await tester.pump();
      expect(_bulkStatus(tester).running, isTrue);
      expect(_bulkStatus(tester).onStop, isNotNull);
      secondGate.complete(const MailSuccess(MailUnit.value));
      await _pump(tester);
      expect(browser.bulkCommands, hasLength(4));
      expect(_bulkStatus(tester).report.confirmedCount, 2);
      expect(_bulkStatus(tester).report.unattemptedCount, 0);
      await tester.pumpWidget(const SizedBox());
      expect(oldStop, returnsNormally);
      expect(oldDismiss, returnsNormally);
      expect(currentStop, returnsNormally);
      expect(tester.takeException(), isNull);
    });

    testWidgets('disconnect prevents later dispatch and late UI resurrection', (
      tester,
    ) async {
      final gate = Completer<MailResult<MailUnit>>();
      final browser = _TypedBulkBrowser()..bulkAnswer = (_) => gate.future;
      await _show(tester, browser);
      final list = _mailList(tester);
      list.onBulkAction!(
        MailBulkFlagAction.flag,
        list.items.map((item) => item.id).toList(),
      );
      await tester.pump();
      await tester.tap(_button(_strings.disconnect));
      await _pump(tester);
      gate.complete(const MailSuccess(MailUnit.value));
      await _pump(tester);
      expect(browser.bulkCommands, hasLength(1));
      expect(browser.disposals, 1);
      expect(find.byType(MailMessageList), findsNothing);
      expect(find.byType(StudioMailBulkStatus), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}

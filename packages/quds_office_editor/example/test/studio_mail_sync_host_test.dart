import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_ui/quds_mail_ui.dart';
import 'package:quds_office_studio/studio_mail_cached_mail.dart';
import 'package:quds_office_studio/studio_mail_cached_search_strings.dart';
import 'package:quds_office_studio/studio_mail_cloud.dart';
import 'package:quds_office_studio/studio_mail_draft.dart';
import 'package:quds_office_studio/studio_mail_draft_store.dart';
import 'package:quds_office_studio/studio_mail_draft_store_native.dart';
import 'package:quds_office_studio/studio_mail_ews.dart';
import 'package:quds_office_studio/studio_mail_mailbox_store.dart';
import 'package:quds_office_studio/studio_mail_sync_dialog.dart';
import 'package:quds_office_studio/studio_mail_sync_strings.dart';
import 'package:quds_office_studio/studio_strings.dart';

import 'support/mail_local_accounts.dart';
import 'support/mail_outbox_store.dart' show awaitOutboxOperation;

const _strings = StudioStrings(StudioLanguage.en);

T _value<T>(MailResult<T> result) {
  expect(result, isA<MailSuccess<T>>());
  return (result as MailSuccess<T>).value;
}

/// The provider seam is fake; host routing, cursor coordination, account IDs,
/// repository observers and SQLite persistence below are production code.
final class _Provider extends Fake
    implements MailEwsProvider, MailCloudProvider, MailCloudInboxResolver {
  _Provider(this.originalAccount, this.kind);
  final MailAccountId originalAccount;
  final MailProviderKind kind;
  MailAccountId? accountOverride;
  final cursors = <MailCursor?>[];
  int headerReads = 0;
  int bodyReads = 0;
  int browseCount = 0;
  bool historyOnly = false;
  String historyFolder = 'inbox';
  String inboxLabel = 'Inbox';
  int inboxResolutions = 0;
  MailProblem? headerProblem;
  Completer<void>? bodyGate;
  MailOperationLease? bodyLease;
  bool serveBodies = false;
  int disposals = 0;
  MailOperationLease? syncLease;
  Completer<MailResult<MailSyncPage>>? syncGate;

  @override
  MailAccountId get account => accountOverride ?? originalAccount;

  MailMailboxId get inbox => MailMailboxId('inbox', account: originalAccount);

  MailHeaderRecord header(int number) => MailHeaderRecord(
    id: MailMessageId('provider-message-$number'),
    remote: MailOpaqueIdentity(
      account: originalAccount,
      provider: kind,
      value: 'remote-message-$number',
    ),
    envelope: MailEnvelope(
      subject: 'Synchronized message $number',
      sentAt: historyOnly
          ? DateTime.now().subtract(Duration(days: number == 2 ? 60 : 1))
          : null,
    ),
    flags: const MailMessageFlags(isRead: true),
  );

  MailSyncPage page(
    String cursor, {
    required int number,
    bool more = false,
    MailMailboxId? target,
  }) {
    final mailbox = target ?? inbox;
    return MailSyncPage(
      mailbox: mailbox,
      upserts: [header(number)],
      tombstones: const [],
      next: MailCursor(mailbox: mailbox, value: cursor),
      hasMore: more,
    );
  }

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async => MailSuccess(
    MailCapabilities(const [MailCapability.mail, MailCapability.folders]),
  );

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async => MailSuccess([
    MailMailbox(id: inbox, displayName: inboxLabel),
    if (historyFolder != inbox.value)
      MailMailbox(
        id: MailMailboxId(historyFolder, account: originalAccount),
        displayName: 'Archive',
      ),
  ]);

  @override
  Future<MailResult<MailMailboxId?>> resolveInbox(
    MailOperationLease lease,
  ) async {
    inboxResolutions++;
    return MailSuccess(inbox);
  }

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async {
    headerReads++;
    if (headerProblem case final problem?) return MailFailure(problem);
    // Foreground browsing deliberately sees an empty window. The sync result
    // must come from authoritative persisted memberships, not this cache.
    return MailSuccess(
      MailHeaderPage(
        messages: [
          for (var index = 1; index <= browseCount; index++) header(index),
        ],
      ),
    );
  }

  @override
  Future<MailResult<MailSyncPage>> pullChanges(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async {
    if (historyOnly) {
      if (mailbox.value != historyFolder ||
          mailbox.account != originalAccount ||
          lease.account != originalAccount ||
          limit > 24) {
        throw StateError('History request exceeded its fixture scope.');
      }
      cursors.add(cursor);
      syncLease = lease;
      if (syncGate case final gate?) return gate.future;
      return MailSuccess(switch (cursor?.value) {
        null => page('page-1', number: 2, more: true, target: mailbox),
        'page-1' => page('page-2', number: 3, target: mailbox),
        _ => throw StateError('Unexpected fixture history cursor.'),
      });
    }
    expect(mailbox, inbox);
    expect(lease.account, originalAccount);
    expect(limit, inInclusiveRange(1, 1000));
    cursors.add(cursor);
    syncLease = lease;
    if (syncGate case final gate?) return gate.future;
    return MailSuccess(switch (cursor?.value) {
      null => page('page-1', number: 1, more: true),
      'page-1' => page('page-2', number: 2),
      'page-2' => page('page-3', number: 3),
      _ => throw StateError('Unexpected fixture sync cursor.'),
    });
  }

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async {
    bodyReads++;
    bodyLease = lease;
    if (bodyGate case final gate?) await gate.future;
    if (serveBodies) {
      lease.checkCurrent();
      if (identity.account != account || lease.account != account) {
        throw StateError('A fixture body request used a different account.');
      }
      final number = int.parse(
        (identity as MailOpaqueIdentity).value.split('-').last,
      );
      final source = header(number);
      return MailSuccess(
        MailMessage(
          raw: MailBytes(utf8.encode('Original $number\r\n\r\nRetained body')),
          envelope: source.envelope,
          localId: source.id,
          remoteIdentity: source.remote,
          body: MailBody(
            plainText: 'Downloaded offline body $number',
            html: '<p>Downloaded HTML $number</p>',
            htmlPartPath: '2',
            rtfHtml: '<p>Downloaded RTF $number</p>',
            rtfPartPath: '3',
          ),
          attachments: [
            MailAttachment(
              partPath: '2',
              mediaType: 'application/octet-stream',
              displayName: 'retained.bin',
              content: MailBytes(Uint8List.fromList([0, 128, 255, number])),
            ),
          ],
        ),
      );
    }
    return const MailFailure(MailProblem(MailProblemCode.unavailable));
  }

  @override
  void dispose() => disposals++;
}

final class _Tokens extends Fake implements MailCloudTokenSource {
  @override
  void dispose() {}
}

/// Observe actual owner close without racing the host's pending read drain.
final class _Owner
    implements StudioMailDraftStore, StudioMailMailboxStoreOwner {
  _Owner(this.delegate);
  final SqliteStudioMailDraftStore delegate;
  final _closed = Completer<void>();
  bool closed = false;
  Future<void> get whenClosed => _closed.future;

  @override
  StudioMailMailboxStore get mailboxStore => delegate.mailboxStore;
  StudioMailSyncStore get syncStore => mailboxStore as StudioMailSyncStore;
  @override
  Future<StudioMailStoredDraft?> load() => delegate.load();
  @override
  Future<void> save(
    StudioMailDraft draft, {
    required bool submissionUncertain,
  }) => delegate.save(draft, submissionUncertain: submissionUncertain);
  @override
  Future<void> saveRejectedDraft(
    StudioMailDraft draft, {
    required bool wasPreviouslyUncertain,
  }) => delegate.saveRejectedDraft(
    draft,
    wasPreviouslyUncertain: wasPreviouslyUncertain,
  );
  @override
  Future<void> clear() => delegate.clear();
  @override
  Future<void> close() {
    if (!_closed.isCompleted) {
      _closed.complete(() async {
        await delegate.close();
        closed = true;
      }());
    }
    return whenClosed;
  }
}

final class _Harness {
  _Harness(this.kind, this.directory);
  final MailProviderKind kind;
  final Directory directory;
  final providers = <_Provider>[];
  _Provider? offlineProvider;
  MailCloudTokenSource? offlineTokens;
  bool automaticBodies = false;
  bool durableDownloads = false;
  bool history = false;
  String historyFolder = 'inbox';
  final owners = <_Owner>[];
  final identities = <StudioMailDraftAccount>[];
  final localAccounts = MemoryMailLocalAccounts();
  int authorizations = 0;

  Future<StudioMailDraftStore> open(StudioMailDraftAccount identity) async {
    identities.add(identity);
    final store = await openStudioMailDraftStore(
      identity,
      appDirectory: directory,
    );
    final owner = _Owner(store as SqliteStudioMailDraftStore);
    if (history && owners.isEmpty) {
      final folders = owner.mailboxStore as StudioMailFolderOfflineStore;
      await folders.saveFolderOfflineSettings(
        const MailCachePolicy(maxMessages: 50, maxBytes: 16 * 1024 * 1024),
        MailMailboxId(historyFolder, account: identity.account),
        MailFolderOfflinePolicy.days30,
      );
    }
    owners.add(owner);
    return owner;
  }

  _Provider create(MailAccountId account) {
    final provider = _Provider(account, kind);
    if (automaticBodies) {
      provider
        ..browseCount = history ? 1 : 15
        ..historyOnly = history
        ..historyFolder = historyFolder
        ..serveBodies = true;
      if (kind == MailProviderKind.graph) {
        provider.inboxLabel = 'Boîte de réception';
      }
    }
    providers.add(provider);
    return provider;
  }

  Widget dialog() => kind == MailProviderKind.ews
      ? StudioMailEwsDialog(
          strings: _strings,
          draftStoreFactory: open,
          localAccountStore: localAccounts,
          providerFactory: (configuration, credentials) =>
              create(configuration.account),
        )
      : StudioMailCloudDialog(
          strings: _strings,
          service: kind == MailProviderKind.gmail
              ? MailCloudService.gmail
              : MailCloudService.microsoft365,
          draftStoreFactory: open,
          localAccountStore: localAccounts,
          initialClientId: 'sync-host-client',
          openBrowser: (_) async => true,
          offlineProviderFactory: automaticBodies || durableDownloads
              ? ({required configuration, required tokenSource, log}) {
                  offlineTokens = tokenSource;
                  return offlineProvider =
                      _Provider(configuration.account, kind)
                        ..bodyGate = history ? null : Completer<void>()
                        ..historyOnly = history
                        ..historyFolder = historyFolder
                        ..serveBodies = true;
                }
              : null,
          authorizer:
              ({
                required configuration,
                required account,
                required openBrowser,
                required lease,
                log,
              }) async {
                authorizations++;
                expect(lease.account, account);
                return MailSuccess(_Tokens());
              },
          providerFactory:
              ({required configuration, required tokenSource, log}) =>
                  create(configuration.account),
        );
}

Finder _key(String name) => find.byKey(ValueKey(name));

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  final elapsed = Stopwatch()..start();
  // The host opens real SQLite owners in separate isolates. Give those
  // workers time to run on development machines busy with a native build.
  while (!ready() && elapsed.elapsed < const Duration(seconds: 45)) {
    await tester.pump(const Duration(milliseconds: 10));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(ready(), isTrue, reason: 'The real sync host operation must settle.');
  await tester.pump(const Duration(milliseconds: 350));
}

bool _buttonReady(WidgetTester tester, String key) {
  final finder = _key(key);
  if (finder.evaluate().isEmpty) return false;
  final button = tester.widget(finder);
  return switch (button) {
    IconButton() => button.onPressed != null,
    ButtonStyleButton() => button.onPressed != null,
    _ => false,
  };
}

Future<_Harness> _fixture(WidgetTester tester, MailProviderKind kind) async {
  final directory = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('mail-sync-host-'),
  ))!;
  final harness = _Harness(kind, directory);
  SharedPreferences.setMockInitialValues({});
  tester.view
    ..physicalSize = const Size(1440, 1000)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(() async {
    final bodyGate = harness.offlineProvider?.bodyGate;
    if (bodyGate != null && !bodyGate.isCompleted) bodyGate.complete();
    for (final provider in [...harness.providers, ?harness.offlineProvider]) {
      final gate = provider.syncGate;
      if (gate != null && !gate.isCompleted) {
        gate.complete(
          const MailFailure(MailProblem(MailProblemCode.cancelled)),
        );
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    for (final owner in harness.owners.reversed) {
      await awaitOutboxOperation(tester, owner.whenClosed);
    }
    await tester.runAsync(() => directory.delete(recursive: true));
  });
  return harness;
}

Future<void> _showHost(WidgetTester tester, _Harness harness) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => harness.dialog(),
            ),
            child: const Text('Open sync host'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open sync host'));
  await tester.pumpAndSettle();
  if (harness.kind == MailProviderKind.ews) {
    await tester.enterText(
      _key('ews-endpoint'),
      'https://mail.example.test/EWS/Exchange.asmx',
    );
    await tester.enterText(_key('ews-mailbox'), 'reader@example.test');
    await tester.enterText(_key('ews-login'), r'EXAMPLE\reader');
    await tester.enterText(_key('ews-password'), 'session-only-password');
    await tester.ensureVisible(_key('ews-connect'));
    await tester.tap(_key('ews-connect'));
  } else {
    await tester.enterText(_key('cloud-mailbox'), 'reader@example.test');
    await tester.ensureVisible(_key('cloud-connect'));
    await tester.pumpAndSettle();
    await tester.tap(_key('cloud-connect'));
  }
  await _until(tester, () => _buttonReady(tester, 'studio-mail-open-sync'));
}

Future<void> _openSync(WidgetTester tester) async {
  await tester.tap(_key('studio-mail-open-sync'));
  await _until(tester, () => _buttonReady(tester, 'studio-mail-sync-start'));
}

Future<void> _startSync(WidgetTester tester) async {
  await tester.tap(_key('studio-mail-sync-start'));
  await _until(
    tester,
    () =>
        _key('studio-mail-sync-result').evaluate().isNotEmpty &&
        _buttonReady(tester, 'studio-mail-sync-start'),
  );
}

Future<void> _closeSync(WidgetTester tester) async {
  await tester.tap(_key('studio-mail-sync-close'));
  await _until(
    tester,
    () => find.byType(StudioMailSyncDialog).evaluate().isEmpty,
  );
}

Future<void> _disconnect(WidgetTester tester, _Harness harness) async {
  await tester.tap(find.byTooltip(_strings.disconnect));
  await _until(tester, () => harness.owners.every((owner) => owner.closed));
}

Future<MailMailboxSyncSnapshot?> _readSync(
  WidgetTester tester,
  _Harness harness,
) async => _value(
  await awaitOutboxOperation(
    tester,
    harness.owners.last.syncStore.loadSyncMailbox(
      MailMailboxId(
        harness.historyFolder,
        account: harness.providers.last.originalAccount,
      ),
    ),
  ),
);

MailMessageList _syncList(WidgetTester tester) =>
    tester.widget<MailMessageList>(
      find.descendant(
        of: find.byType(StudioMailSyncDialog),
        matching: find.byType(MailMessageList),
      ),
    );

void main() {
  testWidgets(
    'offline history resumes an unopened folder after reconnect and applies the age rule',
    (tester) async {
      final harness = await _fixture(tester, MailProviderKind.gmail);
      harness
        ..automaticBodies = true
        ..history = true
        ..historyFolder = 'archive';

      Future<void> checkNow() async {
        await _until(
          tester,
          () => _buttonReady(tester, 'studio-mail-account-settings'),
        );
        await tester.tap(_key('studio-mail-account-settings'));
        await _until(
          tester,
          () => find.text('Check now').evaluate().isNotEmpty,
        );
        await tester.tap(find.text('Check now'));
      }

      Future<MailMailboxSyncSnapshot> saved(int expected) async {
        final elapsed = Stopwatch()..start();
        MailMailboxSyncSnapshot? snapshot;
        while (elapsed.elapsed < const Duration(seconds: 45)) {
          snapshot = await _readSync(tester, harness);
          if (snapshot?.headerCount == expected) return snapshot!;
          await tester.pump(const Duration(milliseconds: 25));
        }
        throw StateError('The fixture did not save its history page.');
      }

      await _showHost(tester, harness);
      await _until(
        tester,
        () => harness.offlineProvider?.bodyLease?.isCurrent == false,
      );
      final first = harness.offlineProvider!;
      await checkNow();
      final initial = await saved(1);
      expect(initial.headers.single.envelope.subject, 'Synchronized message 2');
      expect(first.cursors.single, isNull);
      expect(
        first.bodyReads,
        1,
        reason: 'Only the initially visible recent message was downloaded.',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await awaitOutboxOperation(tester, harness.owners.single.whenClosed);
      expect(first.disposals, 1);

      await _showHost(tester, harness);
      await checkNow();
      final complete = await saved(2);
      final next = harness.offlineProvider!;
      await _until(
        tester,
        () => next.bodyReads == 1 && next.bodyLease?.isCurrent == false,
      );
      expect(next.cursors.single?.value, 'page-1');
      expect(harness.providers.last.cursors, isEmpty);
      final recent = complete.headers.singleWhere(
        (header) => header.envelope.subject == 'Synchronized message 3',
      );
      final expired = complete.headers.singleWhere(
        (header) => header.envelope.subject == 'Synchronized message 2',
      );
      final cache = harness.owners.last.mailboxStore;
      final retained = await awaitOutboxOperation(
        tester,
        cache.loadMessage(recent),
      );
      expect(retained?.body.plainText, 'Downloaded offline body 3');
      expect(
        await awaitOutboxOperation(tester, cache.loadMessage(expired)),
        isNull,
      );
      expect(
        tester.widget<MailMessageList>(find.byType(MailMessageList)).items,
        hasLength(1),
      );

      final gate = Completer<MailResult<MailSyncPage>>();
      next.syncGate = gate;
      await checkNow();
      await _until(tester, () => next.cursors.length == 2);
      final lateLease = next.syncLease!;
      expect(lateLease.isCurrent, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(lateLease.isCurrent, isFalse);
      gate.complete(
        MailSuccess(
          next.page(
            'page-3',
            number: 4,
            target: MailMailboxId('archive', account: next.account),
          ),
        ),
      );
      await awaitOutboxOperation(tester, harness.owners.last.whenClosed);
      final reopened = await awaitOutboxOperation(
        tester,
        harness.open(harness.identities.last),
      );
      final afterCancellation = await _readSync(tester, harness);
      expect(afterCancellation?.headerCount, 2);
      await awaitOutboxOperation(tester, reopened.close());
    },
  );

  for (final kind in [MailProviderKind.gmail, MailProviderKind.graph]) {
    testWidgets(
      '${kind.name} automatic retention saves the list over a separate connection in one pass',
      (tester) async {
        final harness = await _fixture(tester, kind);
        harness.automaticBodies = true;
        await _showHost(tester, harness);
        await _until(tester, () => harness.offlineProvider?.bodyReads == 1);
        final foreground = harness.providers.single;
        final offline = harness.offlineProvider!;
        final firstLease = offline.bodyLease!;
        expect(foreground.bodyReads, 0);
        expect(offline.account, foreground.account);
        expect(
          foreground.inboxResolutions,
          kind == MailProviderKind.graph ? 1 : 0,
        );

        await _until(
          tester,
          () => _buttonReady(tester, 'studio-mail-account-settings'),
        );
        void openBody(int number) {
          final list = tester.widget<MailMessageList>(
            find.byType(MailMessageList),
          );
          list.onOpen(
            list.items
                .singleWhere(
                  (item) => item.subject == 'Synchronized message $number',
                )
                .id,
          );
        }

        openBody(15);
        await _until(
          tester,
          () =>
              find.byType(MailMessageView).evaluate().isNotEmpty ||
              _key('studio-mail-dismiss-message').evaluate().isNotEmpty,
        );
        expect(
          find.byType(MailMessageView),
          findsOneWidget,
          reason:
              'Opening a message must work while the offline request is held.',
        );
        expect(foreground.bodyReads, 1);
        expect(firstLease.isCurrent, isTrue);
        offline.bodyGate!.complete();
        await _until(
          tester,
          () =>
              offline.bodyReads == 14 && offline.bodyLease?.isCurrent == false,
        );

        await tester.tap(_key('studio-mail-account-settings'));
        await _until(
          tester,
          () => find.text('Check now').evaluate().isNotEmpty,
        );
        expect(
          tester.widget<Text>(_key('studio-mail-last-inbox-check')).data,
          startsWith('Last checked '),
        );
        await tester.tap(find.text('Check now'));
        await _until(tester, () => foreground.headerReads == 2);
        expect(offline.bodyReads, 14, reason: 'Saved bodies stay saved.');
        expect(foreground.bodyReads, 1);
        expect(find.byType(MailMessageView), findsOneWidget);

        openBody(14);
        await _until(
          tester,
          () => tester
              .widgetList<MailMessageView>(find.byType(MailMessageView))
              .any(
                (view) =>
                    view.controller.result.message?.body.plainText ==
                    'Downloaded offline body 14',
              ),
        );
        expect(foreground.bodyReads, 1);
        final currentReader = tester
            .widget<MailMessageView>(find.byType(MailMessageView))
            .controller;

        foreground.headerProblem = const MailProblem(
          MailProblemCode.providerFailure,
          retryAfter: Duration(minutes: 5),
        );
        await _until(
          tester,
          () => _buttonReady(tester, 'studio-mail-account-settings'),
        );
        await tester.tap(_key('studio-mail-account-settings'));
        await _until(
          tester,
          () => find.text('Check now').evaluate().isNotEmpty,
        );
        await tester.tap(find.text('Check now'));
        await _until(
          tester,
          () => tester
              .widgetList<IconButton>(_key('studio-mail-account-settings'))
              .any(
                (button) =>
                    button.tooltip?.contains('Inbox check failed') == true,
              ),
        );
        expect(
          tester
              .widget<IconButton>(_key('studio-mail-account-settings'))
              .tooltip,
          allOf(contains('Last checked'), contains('Retry after')),
        );
        expect(
          tester
              .widget<MailMessageView>(find.byType(MailMessageView))
              .controller,
          same(currentReader),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(offline.disposals, 1);
        expect(foreground.disposals, 1);
        final stale = await harness.offlineTokens!.accessToken(firstLease);
        expect(stale, isA<MailFailure<MailCloudAccessToken>>());
      },
    );
  }

  for (final kind in [MailProviderKind.ews, MailProviderKind.gmail]) {
    testWidgets(
      'connected ${kind.name} opens a cached body through indexed search',
      (tester) async {
        final harness = await _fixture(tester, kind);
        await _showHost(tester, harness);
        await _openSync(tester);
        await _startSync(tester);
        final snapshot = (await _readSync(tester, harness))!;
        final header = snapshot.headers.first;
        final owner = harness.owners.single;
        final lifetime = MailAccountSession(owner.mailboxStore.account);
        addTearDown(lifetime.dispose);
        await awaitOutboxOperation(
          tester,
          owner.mailboxStore.cacheMessage(
            header,
            MailMessage(
              raw: MailBytes(Uint8List.fromList([0, 1, 2])),
              envelope: header.envelope,
              localId: header.id,
              remoteIdentity: header.remote,
              body: MailBody(plainText: 'Rare indexed atlas'),
            ),
            lease: lifetime.begin(),
          ),
        );
        await _closeSync(tester);

        final provider = harness.providers.single;
        final headerReads = provider.headerReads;
        await tester.tap(_key('studio-mail-open-indexed-search'));
        await _until(
          tester,
          () => _key('studio-mail-indexed-query').evaluate().isNotEmpty,
        );
        await tester.enterText(
          _key('studio-mail-indexed-query'),
          'indexed atlas',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        final result = find.byKey(
          ValueKey(('studio-mail-indexed-hit', header.id.value)),
        );
        await _until(tester, () => result.evaluate().isNotEmpty);
        expect(
          find.text(
            _strings.mailIndexedCoverage(
              1,
              snapshot.headerCount,
              snapshot.headerCount,
              1,
            ),
          ),
          findsOneWidget,
        );
        await tester.tap(result);
        await _until(
          tester,
          () => find.byType(MailMessageView).evaluate().isNotEmpty,
        );
        final reader = tester.widget<MailMessageView>(
          find.byType(MailMessageView),
        );
        expect(
          reader.controller.result.message?.body.plainText,
          'Rare indexed atlas',
        );
        expect(
          reader.controller.presentation.text,
          contains('Rare indexed atlas'),
        );
        expect(provider.headerReads, headerReads);
        expect(provider.bodyReads, 0);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _until(
          tester,
          () => _key('studio-mail-indexed-query').evaluate().isEmpty,
        );

        await tester.enterText(_key('mail-list-search'), 'indexed atlas');
        await tester.pump();
        expect(result, findsNothing);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await _until(tester, () => result.evaluate().isNotEmpty);
        expect(
          tester
              .widget<DropdownButton<bool>>(_key('studio-mail-indexed-scope'))
              .value,
          isTrue,
        );
        expect(provider.headerReads, headerReads);
        expect(provider.bodyReads, 0);
      },
    );
  }

  testWidgets('a queued cloud download continues after closing Offline Mail', (
    tester,
  ) async {
    final harness = await _fixture(tester, MailProviderKind.gmail);
    harness.durableDownloads = true;
    await _showHost(tester, harness);
    await _openSync(tester);
    await _startSync(tester);
    await _until(
      tester,
      () => _buttonReady(tester, 'studio-mail-download-page'),
    );
    await tester.tap(_key('studio-mail-download-page'));
    await _until(tester, () => harness.offlineProvider?.bodyReads == 1);
    final background = harness.offlineProvider!;
    final store =
        harness.owners.single.mailboxStore as StudioMailOfflineDownloadStore;
    final queued = (await awaitOutboxOperation(
      tester,
      store.readOfflineDownload(),
    ))!;
    expect(queued.messages, isNotEmpty);
    await _closeSync(tester);
    final liveStatus = _key('studio-mail-live-offline-status');
    expect(liveStatus, findsOneWidget);
    expect(
      find.descendant(
        of: liveStatus,
        matching: find.text(
          _strings.mailOfflineProgress('0', '${queued.messages.length}'),
        ),
      ),
      findsOneWidget,
    );
    expect(background.bodyLease?.isCurrent, isTrue);
    expect(harness.providers.single.bodyReads, 0);
    background.bodyGate!.complete();
    await _until(tester, () => background.disposals == 1);
    final snapshot = (await _readSync(tester, harness))!;
    await _until(
      tester,
      () => find
          .descendant(
            of: liveStatus,
            matching: find.text(
              _strings.mailOfflineProgress(
                '${queued.messages.length}',
                '${snapshot.headerCount}',
              ),
            ),
          )
          .evaluate()
          .isNotEmpty,
    );
    await _openSync(tester);
    expect(find.text(_strings.mailDownloadFinished), findsOneWidget);
    expect(background.bodyReads, queued.messages.length);
    final pending = await awaitOutboxOperation(
      tester,
      store.readOfflineDownload(),
    );
    expect(pending, isNull);
    for (final id in queued.messages) {
      final header = snapshot.headers.singleWhere((value) => value.id == id);
      final retained = await awaitOutboxOperation(
        tester,
        store.loadMessage(header),
      );
      expect(retained?.body.plainText, isNotEmpty);
    }
  });

  for (final kind in [
    MailProviderKind.ews,
    MailProviderKind.gmail,
    MailProviderKind.graph,
  ]) {
    testWidgets(
      '${kind.name} host downloads synchronized bodies explicitly and reopens them offline',
      (tester) async {
        final harness = await _fixture(tester, kind);
        await _showHost(tester, harness);
        final provider = harness.providers.single;
        final identity = harness.identities.single;
        await _openSync(tester);
        await _startSync(tester);
        final before = (await _readSync(tester, harness))!;
        final selected = _syncList(tester).items.first;
        _syncList(tester).onOpen(selected.id);
        await _until(
          tester,
          () => _key('studio-mail-download-message').evaluate().isNotEmpty,
        );
        expect(provider.bodyReads, 0);
        provider.serveBodies = true;
        await tester.tap(_key('studio-mail-download-page'));
        await _until(
          tester,
          () =>
              _key('studio-mail-download-result').evaluate().isNotEmpty &&
              _buttonReady(tester, 'studio-mail-download-page'),
        );
        expect(provider.bodyReads, 2);
        expect(find.text(_strings.mailDownloadFinished), findsOneWidget);
        expect(find.byType(MailMessageView), findsOneWidget);
        await _until(
          tester,
          () => find
              .text(_strings.mailSyncOfflineCoverage(2, 2))
              .evaluate()
              .isNotEmpty,
        );
        final after = (await _readSync(tester, harness))!;
        expect(after.revision, before.revision);
        expect(after.headerCount, before.headerCount);
        await tester.tap(_key('studio-mail-download-page'));
        await _until(
          tester,
          () => find
              .text(_strings.mailDownloadProgress(0, 2, 0))
              .evaluate()
              .isNotEmpty,
        );
        expect(
          provider.bodyReads,
          2,
          reason: 'Already retained messages must not be fetched again.',
        );
        await _closeSync(tester);
        await _disconnect(tester, harness);

        // Reopen with no provider or credential source. Only the owned local
        // repository and production sync dialog/reader are involved.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        final owner = await awaitOutboxOperation(
          tester,
          harness.open(identity),
        );
        addTearDown(() async {
          await awaitOutboxOperation(tester, owner.close());
        });
        final cache = (owner as StudioMailMailboxStoreOwner).mailboxStore;
        final sync = cache as StudioMailSyncStore;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => StudioMailSyncDialog(
                      strings: _strings,
                      mailboxStore: cache,
                      syncStore: sync,
                      isCurrent: () => true,
                    ),
                  ),
                  child: const Text('Open downloaded mail'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open downloaded mail'));
        await _until(
          tester,
          () => _key('studio-mail-sync-checkpoint').evaluate().isNotEmpty,
        );
        expect(_key('studio-mail-download-page'), findsNothing);
        final offline = _syncList(tester).items.first;
        _syncList(tester).onOpen(offline.id);
        await _until(
          tester,
          () => find.byType(MailMessageView).evaluate().isNotEmpty,
        );
        final reader = tester
            .widget<MailMessageView>(find.byType(MailMessageView))
            .controller;
        expect(
          reader.result.message!.body.plainText,
          startsWith('Downloaded offline body'),
        );
        expect(
          reader.result.message!.body.rtfHtml,
          startsWith('<p>Downloaded RTF'),
        );
        expect(
          reader.availableContentModes,
          contains(MailReaderContentMode.rtf),
        );
        expect(
          reader.result.message!.attachments.single.content.copyBytes().take(3),
          [0, 128, 255],
        );
        expect(harness.providers, hasLength(1));
        expect(provider.bodyReads, 2);
        await _closeSync(tester);
        await awaitOutboxOperation(tester, owner.close());
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '${kind.name} host sync persists, resumes after reconnect and opens offline without a provider',
      (tester) async {
        final harness = await _fixture(tester, kind);
        await _showHost(tester, harness);
        final firstProvider = harness.providers.single;
        final identity = harness.identities.single;
        expect(firstProvider.account, identity.account);
        expect(firstProvider.cursors, isEmpty);
        await _openSync(tester);
        expect(
          firstProvider.cursors,
          isEmpty,
          reason: 'Opening sync must not contact the provider.',
        );
        expect(find.text(_strings.mailSyncNotStarted), findsOneWidget);
        await _startSync(tester);
        expect(firstProvider.cursors.map((cursor) => cursor?.value), [
          null,
          'page-1',
        ]);
        expect(find.text(_strings.mailSyncFinished), findsOneWidget);
        final first = (await _readSync(tester, harness))!;
        expect(first.revision, 2);
        expect(first.headerCount, 2);
        expect(first.hasMore, isFalse);
        expect(
          first.headers.map((header) => header.envelope.subject),
          unorderedEquals(['Synchronized message 1', 'Synchronized message 2']),
        );
        expect(
          first.headers.every(
            (header) =>
                header.id ==
                studioMailCachedHeader(
                  firstProvider.header(
                    header.envelope.subject.endsWith('1') ? 1 : 2,
                  ),
                ).id,
          ),
          isTrue,
        );
        expect(firstProvider.bodyReads, 0);
        await _closeSync(tester);
        await _disconnect(tester, harness);

        await _showHost(tester, harness);
        expect(harness.providers, hasLength(2));
        expect(harness.identities.last.account, identity.account);
        expect(harness.providers.last.account, firstProvider.account);
        await _openSync(tester);
        expect(find.text(_strings.mailSyncComplete), findsOneWidget);
        expect(harness.providers.last.cursors, isEmpty);
        await _startSync(tester);
        expect(harness.providers.last.cursors.single!.value, 'page-2');
        final resumed = (await _readSync(tester, harness))!;
        expect(resumed.revision, 3);
        expect(resumed.headerCount, 3);
        expect(resumed.hasMore, isFalse);
        await _closeSync(tester);
        // Remove every foreground browse window to prove the offline sync
        // catalog does not accidentally depend on that separate feature.
        await awaitOutboxOperation(
          tester,
          harness.owners.last.mailboxStore.clearCache(),
        );
        expect(
          await awaitOutboxOperation(
            tester,
            harness.owners.last.mailboxStore.listViews(),
          ),
          isEmpty,
        );
        await _disconnect(tester, harness);
        final providerCount = harness.providers.length;
        final authorizations = harness.authorizations;
        final headerReads = harness.providers
            .map((provider) => provider.headerReads)
            .toList();

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => StudioMailCachedMailDialog(
                      strings: _strings,
                      identity: identity,
                      isCurrent: () => true,
                      draftStoreFactory: harness.open,
                    ),
                  ),
                  child: const Text('Open saved mail'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open saved mail'));
        await _until(
          tester,
          () => _buttonReady(tester, 'studio-mail-open-sync'),
        );
        await tester.tap(_key('studio-mail-open-sync'));
        await _until(
          tester,
          () => _key('studio-mail-sync-checkpoint').evaluate().isNotEmpty,
        );
        expect(find.text(_strings.mailSyncOffline), findsOneWidget);
        expect(_key('studio-mail-sync-start'), findsNothing);
        expect(_syncList(tester).items, hasLength(3));
        expect(
          tester
              .widget<DropdownButton<MailMailboxId>>(
                _key('studio-mail-sync-folders'),
              )
              .items,
          hasLength(1),
        );
        expect(harness.providers, hasLength(providerCount));
        expect(harness.authorizations, authorizations);
        expect(
          harness.providers.map((provider) => provider.headerReads),
          headerReads,
        );
        expect(
          harness.providers.every((provider) => provider.bodyReads == 0),
          isTrue,
        );
        await _closeSync(tester);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'host rejects a provider whose account changes before starting sync',
    (tester) async {
      final harness = await _fixture(tester, MailProviderKind.graph);
      await _showHost(tester, harness);
      await _openSync(tester);
      final provider = harness.providers.single;
      provider.accountOverride = MailAccountId(
        'different-account',
        profile: provider.originalAccount.profile,
      );
      await _startSync(tester);
      expect(provider.cursors, isEmpty);
      expect(await _readSync(tester, harness), isNull);
      expect(find.text(_strings.mailSyncFinished), findsNothing);
      provider.accountOverride = null;
      await _closeSync(tester);
      await _disconnect(tester, harness);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('disposed host session cannot commit a late provider sync page', (
    tester,
  ) async {
    final harness = await _fixture(tester, MailProviderKind.ews);
    await _showHost(tester, harness);
    final provider = harness.providers.single;
    final gate = Completer<MailResult<MailSyncPage>>();
    provider.syncGate = gate;
    await _openSync(tester);
    await tester.tap(_key('studio-mail-sync-start'));
    await _until(tester, () => provider.cursors.isNotEmpty);
    final lease = provider.syncLease!;
    expect(lease.isCurrent, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(lease.isCurrent, isFalse);
    gate.complete(MailSuccess(provider.page('late', number: 99)));
    await _until(tester, () => harness.owners.single.closed);
    await _showHost(tester, harness);
    expect(harness.providers.last.account, provider.originalAccount);
    expect(await _readSync(tester, harness), isNull);
    expect(
      _value(
        await awaitOutboxOperation(
          tester,
          harness.owners.last.syncStore.readCursor(
            harness.providers.last.inbox,
          ),
        ),
      ),
      isNull,
    );
    await _disconnect(tester, harness);
    expect(tester.takeException(), isNull);
  });
}

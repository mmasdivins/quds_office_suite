import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_ui/quds_mail_ui.dart';
import 'package:quds_office_studio/studio_mail_account_navigation.dart';
import 'package:quds_office_studio/studio_mail_account_navigation_strings.dart';
import 'package:quds_office_studio/studio_mail_archive_settings_store.dart';
import 'package:quds_office_studio/studio_mail_cloud.dart';
import 'package:quds_office_studio/studio_mail_compose.dart';
import 'package:quds_office_studio/studio_mail_draft_store.dart';
import 'package:quds_office_studio/studio_mail_ews.dart';
import 'package:quds_office_studio/studio_mail_flag_journal.dart';
import 'package:quds_office_studio/studio_mail_local_accounts.dart';
import 'package:quds_office_studio/studio_mail_mailbox_store.dart';
import 'package:quds_office_studio/studio_mail_strings.dart';
import 'package:quds_office_studio/studio_strings.dart';

const _strings = StudioStrings(StudioLanguage.en);
const _success = MailSuccess<MailUnit>(MailUnit.value);
const _draft = StudioMailDraft(
  to: 'recipient@example.test',
  subject: 'Retained draft',
  body: 'Keep the current account and its uncertainty.',
);

StudioMailDraftAccount _identity(MailProviderKind kind) {
  final sender = '${kind.name}@example.test';
  return StudioMailDraftAccount(
    provider: kind.name,
    endpoint: switch (kind) {
      MailProviderKind.imap => 'imaps://imap.example.test:993',
      MailProviderKind.ews => 'https://mail.example.test/EWS/Exchange.asmx',
      MailProviderKind.gmail => 'https://gmail.googleapis.com/gmail/v1',
      MailProviderKind.graph => 'https://graph.microsoft.com/v1.0',
      _ => throw ArgumentError.value(kind),
    },
    login: switch (kind) {
      MailProviderKind.ews => jsonEncode(['DOMAIN', 'operator']),
      MailProviderKind.graph => jsonEncode([
        'organization.example.test',
        sender,
      ]),
      _ => sender,
    },
    sender: sender,
  );
}

final class _Directory
    implements
        StudioMailLocalAccountStore,
        StudioMailLocalAccountReconnectStore {
  final records = <String, MailLocalAccountRecord>{};
  Completer<void>? loadGate;
  Completer<void>? rememberGate;
  int loads = 0;
  // Attempts include blocked CAS operations; remembers counts committed writes.
  int rememberAttempts = 0;
  int remembers = 0;
  int selectedRemembers = 0;

  void seed(StudioMailDraftAccount identity, {int revision = 1}) {
    records[identity.account.value] = MailLocalAccountRecord(
      id: identity.account.value,
      provider: identity.provider,
      endpoint: identity.endpoint,
      login: identity.login,
      sender: identity.sender,
      revision: revision,
      lastConnectedAt: DateTime.utc(2026, 11, 22),
    );
  }

  @override
  Future<List<MailLocalAccountRecord>> load() async {
    loads++;
    await loadGate?.future;
    return List.unmodifiable(records.values);
  }

  @override
  Future<void> remember(StudioMailDraftAccount identity) async {
    rememberAttempts++;
    _remember(identity);
  }

  @override
  Future<void> rememberSelected(
    StudioMailDraftAccount identity, {
    required MailLocalAccountRecord expectedRecord,
  }) async {
    rememberAttempts++;
    selectedRemembers++;
    await rememberGate?.future;
    final current = records[identity.account.value];
    if (current == null ||
        !current.hasSameIdentity(expectedRecord) ||
        current.revision != expectedRecord.revision ||
        current.lastConnectedAt.millisecondsSinceEpoch !=
            expectedRecord.lastConnectedAt.millisecondsSinceEpoch) {
      throw const StudioMailDraftStoreException(MailProblemCode.conflict);
    }
    _remember(identity);
  }

  void _remember(StudioMailDraftAccount identity) {
    remembers++;
    seed(
      identity,
      revision: (records[identity.account.value]?.revision ?? 0) + 1,
    );
  }

  @override
  Future<void> forget(MailLocalAccountRecord record) async {
    records.remove(record.id);
  }
}

/// A failed cancellation can leave an observer holding the old owner. The
/// second attempt must retry that resource rather than reuse a rejected future.
final class _Observation extends Stream<MailResult<MailCachedMailboxView?>> {
  _Observation(this.owner, this.delegate);

  final _MailboxStore owner;
  final Stream<MailResult<MailCachedMailboxView?>> delegate;

  @override
  StreamSubscription<MailResult<MailCachedMailboxView?>> listen(
    void Function(MailResult<MailCachedMailboxView?>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _ObservationSubscription(
    owner,
    delegate.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    ),
  );
}

final class _ObservationSubscription extends Fake
    implements StreamSubscription<MailResult<MailCachedMailboxView?>> {
  _ObservationSubscription(this.owner, this.delegate);

  final _MailboxStore owner;
  final StreamSubscription<MailResult<MailCachedMailboxView?>> delegate;

  @override
  Future<void> cancel() async {
    owner.cancellations++;
    if (owner.cancelFailures > 0) {
      owner.cancelFailures--;
      throw const StudioMailDraftStoreException(MailProblemCode.storageFailure);
    }
    await owner.cancelGate?.future;
    await delegate.cancel();
    owner.cancellationsFinished++;
  }
}

final class _MailboxStore extends Fake
    implements StudioMailMailboxStore, StudioMailMailboxWatchStore {
  _MailboxStore(this.account);
  @override
  final MailAccountId account;
  MailCachedMailboxView? view;
  Completer<void>? cancelGate;
  Completer<void>? saveGate;
  Completer<void>? loadGate;
  int saves = 0;
  int loads = 0;
  Completer<void>? watchGate;
  int watches = 0;
  int cancelFailures = 0;
  int cancellations = 0;
  int cancellationsFinished = 0;

  @override
  Future<MailCachedMailboxView> saveView(
    MailMailbox mailbox,
    List<MailHeaderRecord> headers, {
    required bool hasMore,
    required MailOperationLease lease,
  }) async {
    saves++;
    await saveGate?.future;
    return view = MailCachedMailboxView(
      mailbox: mailbox,
      revision: (view?.revision ?? 0) + 1,
      capturedAt: DateTime.utc(2026, 11, 22),
      headers: headers,
      hasMore: hasMore,
    );
  }

  @override
  Future<MailCachedMailboxView?> loadView(MailMailboxId mailbox) async {
    loads++;
    await loadGate?.future;
    return view;
  }

  @override
  Stream<MailResult<MailCachedMailboxView?>> watchView(MailMailboxId mailbox) {
    watches++;
    late final StreamController<MailResult<MailCachedMailboxView?>> controller;
    controller = StreamController<MailResult<MailCachedMailboxView?>>(
      onListen: () async {
        await watchGate?.future;
        controller.add(MailSuccess(view));
      },
    );
    return _Observation(this, controller.stream);
  }
}

final class _DraftStore extends Fake
    implements
        StudioMailDraftStore,
        StudioMailDraftCatalog,
        StudioMailMailboxStoreOwner,
        StudioMailFlagJournalOwner {
  _DraftStore(this.account)
    : mailboxStore = _MailboxStore(account),
      flagJournal = _JournalStore(account);
  @override
  final MailAccountId account;
  @override
  final _MailboxStore mailboxStore;
  @override
  final _JournalStore flagJournal;
  @override
  String get selectedDraftId => 'retained';
  @override
  int get selectionEpoch => 0;
  StudioMailStoredDraft? snapshot;
  bool failSave = false;
  bool failLoad = false;
  bool failClose = false;
  Completer<void>? loadGate;
  Completer<void>? saveGate;
  Completer<void>? markerGate;
  Completer<void>? closeGate;
  final savedUncertainty = <bool>[];
  int saves = 0;
  int loads = 0;
  int closeCalls = 0;
  int closed = 0;

  @override
  Future<StudioMailStoredDraft?> load() async {
    loads++;
    await loadGate?.future;
    if (failLoad) {
      throw const StudioMailDraftStoreException(MailProblemCode.storageFailure);
    }
    return snapshot;
  }

  @override
  Future<void> save(
    StudioMailDraft draft, {
    required bool submissionUncertain,
  }) async {
    final pendingSave = saveGate;
    saves++;
    savedUncertainty.add(submissionUncertain);
    await pendingSave?.future;
    if (submissionUncertain) await markerGate?.future;
    if (failSave) {
      throw const StudioMailDraftStoreException(MailProblemCode.storageFailure);
    }
    snapshot = StudioMailStoredDraft(
      draft: draft,
      submissionUncertain:
          submissionUncertain || (snapshot?.submissionUncertain ?? false),
    );
  }

  @override
  Future<void> close() async {
    closeCalls++;
    await closeGate?.future;
    if (failClose) {
      throw const StudioMailDraftStoreException(MailProblemCode.storageFailure);
    }
    closed++;
  }
}

/// Deliberately omits the other account-owned optional interfaces: Archive
/// settings must reject a foreign owner through its own capability boundary.
final class _ArchiveOnlyStore extends Fake
    implements StudioMailDraftStore, StudioMailArchiveSettingsStore {
  _ArchiveOnlyStore(this.account);

  @override
  final MailAccountId account;
  int loads = 0;
  int settingsReads = 0;
  int settingsWrites = 0;
  int closes = 0;

  @override
  Future<StudioMailStoredDraft?> load() async {
    loads++;
    return null;
  }

  @override
  Future<MailArchiveDestinationSettings> loadArchiveSettings() async {
    settingsReads++;
    return MailArchiveDestinationSettings(
      account: account,
      destination: MailMailboxId('Archive', account: account),
    );
  }

  @override
  Future<MailArchiveDestinationSettings> saveArchiveSettings(
    MailArchiveDestinationSettings settings, {
    required int expectedRevision,
  }) async {
    settingsWrites++;
    return settings.copyWith(revision: expectedRevision + 1);
  }

  @override
  Future<void> close() async {
    closes++;
  }
}

final class _JournalStore extends Fake implements StudioMailFlagJournalStore {
  _JournalStore(this.account);
  @override
  final MailAccountId account;
  final journal = _Journal();

  @override
  MailBulkFlagJournal bind({
    required MailAccountId sourceAccount,
    required MailProviderKind provider,
    required List<String> subjects,
    required bool Function() isCurrent,
  }) => journal;
}

final class _Journal implements MailBulkFlagJournal {
  Completer<void>? resultGate;
  int recordCalls = 0;
  final results = <MailBulkFlagItemResult>[];
  MailBulkFlagReport? report;

  @override
  Future<MailResult<MailUnit>> prepare(MailBulkFlagPlan plan) async => _success;

  @override
  Future<MailResult<MailUnit>> beginAttempt(int index) async => _success;

  @override
  Future<MailResult<MailUnit>> recordResult(
    int index,
    MailBulkFlagItemResult result,
  ) async {
    recordCalls++;
    await resultGate?.future;
    results.add(result);
    return _success;
  }

  @override
  Future<MailResult<MailUnit>> finish(MailBulkFlagReport report) async {
    this.report = report;
    return _success;
  }
}

final class _Tokens extends Fake implements MailCloudTokenSource {
  int disposals = 0;
  @override
  void dispose() => disposals++;
}

final class _Provider extends Fake
    implements MailEwsProvider, MailCloudProvider {
  _Provider(this.account, this.kind);
  @override
  final MailAccountId account;
  final MailProviderKind kind;
  Completer<MailResult<MailCapabilities>>? capabilitiesGate;
  Completer<void>? headerGate;
  Completer<MailResult<MailUnit>>? mutationGate;
  final commands = <MailOperation>[];
  final submissions = <MailPreparedMessage>[];
  MailOperationLease? lease;
  int messageCount = 1;
  int capabilitiesCalls = 0;
  int lists = 0;
  int headers = 0;
  int disposals = 0;

  static MailCapabilities get supported => MailCapabilities(const [
    MailCapability.mail,
    MailCapability.folders,
    MailCapability.send,
  ]);

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async {
    this.lease = lease;
    capabilitiesCalls++;
    return capabilitiesGate == null
        ? MailSuccess(supported)
        : await capabilitiesGate!.future;
  }

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async {
    this.lease = lease;
    lists++;
    return MailSuccess([
      MailMailbox(
        id: MailMailboxId('inbox', account: account),
        displayName: 'Inbox',
      ),
    ]);
  }

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async {
    this.lease = lease;
    headers++;
    await headerGate?.future;
    return MailSuccess(
      MailHeaderPage(
        messages: [
          for (var index = 0; index < messageCount; index++)
            MailHeaderRecord(
              id: MailMessageId(index == 0 ? 'one' : 'extra-$index'),
              remote: MailOpaqueIdentity(
                account: account,
                provider: kind,
                value: index == 0 ? 'one' : 'extra-$index',
              ),
              envelope: MailEnvelope(
                subject: index == 0
                    ? 'Current account message'
                    : 'Another account message $index',
              ),
              flags: const MailMessageFlags(),
            ),
        ],
      ),
    );
  }

  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation operation,
    MailOperationLease lease,
  ) async {
    this.lease = lease;
    commands.add(operation);
    return mutationGate == null ? _success : await mutationGate!.future;
  }

  @override
  Future<MailSubmissionResult> submit(
    MailPreparedMessage message, {
    required String attemptId,
    required MailOperationLease lease,
  }) async {
    this.lease = lease;
    submissions.add(message);
    return MailSubmissionResult(
      attemptId: attemptId,
      outcome: MailSubmissionOutcome.accepted,
    );
  }

  @override
  void dispose() => disposals++;
}

final class _Harness {
  _Harness(this.kind) {
    identity = _identity(kind);
    destination = _identity(
      kind == MailProviderKind.gmail
          ? MailProviderKind.ews
          : MailProviderKind.gmail,
    );
    directory
      ..seed(identity)
      ..seed(destination);
    target = StudioMailAccountNavigationTarget.fromRecord(
      directory.records[identity.account.value]!,
    );
    owner = _DraftStore(identity.account);
  }

  final MailProviderKind kind;
  final directory = _Directory();
  late final StudioMailDraftAccount identity;
  late final StudioMailDraftAccount destination;
  late final StudioMailAccountNavigationTarget target;
  late final _DraftStore owner;
  StudioMailDraftStore? alternateOwner;
  final tokens = _Tokens();
  final navigations = <StudioMailAccountNavigationTarget>[];
  final providers = <_Provider>[];
  final updates = ValueNotifier<int>(0);
  StudioMailAccountNavigationTarget? replacementTarget;
  StudioMailLocalAccountStore? replacementDirectory;
  Completer<void>? openGate;
  Completer<MailResult<MailCapabilities>>? capabilitiesGate;
  Completer<void>? headerGate;
  Completer<MailResult<MailCloudTokenSource>>? authorizationGate;
  int authorizations = 0;
  int storeOpens = 0;
  int messageCount = 1;
  bool failOpen = false;

  _Provider create(MailAccountId account) {
    expect(account, identity.account);
    final provider = _Provider(account, kind)
      ..capabilitiesGate = capabilitiesGate
      ..headerGate = headerGate
      ..messageCount = messageCount;
    providers.add(provider);
    return provider;
  }

  Future<StudioMailDraftStore> open(StudioMailDraftAccount account) async {
    expect(account.account, identity.account);
    storeOpens++;
    await openGate?.future;
    if (failOpen) {
      throw const StudioMailDraftStoreException(MailProblemCode.storageFailure);
    }
    return alternateOwner ?? owner;
  }

  Widget dialog() => kind == MailProviderKind.ews
      ? StudioMailEwsDialog(
          strings: _strings,
          initialAccount: replacementTarget ?? target,
          localAccountStore: replacementDirectory ?? directory,
          draftStoreFactory: open,
          providerFactory: (configuration, _) => create(configuration.account),
          onAccountNavigation: navigations.add,
        )
      : StudioMailCloudDialog(
          strings: _strings,
          service: kind == MailProviderKind.gmail
              ? MailCloudService.gmail
              : MailCloudService.microsoft365,
          initialAccount: replacementTarget ?? target,
          localAccountStore: replacementDirectory ?? directory,
          draftStoreFactory: open,
          authorizer:
              ({
                required configuration,
                required account,
                required openBrowser,
                required lease,
                log,
              }) async {
                expect(account, identity.account);
                authorizations++;
                return authorizationGate == null
                    ? MailSuccess(tokens)
                    : await authorizationGate!.future;
              },
          providerFactory:
              ({required configuration, required tokenSource, log}) =>
                  create(configuration.account),
          onAccountNavigation: navigations.add,
        );
}

Finder _key(String value) => find.byKey(ValueKey(value));
Finder _icon(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == tooltip,
);
String _text(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller!.text;

Future<void> _pump(WidgetTester tester) async {
  await tester.pump();
  // Broadcast cancellation awaits Dart's shared root-zone completed future.
  // Drain that real microtask without bypassing the owner/cancellation gates.
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await _pump(tester);
}

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 100 && !ready(); attempt++) {
    await tester.pump(const Duration(milliseconds: 10));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  expect(
    ready(),
    isTrue,
    reason: 'The account transition must finish draining.',
  );
}

Future<void> _show(WidgetTester tester, _Harness harness) async {
  await tester.binding.setSurfaceSize(const Size(1440, 1100));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  addTearDown(() async {
    for (final gate in [
      harness.directory.loadGate,
      harness.directory.rememberGate,
      harness.openGate,
      harness.headerGate,
      harness.owner.loadGate,
      harness.owner.saveGate,
      harness.owner.markerGate,
      harness.owner.closeGate,
      harness.owner.flagJournal.journal.resultGate,
      harness.owner.mailboxStore.cancelGate,
      harness.owner.mailboxStore.saveGate,
      harness.owner.mailboxStore.loadGate,
      harness.owner.mailboxStore.watchGate,
    ]) {
      if (gate != null && !gate.isCompleted) gate.complete();
    }
    harness.owner.failClose = false;
    harness.owner.mailboxStore.cancelFailures = 0;
    for (final provider in harness.providers) {
      final gate = provider.mutationGate;
      if (gate != null && !gate.isCompleted) gate.complete(_success);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester);
  });
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => ValueListenableBuilder<int>(
                valueListenable: harness.updates,
                builder: (_, _, _) => harness.dialog(),
              ),
            ),
            child: const Text('Open provider'),
          ),
        ),
      ),
    ),
  );
  await _press(tester, find.text('Open provider'));
}

Future<void> _credentials(WidgetTester tester, _Harness harness) async {
  if (harness.kind == MailProviderKind.ews) {
    await tester.enterText(_key('ews-password'), 'session-password');
  } else {
    await tester.enterText(_key('cloud-client-id'), 'registered-client-id');
  }
}

Future<void> _connect(WidgetTester tester, _Harness harness) async {
  await _credentials(tester, harness);
  await _press(
    tester,
    _key(
      harness.kind == MailProviderKind.ews ? 'ews-connect' : 'cloud-connect',
    ),
  );
}

Future<void> _choose(WidgetTester tester, _Harness harness) async {
  await _press(tester, _key('studio-mail-switch-account'));
  await _press(
    tester,
    _key('studio-mail-navigation-account-${harness.destination.account.value}'),
  );
  await _press(tester, _key('studio-mail-account-navigation-continue'));
}

void main() {
  for (final kind in [
    MailProviderKind.ews,
    MailProviderKind.gmail,
    MailProviderKind.graph,
  ]) {
    for (final scope in ['account', 'profile']) {
      testWidgets(
        '${kind.name}: refuses an archive settings-only owner from another $scope before loading it',
        (tester) async {
          final harness = _Harness(kind);
          final account = harness.identity.account;
          final owner = _ArchiveOnlyStore(
            MailAccountId(
              scope == 'account' ? 'foreign-account' : account.value,
              profile: scope == 'profile'
                  ? MailProfileId(account.profile.value, hostId: 'foreign-host')
                  : account.profile,
            ),
          );
          harness.alternateOwner = owner;
          await _show(tester, harness);
          await _connect(tester, harness);
          await _until(tester, () => owner.closes == 1);
          expect(harness.storeOpens, 1);
          expect(owner.loads, 0);
          expect(owner.settingsReads, 0);
          expect(owner.settingsWrites, 0);
          expect(owner.closes, 1);
          expect(harness.directory.remembers, 0);
          expect(harness.providers.single.commands, isEmpty);
          expect(harness.providers.single.submissions, isEmpty);
          expect(find.text(_strings.mailDraftStorageFailed), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final removed in [true, false]) {
      testWidgets(
        '${kind.name}: atomic selected refresh preserves a ${removed ? 'removed' : 'revised'} shortcut',
        (tester) async {
          final harness = _Harness(kind);
          final gate = Completer<void>();
          harness.directory.rememberGate = gate;
          await _show(tester, harness);
          await _connect(tester, harness);
          // Counts distinguish an attempted atomic write from a committed one.
          await _until(tester, () => harness.directory.selectedRemembers == 1);
          expect(harness.directory.rememberAttempts, 1);
          expect(harness.directory.selectedRemembers, 1);
          expect(harness.directory.remembers, 0);
          if (removed) {
            harness.directory.records.remove(harness.identity.account.value);
          } else {
            harness.directory.seed(harness.identity, revision: 2);
          }
          final replacement =
              harness.directory.records[harness.identity.account.value];
          final committedWrites = harness.directory.remembers;
          gate.complete();
          await _pump(tester);
          expect(
            harness.directory.records[harness.identity.account.value],
            same(replacement),
          );
          expect(harness.directory.remembers, committedWrites);
          expect(harness.directory.selectedRemembers, 1);
          expect(harness.directory.remembers, 0);
          await _until(tester, () => harness.owner.closed == 1);
          expect(harness.providers.single.lease!.isCurrent, isFalse);
          if (kind != MailProviderKind.ews) {
            expect(harness.providers.single.disposals, 1);
            expect(harness.tokens.disposals, 1);
          }
          expect(
            find.text(_strings.mailAccountNavigationChanged),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('${kind.name}: non-secret prefill waits for explicit sign-in', (
      tester,
    ) async {
      final harness = _Harness(kind);
      await _show(tester, harness);
      expect(
        _text(
          tester,
          kind == MailProviderKind.ews ? 'ews-mailbox' : 'cloud-mailbox',
        ),
        harness.identity.sender,
      );
      if (kind == MailProviderKind.ews) {
        expect(_text(tester, 'ews-endpoint'), harness.identity.endpoint);
        expect(_text(tester, 'ews-domain'), 'DOMAIN');
        expect(_text(tester, 'ews-login'), 'operator');
        expect(_text(tester, 'ews-password'), isEmpty);
      } else {
        expect(_text(tester, 'cloud-client-id'), isEmpty);
        if (kind == MailProviderKind.graph) {
          expect(_text(tester, 'cloud-tenant'), 'organization.example.test');
        } else {
          expect(_text(tester, 'cloud-client-secret'), isEmpty);
        }
      }
      expect(harness.providers, isEmpty);
      expect(harness.authorizations, 0);
      expect(harness.storeOpens, 0);
      await _connect(tester, harness);
      expect(harness.providers.single.account, harness.identity.account);
      expect(harness.providers.single.headers, 1);
      expect(harness.storeOpens, 1);
      expect(harness.directory.remembers, 1);
      expect(find.text('Current account message'), findsOneWidget);
    });

    final edits = switch (kind) {
      MailProviderKind.ews => {
        'ews-mailbox': 'other@example.test',
        'ews-endpoint': 'https://other.example.test/EWS/Exchange.asmx',
        'ews-domain': 'OTHER',
        'ews-login': 'other-operator',
      },
      MailProviderKind.graph => {
        'cloud-mailbox': 'other@example.test',
        'cloud-tenant': 'other.example.test',
      },
      _ => {'cloud-mailbox': 'other@example.test'},
    };
    for (final edit in edits.entries) {
      testWidgets(
        '${kind.name}: edited ${edit.key} cannot redirect selected identity',
        (tester) async {
          final harness = _Harness(kind);
          await _show(tester, harness);
          await tester.enterText(_key(edit.key), edit.value);
          await _connect(tester, harness);
          expect(harness.authorizations, 0);
          expect(harness.providers, isEmpty);
          expect(harness.storeOpens, 0);
          expect(
            find.text(_strings.mailAccountNavigationIdentityMismatch),
            findsOneWidget,
          );
        },
      );
    }

    for (final removed in [true, false]) {
      testWidgets(
        '${kind.name}: ${removed ? 'removed' : 'revised'} target fails before provider authorization',
        (tester) async {
          final harness = _Harness(kind);
          await _show(tester, harness);
          if (removed) {
            harness.directory.records.remove(harness.identity.account.value);
          } else {
            harness.directory.seed(harness.identity, revision: 2);
          }
          await _connect(tester, harness);
          expect(harness.authorizations, 0);
          expect(harness.providers, isEmpty);
          expect(harness.storeOpens, 0);
          expect(
            find.text(_strings.mailAccountNavigationChanged),
            findsOneWidget,
          );
        },
      );
    }

    testWidgets(
      '${kind.name}: late target validation cannot authenticate a closed host',
      (tester) async {
        final harness = _Harness(kind);
        await _show(tester, harness);
        harness.directory.loadGate = Completer<void>();
        await _connect(tester, harness);
        expect(harness.directory.loads, 1);
        await _press(tester, _icon(_strings.close));
        harness.directory.loadGate!.complete();
        await _pump(tester);
        expect(find.byType(StudioMailEwsDialog), findsNothing);
        expect(harness.providers, isEmpty);
        expect(harness.authorizations, 0);
        expect(harness.storeOpens, 0);
      },
    );

    testWidgets(
      '${kind.name}: target removal during authorization blocks later dispatch',
      (tester) async {
        final harness = _Harness(kind);
        if (kind == MailProviderKind.ews) {
          harness.capabilitiesGate = Completer<MailResult<MailCapabilities>>();
        } else {
          harness.authorizationGate =
              Completer<MailResult<MailCloudTokenSource>>();
        }
        await _show(tester, harness);
        await _connect(tester, harness);
        harness.directory.records.remove(harness.identity.account.value);
        if (kind == MailProviderKind.ews) {
          harness.capabilitiesGate!.complete(MailSuccess(_Provider.supported));
        } else {
          harness.authorizationGate!.complete(MailSuccess(harness.tokens));
        }
        await _pump(tester);
        expect(harness.storeOpens, 0);
        if (kind == MailProviderKind.ews) {
          expect(harness.providers.single.lists, 0);
          expect(harness.providers.single.headers, 0);
          expect(harness.providers.single.lease!.isCurrent, isFalse);
        } else {
          expect(harness.providers, isEmpty);
          expect(harness.tokens.disposals, 1);
        }
      },
    );

    testWidgets(
      '${kind.name}: setup picker selection never opens a provider or draft store',
      (tester) async {
        final harness = _Harness(kind);
        await _show(tester, harness);
        await _choose(tester, harness);
        expect(
          harness.navigations.single.identity.account,
          harness.destination.account,
        );
        expect(harness.authorizations, 0);
        expect(harness.providers, isEmpty);
        expect(harness.storeOpens, 0);
        expect(harness.owner.closeCalls, 0);
      },
    );

    testWidgets(
      '${kind.name}: Close during Refresh does not retry a newly failed observer cancellation',
      (tester) async {
        final harness = _Harness(kind);
        harness.owner.snapshot = const StudioMailStoredDraft(
          draft: _draft,
          submissionUncertain: true,
        );
        await _show(tester, harness);
        await _connect(tester, harness);
        final mailbox = harness.owner.mailboxStore;
        final cancellation = Completer<void>();
        mailbox.cancelGate = cancellation;
        await _press(tester, _icon(_strings.refresh));
        await _until(tester, () => mailbox.cancellations == 1);
        expect(harness.providers.single.headers, 2);
        expect(mailbox.cancellationsFinished, 0);

        await _press(tester, _icon(_strings.close));
        expect(harness.providers.single.lease!.isCurrent, isFalse);
        expect(harness.owner.closeCalls, 0);
        expect(mailbox.cancellations, 1);
        expect(find.byType(StudioMailEwsDialog), findsOneWidget);

        // The in-flight attempt fails only after Close began. A fresh attempt
        // would succeed, but this Close has no authority to retry that failure.
        mailbox.cancelGate = null;
        cancellation.completeError(
          const StudioMailDraftStoreException(MailProblemCode.storageFailure),
        );
        await _until(
          tester,
          () =>
              harness.owner.closed != 0 ||
              _icon(_strings.close).evaluate().isNotEmpty &&
                  tester.widget<IconButton>(_icon(_strings.close)).onPressed !=
                      null,
        );
        await _pump(tester);
        expect(mailbox.cancellations, 1);
        expect(mailbox.cancellationsFinished, 0);
        expect(harness.owner.closeCalls, 0);
        expect(harness.owner.closed, 0);
        expect(harness.owner.saves, 1);
        expect(harness.owner.snapshot!.submissionUncertain, isTrue);
        expect(
          find.text(_strings.mailAccountNavigationReleaseFailed),
          findsOneWidget,
        );
        expect(find.byType(StudioMailEwsDialog), findsOneWidget);

        mailbox.cancelGate = Completer<void>();
        harness.owner.closeGate = Completer<void>();
        await _press(tester, _icon(_strings.close));
        await _until(tester, () => mailbox.cancellations == 2);
        expect(harness.owner.closeCalls, 0);
        mailbox.cancelGate!.complete();
        await _until(tester, () => harness.owner.closeCalls == 1);
        expect(mailbox.cancellationsFinished, 1);
        expect(harness.owner.closed, 0);
        harness.owner.closeGate!.complete();
        await _until(
          tester,
          () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
        );
        expect(mailbox.cancellations, 2);
        expect(harness.owner.closeCalls, 1);
        expect(harness.owner.closed, 1);
        expect(harness.owner.snapshot!.submissionUncertain, isTrue);
        expect(harness.providers.single.commands, isEmpty);
        expect(harness.providers.single.submissions, isEmpty);
        expect(harness.providers, hasLength(1));
        expect(harness.storeOpens, 1);
        expect(harness.navigations, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    for (final duringOpen in [true, false]) {
      testWidgets(
        '${kind.name}: removed target during store ${duringOpen ? 'open' : 'load'} retires an unadopted candidate',
        (tester) async {
          final harness = _Harness(kind);
          harness.owner.snapshot = const StudioMailStoredDraft(
            draft: _draft,
            submissionUncertain: true,
          );
          final gate = Completer<void>();
          if (duringOpen) {
            harness.openGate = gate;
          } else {
            harness.owner.loadGate = gate;
          }
          await _show(tester, harness);
          await _connect(tester, harness);
          expect(harness.storeOpens, 1);
          expect(harness.owner.loads, duringOpen ? 0 : 1);
          harness.directory.records.remove(harness.identity.account.value);
          gate.complete();
          await _until(
            tester,
            () => !harness.providers.single.lease!.isCurrent,
          );
          await _pump(tester);
          expect(harness.owner.closed, 1);
          expect(harness.owner.loads, duringOpen ? 0 : 1);
          expect(harness.directory.remembers, 0);
          expect(harness.navigations, isEmpty);
          expect(harness.owner.snapshot!.draft.body, _draft.body);
          expect(find.text('Current account message'), findsNothing);
          expect(
            find.text(_strings.mailAccountNavigationChanged),
            findsOneWidget,
          );
        },
      );
    }

    testWidgets(
      '${kind.name}: failed release of a stale open candidate blocks another account',
      (tester) async {
        final harness = _Harness(kind);
        harness.openGate = Completer<void>();
        await _show(tester, harness);
        await _connect(tester, harness);
        harness.owner.failClose = true;
        harness.directory.records.remove(harness.identity.account.value);
        harness.openGate!.complete();
        await _until(tester, () => !harness.providers.single.lease!.isCurrent);
        await _pump(tester);
        expect(harness.owner.loads, 0);
        expect(harness.owner.closeCalls, 1);
        expect(harness.owner.closed, 0);
        expect(harness.directory.remembers, 0);
        expect(harness.navigations, isEmpty);
        expect(
          find.text(_strings.mailAccountNavigationReleaseFailed),
          findsOneWidget,
        );
        expect(
          tester
              .widget<IconButton>(_key('studio-mail-switch-account'))
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<FilledButton>(
                _key(
                  kind == MailProviderKind.ews
                      ? 'ews-connect'
                      : 'cloud-connect',
                ),
              )
              .onPressed,
          isNull,
        );
        harness.owner.failClose = false;
        await _press(tester, _icon(_strings.close));
        await _until(
          tester,
          () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
        );
        expect(harness.owner.closeCalls, 2);
        expect(harness.owner.closed, 1);
      },
    );

    testWidgets(
      '${kind.name}: failed switch save retains the current connected uncertain draft',
      (tester) async {
        final harness = _Harness(kind);
        harness.owner.snapshot = const StudioMailStoredDraft(
          draft: _draft,
          submissionUncertain: true,
        );
        await _show(tester, harness);
        await _connect(tester, harness);
        harness.owner.failSave = true;
        await _choose(tester, harness);
        expect(harness.navigations, isEmpty);
        expect(harness.owner.savedUncertainty, [true]);
        expect(harness.owner.closeCalls, 0);
        expect(harness.providers.single.lease!.isCurrent, isTrue);
        expect(harness.providers.single.disposals, 0);
        expect(find.text('Current account message'), findsOneWidget);
        expect(find.text(_strings.mailDraftSaveFailed), findsOneWidget);
        expect(
          tester
              .widget<IconButton>(_key('studio-mail-switch-account'))
              .onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      '${kind.name}: switch revalidates destination after saving and retains source on removal',
      (tester) async {
        final harness = _Harness(kind);
        harness.owner.snapshot = const StudioMailStoredDraft(
          draft: _draft,
          submissionUncertain: true,
        );
        await _show(tester, harness);
        await _connect(tester, harness);
        harness.owner.saveGate = Completer<void>();
        await _choose(tester, harness);
        expect(harness.owner.saves, 1);
        harness.directory.records.remove(harness.destination.account.value);
        harness.owner.saveGate!.complete();
        await _pump(tester);
        expect(harness.navigations, isEmpty);
        expect(harness.owner.closeCalls, 0);
        expect(harness.providers.single.lease!.isCurrent, isTrue);
        expect(
          find.text(_strings.mailAccountNavigationChanged),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '${kind.name}: switch drains observers and draft owner before one callback',
      (tester) async {
        final harness = _Harness(kind);
        harness.owner.snapshot = const StudioMailStoredDraft(
          draft: _draft,
          submissionUncertain: true,
        );
        await _show(tester, harness);
        await _connect(tester, harness);
        final oldSwitch = tester
            .widget<IconButton>(_key('studio-mail-switch-account'))
            .onPressed!;
        harness.owner.mailboxStore.cancelGate = Completer<void>();
        harness.owner.closeGate = Completer<void>();
        await _choose(tester, harness);
        expect(harness.providers.single.lease!.isCurrent, isFalse);
        expect(harness.owner.savedUncertainty, [true]);
        expect(harness.owner.mailboxStore.cancellations, 1);
        expect(harness.owner.mailboxStore.cancellationsFinished, 0);
        expect(harness.owner.closeCalls, 0);
        expect(harness.navigations, isEmpty);
        oldSwitch();
        await _pump(tester);
        expect(harness.owner.saves, 1);
        expect(
          tester
              .widget<IconButton>(_key('studio-mail-switch-account'))
              .onPressed,
          isNull,
        );
        harness.owner.mailboxStore.cancelGate!.complete();
        await _until(tester, () => harness.owner.closeCalls == 1);
        expect(harness.owner.mailboxStore.cancellationsFinished, 1);
        expect(harness.owner.closeCalls, 1);
        expect(harness.navigations, isEmpty);
        harness.owner.closeGate!.complete();
        await _until(tester, () => harness.navigations.length == 1);
        expect(harness.owner.closed, 1);
        expect(
          harness.navigations.single.identity.account,
          harness.destination.account,
        );
        expect(harness.providers, hasLength(1));
        expect(harness.authorizations, kind == MailProviderKind.ews ? 0 : 1);
        oldSwitch();
        await _pump(tester);
        expect(harness.navigations, hasLength(1));
      },
    );

    for (final action in ['disconnect', 'refresh']) {
      testWidgets(
        '${kind.name}: $action retains failed observer and owner until explicit close',
        (tester) async {
          final harness = _Harness(kind);
          harness.owner.snapshot = const StudioMailStoredDraft(
            draft: _draft,
            submissionUncertain: true,
          );
          await _show(tester, harness);
          final oldConnect = tester
              .widget<FilledButton>(
                _key(
                  kind == MailProviderKind.ews
                      ? 'ews-connect'
                      : 'cloud-connect',
                ),
              )
              .onPressed!;
          await _connect(tester, harness);
          final oldSwitch = tester
              .widget<IconButton>(_key('studio-mail-switch-account'))
              .onPressed!;
          final oldDisconnect = tester
              .widget<IconButton>(_icon(_strings.disconnect))
              .onPressed!;
          final oldRefresh = tester
              .widget<IconButton>(_icon(_strings.refresh))
              .onPressed!;
          final mailbox = harness.owner.mailboxStore;
          expect(mailbox.watches, 1);
          mailbox.cancelFailures = 1;
          await _press(
            tester,
            _icon(
              action == 'disconnect' ? _strings.disconnect : _strings.refresh,
            ),
          );
          await _until(tester, () => mailbox.cancellations == 1);
          await _pump(tester);
          expect(mailbox.cancellationsFinished, 0);
          expect(harness.owner.closeCalls, 0);
          expect(harness.owner.closed, 0);
          expect(harness.providers.single.headers, action == 'refresh' ? 2 : 1);
          expect(
            harness.providers.single.lease!.isCurrent,
            action == 'refresh',
          );
          expect(mailbox.watches, 1);
          expect(harness.navigations, isEmpty);
          expect(
            find.text(_strings.mailAccountNavigationReleaseFailed),
            findsOneWidget,
          );
          expect(
            tester
                .widget<IconButton>(_key('studio-mail-switch-account'))
                .onPressed,
            isNull,
          );
          if (action == 'disconnect') {
            expect(
              tester
                  .widget<FilledButton>(
                    _key(
                      kind == MailProviderKind.ews
                          ? 'ews-connect'
                          : 'cloud-connect',
                    ),
                  )
                  .onPressed,
              isNull,
            );
          } else {
            expect(find.text('Current account message'), findsOneWidget);
            expect(
              tester.widget<IconButton>(_icon(_strings.refresh)).onPressed,
              isNull,
            );
            expect(
              tester.widget<IconButton>(_icon(_strings.disconnect)).onPressed,
              isNull,
            );
          }
          oldConnect();
          oldSwitch();
          oldDisconnect();
          oldRefresh();
          await _pump(tester);
          expect(mailbox.cancellations, 1);
          expect(mailbox.watches, 1);
          expect(harness.owner.closeCalls, 0);
          expect(harness.providers.single.headers, action == 'refresh' ? 2 : 1);
          expect(harness.providers, hasLength(1));
          expect(harness.authorizations, kind == MailProviderKind.ews ? 0 : 1);
          expect(harness.storeOpens, 1);
          expect(harness.navigations, isEmpty);

          mailbox.cancelGate = Completer<void>();
          harness.owner.closeGate = Completer<void>();
          await _press(tester, _icon(_strings.close));
          await _until(tester, () => mailbox.cancellations == 2);
          expect(mailbox.cancellationsFinished, 0);
          expect(harness.owner.closeCalls, 0);
          expect(find.byType(StudioMailEwsDialog), findsOneWidget);
          mailbox.cancelGate!.complete();
          await _until(tester, () => harness.owner.closeCalls == 1);
          expect(mailbox.cancellationsFinished, 1);
          expect(harness.owner.closed, 0);
          expect(harness.navigations, isEmpty);
          expect(find.byType(StudioMailEwsDialog), findsOneWidget);
          harness.owner.closeGate!.complete();
          await _until(
            tester,
            () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
          );
          expect(harness.owner.closed, 1);
          expect(harness.providers, hasLength(1));
          expect(harness.storeOpens, 1);
          expect(harness.navigations, isEmpty);
          expect(harness.owner.snapshot!.submissionUncertain, isTrue);
        },
      );
    }

    for (final duringOpen in [true, false]) {
      testWidgets(
        '${kind.name}: disconnect cancels pending ${duringOpen ? 'factory' : 'load'} and drains its late owner',
        (tester) async {
          final harness = _Harness(kind);
          final gate = Completer<void>();
          if (duringOpen) {
            harness.openGate = gate;
          } else {
            harness.owner.loadGate = gate;
          }
          harness.owner.closeGate = Completer<void>();
          await _show(tester, harness);
          await _connect(tester, harness);
          expect(harness.storeOpens, 1);
          expect(harness.owner.loads, duringOpen ? 0 : 1);
          await _press(tester, _icon(_strings.disconnect));
          expect(harness.providers.single.lease!.isCurrent, isFalse);
          expect(harness.owner.closeCalls, 0);
          expect(harness.directory.remembers, 0);
          expect(
            tester
                .widget<FilledButton>(
                  _key(
                    kind == MailProviderKind.ews
                        ? 'ews-connect'
                        : 'cloud-connect',
                  ),
                )
                .onPressed,
            isNull,
          );
          gate.complete();
          await _until(tester, () => harness.owner.closeCalls == 1);
          expect(harness.owner.closed, 0);
          expect(harness.owner.loads, duringOpen ? 0 : 1);
          expect(harness.providers, hasLength(1));
          expect(harness.storeOpens, 1);
          expect(harness.navigations, isEmpty);
          expect(
            tester
                .widget<FilledButton>(
                  _key(
                    kind == MailProviderKind.ews
                        ? 'ews-connect'
                        : 'cloud-connect',
                  ),
                )
                .onPressed,
            isNull,
          );
          harness.owner.closeGate!.complete();
          await _until(
            tester,
            () =>
                tester
                    .widget<FilledButton>(
                      _key(
                        kind == MailProviderKind.ews
                            ? 'ews-connect'
                            : 'cloud-connect',
                      ),
                    )
                    .onPressed !=
                null,
          );
          expect(harness.owner.closed, 1);
          await _connect(tester, harness);
          await _until(tester, () => harness.directory.remembers == 1);
          expect(harness.providers, hasLength(2));
          expect(harness.providers.last.lease!.isCurrent, isTrue);
          expect(harness.storeOpens, 2);
          expect(harness.owner.loads, duringOpen ? 1 : 2);
          expect(find.text('Current account message'), findsOneWidget);
        },
      );
    }

    testWidgets(
      '${kind.name}: disconnect retires a pending first cache snapshot before owner release',
      (tester) async {
        final harness = _Harness(kind);
        final mailbox = harness.owner.mailboxStore;
        mailbox.watchGate = Completer<void>();
        mailbox.cancelGate = Completer<void>();
        harness.owner.closeGate = Completer<void>();
        await _show(tester, harness);
        await _connect(tester, harness);
        await _until(tester, () => mailbox.watches == 1);
        expect(harness.directory.selectedRemembers, 0);
        await _press(tester, _icon(_strings.disconnect));
        await _until(tester, () => mailbox.cancellations == 1);
        expect(harness.providers.single.lease!.isCurrent, isFalse);
        expect(mailbox.watchGate!.isCompleted, isFalse);
        expect(mailbox.cancellationsFinished, 0);
        expect(harness.owner.closeCalls, 0);
        expect(harness.directory.remembers, 0);
        expect(harness.navigations, isEmpty);
        mailbox.cancelGate!.complete();
        await _until(tester, () => harness.owner.closeCalls == 1);
        expect(mailbox.watchGate!.isCompleted, isFalse);
        expect(mailbox.cancellationsFinished, 1);
        expect(harness.owner.closed, 0);
        expect(harness.providers, hasLength(1));
        expect(harness.storeOpens, 1);
        harness.owner.closeGate!.complete();
        await _until(
          tester,
          () =>
              tester
                  .widget<FilledButton>(
                    _key(
                      kind == MailProviderKind.ews
                          ? 'ews-connect'
                          : 'cloud-connect',
                    ),
                  )
                  .onPressed !=
              null,
        );
        expect(mailbox.watchGate!.isCompleted, isFalse);
        expect(harness.owner.closed, 1);
        expect(harness.owner.closeCalls, 1);
        expect(harness.providers, hasLength(1));
        expect(harness.storeOpens, 1);
        expect(harness.navigations, isEmpty);
      },
    );

    for (final failFirstCancel in [false, true]) {
      testWidgets(
        '${kind.name}: Close drains a pending first cache snapshot${failFirstCancel ? ' after an explicit retry' : ''}',
        (tester) async {
          final harness = _Harness(kind);
          harness.owner.snapshot = const StudioMailStoredDraft(
            draft: _draft,
            submissionUncertain: true,
          );
          final mailbox = harness.owner.mailboxStore;
          mailbox.watchGate = Completer<void>();
          mailbox.cancelGate = Completer<void>();
          mailbox.cancelFailures = failFirstCancel ? 1 : 0;
          harness.owner.closeGate = Completer<void>();
          await _show(tester, harness);
          await _connect(tester, harness);
          await _until(tester, () => mailbox.watches == 1);
          expect(harness.directory.selectedRemembers, 0);

          await _press(tester, _icon(_strings.close));
          await _until(tester, () => mailbox.cancellations == 1);
          expect(harness.providers.single.lease!.isCurrent, isFalse);
          expect(mailbox.watchGate!.isCompleted, isFalse);
          expect(mailbox.cancellationsFinished, 0);
          expect(harness.owner.closeCalls, 0);
          expect(harness.owner.closed, 0);
          expect(harness.owner.snapshot!.submissionUncertain, isTrue);
          expect(harness.directory.remembers, 0);
          expect(harness.navigations, isEmpty);
          expect(find.byType(StudioMailEwsDialog), findsOneWidget);
          if (failFirstCancel) {
            await _until(
              tester,
              () =>
                  tester.widget<IconButton>(_icon(_strings.close)).onPressed !=
                  null,
            );
            expect(
              find.text(_strings.mailAccountNavigationReleaseFailed),
              findsOneWidget,
            );
            await _press(tester, _icon(_strings.close));
            await _until(tester, () => mailbox.cancellations == 2);
            expect(harness.owner.closeCalls, 0);
          }

          mailbox.cancelGate!.complete();
          await _until(tester, () => harness.owner.closeCalls == 1);
          expect(mailbox.watchGate!.isCompleted, isFalse);
          expect(mailbox.cancellationsFinished, 1);
          expect(harness.owner.closed, 0);
          expect(find.byType(StudioMailEwsDialog), findsOneWidget);
          harness.owner.closeGate!.complete();
          await _until(
            tester,
            () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
          );
          expect(harness.owner.closed, 1);
          expect(harness.owner.closeCalls, 1);
          expect(harness.owner.snapshot!.submissionUncertain, isTrue);
          expect(harness.providers, hasLength(1));
          expect(harness.storeOpens, 1);
          expect(harness.directory.remembers, 0);
          expect(harness.navigations, isEmpty);

          // The delayed first result cannot recreate a closed route or owner.
          mailbox.watchGate!.complete();
          await _pump(tester);
          expect(find.byType(StudioMailEwsDialog), findsNothing);
          expect(harness.owner.closeCalls, 1);
          expect(harness.directory.remembers, 0);
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final duringOpen in [true, false]) {
      testWidgets(
        '${kind.name}: Close cancels pending ${duringOpen ? 'factory' : 'load'} before late owner release',
        (tester) async {
          final harness = _Harness(kind);
          harness.owner.snapshot = const StudioMailStoredDraft(
            draft: _draft,
            submissionUncertain: true,
          );
          final gate = Completer<void>();
          if (duringOpen) {
            harness.openGate = gate;
          } else {
            harness.owner.loadGate = gate;
          }
          harness.owner.closeGate = Completer<void>();
          await _show(tester, harness);
          await _connect(tester, harness);
          expect(harness.storeOpens, 1);
          expect(harness.owner.loads, duringOpen ? 0 : 1);
          await _press(tester, _icon(_strings.close));
          expect(harness.providers.single.lease!.isCurrent, isFalse);
          expect(harness.owner.closeCalls, 0);
          expect(harness.owner.saves, 0);
          expect(harness.directory.remembers, 0);
          expect(find.byType(StudioMailEwsDialog), findsOneWidget);
          gate.complete();
          await _until(tester, () => harness.owner.closeCalls == 1);
          expect(harness.owner.loads, duringOpen ? 0 : 1);
          expect(harness.owner.closed, 0);
          expect(harness.owner.snapshot!.submissionUncertain, isTrue);
          expect(find.byType(StudioMailEwsDialog), findsOneWidget);
          harness.owner.closeGate!.complete();
          await _until(
            tester,
            () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
          );
          expect(harness.owner.closed, 1);
          expect(harness.owner.closeCalls, 1);
          expect(harness.owner.saves, 0);
          expect(harness.owner.snapshot!.submissionUncertain, isTrue);
          expect(harness.providers, hasLength(1));
          expect(harness.storeOpens, 1);
          expect(harness.directory.remembers, 0);
          expect(harness.navigations, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      '${kind.name}: Close preserves the staged snapshot without resaving an unadopted draft',
      (tester) async {
        final harness = _Harness(kind);
        harness.owner.snapshot = const StudioMailStoredDraft(
          draft: _draft,
          submissionUncertain: true,
        );
        final mailbox = harness.owner.mailboxStore;
        mailbox.watchGate = Completer<void>();
        await _show(tester, harness);
        await _connect(tester, harness);
        await _until(tester, () => mailbox.watches == 1);
        // Admission has not published this draft; Close must preserve the
        // durable snapshot without invoking a save that could fail or clear it.
        harness.owner.failSave = true;
        harness.owner.closeGate = Completer<void>();
        await _press(tester, _icon(_strings.close));
        await _until(tester, () => harness.owner.closeCalls == 1);
        expect(harness.owner.saves, 0);
        expect(harness.owner.closed, 0);
        expect(mailbox.cancellations, 1);
        expect(mailbox.watchGate!.isCompleted, isFalse);
        expect(harness.providers.single.lease!.isCurrent, isFalse);
        expect(find.text(_strings.mailDraftSaveFailed), findsNothing);
        expect(find.byType(StudioMailEwsDialog), findsOneWidget);
        expect(harness.owner.snapshot!.draft, _draft);
        expect(harness.owner.snapshot!.submissionUncertain, isTrue);

        harness.owner.closeGate!.complete();
        await _until(
          tester,
          () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
        );
        expect(harness.owner.saves, 0);
        expect(harness.owner.closeCalls, 1);
        expect(harness.owner.closed, 1);
        expect(mailbox.cancellationsFinished, 1);
        expect(mailbox.watchGate!.isCompleted, isFalse);
        expect(harness.owner.snapshot!.submissionUncertain, isTrue);
        expect(harness.directory.remembers, 0);
        expect(harness.navigations, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '${kind.name}: disconnect during selected refresh releases a staged owner only once',
      (tester) async {
        final harness = _Harness(kind);
        harness.directory.rememberGate = Completer<void>();
        await _show(tester, harness);
        await _connect(tester, harness);
        await _until(tester, () => harness.directory.selectedRemembers == 1);
        final mailbox = harness.owner.mailboxStore;
        expect(mailbox.watches, 1);
        mailbox.cancelFailures = 1;
        await _press(tester, _icon(_strings.disconnect));
        expect(harness.providers.single.lease!.isCurrent, isFalse);
        expect(mailbox.cancellations, 1);
        expect(harness.owner.closeCalls, 0);
        harness.directory.rememberGate!.complete();
        await _until(tester, () => mailbox.cancellations == 1);
        await _pump(tester);
        expect(mailbox.cancellationsFinished, 0);
        expect(harness.owner.closeCalls, 0);
        expect(harness.owner.closed, 0);
        expect(harness.providers, hasLength(1));
        expect(harness.storeOpens, 1);
        expect(harness.navigations, isEmpty);
        expect(
          find.text(_strings.mailAccountNavigationReleaseFailed),
          findsOneWidget,
        );
        mailbox.cancelGate = Completer<void>();
        harness.owner.closeGate = Completer<void>();
        await _press(tester, _icon(_strings.close));
        await _until(tester, () => mailbox.cancellations == 2);
        expect(harness.owner.closeCalls, 0);
        mailbox.cancelGate!.complete();
        await _until(tester, () => harness.owner.closeCalls == 1);
        expect(harness.owner.closed, 0);
        harness.owner.closeGate!.complete();
        await _until(
          tester,
          () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
        );
        expect(mailbox.cancellationsFinished, 1);
        expect(harness.owner.closed, 1);
        expect(harness.owner.closeCalls, 1);
        expect(harness.navigations, isEmpty);
      },
    );

    testWidgets(
      '${kind.name}: failed observer release retains ownership until both retry drains settle',
      (tester) async {
        final harness = _Harness(kind);
        harness.owner.snapshot = const StudioMailStoredDraft(
          draft: _draft,
          submissionUncertain: true,
        );
        await _show(tester, harness);
        final oldConnect = tester
            .widget<FilledButton>(
              _key(
                kind == MailProviderKind.ews ? 'ews-connect' : 'cloud-connect',
              ),
            )
            .onPressed!;
        await _connect(tester, harness);
        final oldSwitch = tester
            .widget<IconButton>(_key('studio-mail-switch-account'))
            .onPressed!;
        final oldDisconnect = tester
            .widget<IconButton>(_icon(_strings.disconnect))
            .onPressed!;
        final mailbox = harness.owner.mailboxStore;
        mailbox.cancelFailures = 1;
        await _choose(tester, harness);
        await _until(tester, () => mailbox.cancellations == 1);
        await _pump(tester);
        expect(harness.providers.single.lease!.isCurrent, isFalse);
        expect(mailbox.cancellationsFinished, 0);
        expect(harness.owner.closeCalls, 0);
        expect(harness.owner.closed, 0);
        expect(harness.navigations, isEmpty);
        expect(find.byType(StudioMailEwsDialog), findsOneWidget);
        expect(
          find.text(_strings.mailAccountNavigationReleaseFailed),
          findsOneWidget,
        );
        expect(
          tester
              .widget<IconButton>(_key('studio-mail-switch-account'))
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<FilledButton>(
                _key(
                  kind == MailProviderKind.ews
                      ? 'ews-connect'
                      : 'cloud-connect',
                ),
              )
              .onPressed,
          isNull,
        );
        oldConnect();
        oldSwitch();
        oldDisconnect();
        await _pump(tester);
        expect(mailbox.cancellations, 1);
        expect(harness.owner.closeCalls, 0);
        expect(harness.storeOpens, 1);
        expect(harness.providers, hasLength(1));
        expect(harness.authorizations, kind == MailProviderKind.ews ? 0 : 1);
        expect(harness.navigations, isEmpty);

        mailbox.cancelGate = Completer<void>();
        harness.owner.closeGate = Completer<void>();
        await _press(tester, _icon(_strings.close));
        await _until(tester, () => mailbox.cancellations == 2);
        expect(mailbox.cancellationsFinished, 0);
        expect(harness.owner.closeCalls, 0);
        expect(harness.navigations, isEmpty);
        expect(find.byType(StudioMailEwsDialog), findsOneWidget);
        mailbox.cancelGate!.complete();
        await _until(tester, () => harness.owner.closeCalls == 1);
        expect(mailbox.cancellationsFinished, 1);
        expect(harness.owner.closed, 0);
        expect(harness.navigations, isEmpty);
        expect(find.byType(StudioMailEwsDialog), findsOneWidget);
        harness.owner.closeGate!.complete();
        await _until(
          tester,
          () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
        );
        expect(harness.owner.closed, 1);
        expect(harness.providers, hasLength(1));
        expect(harness.storeOpens, 1);
        expect(harness.navigations, isEmpty);
        expect(harness.owner.snapshot!.submissionUncertain, isTrue);
      },
    );

    testWidgets('${kind.name}: close retains connection on failed draft save', (
      tester,
    ) async {
      final harness = _Harness(kind);
      harness.owner.snapshot = const StudioMailStoredDraft(
        draft: _draft,
        submissionUncertain: true,
      );
      await _show(tester, harness);
      await _connect(tester, harness);
      harness.owner.failSave = true;
      await _press(tester, _icon(_strings.close));
      expect(find.byType(StudioMailEwsDialog), findsOneWidget);
      expect(harness.providers.single.lease!.isCurrent, isTrue);
      expect(harness.owner.closeCalls, 0);
      expect(find.text(_strings.mailDraftSaveFailed), findsOneWidget);
      harness.owner.failSave = false;
      await _press(tester, _icon(_strings.close));
      await _until(
        tester,
        () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
      );
      expect(find.byType(StudioMailEwsDialog), findsNothing);
      expect(harness.owner.closed, 1);
      expect(harness.owner.snapshot!.submissionUncertain, isTrue);
    });

    for (final boundary in [
      'owner acquisition',
      'draft restoration',
      'cache persistence',
      'cache observation',
      'atomic account refresh',
    ]) {
      for (final removed in [true, false]) {
        testWidgets(
          '${kind.name}: ${removed ? 'removed' : 'revised'} account during $boundary retires the entire connection',
          (tester) async {
            final harness = _Harness(kind);
            harness.owner.snapshot = const StudioMailStoredDraft(
              draft: _draft,
              submissionUncertain: true,
            );
            final gate = Completer<void>();
            switch (boundary) {
              case 'owner acquisition':
                harness.openGate = gate;
              case 'draft restoration':
                harness.owner.loadGate = gate;
              case 'cache persistence':
                harness.owner.mailboxStore.saveGate = gate;
              case 'cache observation':
                harness.owner.mailboxStore.watchGate = gate;
              case 'atomic account refresh':
                harness.directory.rememberGate = gate;
            }
            await _show(tester, harness);
            await _connect(tester, harness);
            expect(harness.storeOpens, 1);
            expect(
              tester
                  .widget<IconButton>(_key('studio-mail-switch-account'))
                  .onPressed,
              isNull,
            );
            switch (boundary) {
              case 'owner acquisition':
                expect(harness.owner.loads, 0);
              case 'draft restoration':
                expect(harness.owner.loads, 1);
              case 'cache persistence':
                expect(harness.owner.mailboxStore.saves, 1);
              case 'cache observation':
                expect(harness.owner.mailboxStore.watches, 1);
              case 'atomic account refresh':
                expect(harness.directory.selectedRemembers, 1);
            }
            if (removed) {
              harness.directory.records.remove(harness.identity.account.value);
            } else {
              harness.directory.seed(harness.identity, revision: 2);
            }
            gate.complete();
            await _pump(tester);
            expect(harness.providers.single.lease!.isCurrent, isFalse);
            expect(harness.directory.remembers, 0);
            expect(
              harness.directory.rememberAttempts,
              boundary == 'atomic account refresh' ? 1 : 0,
            );
            expect(harness.owner.closed, 1);
            expect(find.text('Current account message'), findsNothing);
            expect(
              find.text(_strings.mailAccountNavigationChanged),
              findsOneWidget,
            );
            expect(
              tester
                  .widget<IconButton>(_key('studio-mail-switch-account'))
                  .onPressed,
              isNotNull,
            );
            if (boundary == 'owner acquisition') expect(harness.owner.loads, 0);
            if (kind != MailProviderKind.ews) {
              expect(harness.providers.single.disposals, 1);
              expect(harness.tokens.disposals, 1);
            }
            if (removed) {
              expect(
                harness.directory.records,
                isNot(contains(harness.identity.account.value)),
              );
            } else {
              expect(
                harness
                    .directory
                    .records[harness.identity.account.value]!
                    .revision,
                2,
              );
            }
          },
        );
      }
    }

    testWidgets(
      '${kind.name}: Close prevents store admission when pending headers complete',
      (tester) async {
        final harness = _Harness(kind)..headerGate = Completer<void>();
        await _show(tester, harness);
        await _connect(tester, harness);
        expect(harness.providers.single.headers, 1);
        expect(harness.storeOpens, 0);
        final close = tester
            .widget<IconButton>(_icon(_strings.close))
            .onPressed!;
        // Complete the outstanding provider boundary in the same event turn
        // as Close. Its continuation cannot admit a new owner while retiring.
        harness.headerGate!.complete();
        close();
        await _until(
          tester,
          () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
        );
        expect(harness.providers.single.lease!.isCurrent, isFalse);
        expect(harness.storeOpens, 0);
        expect(harness.owner.closeCalls, 0);
        expect(harness.navigations, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    for (final boundary in ['factory', 'load', 'selected refresh']) {
      for (final failRelease in [false, true]) {
        testWidgets(
          '${kind.name}: Close retires pending $boundary and ${failRelease ? 'retains failed release for explicit retry' : 'waits for one owner release'}',
          (tester) async {
            final harness = _Harness(kind);
            harness.owner.snapshot = const StudioMailStoredDraft(
              draft: _draft,
              submissionUncertain: true,
            );
            final admissionGate = Completer<void>();
            switch (boundary) {
              case 'factory':
                harness.openGate = admissionGate;
              case 'load':
                harness.owner.loadGate = admissionGate;
              case 'selected refresh':
                harness.directory.rememberGate = admissionGate;
            }
            harness.owner.closeGate = Completer<void>();
            harness.owner.failClose = failRelease;
            await _show(tester, harness);
            final connectKey = _key(
              kind == MailProviderKind.ews ? 'ews-connect' : 'cloud-connect',
            );
            final oldConnect = tester
                .widget<FilledButton>(connectKey)
                .onPressed!;
            await _connect(tester, harness);
            await _until(
              tester,
              () => switch (boundary) {
                'factory' => harness.storeOpens == 1,
                'load' => harness.owner.loads == 1,
                _ => harness.directory.selectedRemembers == 1,
              },
            );
            final provider = harness.providers.single;
            final oldClose = tester
                .widget<IconButton>(_icon(_strings.close))
                .onPressed!;
            final oldDisconnect = tester
                .widget<IconButton>(_icon(_strings.disconnect))
                .onPressed!;
            await _press(tester, _icon(_strings.close));
            expect(provider.lease!.isCurrent, isFalse);
            expect(find.byType(StudioMailEwsDialog), findsOneWidget);
            expect(harness.owner.closeCalls, 0);
            expect(tester.widget<FilledButton>(connectKey).onPressed, isNull);
            oldConnect();
            oldDisconnect();
            oldClose();
            await _pump(tester);
            expect(harness.providers, hasLength(1));
            expect(harness.storeOpens, 1);
            expect(harness.navigations, isEmpty);

            admissionGate.complete();
            await _until(tester, () => harness.owner.closeCalls == 1);
            expect(harness.owner.closed, 0);
            expect(harness.owner.saves, 0);
            expect(find.byType(StudioMailEwsDialog), findsOneWidget);
            expect(tester.widget<FilledButton>(connectKey).onPressed, isNull);
            harness.owner.closeGate!.complete();
            if (failRelease) {
              await _until(
                tester,
                () => find
                    .text(_strings.mailAccountNavigationReleaseFailed)
                    .evaluate()
                    .isNotEmpty,
              );
              expect(harness.owner.closeCalls, 1);
              expect(harness.owner.closed, 0);
              expect(find.byType(StudioMailEwsDialog), findsOneWidget);
              expect(tester.widget<FilledButton>(connectKey).onPressed, isNull);
              expect(
                tester
                    .widget<IconButton>(_key('studio-mail-switch-account'))
                    .onPressed,
                isNull,
              );
              await _pump(tester);
              expect(harness.owner.closeCalls, 1);
              harness.owner.failClose = false;
              await _press(tester, _icon(_strings.close));
            }
            await _until(
              tester,
              () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
            );
            expect(harness.owner.closeCalls, failRelease ? 2 : 1);
            expect(harness.owner.closed, 1);
            expect(harness.owner.snapshot!.submissionUncertain, isTrue);
            expect(harness.providers, hasLength(1));
            expect(harness.navigations, isEmpty);
            if (boundary == 'factory') expect(harness.owner.loads, 0);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    for (final failRelease in [false, true]) {
      testWidgets(
        '${kind.name}: Disconnect drains staged observers ${failRelease ? 'and retains a failed owner' : 'before explicit reconnect'}',
        (tester) async {
          final harness = _Harness(kind);
          final mailbox = harness.owner.mailboxStore;
          mailbox.watchGate = Completer<void>();
          mailbox.cancelGate = Completer<void>();
          harness.owner.closeGate = Completer<void>();
          harness.owner.failClose = failRelease;
          await _show(tester, harness);
          await _connect(tester, harness);
          await _until(tester, () => mailbox.watches == 1);
          final provider = harness.providers.single;
          final oldDisconnect = tester
              .widget<IconButton>(_icon(_strings.disconnect))
              .onPressed!;
          await _press(tester, _icon(_strings.disconnect));
          oldDisconnect();
          await _pump(tester);
          final connectKey = _key(
            kind == MailProviderKind.ews ? 'ews-connect' : 'cloud-connect',
          );
          expect(provider.lease!.isCurrent, isFalse);
          expect(tester.widget<FilledButton>(connectKey).onPressed, isNull);
          expect(harness.owner.closeCalls, 0);
          await _until(tester, () => mailbox.cancellations == 1);
          expect(mailbox.watchGate!.isCompleted, isFalse);
          expect(harness.owner.closeCalls, 0);
          mailbox.cancelGate!.complete();
          await _until(tester, () => harness.owner.closeCalls == 1);
          expect(mailbox.cancellationsFinished, 1);
          expect(harness.providers, hasLength(1));
          expect(harness.owner.closed, 0);
          harness.owner.closeGate!.complete();
          if (failRelease) {
            await _until(
              tester,
              () => find
                  .text(_strings.mailAccountNavigationReleaseFailed)
                  .evaluate()
                  .isNotEmpty,
            );
            expect(tester.widget<FilledButton>(connectKey).onPressed, isNull);
            expect(harness.owner.closeCalls, 1);
            harness.owner.failClose = false;
            await _press(tester, _icon(_strings.close));
            await _until(
              tester,
              () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
            );
            expect(harness.owner.closeCalls, 2);
          } else {
            await _until(
              tester,
              () => tester.widget<FilledButton>(connectKey).onPressed != null,
            );
            expect(harness.owner.closeCalls, 1);
            expect(harness.providers, hasLength(1));
            mailbox.watchGate!.complete();
            await _connect(tester, harness);
            expect(harness.providers, hasLength(2));
            expect(harness.storeOpens, 2);
          }
          expect(harness.owner.closed, 1);
          expect(harness.navigations, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      '${kind.name}: Close completes when a pending factory fails without an owner',
      (tester) async {
        final harness = _Harness(kind)
          ..openGate = Completer<void>()
          ..failOpen = true;
        await _show(tester, harness);
        await _connect(tester, harness);
        expect(harness.storeOpens, 1);
        await _press(tester, _icon(_strings.close));
        expect(harness.providers.single.lease!.isCurrent, isFalse);
        expect(find.byType(StudioMailEwsDialog), findsOneWidget);
        harness.openGate!.complete();
        await _until(
          tester,
          () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
        );
        expect(harness.owner.loads, 0);
        expect(harness.owner.closeCalls, 0);
        expect(harness.navigations, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '${kind.name}: local draft failure preserves a valid connected mailbox',
      (tester) async {
        final harness = _Harness(kind);
        harness.owner.failLoad = true;
        await _show(tester, harness);
        await _connect(tester, harness);
        expect(harness.providers.single.lease!.isCurrent, isTrue);
        expect(harness.owner.closed, 1);
        expect(harness.directory.remembers, 0);
        expect(find.text('Current account message'), findsOneWidget);
        expect(find.text(_strings.mailDraftStorageFailed), findsOneWidget);
      },
    );

    testWidgets(
      '${kind.name}: failed owner release blocks handoff until explicit Close retry',
      (tester) async {
        final harness = _Harness(kind);
        await _show(tester, harness);
        await _connect(tester, harness);
        harness.owner.failClose = true;
        await _choose(tester, harness);
        expect(harness.navigations, isEmpty);
        expect(harness.providers.single.lease!.isCurrent, isFalse);
        expect(harness.owner.closeCalls, 1);
        expect(harness.owner.closed, 0);
        expect(
          find.text(_strings.mailAccountNavigationReleaseFailed),
          findsOneWidget,
        );
        expect(
          tester
              .widget<IconButton>(_key('studio-mail-switch-account'))
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<FilledButton>(
                _key(
                  kind == MailProviderKind.ews
                      ? 'ews-connect'
                      : 'cloud-connect',
                ),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<IconButton>(_key('studio-mail-switch-account'))
              .onPressed,
          isNull,
        );
        // Only explicit Close retries a held owner. A failed retry must still
        // retain this route and prevent provider work or destination handoff.
        await _press(tester, _icon(_strings.close));
        await _until(tester, () => harness.owner.closeCalls == 2);
        expect(harness.providers, hasLength(1));
        expect(harness.authorizations, kind == MailProviderKind.ews ? 0 : 1);
        expect(harness.owner.closeCalls, 2);
        expect(harness.owner.closed, 0);
        expect(harness.storeOpens, 1);
        expect(harness.navigations, isEmpty);
        expect(find.byType(StudioMailEwsDialog), findsOneWidget);
        harness.owner.failClose = false;
        harness.owner.closeGate = Completer<void>();
        await _press(tester, _icon(_strings.close));
        await _until(tester, () => harness.owner.closeCalls == 3);
        expect(harness.owner.closed, 0);
        expect(harness.navigations, isEmpty);
        expect(find.byType(StudioMailEwsDialog), findsOneWidget);
        harness.owner.closeGate!.complete();
        await _until(
          tester,
          () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
        );
        expect(harness.owner.closed, 1);
        expect(harness.navigations, isEmpty);
        // A later explicit setup selection can route only after the old owner
        // has actually released; reopening alone performs no provider work.
        await _press(tester, find.text('Open provider'));
        await _choose(tester, harness);
        expect(
          harness.navigations.single.identity.account,
          harness.destination.account,
        );
        expect(harness.providers, hasLength(1));
        expect(harness.authorizations, kind == MailProviderKind.ews ? 0 : 1);
        expect(harness.storeOpens, 1);
      },
    );

    testWidgets(
      '${kind.name}: removed destination during owner release never dispatches a route',
      (tester) async {
        final harness = _Harness(kind);
        await _show(tester, harness);
        await _connect(tester, harness);
        harness.owner.closeGate = Completer<void>();
        await _choose(tester, harness);
        expect(harness.owner.closeCalls, 1);
        expect(harness.owner.closed, 0);
        harness.directory.records.remove(harness.destination.account.value);
        harness.owner.closeGate!.complete();
        await _pump(tester);
        expect(harness.navigations, isEmpty);
        expect(harness.providers.single.lease!.isCurrent, isFalse);
        expect(harness.owner.closed, 1);
        expect(
          find.text(_strings.mailAccountNavigationChanged),
          findsOneWidget,
        );
        expect(
          tester
              .widget<IconButton>(_key('studio-mail-switch-account'))
              .onPressed,
          isNotNull,
        );
      },
    );

    for (final replacement in ['target', 'directory']) {
      testWidgets(
        '${kind.name}: $replacement replacement drains late owner before another sign-in',
        (tester) async {
          final harness = _Harness(kind);
          harness.openGate = Completer<void>();
          harness.owner.closeGate = Completer<void>();
          await _show(tester, harness);
          await _connect(tester, harness);
          expect(harness.storeOpens, 1);
          if (replacement == 'target') {
            harness.replacementTarget =
                StudioMailAccountNavigationTarget.fromRecord(
                  harness.directory.records[harness.identity.account.value]!,
                );
          } else {
            harness.replacementDirectory = _Directory()
              ..seed(harness.identity)
              ..seed(harness.destination);
          }
          harness.updates.value++;
          await _pump(tester);
          expect(
            tester
                .widget<FilledButton>(
                  _key(
                    kind == MailProviderKind.ews
                        ? 'ews-connect'
                        : 'cloud-connect',
                  ),
                )
                .onPressed,
            isNull,
          );
          expect(harness.providers, hasLength(1));
          expect(harness.providers.single.lease!.isCurrent, isFalse);
          expect(harness.storeOpens, 1);
          harness.openGate!.complete();
          await _pump(tester);
          expect(harness.owner.loads, 0);
          expect(harness.owner.closeCalls, 1);
          expect(harness.providers, hasLength(1));
          harness.owner.closeGate!.complete();
          await _pump(tester);
          expect(harness.owner.closed, 1);
          expect(harness.providers, hasLength(1));
          await _connect(tester, harness);
          expect(harness.providers, hasLength(2));
          expect(harness.storeOpens, 2);
          expect(harness.owner.loads, 1);
          expect(find.text('Current account message'), findsOneWidget);
        },
      );
    }

    testWidgets(
      '${kind.name}: close stops bulk dispatch before saving and drains its receipt',
      (tester) async {
        final harness = _Harness(kind)..messageCount = 2;
        harness.owner.snapshot = const StudioMailStoredDraft(
          draft: _draft,
          submissionUncertain: true,
        );
        await _show(tester, harness);
        await _connect(tester, harness);
        final provider = harness.providers.single;
        final journal = harness.owner.flagJournal.journal;
        provider.mutationGate = Completer<MailResult<MailUnit>>();
        harness.owner.saveGate = Completer<void>();
        journal.resultGate = Completer<void>();
        final list = tester.widget<MailMessageList>(
          find.byType(MailMessageList),
        );
        final callback = list.onBulkAction!;
        final ids = list.items.map((item) => item.id).toList();
        expect(ids, hasLength(2));
        callback(MailBulkFlagAction.flag, ids);
        await _until(tester, () => provider.commands.length == 1);
        await _press(tester, _icon(_strings.close));
        expect(harness.owner.savedUncertainty, [true]);
        expect(provider.lease!.isCurrent, isTrue);
        callback(MailBulkFlagAction.flag, ids);
        await _pump(tester);
        expect(provider.commands, hasLength(1));

        provider.mutationGate!.complete(_success);
        await _until(tester, () => journal.recordCalls == 1);
        expect(journal.results, isEmpty);
        expect(harness.owner.closeCalls, 0);
        harness.owner.saveGate!.complete();
        await _until(tester, () => !provider.lease!.isCurrent);
        expect(harness.owner.closeCalls, 0);
        expect(find.byType(StudioMailEwsDialog), findsOneWidget);

        journal.resultGate!.complete();
        await _until(
          tester,
          () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
        );
        expect(journal.results.single.outcome, MailBulkFlagOutcome.confirmed);
        expect(journal.report!.confirmedCount, 1);
        expect(journal.report!.unattemptedCount, 1);
        expect(harness.owner.closed, 1);
        expect(harness.owner.snapshot!.submissionUncertain, isTrue);
        callback(MailBulkFlagAction.flag, ids);
        await _pump(tester);
        expect(provider.commands, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );

    for (final failPreservation in [false, true]) {
      testWidgets(
        '${kind.name}: close awaits the original marker${failPreservation ? ' and preserves the session when it fails' : ' without a duplicate save'}',
        (tester) async {
          final harness = _Harness(kind);
          harness.owner.snapshot = const StudioMailStoredDraft(
            draft: _draft,
            submissionUncertain: false,
          );
          await _show(tester, harness);
          await _connect(tester, harness);
          final provider = harness.providers.single;
          await _press(tester, _icon(_strings.compose));
          expect(find.byType(StudioMailComposeDialog), findsOneWidget);
          harness.owner.markerGate = Completer<void>();
          await _press(
            tester,
            find.widgetWithText(FilledButton, _strings.send),
          );
          await _until(
            tester,
            () => harness.owner.savedUncertainty.contains(true),
          );
          expect(find.byType(StudioMailComposeDialog), findsNothing);
          expect(provider.submissions, isEmpty);
          final beforeClose = harness.owner.saves;
          await _press(tester, _icon(_strings.close));
          // Close must share the submission's first preservation. A separate
          // save could recreate an accepted or already-enqueued draft.
          expect(harness.owner.saves, beforeClose);
          expect(harness.owner.closeCalls, 0);
          expect(provider.lease!.isCurrent, isTrue);
          expect(provider.submissions, isEmpty);

          harness.owner.failSave = failPreservation;
          harness.owner.markerGate!.complete();
          await _pump(tester);
          expect(provider.submissions, isEmpty);
          expect(harness.owner.saves, beforeClose);
          expect(find.text(_strings.sending), findsNothing);
          if (failPreservation) {
            expect(find.text(_strings.mailDraftSaveFailed), findsOneWidget);
            expect(provider.lease!.isCurrent, isTrue);
            expect(harness.owner.closeCalls, 0);
            expect(harness.owner.snapshot!.submissionUncertain, isFalse);
            expect(harness.owner.snapshot!.draft.subject, _draft.subject);
            expect(find.byType(StudioMailEwsDialog), findsOneWidget);
            expect(
              tester.widget<IconButton>(_icon(_strings.compose)).onPressed,
              isNotNull,
            );
            harness.owner.failSave = false;
            await _press(tester, _icon(_strings.close));
          }
          await _until(
            tester,
            () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
          );
          expect(provider.submissions, isEmpty);
          expect(provider.lease!.isCurrent, isFalse);
          expect(harness.owner.closeCalls, 1);
          expect(harness.owner.closed, 1);
          expect(harness.owner.saves, beforeClose + (failPreservation ? 1 : 0));
          expect(
            harness.owner.snapshot!.submissionUncertain,
            !failPreservation,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      '${kind.name}: own remembered revision permits a later explicit reconnect',
      (tester) async {
        final harness = _Harness(kind);
        await _show(tester, harness);
        await _connect(tester, harness);
        expect(
          harness.directory.records[harness.identity.account.value]!.revision,
          2,
        );
        await _press(tester, _icon(_strings.disconnect));
        expect(harness.providers, hasLength(1));
        await _connect(tester, harness);
        await _until(tester, () => harness.storeOpens == 2);
        expect(harness.providers, hasLength(2));
        expect(harness.providers.last.headers, 1);
        expect(harness.storeOpens, 2);
        expect(
          harness.directory.records[harness.identity.account.value]!.revision,
          3,
        );
      },
    );

    for (final switching in [true, false]) {
      testWidgets(
        '${kind.name}: ${switching ? 'switch' : 'close'} never exits after failed owner release',
        (tester) async {
          final harness = _Harness(kind);
          harness.owner.snapshot = const StudioMailStoredDraft(
            draft: _draft,
            submissionUncertain: true,
          );
          await _show(tester, harness);
          await _connect(tester, harness);
          harness.owner.failClose = true;
          if (switching) {
            await _choose(tester, harness);
          } else {
            await _press(tester, _icon(_strings.close));
          }
          await _until(tester, () => harness.owner.closeCalls == 1);
          await _pump(tester);
          expect(harness.navigations, isEmpty);
          expect(harness.owner.closed, 0);
          expect(harness.providers.single.lease!.isCurrent, isFalse);
          expect(find.byType(StudioMailEwsDialog), findsOneWidget);
          expect(
            find.text(_strings.mailAccountNavigationReleaseFailed),
            findsOneWidget,
          );
          expect(
            tester
                .widget<FilledButton>(
                  _key(
                    kind == MailProviderKind.ews
                        ? 'ews-connect'
                        : 'cloud-connect',
                  ),
                )
                .onPressed,
            isNull,
          );
          harness.owner.failClose = false;
          await _press(tester, _icon(_strings.close));
          await _until(
            tester,
            () => find.byType(StudioMailEwsDialog).evaluate().isEmpty,
          );
          expect(harness.owner.closeCalls, 2);
          expect(harness.owner.closed, 1);
          expect(harness.navigations, isEmpty);
          expect(harness.owner.snapshot!.submissionUncertain, isTrue);
        },
      );
    }
  }
}

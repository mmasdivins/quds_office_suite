import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show LogicalKeyboardKey, MethodCall, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_ui/quds_mail_ui.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_contact_suggestions.dart';
import 'package:quds_office_studio/studio_mail_compose.dart';
import 'package:quds_office_studio/studio_mail_compose_request.dart';
import 'package:quds_office_studio/studio_mail_bulk_status.dart';
import 'package:quds_office_studio/studio_mail_draft_store.dart';
import 'package:quds_office_studio/studio_mail_ews.dart';
import 'package:quds_office_studio/credentials/secure_storage_service.dart';
import 'package:quds_office_studio/studio_credential_storage.dart';
import 'package:quds_office_studio/studio_mail_ews_credentials.dart';
import 'package:quds_office_studio/studio_mail_account_navigation.dart';
import 'package:quds_office_studio/studio_mail_local_accounts.dart';
import 'package:quds_office_studio/studio_mail_mailbox_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quds_office_studio/studio_mail_native.dart';
import 'package:quds_office_studio/studio_mail_strings.dart';
import 'package:quds_office_studio/studio_mail_workspace_strings.dart';
import 'package:quds_office_studio/studio_strings.dart';
import 'package:quds_office_studio/studio_mail_archive_action.dart';
import 'package:quds_office_studio/studio_mail_archive_folder_action.dart';
import 'package:quds_office_studio/studio_mail_archive_strings.dart';

import 'support/mail_attachment_picker.dart';
import 'support/mail_draft_store.dart';
import 'support/mail_local_accounts.dart';

const _strings = StudioStrings(StudioLanguage.en);

final class _Contacts extends Fake implements EwsContactProvider {
  _Contacts(this.account);

  @override
  final MailAccountId account;

  static EwsContact _person(String name, String email) => EwsContact(
    fields: {EwsContactField.displayName: name, EwsContactField.email1: email},
  );

  @override
  Future<MailResult<List<EwsContact>>> contacts(
    MailOperationLease lease,
  ) async => MailSuccess([_person('Bea Sample', 'bea@example.test')]);

  @override
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  ) async => MailSuccess([_person('Beatrice', 'beatrice@example.test')]);
}

final class _RefreshCache extends Fake
    implements StudioMailDraftStore, StudioMailMailboxStoreOwner {
  _RefreshCache(MailAccountId account)
    : mailboxStore = _RefreshMailbox(account);

  @override
  final _RefreshMailbox mailboxStore;

  @override
  Future<StudioMailStoredDraft?> load() async => null;

  @override
  Future<void> close() async {}
}

final class _RefreshMailbox extends Fake
    implements StudioMailMailboxStore, StudioMailMailboxWatchStore {
  _RefreshMailbox(this.account);

  @override
  final MailAccountId account;
  final _messages = <MailMessageId, MailMessage>{};
  Future<MailMessage?> Function()? loadOverride;
  MailCachedMailboxView? view;

  @override
  Future<MailCachedMailboxView?> loadView(MailMailboxId mailbox) async =>
      view?.mailbox.id == mailbox ? view : null;

  @override
  Stream<MailResult<MailCachedMailboxView?>> watchView(MailMailboxId mailbox) =>
      Stream.multi((events) {
        events.add(MailSuccess(view?.mailbox.id == mailbox ? view : null));
      });

  @override
  Future<MailCachedMailboxView> saveView(
    MailMailbox mailbox,
    List<MailHeaderRecord> headers, {
    required bool hasMore,
    required MailOperationLease lease,
  }) async => view = MailCachedMailboxView(
    mailbox: mailbox,
    revision: (view?.revision ?? 0) + 1,
    capturedAt: DateTime.utc(2026, 12, 3),
    headers: headers,
    hasMore: hasMore,
  );

  @override
  Future<MailMessage?> loadMessage(MailHeaderRecord header) async {
    if (loadOverride case final load?) return load();
    return _messages[header.id];
  }

  @override
  Future<void> cacheMessage(
    MailHeaderRecord header,
    MailMessage message, {
    required MailOperationLease lease,
  }) async {
    _messages[header.id] = message;
  }
}

final class _GatedDraftCleanup implements StudioMailDraftStore {
  _GatedDraftCleanup(this.delegate);

  final StudioMailDraftStore delegate;
  final clearGate = Completer<void>();
  int clearCalls = 0;
  int closeCalls = 0;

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
  Future<void> clear() async {
    clearCalls++;
    await clearGate.future;
    await delegate.clear();
  }

  @override
  Future<void> close() async {
    closeCalls++;
    await delegate.close();
  }
}

class _Provider extends Fake implements MailEwsProvider, MailProviderSearch {
  _Provider(this.configuration, this.credentials);
  final MailEwsConfiguration configuration;
  final MailCredentialStore credentials;
  Completer<MailResult<MailCapabilities>>? connectGate;
  Completer<MailResult<MailMessage>>? messageGate;
  Completer<MailResult<MailHeaderPage>>? headerGate;
  MailHeaderPage Function(MailMailboxId, MailCursor?)? headerPage;
  Completer<MailSubmissionResult>? sendGate;
  MailSubmissionOutcome outcome = MailSubmissionOutcome.accepted;
  MailCapabilities supported = MailCapabilities(const [
    MailCapability.mail,
    MailCapability.folders,
    MailCapability.send,
    MailCapability.move,
    MailCapability.delete,
  ]);
  MailProblem? mutationProblem;
  Future<MailResult<MailUnit>> Function(MailOperation, MailOperationLease)?
  mutationHandler;
  bool failConnection = false;
  MailProblem? mailboxProblem;
  int connects = 0;
  int lists = 0;
  int reads = 0;
  String firstMessageId = 'one';
  bool replyParticipants = false;
  MailEnvelope? envelopeOverride;
  void Function()? onSubmit;
  final List<MailCursor?> cursors = [];
  final List<int> headerLimits = [];
  final List<MailOperation> commands = [];
  final List<MailPreparedMessage> submissions = [];
  final List<String> attempts = [];
  MailOperationLease? lastLease;

  @override
  Set<MailProviderSearchField> searchFields = const {};
  Future<MailResult<MailProviderSearchResult>> Function(
    MailProviderSearchRequest,
    MailOperationLease,
  )?
  searchHandler;

  @override
  Future<MailResult<MailProviderSearchResult>> search(
    MailProviderSearchRequest request, {
    required MailOperationLease lease,
  }) async =>
      searchHandler?.call(request, lease) ??
      const MailFailure(MailProblem(MailProblemCode.unsupported));

  @override
  MailAccountId get account => configuration.account;
  MailMailboxId box(String name) => MailMailboxId(name, account: account);
  MailOpaqueIdentity identity(String id) => MailOpaqueIdentity(
    account: account,
    provider: MailProviderKind.ews,
    value: id,
  );

  MailHeaderRecord header(
    String id,
    String subject, {
    MailMessageFlags? flags = const MailMessageFlags(),
    MailEnvelope? envelope,
  }) => MailHeaderRecord(
    id: MailMessageId(id),
    remote: identity(id),
    envelope:
        envelope ??
        MailEnvelope(
          subject: subject,
          from: [const MailAddress('writer@example.test')],
        ),
    flags: flags,
  );

  MailMessage message() {
    final bytes = utf8.encode(
      'From: Writer <writer@example.test>\r\n'
      'To: Reader <reader@example.test>${replyParticipants ? ', teammate@example.test' : ''}\r\n'
      '${replyParticipants ? 'Reply-To: author@example.test\r\nCc: copied@example.test\r\nMessage-ID: <parent@example.test>\r\nReferences: <root@example.test>\r\n' : ''}'
      'Subject: First Exchange message\r\n'
      'Bcc: hidden@example.test\r\nX-Preserved:  original\r\n\tfolding\r\n'
      'MIME-Version: 1.0\r\nContent-Type: multipart/mixed; boundary=fixture\r\n'
      '\r\n--fixture\r\nContent-Type: text/plain; charset=utf-8\r\n'
      '\r\nA message from Exchange.\r\n'
      '--fixture\r\nContent-Type: application/octet-stream\r\n'
      'Content-Disposition: attachment; filename=example.txt\r\n'
      'Content-Transfer-Encoding: base64\r\n\r\nZXhhbXBsZQ==\r\n'
      '--fixture--\r\n',
    );
    final parsed = const QudsMimeCodec().parse(bytes).message!;
    return MailMessage(
      raw: parsed.raw,
      envelope: envelopeOverride ?? parsed.envelope,
      body: parsed.body,
      attachments: parsed.attachments,
      remoteIdentity: identity(firstMessageId),
      localId: MailMessageId(firstMessageId),
    );
  }

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async {
    connects++;
    lastLease = lease;
    if (failConnection) throw StateError('private-password-and-server-text');
    return connectGate == null
        ? MailSuccess(supported)
        : await connectGate!.future;
  }

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async {
    lists++;
    lastLease = lease;
    if (mailboxProblem case final problem?) return MailFailure(problem);
    return MailSuccess(
      customMailboxes ??
          [
            MailMailbox(id: box('inbox'), displayName: 'Inbox'),
            MailMailbox(id: box('archive'), displayName: 'Archive'),
          ],
    );
  }

  List<MailMailbox>? customMailboxes;

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async {
    cursors.add(cursor);
    headerLimits.add(limit);
    lastLease = lease;
    expect(limit, inInclusiveRange(1, 50));
    if (headerGate case final gate?) return gate.future;
    if (headerPage case final page?) return MailSuccess(page(mailbox, cursor));
    if (mailbox.value == 'archive') {
      return MailSuccess(
        MailHeaderPage(
          messages: [header('archive-message', 'Archived message')],
        ),
      );
    }
    return MailSuccess(
      MailHeaderPage(
        messages: [
          cursor == null
              ? header(firstMessageId, 'First Exchange message')
              : header('two', 'Second Exchange message'),
        ],
        next: cursor == null
            ? MailCursor(mailbox: mailbox, value: 'next-page')
            : null,
      ),
    );
  }

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async {
    reads++;
    lastLease = lease;
    return messageGate == null
        ? MailSuccess(message())
        : await messageGate!.future;
  }

  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation operation,
    MailOperationLease lease,
  ) async {
    commands.add(operation);
    lastLease = lease;
    if (mutationHandler case final handler?) return handler(operation, lease);
    return mutationProblem == null
        ? const MailSuccess(MailUnit.value)
        : MailFailure(mutationProblem!);
  }

  @override
  Future<MailSubmissionResult> submit(
    MailPreparedMessage message, {
    required String attemptId,
    required MailOperationLease lease,
  }) async {
    onSubmit?.call();
    submissions.add(message);
    attempts.add(attemptId);
    lastLease = lease;
    return sendGate == null
        ? MailSubmissionResult(
            attemptId: attemptId,
            outcome: outcome,
            sentCopySaved: outcome == MailSubmissionOutcome.accepted
                ? true
                : null,
          )
        : await sendGate!.future;
  }
}

Future<void> _pump(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<void> _waitForMailIdle(WidgetTester tester) async {
  for (var frame = 0; frame < 60 && _bulkList(tester).busy; frame++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(_bulkList(tester).busy, isFalse);
}

Future<void> _waitForHostDismissal(WidgetTester tester) async {
  final route = find.byType(StudioMailEwsDialog);
  // A gated release can finish after the ordinary pump starts its last frame.
  // Drain real microtasks and allow the subsequent route animation to finish.
  for (var frame = 0; frame < 40 && route.evaluate().isNotEmpty; frame++) {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 25));
  }
}

Finder _field(String key) => find.byKey(ValueKey(key));
Finder _iconButton(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == tooltip,
);

Future<void> _show(
  WidgetTester tester,
  StudioEwsProviderFactory factory, {
  Size size = const Size(1280, 900),
  StudioMailArchiveWriter? archiveWriter,
  StudioMailArchiveFolderWriter? archiveFolderWriter,
  MemoryStudioMailDrafts? drafts,
  StudioMailDraftStoreFactory? draftStoreFactory,
  StudioCredentialStorage? credentialStorage,
  StudioMailLocalAccountStore? directory,
  StudioMailAccountNavigationTarget? initialAccount,
  StudioContactProviderFactory? contacts,
  ValueChanged<VoidCallback?>? registerNewItem,
}) async {
  final draftStorage = drafts ?? MemoryStudioMailDrafts();
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => StudioMailEwsDialog(
                draftStoreFactory: draftStoreFactory ?? draftStorage.open,
                strings: _strings,
                providerFactory: factory,
                contactProviderFactory: contacts,
                registerNewItem: registerNewItem,
                sharedCredentialStorage: credentialStorage,
                localAccountStore: directory,
                initialAccount: initialAccount,
                autoConnectSaved: initialAccount != null,
                archiveWriter: archiveWriter,
                archiveFolderWriter: archiveFolderWriter,
              ),
            ),
            child: const Text('Open Exchange'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open Exchange'));
  await _pump(tester);
}

Future<void> _settings(
  WidgetTester tester, {
  String endpoint = 'https://mail.example.test/EWS/Exchange.asmx',
}) async {
  await tester.enterText(_field('ews-endpoint'), endpoint);
  await tester.enterText(_field('ews-mailbox'), 'reader@example.test');
  await tester.enterText(_field('ews-login'), r'EXAMPLE\reader');
  await tester.enterText(_field('ews-password'), 'ephemeral-test-password');
  await tester.ensureVisible(_field('ews-connect'));
  await _pump(tester);
}

Future<void> _connect(WidgetTester tester) async {
  await _settings(tester);
  await tester.tap(_field('ews-connect'));
  await _pump(tester);
}

Finder _composerField(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Future<void> _compose(
  WidgetTester tester, {
  String to = 'recipient@example.test',
  String cc = '',
  String bcc = '',
  Future<void> Function()? beforeSend,
}) async {
  await tester.tap(find.byTooltip(_strings.compose));
  await _pump(tester);
  await tester.enterText(_composerField(_strings.to), to);
  if (cc.isNotEmpty || bcc.isNotEmpty) {
    await tester.tap(find.text(_strings.mailCopyRecipients));
    await _pump(tester);
    await tester.enterText(_composerField(_strings.mailCc), cc);
    await tester.enterText(_composerField(_strings.mailBcc), bcc);
  }
  await tester.enterText(_composerField(_strings.subject), 'EWS send');
  tester
      .widget<QudsWordEditor>(find.byType(QudsWordEditor))
      .controller
      .insertText('Composed in the existing Word editor.');
  await tester.pump();
  await beforeSend?.call();
  await tester.ensureVisible(find.widgetWithText(FilledButton, _strings.send));
  await tester.tap(find.widgetWithText(FilledButton, _strings.send));
  await _pump(tester);
}

MailResult<MailArchiveImportResult> _archiveSuccess(MailMessage message) =>
    MailSuccess(
      MailArchiveImportResult(
        entry: MailArchiveEntry(
          id: message.raw.sha256,
          envelope: message.envelope,
          archivedAt: DateTime.utc(2026, 11, 19),
          byteLength: message.raw.length,
          attachmentCount: message.attachments.length,
          indexTruncated: false,
          attachmentTextIndexed: 0,
          attachmentTextSkipped: 0,
        ),
        duplicate: false,
        originAdded: true,
      ),
    );

MailArchiveRunReport _folderReport() => MailArchiveRunReport(
  status: MailArchiveRunStatus.completed,
  pages: 2,
  processed: 4,
  saved: 3,
  duplicates: 1,
  failed: 0,
  bytes: 300,
  elapsedMicroseconds: 1000,
  observerErrors: 0,
  failures: const [],
  droppedFailures: 0,
);

MailMessageList _bulkList(WidgetTester tester) =>
    tester.widget<MailMessageList>(find.byType(MailMessageList));

StudioMailBulkStatus _bulkStatus(WidgetTester tester) =>
    tester.widget<StudioMailBulkStatus>(find.byType(StudioMailBulkStatus));

void _expectBulkCounts(
  WidgetTester tester,
  int confirmed,
  int failed,
  int uncertain,
  int unattempted,
) {
  final report = _bulkStatus(tester).report;
  expect(report.confirmedCount, confirmed);
  expect(report.failedCount, failed);
  expect(report.uncertainCount, uncertain);
  expect(report.unattemptedCount, unattempted);
  expect(
    find.textContaining(
      '$confirmed confirmed · $failed failed · $uncertain uncertain · '
      '$unattempted not attempted',
    ),
    findsOneWidget,
  );
  expect(find.text('Confirmed: $confirmed'), findsOneWidget);
  expect(find.text('Failed: $failed'), findsOneWidget);
  expect(find.text('Uncertain: $uncertain'), findsOneWidget);
  expect(find.text('Not attempted: $unattempted'), findsOneWidget);
}

List<MailHeaderRecord> _bulkHeaders(_Provider provider) => [
  provider.header('one', 'First Exchange message'),
  provider.header('two', 'Second Exchange message'),
  provider.header('three', 'Third Exchange message'),
];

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

/// Opening an unread message marks it read and changes nothing else.
final _openedRead = [
  isA<MailSetRead>().having((command) => command.read, 'read', true),
];

final class _ActiveSyncRichProvider extends _Provider
    implements
        MailFolderPushProvider,
        MailOofProvider,
        MailFolderManagementProvider,
        MailMeetingResponder,
        MailSmartComposeProvider {
  _ActiveSyncRichProvider(super.configuration, super.credentials) {
    customMailboxes = [
      MailMailbox(id: box('inbox'), displayName: 'Inbox', isInbox: true),
      MailMailbox(id: box('archive'), displayName: 'Archive'),
    ];
  }

  Completer<MailResult<MailPushNotification>>? pushGate;
  int pushWaits = 0;
  MailOofSettings oof = (
    state: MailOofState.disabled,
    startTime: null,
    endTime: null,
    internal: (enabled: false, body: '', html: false),
    externalKnown: (enabled: false, body: '', html: false),
    externalUnknown: (enabled: false, body: '', html: false),
  );
  MailOofSettings? savedOof;
  final folderActions = <String>[];
  final meetingResponses = <(String, EwsMeetingResponse)>[];
  final smartCalls = <({bool forward, String source, bool replaceMime})>[];
  bool inviteAttachment = false;

  @override
  MailMessage message() {
    final base = super.message();
    if (!inviteAttachment) return base;
    return MailMessage(
      raw: base.raw,
      envelope: base.envelope,
      body: base.body,
      attachments: [
        ...base.attachments,
        MailAttachment(
          partPath: '2',
          mediaType: 'text/calendar; method=REQUEST',
          displayName: 'invite.ics',
          content: MailBytes(
            utf8.encode(
              'BEGIN:VCALENDAR\r\nMETHOD:REQUEST\r\nBEGIN:VEVENT\r\n'
              'SUMMARY:Budget Review\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n',
            ),
          ),
        ),
      ],
      remoteIdentity: base.remoteIdentity,
      localId: base.localId,
    );
  }

  @override
  Future<MailResult<String?>> respondToMeetingMessage(
    MailRemoteIdentity message,
    EwsMeetingResponse response, {
    required MailOperationLease lease,
  }) async {
    meetingResponses.add(((message as MailOpaqueIdentity).value, response));
    return const MailSuccess('cal-99');
  }

  @override
  Future<MailSubmissionResult> sendSmartReplyOrForward({
    required bool forward,
    required MailRemoteIdentity source,
    required MailPreparedMessage message,
    required String attemptId,
    required MailOperationLease lease,
    bool replaceMime = false,
  }) async {
    smartCalls.add((
      forward: forward,
      source: (source as MailOpaqueIdentity).value,
      replaceMime: replaceMime,
    ));
    submissions.add(message);
    attempts.add(attemptId);
    return MailSubmissionResult(
      attemptId: attemptId,
      outcome: MailSubmissionOutcome.accepted,
      sentCopySaved: true,
    );
  }

  @override
  Future<MailResult<MailPushNotification>> waitForFolderChanges(
    MailMailboxId mailbox, {
    int heartbeatSeconds = 480,
    required MailOperationLease lease,
  }) async {
    pushWaits++;
    final gate = pushGate;
    if (gate != null && !gate.isCompleted) {
      return gate.future;
    }
    return const MailFailure(MailProblem(MailProblemCode.cancelled));
  }

  @override
  Future<MailResult<MailOofSettings>> getOutOfOffice({
    bool html = false,
    required MailOperationLease lease,
  }) async => MailSuccess(oof);

  @override
  Future<MailResult<MailUnit>> setOutOfOffice(
    MailOofSettings settings, {
    required MailOperationLease lease,
  }) async {
    oof = settings;
    savedOof = settings;
    return const MailSuccess(MailUnit.value);
  }

  @override
  Future<MailResult<MailMailbox>> createMailFolder({
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) async {
    folderActions.add('create:$displayName');
    final created = MailMailbox(id: box('projects'), displayName: displayName);
    customMailboxes = [...customMailboxes!, created];
    return MailSuccess(created);
  }

  @override
  Future<MailResult<MailUnit>> renameMailFolder({
    required MailMailboxId mailbox,
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) async {
    folderActions.add('rename:${mailbox.value}:$displayName');
    customMailboxes = [
      for (final item in customMailboxes!)
        item.id == mailbox
            ? MailMailbox(
                id: item.id,
                displayName: displayName,
                isInbox: item.isInbox,
              )
            : item,
    ];
    return const MailSuccess(MailUnit.value);
  }

  @override
  Future<MailResult<MailUnit>> deleteMailFolder({
    required MailMailboxId mailbox,
    required MailOperationLease lease,
  }) async {
    folderActions.add('delete:${mailbox.value}');
    customMailboxes = [
      for (final item in customMailboxes!)
        if (item.id != mailbox) item,
    ];
    return const MailSuccess(MailUnit.value);
  }
}

void main() {
  testWidgets(
    'ActiveSync push notifications, Out-of-Office dialog, and folder management work in Studio Mail',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      late _ActiveSyncRichProvider provider;
      final pushGate = Completer<MailResult<MailPushNotification>>();
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _ActiveSyncRichProvider(configuration, credentials)
              ..pushGate = pushGate,
      );
      await _connect(tester);
      final initialFetches = provider.cursors.length;
      expect(provider.pushWaits, 1);

      // Push notification triggers an immediate inbox check without waiting.
      pushGate.complete(
        const MailSuccess((
          hasChanges: true,
          changedFolderIds: ['inbox'],
          recommendedHeartbeatSeconds: 480,
        )),
      );
      await _pump(tester);
      expect(provider.cursors.length, greaterThan(initialFetches));

      // Out-of-Office dialog loads and saves settings.
      final oofBtn = _field('studio-mail-out-of-office');
      expect(oofBtn, findsOneWidget);
      await tester.tap(oofBtn);
      await _pump(tester);
      await tester.tap(find.text(_strings.mailOofOn));
      await _pump(tester);
      await tester.enterText(_field('mail-oof-internal'), 'Away until Monday');
      await tester.tap(_field('mail-oof-save'));
      await _pump(tester);
      expect(provider.savedOof?.state, MailOofState.enabled);
      expect(provider.savedOof?.internal?.body, 'Away until Monday');

      // Folder management: create -> rename -> delete.
      await tester.tap(_field('studio-mail-create-folder'));
      await _pump(tester);
      await tester.enterText(_field('mail-folder-name-input'), 'Projects');
      await tester.tap(_field('mail-folder-confirm'));
      await _pump(tester);
      expect(provider.folderActions, contains('create:Projects'));
      expect(find.text('Projects'), findsOneWidget);

      await tester.tap(_field('studio-mail-folder-menu-projects'));
      await _pump(tester);
      await tester.tap(find.text(_strings.mailRenameFolder));
      await _pump(tester);
      await tester.enterText(_field('mail-folder-name-input'), 'Projects 2026');
      await tester.tap(_field('mail-folder-confirm'));
      await _pump(tester);
      expect(provider.folderActions, contains('rename:projects:Projects 2026'));
      expect(find.text('Projects 2026'), findsOneWidget);

      await tester.tap(_field('studio-mail-folder-menu-projects'));
      await _pump(tester);
      await tester.tap(find.text(_strings.mailDeleteFolder));
      await _pump(tester);
      await tester.tap(_field('mail-folder-confirm'));
      await _pump(tester);
      expect(provider.folderActions, contains('delete:projects'));
      expect(find.text('Projects 2026'), findsNothing);
    },
  );

  testWidgets(
    'inline Inbox meeting invite responses and SmartReply work in Studio Mail',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      late _ActiveSyncRichProvider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _ActiveSyncRichProvider(configuration, credentials)
              ..inviteAttachment = true,
      );
      await _connect(tester);
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);

      // Inline meeting invite banner renders Accept / Tentative / Decline.
      expect(_field('studio-mail-meeting-banner'), findsOneWidget);
      await tester.tap(_field('mail-meeting-accept'));
      await _pump(tester);
      expect(provider.meetingResponses, [('one', EwsMeetingResponse.accept)]);
      expect(find.text(_strings.mailMeetingResponded), findsOneWidget);

      // Replying uses SmartReply on MailSmartComposeProvider.
      await tester.tap(_iconButton(_strings.reply));
      await _pump(tester);
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, _strings.send),
      );
      await tester.tap(find.widgetWithText(FilledButton, _strings.send));
      await _pump(tester);
      expect(provider.smartCalls, [
        (forward: false, source: 'one', replaceMime: true),
      ]);
    },
  );
  testWidgets('a refused EWS connection can switch to ActiveSync explicitly', (
    tester,
  ) async {
    final requests = <MailEwsConfiguration>[];
    await _show(tester, (configuration, credentials) {
      requests.add(configuration);
      return _Provider(configuration, credentials)
        ..mailboxProblem = configuration.usesActiveSync
            ? null
            : const MailProblem(MailProblemCode.permissionDenied);
    });
    await _connect(tester);
    expect(find.text(_strings.ewsAccessFailed), findsOneWidget);
    expect(requests, hasLength(1));

    final useActiveSync = _field('ews-use-activesync');
    await tester.ensureVisible(useActiveSync);
    await tester.tap(useActiveSync);
    await _pump(tester);
    expect(requests, hasLength(1));
    expect(
      tester.widget<TextField>(_field('ews-endpoint')).controller!.text,
      'https://mail.example.test/Microsoft-Server-ActiveSync',
    );
    expect(
      tester.widget<TextField>(_field('ews-login')).controller!.text,
      r'EXAMPLE\reader',
    );
    await tester.enterText(_field('ews-password'), 'test-password');
    await tester.ensureVisible(_field('ews-connect'));
    await tester.tap(_field('ews-connect'));
    await _pump(tester);
    expect(requests, hasLength(2));
    expect(requests.last.usesActiveSync, isTrue);
    expect(requests.last.authentication, MailEwsAuthentication.basic);
    expect(requests.last.account, isNot(requests.first.account));
    expect(find.text('First Exchange message'), findsOneWidget);
  });

  testWidgets(
    'ActiveSync offers the device lock only after a policy requirement',
    (tester) async {
      const channel = MethodChannel('crispoffice/exchange-policy');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _show(
        tester,
        (configuration, credentials) =>
            _Provider(configuration, credentials)
              ..mailboxProblem = const MailProblem(
                MailProblemCode.permissionDenied,
                requiredDeviceInactivityLock: Duration(seconds: 900),
              ),
      );
      final enable = _field('ews-enable-device-lock');
      expect(enable, findsNothing);
      await _settings(
        tester,
        endpoint: 'https://mail.example.test/Microsoft-Server-ActiveSync',
      );
      await tester.tap(_field('ews-connect'));
      await _pump(tester);
      expect(
        find.text(_strings.ewsActiveSyncLockRequired(900)),
        findsOneWidget,
      );
      expect(calls, isEmpty);
      await tester.ensureVisible(enable);
      await tester.tap(enable);
      await _pump(tester);
      expect(calls.single.method, 'applyInactivityLock');
      expect(calls.single.arguments, 900);
      expect(find.text(_strings.ewsActiveSyncLockReady), findsOneWidget);
      expect(enable, findsNothing);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
  testWidgets(
    'Exchange checks at the configured interval and preserves the reader',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
      );
      await _connect(tester);
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);
      expect(find.byType(MailMessageView), findsOneWidget);
      final firstCalls = provider.cursors.length;
      expect(
        find.byKey(const ValueKey('mail-list-fetch-status')),
        findsNothing,
      );

      final gate = provider.headerGate =
          Completer<MailResult<MailHeaderPage>>();
      await tester.pump(const Duration(minutes: 4));
      expect(provider.cursors.length, firstCalls);
      await tester.pump(const Duration(minutes: 1));
      expect(provider.cursors.length, firstCalls + 1);
      expect(find.text('Checking for new mail…'), findsOneWidget);
      expect(find.byType(MailMessageView), findsOneWidget);
      await tester.pump(const Duration(minutes: 5));
      expect(provider.cursors.length, firstCalls + 1);

      gate.complete(
        MailSuccess(
          MailHeaderPage(
            messages: [
              provider.header('new', 'New Exchange message'),
              provider.header(
                provider.firstMessageId,
                'First Exchange message',
              ),
            ],
          ),
        ),
      );
      await _pump(tester);
      expect(find.text('New Exchange message'), findsOneWidget);
      expect(find.byType(MailMessageView), findsOneWidget);
      expect(
        find.byKey(const ValueKey('mail-list-fetch-status')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Exchange shows a background authentication failure until a poll succeeds',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
      );
      await _connect(tester);
      final firstPoll = provider.headerGate =
          Completer<MailResult<MailHeaderPage>>();
      await tester.pump(const Duration(minutes: 5));
      firstPoll.complete(
        const MailFailure(MailProblem(MailProblemCode.authenticationRequired)),
      );
      await _pump(tester);
      expect(find.text(_strings.ewsAuthenticationFailed), findsOneWidget);
      expect(find.text('First Exchange message'), findsOneWidget);

      provider.headerGate = null;
      await tester.pump(const Duration(minutes: 5));
      await _pump(tester);
      expect(find.text(_strings.ewsAuthenticationFailed), findsNothing);
      expect(find.text('First Exchange message'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Exchange password can be remembered, reused after reopening, and forgotten',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final backend = InMemorySecureStorage();
      final storage = StudioCredentialStorage(
        systemStorageFactory: () async => backend,
      );
      addTearDown(storage.dispose);
      final directory = MemoryMailLocalAccounts();
      final account = StudioMailDraftAccount(
        provider: 'ews',
        endpoint: 'https://mail.example.test/EWS/Exchange.asmx',
        login: jsonEncode(['', r'EXAMPLE\reader']),
        sender: 'reader@example.test',
      );
      final providers = <_Provider>[];
      _Provider factory(
        MailEwsConfiguration config,
        MailCredentialStore credentials,
      ) {
        final result = _Provider(config, credentials);
        providers.add(result);
        return result;
      }

      Future<void> tapKey(String key) async {
        final button = _field(key);
        await tester.ensureVisible(button);
        await tester.tap(button);
        await _pump(tester);
      }

      await _show(
        tester,
        factory,
        credentialStorage: storage,
        directory: directory,
      );
      await _settings(tester);
      expect(
        tester.widget<CheckboxListTile>(_field('ews-remember-password')).value,
        isFalse,
      );
      await tapKey('ews-remember-password');
      await tapKey('ews-connect');
      expect(providers.single.connects, 1);
      expect(find.byType(MailMessageList), findsOneWidget);
      final repository = StudioMailEwsCredentials(storage);
      final saved = await repository.open(account, MailEwsAuthentication.ntlm);
      expect(saved.password, 'ephemeral-test-password');

      directory.seed(account);
      await tester.tap(find.byTooltip(_strings.close));
      await _waitForHostDismissal(tester);
      await tester.tap(find.text('Open Exchange'));
      await _pump(tester);
      await tapKey('ews-choose-account');
      await tapKey('studio-mail-navigation-account-${account.account.value}');
      await tapKey('studio-mail-account-navigation-continue');
      expect(
        tester.widget<TextField>(_field('ews-password')).controller!.text,
        isEmpty,
      );
      await tapKey('ews-connect');
      expect(providers, hasLength(2));
      expect(providers.last.configuration.account, account.account);
      final loaded = await providers.last.credentials.load(
        providers.last.configuration.credential,
      );
      expect(loaded, isA<MailSuccess<MailCredentialRecord?>>());
      expect(
        utf8.decode(
          (loaded as MailSuccess<MailCredentialRecord?>)
              .value!
              .opaqueData
              .bytes,
        ),
        'ephemeral-test-password',
      );

      await tester.tap(find.byTooltip(_strings.disconnect));
      await _pump(tester);
      await tapKey('ews-forget-password');
      await tapKey('ews-confirm-forget-password');
      expect(
        (await repository.open(account, MailEwsAuthentication.ntlm)).password,
        isNull,
      );
      expect(directory.records, contains(account.account.value));
      await tapKey('ews-connect-saved');
      expect(find.text(_strings.ewsSavedCredentialUnavailable), findsOneWidget);
      expect(providers, hasLength(2));
    },
  );

  testWidgets('saved Basic Exchange inbox uses its password automatically', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StudioCredentialStorage(
      systemStorageFactory: () async => InMemorySecureStorage(),
    );
    addTearDown(storage.dispose);
    final identity = StudioMailDraftAccount(
      provider: 'ews',
      endpoint: 'https://mail.example.test/EWS/Exchange.asmx',
      login: jsonEncode(['', r'EXAMPLE\reader']),
      sender: 'reader@example.test',
    );
    final directory = MemoryMailLocalAccounts()..seed(identity);
    final snapshot = await StudioMailEwsCredentials(
      storage,
    ).open(identity, MailEwsAuthentication.basic);
    await snapshot.save('saved-basic-secret', isCurrent: () => true);
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
      credentialStorage: storage,
      directory: directory,
      initialAccount: StudioMailAccountNavigationTarget.fromRecord(
        (await directory.load()).single,
      ),
    );
    await _pump(tester);
    expect(find.byType(MailMessageList), findsOneWidget);
    expect(provider.configuration.authentication, MailEwsAuthentication.basic);
    final credential = await provider.credentials.load(
      provider.configuration.credential,
    );
    expect(credential, isA<MailSuccess<MailCredentialRecord?>>());
    expect(
      utf8.decode(
        (credential as MailSuccess<MailCredentialRecord?>)
            .value!
            .opaqueData
            .bytes,
      ),
      'saved-basic-secret',
    );
    expect(find.byKey(const ValueKey('ews-password')), findsNothing);
  });

  testWidgets('Exchange opt-in never saves a rejected sign-in', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final backend = InMemorySecureStorage();
    final storage = StudioCredentialStorage(
      systemStorageFactory: () async => backend,
    );
    addTearDown(storage.dispose);
    await _show(
      tester,
      (config, credentials) =>
          _Provider(config, credentials)..failConnection = true,
      credentialStorage: storage,
    );
    await _settings(tester);
    await tester.ensureVisible(_field('ews-remember-password'));
    await tester.tap(_field('ews-remember-password'));
    await tester.ensureVisible(_field('ews-connect'));
    await tester.tap(_field('ews-connect'));
    await _pump(tester);
    final identity = StudioMailDraftAccount(
      provider: 'ews',
      endpoint: 'https://mail.example.test/EWS/Exchange.asmx',
      login: jsonEncode(['', r'EXAMPLE\reader']),
      sender: 'reader@example.test',
    );
    expect(
      (await StudioMailEwsCredentials(
        storage,
      ).open(identity, MailEwsAuthentication.ntlm)).password,
      isNull,
    );
    expect(find.text(_strings.mailConnectionFailed), findsOneWidget);
  });

  testWidgets('a changed password replaces the existing saved credential', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final backend = InMemorySecureStorage();
    final storage = StudioCredentialStorage(
      systemStorageFactory: () async => backend,
    );
    addTearDown(storage.dispose);
    final identity = StudioMailDraftAccount(
      provider: 'ews',
      endpoint: 'https://mail.example.test/EWS/Exchange.asmx',
      login: jsonEncode(['', r'EXAMPLE\reader']),
      sender: 'reader@example.test',
    );
    final repository = StudioMailEwsCredentials(storage);
    await (await repository.open(
      identity,
      MailEwsAuthentication.ntlm,
    )).save('stale-secret', isCurrent: () => true);

    await _show(
      tester,
      (configuration, credentials) => _Provider(configuration, credentials),
      credentialStorage: storage,
    );
    await _settings(tester);
    expect(
      tester.widget<CheckboxListTile>(_field('ews-remember-password')).value,
      isFalse,
    );
    await tester.tap(_field('ews-connect'));
    await _pump(tester);
    expect(find.byType(MailMessageList), findsOneWidget);
    expect(
      (await repository.open(identity, MailEwsAuthentication.ntlm)).password,
      'ephemeral-test-password',
    );
  });

  testWidgets('submitting loaded mail search searches the selected folder', (
    tester,
  ) async {
    late _Provider provider;
    final requests = <MailProviderSearchRequest>[];
    await _show(tester, (configuration, credentials) {
      provider = _Provider(configuration, credentials)
        ..searchFields = const {MailProviderSearchField.any};
      provider.searchHandler = (request, lease) async {
        lease.checkCurrent();
        requests.add(request);
        return MailSuccess(
          MailProviderSearchResult(
            mailbox: request.mailbox,
            messages: [provider.header('older-match', 'Older sent message')],
            hasMore: false,
          ),
        );
      };
      return provider;
    });
    await _connect(tester);
    await tester.tap(find.text('Archive'));
    await _pump(tester);
    final field = _field('mail-list-search');
    await tester.enterText(field, 'logo');
    await _pump(tester);
    expect(requests, isEmpty);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _pump(tester);
    expect(requests.single.query, 'logo');
    expect(requests.single.field, MailProviderSearchField.any);
    expect(requests.single.mailbox, provider.box('archive'));
    expect(find.text('Older sent message'), findsOneWidget);
    expect(provider.reads, 0);
    expect(provider.commands, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester);
  });

  testWidgets(
    'provider search opens a result outside the loaded mailbox page',
    (tester) async {
      late _Provider provider;
      MailProviderSearchRequest? observed;
      await _show(tester, (configuration, credentials) {
        provider = _Provider(configuration, credentials)
          ..searchFields = const {
            MailProviderSearchField.body,
            MailProviderSearchField.subject,
          };
        provider.searchHandler = (request, lease) async {
          observed = request;
          lease.checkCurrent();
          provider.firstMessageId = 'search-only';
          return MailSuccess(
            MailProviderSearchResult(
              mailbox: request.mailbox,
              messages: [provider.header('search-only', 'Search-only result')],
              hasMore: false,
              totalCount: 1,
              countPrecision: MailSearchCountPrecision.exact,
            ),
          );
        };
        return provider;
      });
      await _connect(tester);
      await tester.tap(find.byTooltip('Export automation snapshot'));
      await _pump(tester);
      expect(
        find.textContaining('loaded headers in this mailbox'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await _pump(tester);
      expect(find.text('Choose file'), findsNothing);
      expect(find.text('Search-only result'), findsNothing);
      await tester.tap(_field('studio-mail-open-server-search'));
      await _pump(tester);
      await tester.enterText(_field('studio-mail-server-query'), 'invoice');
      await tester.tap(_field('studio-mail-server-run'));
      await _pump(tester);
      expect(observed?.mailbox, provider.box('inbox'));
      expect(observed?.maxResults, 50);
      expect(observed?.field, MailProviderSearchField.body);
      expect(provider.reads, 0);
      expect(provider.commands, isEmpty);
      expect(find.text('Search-only result'), findsOneWidget);
      await tester.tap(_field('studio-mail-server-result-search-only'));
      await _pump(tester);
      expect(provider.reads, 1);
      expect(provider.commands, _openedRead);
      expect(find.byType(MailMessageView), findsOneWidget);
      await tester.tap(find.byTooltip('Live MCP access'));
      await _pump(tester);
      expect(find.text('Grant live read access'), findsOneWidget);
      final textOption = find.widgetWithText(
        CheckboxListTile,
        'Include plain text from this open email',
      );
      expect(textOption, findsOneWidget);
      expect(tester.widget<CheckboxListTile>(textOption).value, isFalse);
      await tester.tap(find.text('Cancel'));
      await _pump(tester);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(tester);
    },
  );

  testWidgets(
    'EWS bulk assigns each explicit value to checked targets without opening mail',
    (tester) async {
      late _Provider provider;
      await _show(tester, (configuration, credentials) {
        provider = _Provider(configuration, credentials);
        provider.headerPage = (mailbox, cursor) =>
            MailHeaderPage(messages: _bulkHeaders(provider));
        return provider;
      });
      await _connect(tester);
      for (final action in MailBulkFlagAction.values.where(
        (action) => action.isFlagAction,
      )) {
        _bulkList(tester).onBulkAction!(action, [
          'ews-message-three',
          'ews-message-two',
        ]);
        await _pump(tester);
      }
      expect(
        provider.commands.map(
          (command) => (command.message as MailOpaqueIdentity).value,
        ),
        ['three', 'two', 'three', 'two', 'three', 'two', 'three', 'two'],
      );
      expect(
        provider.commands.whereType<MailSetRead>().map(
          (command) => command.read,
        ),
        [true, true, false, false],
      );
      expect(
        provider.commands.whereType<MailSetFlagged>().map(
          (command) => command.flagged,
        ),
        [true, true, false, false],
      );
      expect(
        provider.commands.map((command) => command.id).toSet(),
        hasLength(8),
      );
      expect(provider.reads, 0);
      expect(provider.cursors, hasLength(1));
      expect(_bulkList(tester).selectedId, isNull);
      _expectBulkCounts(tester, 2, 0, 0, 0);
    },
  );

  testWidgets(
    'EWS bulk leaves the independently open message and reader unchanged',
    (tester) async {
      late _Provider provider;
      await _show(tester, (configuration, credentials) {
        provider = _Provider(configuration, credentials);
        provider.headerPage = (mailbox, cursor) =>
            MailHeaderPage(messages: _bulkHeaders(provider));
        return provider;
      });
      await _connect(tester);
      _bulkList(tester).onOpen('ews-message-one');
      await _pump(tester);
      final reader = tester
          .widget<MailMessageView>(find.byType(MailMessageView))
          .controller;
      final ids = ['ews-message-two', 'ews-message-three'];
      _bulkList(tester).onBulkAction!(MailBulkFlagAction.flag, ids);
      ids.clear();
      await _pump(tester);
      expect(_bulkList(tester).selectedId, 'ews-message-one');
      expect(
        tester.widget<MailMessageView>(find.byType(MailMessageView)).controller,
        same(reader),
      );
      expect(_bulkList(tester).items.map((item) => item.isFlagged), [
        false,
        true,
        true,
      ]);
      expect(provider.reads, 1);
      expect(provider.cursors, hasLength(1));
    },
  );

  testWidgets('EWS bulk observes only the confirmed target flag', (
    tester,
  ) async {
    late _Provider provider;
    await _show(tester, (configuration, credentials) {
      provider = _Provider(configuration, credentials);
      provider.headerPage = (mailbox, cursor) => MailHeaderPage(
        messages: [
          provider.header('one', 'Unknown', flags: null),
          provider.header(
            'two',
            'Known',
            flags: const MailMessageFlags(
              isRead: true,
              isFlagged: true,
              isAnswered: true,
              isDraft: true,
              isDeleted: true,
            ),
          ),
        ],
      );
      return provider;
    });
    await _connect(tester);
    _bulkList(tester).onBulkAction!(MailBulkFlagAction.markRead, [
      'ews-message-one',
      'ews-message-two',
    ]);
    await _pump(tester);
    expect(_bulkList(tester).items.map((item) => item.isRead), [true, true]);
    expect(_bulkList(tester).items.map((item) => item.isFlagged), [null, true]);
    _bulkList(tester).onBulkAction!(MailBulkFlagAction.unflag, [
      'ews-message-two',
    ]);
    await _pump(tester);
    expect(_bulkList(tester).items.map((item) => item.isRead), [true, true]);
    expect(_bulkList(tester).items.map((item) => item.isFlagged), [
      null,
      false,
    ]);
    expect(provider.reads, 0);
    expect(provider.cursors, hasLength(1));
  });

  for (final problem in [
    MailProblemCode.cancelled,
    MailProblemCode.staleOperation,
    MailProblemCode.permissionDenied,
  ]) {
    testWidgets(
      'EWS bulk keeps generic $problem uncertain and does not retry',
      (tester) async {
        late _Provider provider;
        await _show(tester, (configuration, credentials) {
          provider = _Provider(configuration, credentials);
          provider.headerPage = (mailbox, cursor) =>
              MailHeaderPage(messages: _bulkHeaders(provider));
          provider.mutationHandler = (operation, lease) async =>
              provider.commands.length == 2
              ? MailFailure(MailProblem(problem))
              : const MailSuccess(MailUnit.value);
          return provider;
        });
        await _connect(tester);
        _bulkList(tester).onBulkAction!(MailBulkFlagAction.markRead, [
          'ews-message-one',
          'ews-message-two',
          'ews-message-three',
        ]);
        await _pump(tester);
        expect(provider.commands, hasLength(2));
        expect(_bulkList(tester).items.map((item) => item.isRead), [
          true,
          false,
          false,
        ]);
        expect(_bulkList(tester).bulkEnabled, isFalse);
        _expectBulkCounts(tester, 1, 0, 1, 1);
        expect(
          find.textContaining(_strings.mailWorkspaceRefreshRequired),
          findsOneWidget,
        );
        _bulkList(tester).onBulkAction!(MailBulkFlagAction.flag, [
          'ews-message-three',
        ]);
        await _pump(tester);
        expect(provider.commands, hasLength(2));
        expect(provider.cursors, hasLength(1));
        expect(provider.reads, 0);
        await tester.tap(find.byTooltip(_strings.refresh));
        await _pump(tester);
        expect(_bulkList(tester).bulkEnabled, isTrue);
        expect(provider.cursors, hasLength(2));
      },
    );
  }

  for (final problem in [
    MailProblemCode.permissionDenied,
    MailProblemCode.cancelled,
    MailProblemCode.staleOperation,
  ]) {
    testWidgets(
      'EWS bulk distinguishes explicit no-mutation $problem evidence',
      (tester) async {
        final stops = problem != MailProblemCode.permissionDenied;
        final refreshRequired = problem == MailProblemCode.staleOperation;
        late _Provider provider;
        await _show(tester, (configuration, credentials) {
          provider = _Provider(configuration, credentials);
          provider.headerPage = (mailbox, cursor) =>
              MailHeaderPage(messages: _bulkHeaders(provider));
          provider.mutationHandler = (operation, lease) async =>
              provider.commands.length == 1
              ? MailFailure(
                  MailProblem(problem, mutationMayHaveOccurred: false),
                )
              : const MailSuccess(MailUnit.value);
          return provider;
        });
        await _connect(tester);
        _bulkList(tester).onBulkAction!(MailBulkFlagAction.markRead, [
          'ews-message-one',
          'ews-message-two',
          'ews-message-three',
        ]);
        await _pump(tester);
        expect(provider.commands, hasLength(stops ? 1 : 3));
        expect(_bulkList(tester).items.map((item) => item.isRead), [
          false,
          !stops,
          !stops,
        ]);
        expect(_bulkList(tester).bulkEnabled, !refreshRequired);
        _expectBulkCounts(tester, stops ? 0 : 2, 1, 0, stops ? 2 : 0);
        expect(
          find.text(_strings.mailWorkspaceRefreshRequired),
          refreshRequired ? findsOneWidget : findsNothing,
        );
        expect(provider.reads, 0);
        expect(provider.cursors, hasLength(1));
        expect(_bulkList(tester).busy, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'EWS bulk cancellation retains current reply without cancelling its lease',
    (tester) async {
      late _Provider provider;
      final gate = Completer<MailResult<MailUnit>>();
      await _show(tester, (configuration, credentials) {
        provider = _Provider(configuration, credentials);
        provider.headerPage = (mailbox, cursor) =>
            MailHeaderPage(messages: _bulkHeaders(provider));
        provider.mutationHandler = (operation, lease) => gate.future;
        return provider;
      });
      await _connect(tester);
      _bulkList(tester).onBulkAction!(MailBulkFlagAction.flag, [
        'ews-message-one',
        'ews-message-two',
        'ews-message-three',
      ]);
      await _pump(tester);
      expect(provider.commands, hasLength(1));
      _bulkStatus(tester).onStop!();
      await _pump(tester);
      expect(_bulkList(tester).busy, isTrue);
      expect(provider.lastLease!.isCurrent, isTrue);
      gate.complete(const MailSuccess(MailUnit.value));
      await _pump(tester);
      expect(provider.commands, hasLength(1));
      expect(_bulkList(tester).items.map((item) => item.isFlagged), [
        true,
        false,
        false,
      ]);
      expect(_bulkList(tester).bulkEnabled, isTrue);
      expect(_bulkStatus(tester).onStop, isNull);
      _expectBulkCounts(tester, 1, 0, 0, 2);
    },
  );

  testWidgets(
    'EWS bulk stale callback cannot reach the same folder after ABA navigation',
    (tester) async {
      late _Provider provider;
      await _show(tester, (configuration, credentials) {
        provider = _Provider(configuration, credentials);
        provider.headerPage = (mailbox, cursor) =>
            MailHeaderPage(messages: _bulkHeaders(provider));
        return provider;
      });
      await _connect(tester);
      final stale = _bulkList(tester).onBulkAction!;
      await tester.tap(find.text('Archive'));
      await _pump(tester);
      await tester.tap(find.text('Inbox'));
      await _pump(tester);
      stale(MailBulkFlagAction.flag, ['ews-message-one']);
      await _pump(tester);
      expect(provider.commands, isEmpty);
      expect(provider.reads, 0);
    },
  );

  testWidgets(
    'EWS refresh retains discovery but rejects the old bulk selection scope',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
      );
      await _connect(tester);
      await tester.enterText(_field('mail-list-search'), 'Exchange');
      await _pump(tester);
      final old = _bulkList(tester);
      await tester.tap(find.byTooltip(_strings.refresh));
      await _pump(tester);
      final refreshed = _bulkList(tester);
      expect(refreshed.scopeId, old.scopeId);
      expect(refreshed.selectionRevision, isNot(old.selectionRevision));
      expect(
        tester.widget<TextField>(_field('mail-list-search')).controller!.text,
        'Exchange',
      );
      old.onBulkAction!(MailBulkFlagAction.flag, ['ews-message-one']);
      await _pump(tester);
      expect(provider.commands, isEmpty);
      expect(provider.reads, 0);
    },
  );

  testWidgets(
    'EWS refresh keeps folders, cached rows and the reader during success and failure',
    (tester) async {
      late _Provider provider;
      late _RefreshCache cache;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
        draftStoreFactory: (account) async =>
            cache = _RefreshCache(account.account),
      );
      await _connect(tester);
      await tester.pumpAndSettle();
      provider.headerPage = (mailbox, cursor) => MailHeaderPage(
        messages: [provider.header('two', 'Second Exchange message')],
        next: MailCursor(mailbox: mailbox, value: 'third-page'),
      );
      await tester.tap(_field('ews-load-more'));

      await _pump(tester);
      await _waitForMailIdle(tester);
      expect(cache.mailboxStore.view?.headers, hasLength(2));
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);
      expect(provider.reads, 1);
      final readerFinder = find.byType(MailMessageView);
      final reader = tester.widget<MailMessageView>(readerFinder).controller;
      final folders = tester.element(find.text('Archive'));
      final list = tester.element(find.byType(MailMessageList));
      final snapshot = cache.mailboxStore.view;
      void expectWorkspace() {
        expect(tester.element(find.text('Archive')), same(folders));
        expect(tester.element(find.byType(MailMessageList)), same(list));
        expect(tester.widget<MailMessageView>(readerFinder).controller, reader);
        expect(
          reader.presentation.bodyText,
          contains('A message from Exchange.'),
        );
        expect(_field('ews-message-one'), findsOneWidget);
        expect(_field('ews-message-two'), findsOneWidget);
      }

      final failure = provider.headerGate =
          Completer<MailResult<MailHeaderPage>>();
      await tester.tap(find.byTooltip(_strings.refresh));
      await _pump(tester);
      expectWorkspace();
      expect(_field('mail-list-fetch-status'), findsOneWidget);
      failure.complete(
        const MailFailure(MailProblem(MailProblemCode.unavailable)),
      );
      await _pump(tester);
      expectWorkspace();
      expect(find.text(_strings.mailMailboxRefreshFailed), findsOneWidget);
      expect(cache.mailboxStore.view, same(snapshot));

      final success = provider.headerGate =
          Completer<MailResult<MailHeaderPage>>();
      await tester.tap(find.byTooltip(_strings.refresh));
      await _pump(tester);
      expectWorkspace();
      success.complete(
        MailSuccess(
          MailHeaderPage(
            messages: [
              provider.header('new', 'New Exchange message'),
              provider.header('one', 'First Exchange message'),
            ],
            next: MailCursor(
              mailbox: provider.box('inbox'),
              value: 'next-page',
            ),
          ),
        ),
      );
      await _pump(tester);
      await _waitForMailIdle(tester);
      expectWorkspace();
      expect(_field('ews-message-new'), findsOneWidget);
      expect(_bulkList(tester).selectedId, 'ews-message-one');
      expect(_bulkList(tester).items.map((item) => item.id), [
        'ews-message-new',
        'ews-message-one',
        'ews-message-two',
      ]);
      expect(find.text(_strings.mailMailboxRefreshFailed), findsNothing);
      expect(_field('mail-list-fetch-status'), findsNothing);
      expect(cache.mailboxStore.view?.headers, hasLength(3));
      expect(provider.reads, 1);
      expect(provider.commands, _openedRead);
      expect(tester.takeException(), isNull);
    },
  );

  for (final cacheHit in [true, false]) {
    testWidgets('opening during refresh uses a cached body first ($cacheHit)', (
      tester,
    ) async {
      final providers = <_Provider>[];
      late _RefreshCache cache;
      await _show(
        tester,
        (configuration, credentials) {
          final provider = _Provider(configuration, credentials);
          providers.add(provider);
          return provider;
        },
        draftStoreFactory: (account) async =>
            cache = _RefreshCache(account.account),
      );
      await _connect(tester);
      await _waitForMailIdle(tester);
      final provider = providers.single;
      final message = provider.message();
      cache.mailboxStore.loadOverride = () async => cacheHit ? message : null;

      final refresh = provider.headerGate =
          Completer<MailResult<MailHeaderPage>>();
      await tester.tap(find.byTooltip(_strings.refresh));
      await _pump(tester);
      expect(_bulkList(tester).busy, isTrue);
      await tester.tap(_field('ews-message-one'));
      await _pump(tester);
      expect(provider.reads, 0);
      expect(provider.commands, isEmpty);
      expect(refresh.isCompleted, isFalse);
      expect(_field('mail-list-fetch-status'), findsOneWidget);
      // Without a saved copy, a second connection reads it at once.
      expect(find.byType(MailMessageView), findsOneWidget);
      expect(providers.skip(1).map((reader) => reader.reads), [
        if (!cacheHit) 1,
      ]);

      refresh.complete(
        MailSuccess(
          MailHeaderPage(
            messages: [provider.header('one', 'First Exchange message')],
          ),
        ),
      );
      await _pump(tester);
      await _waitForMailIdle(tester);
      final reader = tester.widget<MailMessageView>(
        find.byType(MailMessageView),
      );
      expect(
        reader.controller.presentation.bodyText,
        contains('A message from Exchange.'),
      );
      expect(provider.reads, 0);
      expect(provider.commands, _openedRead);
    });
  }

  testWidgets('a delayed cache read cannot open a row removed by refresh', (
    tester,
  ) async {
    late _Provider provider;
    late _RefreshCache cache;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
      draftStoreFactory: (account) async =>
          cache = _RefreshCache(account.account),
    );
    await _connect(tester);
    await _waitForMailIdle(tester);
    final pendingRead = Completer<MailMessage?>();
    var loads = 0;
    cache.mailboxStore.loadOverride = () {
      loads++;
      return pendingRead.future;
    };
    final refresh = provider.headerGate =
        Completer<MailResult<MailHeaderPage>>();
    await tester.tap(find.byTooltip(_strings.refresh));
    await _pump(tester);
    await tester.tap(_field('ews-message-one'));
    await _pump(tester);
    expect(loads, 1);
    refresh.complete(
      MailSuccess(
        MailHeaderPage(
          messages: [provider.header('two', 'Replacement message')],
        ),
      ),
    );
    await _pump(tester);
    await _waitForMailIdle(tester);
    expect(_field('ews-message-one'), findsNothing);
    pendingRead.complete(provider.message());
    await _pump(tester);
    expect(find.byType(MailMessageView), findsNothing);
    expect(provider.reads, 0);
    expect(provider.commands, isEmpty);
  });

  testWidgets('a revisited folder paints retained headers before its fetch', (
    tester,
  ) async {
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
    );
    await _connect(tester);
    await tester.tap(_field('ews-load-more'));
    await _pump(tester);
    expect(_bulkList(tester).items.map((item) => item.id), [
      'ews-message-one',
      'ews-message-two',
    ]);
    final list = tester.element(find.byType(MailMessageList));
    final sidebar = tester.element(find.text('Archive'));

    await tester.tap(find.text('Archive'));
    await _pump(tester);
    expect(_field('ews-message-archive-message'), findsOneWidget);
    final inboxFetch = provider.headerGate =
        Completer<MailResult<MailHeaderPage>>();
    await tester.tap(find.text('Inbox'));
    await _pump(tester);
    expect(inboxFetch.isCompleted, isFalse);
    expect(tester.element(find.byType(MailMessageList)), same(list));
    expect(tester.element(find.text('Archive')), same(sidebar));
    expect(_field('ews-message-one'), findsOneWidget);
    expect(_field('ews-message-two'), findsOneWidget);
    expect(_field('ews-message-archive-message'), findsNothing);
    expect(_field('mail-list-fetch-status'), findsOneWidget);
    expect(_bulkList(tester).bulkActionsEnabled, isFalse);
    expect(provider.cursors.last, isNull);
    await tester.tap(_field('ews-message-one'));
    await _pump(tester);
    expect(provider.reads, 0);

    inboxFetch.complete(
      MailSuccess(
        MailHeaderPage(
          messages: [
            provider.header('new', 'New Exchange message'),
            provider.header('one', 'First Exchange message'),
          ],
          next: MailCursor(mailbox: provider.box('inbox'), value: 'fresh-page'),
        ),
      ),
    );
    await _pump(tester);
    expect(_bulkList(tester).items.map((item) => item.id), [
      'ews-message-new',
      'ews-message-one',
      'ews-message-two',
    ]);
    expect(_bulkList(tester).busy, isFalse);
    expect(_bulkList(tester).bulkActionsEnabled, isTrue);
    expect(_field('mail-list-fetch-status'), findsNothing);
    expect(provider.commands, isEmpty);
  });

  testWidgets('warm folder failures retain safe browsing until retry', (
    tester,
  ) async {
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
    );
    await _connect(tester);
    await tester.tap(find.text('Archive'));
    await _pump(tester);
    final failedFetch = provider.headerGate =
        Completer<MailResult<MailHeaderPage>>();
    await tester.tap(find.text('Inbox'));
    await _pump(tester);
    failedFetch.complete(
      const MailFailure(MailProblem(MailProblemCode.unavailable)),
    );
    await _pump(tester);
    expect(_field('ews-message-one'), findsOneWidget);
    expect(_field('mail-list-fetch-status'), findsNothing);
    expect(_bulkList(tester).busy, isTrue);
    expect(_bulkList(tester).bulkActionsEnabled, isFalse);
    expect(find.text(_strings.mailMailboxRefreshFailed), findsOneWidget);
    await tester.tap(_field('ews-message-one'));
    await _pump(tester);
    expect(provider.reads, 0);

    final conflictedFetch = provider.headerGate =
        Completer<MailResult<MailHeaderPage>>();
    await tester.tap(find.byTooltip(_strings.refresh));
    await _pump(tester);
    conflictedFetch.complete(
      const MailFailure(MailProblem(MailProblemCode.conflict)),
    );
    await _pump(tester);
    expect(_bulkList(tester).items, isEmpty);
    expect(find.text(_strings.mailWorkspaceRefreshRequired), findsOneWidget);

    provider.headerGate = null;
    provider.firstMessageId = 'replacement';
    await tester.tap(find.byTooltip(_strings.refresh));
    await _pump(tester);
    expect(_field('ews-message-replacement'), findsOneWidget);
    expect(_field('ews-message-one'), findsNothing);
    expect(_bulkList(tester).bulkActionsEnabled, isTrue);
    expect(provider.commands, isEmpty);
  });

  testWidgets('EWS retains an open body if refresh removes its folder row', (
    tester,
  ) async {
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
    );
    await _connect(tester);
    await tester.tap(_field('ews-message-one'));
    await _pump(tester);
    final reader = find.byType(MailMessageView);
    final controller = tester.widget<MailMessageView>(reader).controller;
    provider.headerPage = (_, _) => MailHeaderPage(messages: []);
    await tester.tap(find.byTooltip(_strings.refresh));
    await _pump(tester);
    expect(_bulkList(tester).items, isEmpty);
    expect(_bulkList(tester).selectedId, isNull);
    expect(tester.widget<MailMessageView>(reader).controller, same(controller));
    expect(
      controller.presentation.bodyText,
      contains('A message from Exchange.'),
    );
    expect(
      tester.widget<IconButton>(_iconButton(_strings.ewsDelete)).onPressed,
      isNull,
    );
    await tester.tap(find.text('Archive'));
    await _pump(tester);
    expect(reader, findsNothing);
    expect(provider.commands, _openedRead);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'EWS bulk ignores duplicate or missing row identities before dispatch',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
      );
      await _connect(tester);
      final callback = _bulkList(tester).onBulkAction!;
      callback(MailBulkFlagAction.flag, ['ews-message-one', 'ews-message-one']);
      callback(MailBulkFlagAction.flag, ['ews-message-missing']);
      callback(MailBulkFlagAction.flag, const []);
      await _pump(tester);
      expect(provider.commands, isEmpty);
      expect(_bulkList(tester).busy, isFalse);
    },
  );

  testWidgets('EWS disposed bulk callback never dispatches or changes state', (
    tester,
  ) async {
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
    );
    await _connect(tester);
    final stale = _bulkList(tester).onBulkAction!;
    await tester.pumpWidget(const SizedBox.shrink());
    stale(MailBulkFlagAction.flag, ['ews-message-one']);
    await _pump(tester);
    expect(provider.commands, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'EWS bulk confirmation cannot enter a reconnected account or dispatch its tail',
    (tester) async {
      late _Provider provider;
      final providers = <_Provider>[];
      final drafts = MemoryStudioMailDrafts();
      await _show(tester, (configuration, credentials) {
        provider = _Provider(configuration, credentials);
        provider.headerPage = (mailbox, cursor) =>
            MailHeaderPage(messages: _bulkHeaders(provider));
        providers.add(provider);
        return provider;
      }, drafts: drafts);
      await _connect(tester);
      final previous = provider;
      final oldCallback = _bulkList(tester).onBulkAction!;
      final oldIds = _bulkList(tester).items.map((item) => item.id).toList();
      final gate = Completer<MailResult<MailUnit>>();
      addTearDown(() {
        if (!gate.isCompleted) {
          gate.complete(const MailSuccess(MailUnit.value));
        }
      });
      previous.mutationHandler = (operation, lease) => gate.future;
      oldCallback(MailBulkFlagAction.markRead, [
        'ews-message-one',
        'ews-message-two',
      ]);
      await _pump(tester);
      await tester.tap(find.byTooltip(_strings.disconnect));
      await _pump(tester);
      final connect = _field('ews-connect');
      expect(previous.lastLease!.isCurrent, isFalse);
      expect(providers, hasLength(1));
      expect(drafts.identities, hasLength(1));
      expect(find.byType(MailMessageList), findsNothing);
      oldCallback(MailBulkFlagAction.flag, ['ews-message-one']);
      await _pump(tester);
      expect(providers, hasLength(1));
      expect(drafts.identities, hasLength(1));
      expect(previous.commands, hasLength(1));

      // This custom owner has no durable mutation journal to finish. Retire
      // its lease and owner now; the late foreground reply cannot enter the
      // replacement session, even when its provider and row IDs overlap.
      for (
        var turn = 0;
        turn < 100 && tester.widget<FilledButton>(connect).onPressed == null;
        turn++
      ) {
        await tester.pump(const Duration(milliseconds: 10));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      }
      expect(tester.widget<FilledButton>(connect).onPressed, isNotNull);
      expect(drafts.closes, 1);
      expect(providers, hasLength(1));
      expect(drafts.identities, hasLength(1));
      expect(find.byType(MailMessageList), findsNothing);
      expect(gate.isCompleted, isFalse);

      await _connect(tester);
      expect(provider, isNot(same(previous)));
      expect(provider.account, previous.account);
      expect(providers, hasLength(2));
      expect(drafts.identities, hasLength(2));
      expect(_bulkList(tester).items.map((item) => item.id), oldIds);
      expect(_bulkList(tester).selectedId, isNull);
      gate.complete(const MailSuccess(MailUnit.value));
      await _pump(tester);
      oldCallback(MailBulkFlagAction.flag, ['ews-message-one']);
      await _pump(tester);
      expect(previous.commands, hasLength(1));
      expect(provider.commands, isEmpty);
      expect(
        _bulkList(tester).items.every((item) => item.isRead == false),
        isTrue,
      );
      expect(find.byType(StudioMailBulkStatus), findsNothing);
      expect(_bulkList(tester).busy, isFalse);
      expect(_bulkList(tester).selectedId, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EWS searches recipients and dates without fetching or mutating',
    (tester) async {
      late _Provider provider;
      final date = DateTime(2026, 11, 20, 12);
      await _show(tester, (configuration, credentials) {
        provider = _Provider(configuration, credentials);
        provider.headerPage = (mailbox, cursor) => MailHeaderPage(
          messages: [
            provider.header(
              'one',
              'Quarterly report',
              flags: const MailMessageFlags(isFlagged: true),
              envelope: MailEnvelope(
                subject: 'Quarterly report',
                from: const [
                  MailAddress('writer@example.test', displayName: 'Writer'),
                ],
                to: const [
                  MailAddress('team@example.test', displayName: 'Project Team'),
                ],
                cc: const [
                  MailAddress('reviewer@example.test', displayName: 'Reviewer'),
                ],
                bcc: const [MailAddress('hidden@example.test')],
                sentAt: date,
              ),
            ),
            provider.header('two', 'Quarterly report', flags: null),
          ],
        );
        return provider;
      });
      await _connect(tester);
      final rows = tester
          .widget<MailMessageList>(find.byType(MailMessageList))
          .items;
      expect(rows.first.date, date);
      expect(rows.first.to, contains('Project Team <team@example.test>'));
      expect(rows.first.cc, contains('reviewer@example.test'));
      await tester.enterText(
        _field('mail-list-search'),
        'from:writer to:"Project Team" cc:reviewer subject:"Quarterly report" '
        'after:2026-11-19 before:2026-11-21 is:unread is:flagged',
      );
      await _pump(tester);
      expect(_field('ews-message-one'), findsOneWidget);
      expect(_field('ews-message-two'), findsNothing);
      await tester.enterText(
        _field('mail-list-search'),
        'to:hidden@example.test',
      );
      await _pump(tester);
      expect(
        find.text(_strings.mailMessageListStrings.noMatches),
        findsOneWidget,
      );
      expect(provider.cursors, hasLength(1));
      expect(provider.reads, 0);
      expect(provider.commands, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EWS confirms a previously unknown flag without inventing unread',
    (tester) async {
      late _Provider provider;
      await _show(tester, (configuration, credentials) {
        provider = _Provider(configuration, credentials);
        provider.headerPage = (mailbox, cursor) => MailHeaderPage(
          messages: [
            provider.header('one', 'First Exchange message', flags: null),
          ],
        );
        return provider;
      });
      await _connect(tester);
      await tester.tap(_field('ews-message-one'));
      await _pump(tester);
      await tester.tap(find.byTooltip(_strings.ewsFlag));
      await _pump(tester);
      final row = tester
          .widget<MailMessageList>(find.byType(MailMessageList))
          .items
          .single;
      expect(row.isFlagged, isTrue);
      expect(row.isRead, isNull);
      expect(find.byTooltip(_strings.ewsUnflag), findsOneWidget);
      await _tapFilter(tester, _field('mail-list-flagged'));
      await _pump(tester);
      expect(_field('ews-message-one'), findsOneWidget);
      await _tapFilter(tester, _field('mail-list-unread'));
      await _pump(tester);
      expect(_field('ews-message-one'), findsNothing);
      await tester.tap(find.byTooltip(_strings.ewsUnflag));
      await _pump(tester);
      final updated = tester
          .widget<MailMessageList>(find.byType(MailMessageList))
          .items
          .single;
      expect(updated.isFlagged, isFalse);
      expect(updated.isRead, isNull);
      expect(
        provider.commands.last,
        isA<MailSetFlagged>().having(
          (command) => command.flagged,
          'flagged',
          false,
        ),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('EWS confirms unknown read state without inventing flag state', (
    tester,
  ) async {
    late _Provider provider;
    await _show(tester, (configuration, credentials) {
      provider = _Provider(configuration, credentials);
      provider.headerPage = (mailbox, cursor) => MailHeaderPage(
        messages: [
          provider.header('one', 'First Exchange message', flags: null),
        ],
      );
      return provider;
    });
    await _connect(tester);
    await tester.tap(_field('ews-message-one'));
    await _pump(tester);
    await tester.tap(find.byTooltip(_strings.markRead));
    await _pump(tester);
    var row = tester
        .widget<MailMessageList>(find.byType(MailMessageList))
        .items
        .single;
    expect(row.isRead, isTrue);
    expect(row.isFlagged, isNull);
    await _tapFilter(tester, _field('mail-list-unread'));
    await _pump(tester);
    expect(_field('ews-message-one'), findsNothing);
    await tester.tap(find.byTooltip(_strings.ewsMarkUnread));
    await _pump(tester);
    row = tester
        .widget<MailMessageList>(find.byType(MailMessageList))
        .items
        .single;
    expect(row.isRead, isFalse);
    expect(row.isFlagged, isNull);
    expect(_field('ews-message-one'), findsOneWidget);
    await _tapFilter(tester, _field('mail-list-flagged'));
    await _pump(tester);
    expect(_field('ews-message-one'), findsNothing);
    expect(provider.commands.map((command) => (command as MailSetRead).read), [
      true,
      false,
    ]);
    expect(tester.takeException(), isNull);
  });

  for (final observed in [false, true]) {
    testWidgets(
      'EWS refresh replaces command observations with ${observed ? 'observed' : 'unknown'} flags',
      (tester) async {
        late _Provider provider;
        await _show(tester, (configuration, credentials) {
          provider = _Provider(configuration, credentials);
          provider.headerPage = (mailbox, cursor) => MailHeaderPage(
            messages: [
              provider.header('one', 'First Exchange message', flags: null),
            ],
          );
          return provider;
        });
        await _connect(tester);
        await tester.tap(_field('ews-message-one'));
        await _pump(tester);
        await tester.tap(find.byTooltip(_strings.markRead));
        await _pump(tester);
        await tester.tap(find.byTooltip(_strings.ewsFlag));
        await _pump(tester);
        provider.headerPage = (mailbox, cursor) => MailHeaderPage(
          messages: [
            provider.header(
              'one',
              'First Exchange message',
              flags: observed ? const MailMessageFlags() : null,
            ),
          ],
        );
        await tester.tap(find.byTooltip(_strings.refresh));
        await _pump(tester);
        final row = tester
            .widget<MailMessageList>(find.byType(MailMessageList))
            .items
            .single;
        expect(row.isRead, observed ? isFalse : isNull);
        expect(row.isFlagged, observed ? isFalse : isNull);
        expect(find.byType(MailMessageView), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'EWS appended flag snapshots supersede only observed command state',
    (tester) async {
      late _Provider provider;
      await _show(tester, (configuration, credentials) {
        provider = _Provider(configuration, credentials);
        provider.headerPage = (mailbox, cursor) => MailHeaderPage(
          messages: [
            provider.header('one', 'First Exchange message', flags: null),
          ],
          next: MailCursor(mailbox: mailbox, value: 'next-page'),
        );
        return provider;
      });
      await _connect(tester);
      await tester.tap(_field('ews-message-one'));
      await _pump(tester);
      await tester.tap(find.byTooltip(_strings.ewsFlag));
      await _pump(tester);
      provider.headerPage = (mailbox, cursor) => MailHeaderPage(
        messages: [
          provider.header('one', 'First Exchange message', flags: null),
        ],
        next: MailCursor(mailbox: mailbox, value: 'third-page'),
      );
      await tester.tap(_field('ews-load-more'));
      await _pump(tester);
      var row = tester
          .widget<MailMessageList>(find.byType(MailMessageList))
          .items
          .single;
      expect(row.isFlagged, isTrue);
      expect(row.isRead, isNull);
      expect(find.byTooltip(_strings.ewsUnflag), findsOneWidget);
      provider.headerPage = (mailbox, cursor) => MailHeaderPage(
        messages: [
          provider.header(
            'one',
            'First Exchange message',
            flags: const MailMessageFlags(isRead: true),
          ),
        ],
      );
      await tester.tap(_field('ews-load-more'));
      await _pump(tester);
      row = tester
          .widget<MailMessageList>(find.byType(MailMessageList))
          .items
          .single;
      expect(row.isRead, isTrue);
      expect(row.isFlagged, isFalse);
      expect(find.byTooltip(_strings.ewsMarkUnread), findsOneWidget);
      expect(find.byTooltip(_strings.ewsFlag), findsOneWidget);
      expect(provider.commands, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('EWS folder changes retire confirmations for reused remote ids', (
    tester,
  ) async {
    late _Provider provider;
    await _show(tester, (configuration, credentials) {
      provider = _Provider(configuration, credentials);
      provider.headerPage = (mailbox, cursor) => MailHeaderPage(
        messages: [
          provider.header('one', 'First Exchange message', flags: null),
        ],
      );
      return provider;
    });
    await _connect(tester);
    await tester.tap(_field('ews-message-one'));
    await _pump(tester);
    await tester.tap(find.byTooltip(_strings.ewsFlag));
    await _pump(tester);
    expect(
      tester
          .widget<MailMessageList>(find.byType(MailMessageList))
          .items
          .single
          .isFlagged,
      isTrue,
    );
    await tester.tap(find.text('Archive'));
    await _pump(tester);
    final row = tester
        .widget<MailMessageList>(find.byType(MailMessageList))
        .items
        .single;
    expect(row.isFlagged, isNull);
    expect(row.isRead, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('EWS folder navigation resets loaded search and filter scope', (
    tester,
  ) async {
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
    );
    await _connect(tester);
    await tester.enterText(_field('mail-list-search'), 'first');
    await _tapFilter(tester, _field('mail-list-unread'));
    await _tapFilter(tester, _field('mail-list-flagged'));
    await _pump(tester);
    expect(
      find.text(_strings.mailMessageListStrings.noMatches),
      findsOneWidget,
    );
    await tester.tap(find.text('Archive'));
    await _pump(tester);
    expect(_field('ews-message-archive-message'), findsOneWidget);
    expect(
      tester.widget<TextField>(_field('mail-list-search')).controller!.text,
      isEmpty,
    );
    await _showFilters(tester);
    expect(
      tester.widget<FilterChip>(_field('mail-list-unread')).selected,
      isFalse,
    );
    await _showFilters(tester);
    expect(
      tester.widget<FilterChip>(_field('mail-list-flagged')).selected,
      isFalse,
    );
    expect(provider.cursors, hasLength(2));
    expect(provider.reads, 0);
    expect(provider.commands, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'EWS loaded filters retain pagination with zero visible matches',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
      );
      await _connect(tester);
      await tester.enterText(_field('mail-list-search'), 'second');
      await _tapFilter(tester, _field('mail-list-unread'));
      await _pump(tester);
      expect(
        find.text(_strings.mailMessageListStrings.noMatches),
        findsOneWidget,
      );
      expect(provider.cursors, hasLength(1));
      expect(provider.reads, 0);
      await tester.tap(_field('ews-load-more'));
      await _pump(tester);
      expect(_field('ews-message-one'), findsNothing);
      expect(_field('ews-message-two'), findsOneWidget);
      // The last page is loaded: only the filter count remains.
      _expectCounts(tester, 1, 2);
      expect(provider.cursors.map((cursor) => cursor?.value), [
        null,
        'next-page',
      ]);
      expect(provider.reads, 0);
      expect(provider.commands, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EWS compact Back and resize preserve query selection and reader',
    (tester) async {
      late _Provider provider;
      await _show(tester, (configuration, credentials) {
        provider = _Provider(configuration, credentials);
        provider.headerPage = (mailbox, cursor) => MailHeaderPage(
          messages: [
            provider.header(
              'one',
              'First Exchange message',
              flags: const MailMessageFlags(isFlagged: true),
            ),
          ],
        );
        return provider;
      }, size: const Size(400, 850));
      await _connect(tester);
      await tester.enterText(_field('mail-list-search'), 'first');
      await _tapFilter(tester, _field('mail-list-unread'));
      await _tapFilter(tester, _field('mail-list-flagged'));
      await _pump(tester);
      await tester.tap(_field('ews-message-one'));
      await _pump(tester);
      final reader = tester
          .widget<MailMessageView>(find.byType(MailMessageView))
          .controller;
      expect(
        reader.result.message!.body.plainText,
        contains('A message from Exchange.'),
      );
      await tester.tap(find.byTooltip(_strings.backToMessages));
      await _pump(tester);
      expect(
        tester.widget<TextField>(_field('mail-list-search')).controller!.text,
        'first',
      );
      await _showFilters(tester);
      expect(
        tester.widget<FilterChip>(_field('mail-list-unread')).selected,
        isTrue,
      );
      await _showFilters(tester);
      expect(
        tester.widget<FilterChip>(_field('mail-list-flagged')).selected,
        isTrue,
      );
      expect(
        tester.widget<Semantics>(_field('ews-message-one')).properties.selected,
        isTrue,
      );
      expect(
        tester
            .widget<MailMessageView>(
              find.byType(MailMessageView, skipOffstage: false),
            )
            .controller,
        same(reader),
      );
      tester.view.physicalSize = const Size(1280, 900);
      await _pump(tester);
      expect(
        tester.widget<TextField>(_field('mail-list-search')).controller!.text,
        'first',
      );
      expect(
        tester.widget<MailMessageView>(find.byType(MailMessageView)).controller,
        same(reader),
      );
      tester.view.physicalSize = const Size(400, 850);
      await _pump(tester);
      expect(
        tester.widget<TextField>(_field('mail-list-search')).controller!.text,
        'first',
      );
      expect(provider.reads, 1);
      expect(provider.commands, _openedRead);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('EWS confirmed read and flag changes update active filters', (
    tester,
  ) async {
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
    );
    await _connect(tester);
    await _tapFilter(tester, _field('mail-list-unread'));
    await _pump(tester);
    await tester.tap(_field('ews-message-one'));
    await _pump(tester);
    expect(provider.commands, _openedRead);
    // The open message keeps its row until another one is opened.
    expect(_field('ews-message-one'), findsOneWidget);
    expect(find.byType(MailMessageView), findsOneWidget);
    await tester.tap(find.byTooltip(_strings.ewsMarkUnread));
    await _pump(tester);
    expect(_field('ews-message-one'), findsOneWidget);
    await _tapFilter(tester, _field('mail-list-flagged'));
    await _pump(tester);
    expect(_field('ews-message-one'), findsNothing);
    await tester.tap(find.byTooltip(_strings.ewsFlag));
    await _pump(tester);
    expect(_field('ews-message-one'), findsOneWidget);
    await tester.tap(find.byTooltip(_strings.ewsUnflag));
    await _pump(tester);
    expect(_field('ews-message-one'), findsNothing);
    expect(provider.commands, hasLength(4));
    expect(
      provider.commands[0],
      isA<MailSetRead>().having((command) => command.read, 'read', true),
    );
    expect(
      provider.commands[1],
      isA<MailSetRead>().having((command) => command.read, 'read', false),
    );
    expect(
      provider.commands[2],
      isA<MailSetFlagged>().having(
        (command) => command.flagged,
        'flagged',
        true,
      ),
    );
    expect(
      provider.commands[3],
      isA<MailSetFlagged>().having(
        (command) => command.flagged,
        'flagged',
        false,
      ),
    );
    expect(provider.reads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('EWS list keyboard navigation requires explicit opening', (
    tester,
  ) async {
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
    );
    await _connect(tester);
    await tester.tap(_field('ews-load-more'));
    await _pump(tester);
    tester.widget<Focus>(_field('mail-list-focus')).focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await _pump(tester);
    expect(provider.reads, 0);
    expect(provider.commands, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _pump(tester);
    expect(provider.reads, 1);
    expect(provider.commands, _openedRead);
    expect(find.byType(MailMessageView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final invalid in [
    'nonadvancing cursor',
    'wrong mailbox cursor',
    'wrong account cursor',
    'wrong account header',
    'wrong provider header',
    'duplicate remote identity',
    'duplicate local identity',
    'oversized page',
  ]) {
    testWidgets('EWS rejects $invalid without replacing loaded rows', (
      tester,
    ) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
      );
      await _connect(tester);
      provider.headerPage = (mailbox, cursor) {
        final foreignAccount = MailAccountId(
          'foreign',
          profile: provider.account.profile,
        );
        final added = provider.header('rejected', 'Rejected page');
        return switch (invalid) {
          'nonadvancing cursor' => MailHeaderPage(
            messages: [added],
            next: cursor,
          ),
          'wrong mailbox cursor' => MailHeaderPage(
            messages: [added],
            next: MailCursor(
              mailbox: provider.box('archive'),
              value: 'foreign',
            ),
          ),
          'wrong account cursor' => MailHeaderPage(
            messages: [added],
            next: MailCursor(
              mailbox: MailMailboxId('inbox', account: foreignAccount),
              value: 'foreign',
            ),
          ),
          'wrong account header' => MailHeaderPage(
            messages: [
              MailHeaderRecord(
                id: added.id,
                remote: MailOpaqueIdentity(
                  account: foreignAccount,
                  provider: MailProviderKind.ews,
                  value: 'foreign',
                ),
                envelope: added.envelope,
              ),
            ],
          ),
          'wrong provider header' => MailHeaderPage(
            messages: [
              MailHeaderRecord(
                id: added.id,
                remote: MailOpaqueIdentity(
                  account: provider.account,
                  provider: MailProviderKind.graph,
                  value: 'foreign',
                ),
                envelope: added.envelope,
              ),
            ],
          ),
          'duplicate remote identity' => MailHeaderPage(
            messages: [
              added,
              MailHeaderRecord(
                id: MailMessageId('other-id'),
                remote: added.remote,
                envelope: added.envelope,
              ),
            ],
          ),
          'duplicate local identity' => MailHeaderPage(
            messages: [
              added,
              MailHeaderRecord(
                id: added.id,
                remote: provider.identity('other-remote'),
                envelope: added.envelope,
              ),
            ],
          ),
          _ => MailHeaderPage(
            messages: [
              for (var i = 0; i < 51; i++)
                provider.header('rejected-$i', 'Rejected page'),
            ],
          ),
        };
      };
      await tester.tap(_field('ews-load-more'));
      await _pump(tester);
      expect(_field('ews-message-one'), findsOneWidget);
      expect(find.text('Rejected page'), findsNothing);
      expect(
        find.text(
          invalid == 'oversized page'
              ? _strings.ewsBudgetExceeded
              : _strings.mailWorkspaceRefreshRequired,
        ),
        findsOneWidget,
      );
      expect(provider.cursors, hasLength(2));
      expect(
        tester.widget<TextButton>(_field('ews-load-more')).onPressed,
        invalid == 'oversized page' ? isNotNull : isNull,
      );
      expect(provider.reads, 0);
      expect(provider.commands, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'EWS rejects a cursor cycle and retains earlier successful pages',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
      );
      await _connect(tester);
      provider.headerPage = (mailbox, cursor) => MailHeaderPage(
        messages: [provider.header('two', 'Second Exchange message')],
        next: MailCursor(mailbox: mailbox, value: 'third-page'),
      );
      await tester.tap(_field('ews-load-more'));
      await _pump(tester);
      provider.headerPage = (mailbox, cursor) => MailHeaderPage(
        messages: [provider.header('rejected', 'Rejected page')],
        next: MailCursor(mailbox: mailbox, value: 'next-page'),
      );
      await tester.tap(_field('ews-load-more'));
      await _pump(tester);
      expect(_field('ews-message-one'), findsOneWidget);
      expect(_field('ews-message-two'), findsOneWidget);
      expect(find.text('Rejected page'), findsNothing);
      expect(find.text(_strings.mailWorkspaceRefreshRequired), findsOneWidget);
      expect(
        tester.widget<TextButton>(_field('ews-load-more')).onPressed,
        isNull,
      );
      expect(provider.cursors.map((cursor) => cursor?.value), [
        null,
        'next-page',
        'third-page',
      ]);
      provider.headerPage = (mailbox, cursor) => MailHeaderPage(
        messages: [provider.header('fresh', 'Refreshed message')],
        next: MailCursor(mailbox: mailbox, value: 'fresh-next-page'),
      );
      await tester.tap(find.byTooltip(_strings.refresh));
      await _pump(tester);
      expect(_field('ews-message-fresh'), findsOneWidget);
      expect(_field('ews-message-one'), findsNothing);
      expect(provider.cursors.last, isNull);
      expect(
        tester.widget<TextButton>(_field('ews-load-more')).onPressed,
        isNotNull,
      );
      expect(find.text(_strings.mailWorkspaceRefreshRequired), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('EWS late header completion cannot enter a reconnected session', (
    tester,
  ) async {
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
    );
    await _connect(tester);
    final previous = provider;
    final gate = Completer<MailResult<MailHeaderPage>>();
    previous.headerGate = gate;
    await tester.tap(_field('ews-load-more'));
    await _pump(tester);
    final lease = previous.lastLease!;
    await tester.tap(find.byTooltip(_strings.disconnect));
    await _pump(tester);
    await _connect(tester);
    expect(identical(provider, previous), isFalse);
    expect(lease.isCurrent, isFalse);
    gate.complete(
      MailSuccess(
        MailHeaderPage(
          messages: [previous.header('late', 'Late private result')],
        ),
      ),
    );
    await _pump(tester);
    expect(_field('ews-message-one'), findsOneWidget);
    expect(find.text('Late private result'), findsNothing);
    expect(provider.cursors, hasLength(1));
    expect(provider.reads, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('EWS requests only remaining capacity and stops at 1000 rows', (
    tester,
  ) async {
    late _Provider provider;
    var produced = 0;
    await _show(tester, (configuration, credentials) {
      provider = _Provider(configuration, credentials);
      provider.headerPage = (mailbox, cursor) {
        final count = cursor == null ? 37 : provider.headerLimits.last;
        final start = produced;
        produced += count;
        return MailHeaderPage(
          messages: [
            for (var i = start; i < produced; i++)
              provider.header('row-$i', 'Message $i'),
          ],
          next: MailCursor(mailbox: mailbox, value: 'next-$produced'),
        );
      };
      return provider;
    });
    await _connect(tester);
    for (var page = 0; page < 20; page++) {
      await tester.tap(_field('ews-load-more'));
      await _pump(tester);
    }
    expect(produced, 1000);
    expect(provider.headerLimits.last, 13);
    expect(provider.cursors, hasLength(21));
    expect(_field('ews-load-more'), findsNothing);
    expect(find.text(_strings.mailWorkspaceLimit), findsWidgets);
    // Since ca5be882 the compact list shows the count and keeps the loaded
    // scope explanation in its tooltip.
    final scope = find.byKey(const ValueKey('mail-list-scope'));
    expect(scope, findsOneWidget);
    expect(
      find.ancestor(
        of: scope,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              widget.message == _strings.mailMessageListStrings.loadedScope,
        ),
      ),
      findsOneWidget,
    );
    expect(provider.reads, 0);
    expect(provider.commands, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'EWS restores an unfinished draft after closing and reconnecting',
    (tester) async {
      final drafts = MemoryStudioMailDrafts();
      final providers = <_Provider>[];
      await _show(tester, (configuration, credentials) {
        final provider = _Provider(configuration, credentials);
        providers.add(provider);
        return provider;
      }, drafts: drafts);
      await _connect(tester);
      await tester.tap(find.byTooltip(_strings.compose));
      await _pump(tester);
      await tester.enterText(_composerField(_strings.to), 'Alice <unfinished');
      await tester.enterText(
        _composerField(_strings.subject),
        'Recover EWS work',
      );
      tester
          .widget<QudsWordEditor>(find.byType(QudsWordEditor))
          .controller
          .insertText('Still editing this body');
      await tester.ensureVisible(find.text(_strings.mailDraftSaveClose));
      await tester.tap(find.text(_strings.mailDraftSaveClose));
      await _pump(tester);
      expect(drafts.records.values.single.draft.to, 'Alice <unfinished');
      expect(providers.single.submissions, isEmpty);
      await tester.tap(find.byTooltip(_strings.close));
      await _pump(tester);
      expect(drafts.closes, 1);
      await tester.tap(find.text('Open Exchange'));
      await _pump(tester);
      await _connect(tester);
      expect(
        drafts.identities.map((identity) => identity.account).toSet(),
        hasLength(1),
      );
      expect(find.text(_strings.mailDraftRestored), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('studio-mail-dismiss-message')),
      );
      await tester.pump();
      expect(find.text(_strings.mailDraftRestored), findsNothing);
      expect(providers.last.submissions, isEmpty);
      await tester.tap(find.byTooltip(_strings.compose));
      await _pump(tester);
      expect(
        tester.widget<TextField>(_composerField(_strings.to)).controller!.text,
        'Alice <unfinished',
      );
      expect(
        tester
            .widget<TextField>(_composerField(_strings.subject))
            .controller!
            .text,
        'Recover EWS work',
      );
      expect(
        tester
            .widget<QudsWordEditor>(find.byType(QudsWordEditor))
            .controller
            .document
            .paragraphs
            .single
            .text,
        'Still editing this body',
      );
      await tester.ensureVisible(find.text(_strings.mailDraftSaveClose));
      await tester.tap(find.text(_strings.mailDraftSaveClose));
      await _pump(tester);
      expect(
        providers.every((provider) => provider.submissions.isEmpty),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EWS waits for the durable uncertainty marker before submission',
    (tester) async {
      final drafts = MemoryStudioMailDrafts();
      final markerGate = Completer<void>();
      final deliveryGate = Completer<MailSubmissionResult>();
      late _Provider provider;
      bool? durableAtSubmission;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials)
              ..sendGate = deliveryGate
              ..onSubmit = () => durableAtSubmission =
                  drafts.records.values.single.submissionUncertain,
        drafts: drafts,
      );
      await _connect(tester);
      await _compose(
        tester,
        beforeSend: () async {
          await tester.pump(const Duration(seconds: 20));
          await tester.pump();
          expect(drafts.saved.last.submissionUncertain, isFalse);
          drafts.saveGate = markerGate;
        },
      );
      expect(provider.submissions, isEmpty);
      expect(drafts.records.values.single.submissionUncertain, isFalse);
      markerGate.complete();
      await _pump(tester);
      expect(provider.submissions, hasLength(1));
      expect(durableAtSubmission, isTrue);
      expect(drafts.records.values.single.submissionUncertain, isTrue);
      deliveryGate.complete(
        MailSubmissionResult(
          attemptId: provider.attempts.single,
          outcome: MailSubmissionOutcome.accepted,
          sentCopySaved: true,
        ),
      );
      await _pump(tester);
      expect(drafts.clears, 1);
      expect(drafts.records, isEmpty);
      expect(find.text(_strings.ewsSubmissionAccepted), findsNothing);
      expect(find.byTooltip('Sent +1'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      expect(find.byTooltip('Sent +1'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EWS accepted cleanup failure remains uncertain after reconnect',
    (tester) async {
      final drafts = MemoryStudioMailDrafts()..failClear = true;
      final providers = <_Provider>[];
      await _show(tester, (configuration, credentials) {
        final provider = _Provider(configuration, credentials);
        providers.add(provider);
        return provider;
      }, drafts: drafts);
      await _connect(tester);
      await _compose(tester);
      expect(providers.single.submissions, hasLength(1));
      expect(
        find.text(_strings.mailDraftAcceptedCleanupFailed),
        findsOneWidget,
      );
      expect(drafts.records.values.single.submissionUncertain, isTrue);
      await tester.pump(const Duration(seconds: 30));
      expect(providers.single.submissions, hasLength(1));
      await tester.tap(find.byTooltip(_strings.close));
      await _pump(tester);
      await tester.tap(find.text('Open Exchange'));
      await _pump(tester);
      await _connect(tester);
      expect(find.text(_strings.mailSubmissionUncertain), findsOneWidget);
      expect(providers.last.submissions, isEmpty);
      await tester.tap(find.byTooltip(_strings.compose));
      await _pump(tester);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, _strings.send),
            )
            .onPressed,
        isNull,
      );
      await tester.ensureVisible(find.text(_strings.mailDraftSaveClose));
      await tester.tap(find.text(_strings.mailDraftSaveClose));
      await _pump(tester);
      expect(providers.last.submissions, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EWS can retry draft storage opening and never sends a failed save',
    (tester) async {
      final drafts = MemoryStudioMailDrafts()..failOpen = true;
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
        drafts: drafts,
      );
      await _connect(tester);
      expect(find.text(_strings.mailDraftStorageFailed), findsOneWidget);
      drafts.failOpen = false;
      drafts.failSave = true;
      await _compose(tester);
      expect(provider.submissions, isEmpty);
      expect(find.byType(StudioMailComposeDialog), findsOneWidget);
      expect(find.text(_strings.mailDraftSaveFailed), findsOneWidget);
      drafts.failSave = false;
      await tester.ensureVisible(find.text(_strings.mailDraftRetrySave));
      await tester.tap(find.text(_strings.mailDraftRetrySave));
      await _pump(tester);
      expect(find.text(_strings.mailDraftSaved), findsOneWidget);
      await tester.ensureVisible(find.text(_strings.mailDraftSaveClose));
      await tester.tap(find.text(_strings.mailDraftSaveClose));
      await _pump(tester);
      expect(drafts.records.values.single.draft.subject, 'EWS send');
      expect(provider.submissions, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('EWS rejected retry preserves an earlier uncertain submission', (
    tester,
  ) async {
    final drafts = MemoryStudioMailDrafts();
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials)
            ..outcome = MailSubmissionOutcome.uncertain,
      drafts: drafts,
    );
    await _connect(tester);
    await _compose(tester);
    expect(drafts.records.values.single.submissionUncertain, isTrue);
    provider.outcome = MailSubmissionOutcome.rejected;
    await tester.tap(find.byTooltip(_strings.compose));
    await _pump(tester);
    final acknowledge = find.byType(CheckboxListTile);
    await tester.ensureVisible(acknowledge);
    await tester.tap(acknowledge);
    await tester.pump();
    final send = find.widgetWithText(FilledButton, _strings.send);
    await tester.ensureVisible(send);
    await tester.tap(send);
    await _pump(tester);
    expect(provider.submissions, hasLength(2));
    expect(drafts.records.values.single.submissionUncertain, isTrue);
    await tester.tap(find.byTooltip(_strings.compose));
    await _pump(tester);
    expect(find.text(_strings.mailRetryAcknowledgement), findsOneWidget);
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    await tester.ensureVisible(find.text(_strings.mailDraftSaveClose));
    await tester.tap(find.text(_strings.mailDraftSaveClose));
    await _pump(tester);
    expect(provider.submissions, hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'EWS failed definite-result persistence retains the retry guard',
    (tester) async {
      final drafts = MemoryStudioMailDrafts();
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials)
              ..outcome = MailSubmissionOutcome.rejected
              ..onSubmit = () => drafts.failSave = true,
        drafts: drafts,
      );
      await _connect(tester);
      await _compose(tester);
      expect(provider.submissions, hasLength(1));
      expect(drafts.records.values.single.submissionUncertain, isTrue);
      expect(find.text(_strings.mailSubmissionUncertain), findsOneWidget);
      drafts.failSave = false;
      await tester.tap(find.byTooltip(_strings.compose));
      await _pump(tester);
      expect(find.text(_strings.mailRetryAcknowledgement), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, _strings.send),
            )
            .onPressed,
        isNull,
      );
      await tester.ensureVisible(find.text(_strings.mailDraftSaveClose));
      await tester.tap(find.text(_strings.mailDraftSaveClose));
      await _pump(tester);
      expect(provider.submissions, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('EWS retires a draft store opened after its host was closed', (
    tester,
  ) async {
    final gate = Completer<void>();
    final drafts = MemoryStudioMailDrafts()..openGate = gate;
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
      drafts: drafts,
    );
    await _connect(tester);
    expect(drafts.identities, hasLength(1));
    await tester.tap(find.byTooltip(_strings.close));
    await _pump(tester);
    expect(provider.lastLease!.isCurrent, isFalse);
    expect(drafts.closes, 0);
    expect(find.byType(StudioMailEwsDialog), findsOneWidget);
    gate.complete();
    await _waitForHostDismissal(tester);
    expect(drafts.closes, 1);
    expect(drafts.records, isEmpty);
    expect(provider.submissions, isEmpty);
    expect(find.byType(StudioMailEwsDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('native account setup exposes the Exchange Server entry', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: StudioMailDialog(
          strings: _strings,
          autoConnectSavedAccount: false,
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('studio-mail-open-ews')));
    await _pump(tester);
    expect(find.byType(StudioMailEwsDialog), findsOneWidget);
    expect(_field('ews-endpoint'), findsOneWidget);
    expect(find.text(_strings.ewsNtlm), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'manual NTLM connection loads bounded headers and clears the password field',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
      );
      await _settings(tester);
      final password = tester
          .widget<TextField>(_field('ews-password'))
          .controller!;
      await tester.tap(_field('ews-connect'));
      await _pump(tester);
      expect(provider.configuration.authentication, MailEwsAuthentication.ntlm);
      expect(provider.configuration.username, r'EXAMPLE\reader');
      expect(provider.configuration.mailboxAddress, 'reader@example.test');
      expect(provider.configuration.endpoint.host, 'mail.example.test');
      expect(password.text, isEmpty);
      expect(provider.connects, 1);
      expect(provider.lists, 1);
      expect(provider.reads, 0);
      expect(provider.commands, isEmpty);
      expect(find.text('First Exchange message'), findsOneWidget);
      await tester.tap(_field('ews-load-more'));
      await _pump(tester);
      expect(provider.cursors.last?.value, 'next-page');
      expect(find.text('Second Exchange message'), findsOneWidget);
      expect(_field('ews-load-more'), findsNothing);
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);
      final reader = tester
          .widget<MailMessageView>(find.byType(MailMessageView))
          .controller;
      expect(
        reader.result.message!.body.plainText,
        contains('A message from Exchange.'),
      );
      expect(
        reader.result.message!.attachments.single.displayName,
        'example.txt',
      );
      expect(find.textContaining('example.txt'), findsOneWidget);
      expect(provider.commands, _openedRead);
      final rows = tester
          .widget<MailMessageList>(find.byType(MailMessageList))
          .items;
      expect(rows.map((row) => row.isRead), [true, false]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('explicit read, flag and move actions use the EWS provider', (
    tester,
  ) async {
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
    );
    await _connect(tester);
    await tester.tap(find.text('First Exchange message'));
    await _pump(tester);
    await tester.tap(find.byTooltip(_strings.ewsMarkUnread));
    await _pump(tester);
    expect(
      provider.commands.last,
      isA<MailSetRead>().having((c) => c.read, 'read', false),
    );
    provider.commands.clear();
    await tester.tap(find.byTooltip(_strings.markRead));
    await _pump(tester);
    expect(
      provider.commands.single,
      isA<MailSetRead>().having((c) => c.read, 'read', true),
    );
    expect(find.byTooltip(_strings.ewsMarkUnread), findsOneWidget);
    await tester.tap(find.byTooltip(_strings.ewsFlag));
    await _pump(tester);
    expect(
      provider.commands.last,
      isA<MailSetFlagged>().having((c) => c.flagged, 'flagged', true),
    );
    await tester.tap(find.byTooltip(_strings.ewsMove));
    await _pump(tester);
    await tester.tap(find.widgetWithText(SimpleDialogOption, 'Archive'));
    await _pump(tester);
    expect(
      provider.commands.last,
      isA<MailMove>().having(
        (c) => c.destination.value,
        'destination',
        'archive',
      ),
    );
    expect(find.byType(MailMessageView), findsNothing);
    expect(find.text('First Exchange message'), findsNothing);
    expect(_field('ews-load-more'), findsNothing);
    expect(find.text(_strings.ewsFolderChanged), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Basic authentication is available only by explicit selection', (
    tester,
  ) async {
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
    );
    await _settings(tester);
    await tester.tap(find.text(_strings.ewsNtlm));
    await _pump(tester);
    await tester.tap(find.text(_strings.ewsBasic).last);
    await _pump(tester);
    await tester.tap(_field('ews-connect'));
    await _pump(tester);
    expect(provider.configuration.authentication, MailEwsAuthentication.basic);
    expect(find.text('First Exchange message'), findsOneWidget);
  });

  testWidgets(
    'read-only capabilities allow local drafts but disable sending and actions',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials)
              ..supported = MailCapabilities(const [
                MailCapability.mail,
                MailCapability.folders,
              ]),
      );
      await _connect(tester);
      expect(
        tester.widget<IconButton>(_iconButton(_strings.compose)).onPressed,
        isNotNull,
      );
      await tester.tap(_iconButton(_strings.compose));
      await _pump(tester);
      final composer = tester.widget<StudioMailComposeDialog>(
        find.byType(StudioMailComposeDialog),
      );
      expect(composer.canSend, isFalse);
      expect(composer.onQueueDraft, isNull);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, _strings.send),
            )
            .onPressed,
        isNull,
      );
      await tester.ensureVisible(find.text(_strings.mailDraftSaveClose));
      await tester.tap(find.text(_strings.mailDraftSaveClose));
      await _pump(tester);
      expect(find.byType(StudioMailComposeDialog), findsNothing);
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);
      expect(
        tester.widget<IconButton>(_iconButton(_strings.reply)).onPressed,
        isNull,
      );
      expect(
        tester.widget<IconButton>(_iconButton(_strings.replyAll)).onPressed,
        isNull,
      );
      expect(
        tester.widget<IconButton>(_iconButton(_strings.forward)).onPressed,
        isNull,
      );
      expect(
        tester
            .widget<IconButton>(
              _iconButton(_strings.mailForwardWithAttachments),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester.widget<IconButton>(_iconButton(_strings.ewsMove)).onPressed,
        isNull,
      );
      expect(provider.submissions, isEmpty);
      expect(provider.commands, _openedRead);
    },
  );

  testWidgets(
    'delete requires explicit confirmation before moving to Deleted Items',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
      );
      await _connect(tester);
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);
      await tester.tap(find.byTooltip(_strings.ewsDelete));
      await _pump(tester);
      expect(provider.commands, _openedRead);
      await tester.tap(find.widgetWithText(TextButton, _strings.cancel));
      await _pump(tester);
      expect(provider.commands, _openedRead);
      await tester.tap(find.byTooltip(_strings.ewsDelete));
      await _pump(tester);
      await tester.tap(find.widgetWithText(FilledButton, _strings.ewsDelete));
      await _pump(tester);
      expect(provider.commands.last, isA<MailDelete>());
      expect(provider.commands, hasLength(2));
      expect(find.byType(MailMessageView), findsNothing);
      expect(find.text('First Exchange message'), findsNothing);
    },
  );

  testWidgets('a message that cannot be marked read still opens quietly', (
    tester,
  ) async {
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
    );
    await _connect(tester);
    provider.mutationProblem = const MailProblem(MailProblemCode.conflict);
    await tester.tap(find.text('First Exchange message'));
    await _pump(tester);
    expect(provider.commands, _openedRead);
    expect(find.byType(MailMessageView), findsOneWidget);
    expect(find.text(_strings.ewsMutationFailed), findsNothing);
    expect(find.byTooltip(_strings.markRead), findsOneWidget);
    expect(
      tester.widget<IconButton>(_iconButton(_strings.ewsFlag)).onPressed,
      isNotNull,
    );
  });

  testWidgets(
    'failed write confirmation requires refresh before another change',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
      );
      await _connect(tester);
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);
      provider.mutationProblem = const MailProblem(MailProblemCode.conflict);
      await tester.tap(find.byTooltip(_strings.ewsMarkUnread));
      await _pump(tester);
      expect(find.text(_strings.ewsMutationFailed), findsOneWidget);
      final flag = tester.widget<IconButton>(_iconButton(_strings.ewsFlag));
      expect(flag.onPressed, isNull);
      expect(
        tester.widget<TextButton>(_field('ews-load-more')).onPressed,
        isNull,
      );
      final pagesBefore = provider.cursors.length;
      await tester.tap(_field('ews-load-more'));
      await _pump(tester);
      expect(provider.cursors, hasLength(pagesBefore));
      expect(
        tester.widget<IconButton>(_iconButton(_strings.ewsFlag)).onPressed,
        isNull,
      );
      await tester.tap(find.byTooltip(_strings.refresh));
      await _pump(tester);
      expect(
        tester.widget<IconButton>(_iconButton(_strings.ewsFlag)).onPressed,
        isNotNull,
      );
      expect(provider.reads, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('insecure endpoints fail before provider creation', (
    tester,
  ) async {
    var calls = 0;
    await _show(tester, (configuration, credentials) {
      calls++;
      return _Provider(configuration, credentials);
    });
    await _settings(
      tester,
      endpoint: 'http://mail.example.test/EWS/Exchange.asmx',
    );
    await tester.tap(_field('ews-connect'));
    await _pump(tester);
    expect(calls, 0);
    expect(find.text(_strings.ewsInvalidSettings), findsOneWidget);
  });

  testWidgets(
    'closing a pending connection invalidates its lease and clears credentials',
    (tester) async {
      late _Provider provider;
      final gate = Completer<MailResult<MailCapabilities>>();
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials)
              ..connectGate = gate,
      );
      await _connect(tester);
      expect(provider.lastLease!.isCurrent, isTrue);
      await tester.tap(find.byTooltip(_strings.close));
      await _pump(tester);
      expect(provider.lastLease!.isCurrent, isFalse);
      final stored = await provider.credentials.load(
        provider.configuration.credential,
      );
      expect((stored as MailSuccess<MailCredentialRecord?>).value, isNull);
      gate.complete(MailSuccess(MailCapabilities([MailCapability.mail])));
      await _pump(tester);
      expect(provider.lists, 0);
      expect(find.byType(StudioMailEwsDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'disconnect ignores late message bodies and returns to cleared setup',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
      );
      await _connect(tester);
      final gate = Completer<MailResult<MailMessage>>();
      provider.messageGate = gate;
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);
      await tester.tap(find.byTooltip(_strings.disconnect));
      await _pump(tester);
      expect(provider.lastLease!.isCurrent, isFalse);
      gate.complete(MailSuccess(provider.message()));
      await _pump(tester);
      expect(find.byType(MailMessageView), findsNothing);
      expect(
        tester.widget<TextField>(_field('ews-password')).controller!.text,
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Contacts address a message and complete recipients', (
    tester,
  ) async {
    VoidCallback? compose;
    await _show(
      tester,
      _Provider.new,
      contacts: (configuration, _) => _Contacts(configuration.account),
      registerNewItem: (action) => compose = action,
    );
    expect(compose, isNull);
    await _connect(tester);
    requestStudioMailTo('alex@example.test');
    compose!();
    await _pump(tester);
    final to = _composerField(_strings.to);
    expect(
      tester.widget<TextField>(to).controller!.text,
      'alex@example.test; ',
    );
    await tester.enterText(to, 'alex@example.test; bea');
    await _pump(tester);
    expect(find.text('Bea Sample · bea@example.test'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await _pump(tester);
    expect(find.text('Beatrice · beatrice@example.test'), findsOneWidget);
    expect(takeStudioMailRequest(), isNull);
  });

  testWidgets(
    'composer supplies every To Cc and Bcc recipient to EWS without leaking Bcc',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
      );
      await _connect(tester);
      await _compose(
        tester,
        to: 'first@example.test; second@example.test',
        cc: 'copied@example.test',
        bcc: 'hidden@example.test',
      );
      expect(provider.submissions, hasLength(1));
      final submitted = provider.submissions.single;
      expect(submitted.envelope.sender, 'reader@example.test');
      expect(submitted.envelope.recipients, [
        'first@example.test',
        'second@example.test',
        'copied@example.test',
        'hidden@example.test',
      ]);
      final decoded = const QudsMimeCodec().parse(submitted.wire.bytes);
      expect(decoded.status, MailParseStatus.complete);
      expect(decoded.message!.envelope.subject, 'EWS send');
      expect(decoded.message!.envelope.to.map((address) => address.address), [
        'first@example.test',
        'second@example.test',
      ]);
      expect(
        decoded.message!.envelope.cc.single.address,
        'copied@example.test',
      );
      expect(decoded.message!.envelope.bcc, isEmpty);
      expect(
        utf8.decode(submitted.wire.bytes),
        isNot(contains('hidden@example.test')),
      );
      expect(
        decoded.message!.body.plainText,
        contains('Composed in the existing Word editor.'),
      );
      expect(find.text(_strings.ewsSubmissionAccepted), findsNothing);
      expect(find.byTooltip(_strings.mailDiscardDraft), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EWS host preserves visible groups and hides Bcc from canonical MIME',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
      );
      await _connect(tester);
      await tester.tap(find.byTooltip(_strings.compose));
      await _pump(tester);
      await tester.enterText(
        _composerField(_strings.to),
        'primary@Example.test; second@example.test',
      );
      await tester.tap(find.text(_strings.mailCopyRecipients));
      await _pump(tester);
      await tester.enterText(
        _composerField(_strings.mailCc),
        'primary@example.test, copy@example.test',
      );
      await tester.enterText(
        _composerField(_strings.mailBcc),
        'copy@example.test; hidden@example.test',
      );
      await tester.enterText(
        _composerField(_strings.subject),
        'Recipient privacy',
      );
      final send = find.widgetWithText(FilledButton, _strings.send);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await _pump(tester);
      final submitted = provider.submissions.single;
      expect(submitted.envelope.recipients, [
        'primary@Example.test',
        'second@example.test',
        'copy@example.test',
        'hidden@example.test',
      ]);
      final decoded = const QudsMimeCodec().parse(submitted.wire.bytes);
      expect(decoded.status, MailParseStatus.complete);
      expect(decoded.message!.envelope.to.map((entry) => entry.address), [
        'primary@Example.test',
        'second@example.test',
      ]);
      expect(decoded.message!.envelope.cc.map((entry) => entry.address), [
        'copy@example.test',
      ]);
      expect(decoded.message!.envelope.bcc, isEmpty);
      expect(
        utf8.decode(submitted.wire.bytes),
        isNot(contains('hidden@example.test')),
      );
      expect(find.text(_strings.ewsSubmissionAccepted), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EWS keeps exact attachments and private recipients across acknowledged retry',
    (tester) async {
      final source = Uint8List.fromList([0, 255, 128, 13, 10, 42]);
      final expected = Uint8List.fromList(source);
      final picker = MailAttachmentPickerFixture(
        () async => FilePickerResult([
          PlatformFile(
            name: 'Exchange snapshot.docx',
            size: source.length,
            readStream: Stream<List<int>>.value(source),
          ),
        ]),
      );
      FilePicker.platform = picker;
      addTearDown(() => FilePicker.platform = FilePickerIO());
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials)
              ..outcome = MailSubmissionOutcome.uncertain,
      );
      await _connect(tester);
      await _compose(
        tester,
        cc: 'copied@example.test',
        bcc: 'hidden@example.test',
        beforeSend: () async {
          final add = find.byKey(const ValueKey('studio-mail-add-attachments'));
          await tester.ensureVisible(add);
          await tester.tap(add);
          await _pump(tester);
          expect(find.text('Exchange snapshot.docx'), findsOneWidget);
          source.fillRange(0, source.length, 17);
        },
      );
      expect(provider.submissions, hasLength(1));
      expect(find.text(_strings.mailSubmissionUncertain), findsOneWidget);
      await tester.pump(const Duration(minutes: 1));
      expect(provider.submissions, hasLength(1));
      await tester.tap(find.byTooltip(_strings.compose));
      await _pump(tester);
      expect(find.text('Exchange snapshot.docx'), findsOneWidget);
      expect(picker.calls, 1);
      final send = find.widgetWithText(FilledButton, _strings.send);
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      provider.outcome = MailSubmissionOutcome.accepted;
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await _pump(tester);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await _pump(tester);
      expect(provider.submissions, hasLength(2));
      expect(provider.attempts.toSet(), hasLength(2));
      for (final submission in provider.submissions) {
        expect(submission.envelope.recipients, [
          'recipient@example.test',
          'copied@example.test',
          'hidden@example.test',
        ]);
        final wire = ascii.decode(submission.wire.bytes);
        expect(wire, contains('multipart/mixed'));
        expect(wire, contains('multipart/alternative'));
        expect(wire, isNot(contains('hidden@example.test')));
        final decoded = const QudsMimeCodec().parse(submission.wire.bytes);
        expect(decoded.status, MailParseStatus.complete);
        expect(
          decoded.message!.body.plainText,
          'Composed in the existing Word editor.',
        );
        expect(decoded.message!.attachments, hasLength(1));
        expect(
          decoded.message!.attachments.single.displayName,
          'Exchange snapshot.docx',
        );
        expect(decoded.message!.attachments.single.content.bytes, expected);
        expect(decoded.message!.envelope.bcc, isEmpty);
      }
      expect(find.text(_strings.ewsSubmissionAccepted), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'uncertain submissions retain the draft and require acknowledged retry',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials)
              ..outcome = MailSubmissionOutcome.uncertain,
      );
      await _connect(tester);
      await _compose(
        tester,
        to: 'first@example.test, second@example.test',
        cc: 'copied@example.test',
        bcc: 'hidden@example.test',
      );
      expect(find.text(_strings.mailSubmissionUncertain), findsOneWidget);
      expect(provider.submissions, hasLength(1));
      await tester.tap(find.byTooltip(_strings.compose));
      await _pump(tester);
      expect(find.byType(StudioMailComposeDialog), findsOneWidget);
      expect(
        tester
            .widget<TextField>(_composerField(_strings.subject))
            .controller!
            .text,
        'EWS send',
      );
      expect(
        tester.widget<TextField>(_composerField(_strings.to)).controller!.text,
        'first@example.test, second@example.test',
      );
      expect(
        tester
            .widget<TextField>(_composerField(_strings.mailCc))
            .controller!
            .text,
        'copied@example.test',
      );
      expect(
        tester
            .widget<TextField>(_composerField(_strings.mailBcc))
            .controller!
            .text,
        'hidden@example.test',
      );
      final send = find.widgetWithText(FilledButton, _strings.send);
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      expect(provider.submissions, hasLength(1));
      provider.outcome = MailSubmissionOutcome.accepted;
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await _pump(tester);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await _pump(tester);
      expect(provider.submissions, hasLength(2));
      for (final submission in provider.submissions) {
        expect(submission.envelope.recipients, [
          'first@example.test',
          'second@example.test',
          'copied@example.test',
          'hidden@example.test',
        ]);
        expect(
          utf8.decode(submission.wire.bytes),
          isNot(contains('hidden@example.test')),
        );
      }
      expect(provider.attempts.toSet(), hasLength(2));
      expect(find.text(_strings.ewsSubmissionAccepted), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EWS explicit attachment forward waits for durable save and starts a new thread',
    (tester) async {
      final drafts = MemoryStudioMailDrafts();
      final markerGate = Completer<void>();
      late _Provider provider;
      bool? durableAtSubmission;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials)
              ..replyParticipants = true
              ..onSubmit = () => durableAtSubmission =
                  drafts.records.values.single.submissionUncertain,
        drafts: drafts,
      );
      await _connect(tester);
      final source = const QudsMimeCodec().parse(provider.message().raw.bytes);
      expect(source.status, MailParseStatus.complete);
      expect(source.message!.attachments, hasLength(1));
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);
      await tester.tap(find.byTooltip(_strings.mailForwardWithAttachments));
      await _pump(tester);
      final initial = tester
          .widget<StudioMailComposeDialog>(find.byType(StudioMailComposeDialog))
          .initialDraft!;
      expect(initial.to, isEmpty);
      expect(initial.cc, isEmpty);
      expect(
        find.byKey(const ValueKey('studio-mail-compose-view-original')),
        findsOneWidget,
      );
      expect(initial.bcc, isEmpty);
      expect(initial.attachments.items.single.name, 'example.txt');
      expect(
        initial.attachments.items.single.content.bytes,
        utf8.encode('example'),
      );
      expect(initial.thread.inReplyTo, isNull);
      expect(initial.thread.references, isNull);
      expect(initial.body, isNot(contains(_strings.mailTextOnlyForward)));
      expect(provider.submissions, isEmpty);
      await tester.tap(
        find.byKey(const ValueKey('studio-mail-compose-view-original')),
      );
      await _pump(tester);
      final preview = find.byKey(
        const ValueKey('studio-mail-compose-original-dialog'),
      );
      expect(
        find.descendant(
          of: preview,
          matching: find.textContaining(source.message!.body.plainText!.trim()),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('studio-mail-compose-original-close')),
      );
      await _pump(tester);
      await tester.enterText(
        _composerField(_strings.to),
        'forward@example.test',
      );
      await tester.pump(const Duration(seconds: 20));
      await tester.pump();
      expect(
        drafts.records.values.single.draft.attachments.items,
        hasLength(1),
      );
      expect(drafts.records.values.single.submissionUncertain, isFalse);
      drafts.saveGate = markerGate;
      final send = find.widgetWithText(FilledButton, _strings.send);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await _pump(tester);
      expect(provider.submissions, isEmpty);
      expect(drafts.records.values.single.submissionUncertain, isFalse);
      markerGate.complete();
      await _pump(tester);
      expect(durableAtSubmission, isTrue);
      final submission = provider.submissions.single;
      final parsed = const QudsMimeCodec().parse(submission.wire.bytes);
      expect(parsed.status, MailParseStatus.complete);
      final message = parsed.message!;
      expect(message.attachments.single.displayName, 'example.txt');
      expect(message.attachments.single.content.bytes, utf8.encode('example'));
      expect(message.attachments.single.inline, isFalse);
      expect(message.envelope.inReplyTo, isNull);
      expect(message.envelope.references, isEmpty);
      expect(message.envelope.bcc, isEmpty);
      expect(submission.envelope.recipients, ['forward@example.test']);
      expect(
        utf8.decode(submission.wire.bytes),
        isNot(contains('hidden@example.test')),
      );
      expect(drafts.records, isEmpty);
      expect(find.text(_strings.ewsSubmissionAccepted), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final tooltip in [
    _strings.reply,
    _strings.replyAll,
    _strings.forward,
    _strings.mailForwardWithAttachments,
  ]) {
    testWidgets(
      'EWS $tooltip quotes safe HTML body text without active content',
      (tester) async {
        late _Provider provider;
        await _show(
          tester,
          (configuration, credentials) =>
              provider = _Provider(configuration, credentials),
        );
        await _connect(tester);
        final raw = Uint8List.fromList(
          utf8.encode(
            'From: writer@example.test\r\n'
            'To: reader@example.test\r\n'
            'Bcc: hidden@example.test\r\n'
            'Subject: HTML from Exchange\r\n'
            'Content-Type: text/html; charset=utf-8\r\n\r\n'
            '<p>Quoted Exchange HTML.</p>'
            '<script>private-script-content</script>'
            '<style>private-style-content</style>',
          ),
        );
        final parsed = const QudsMimeCodec().parse(raw);
        expect(parsed.status, MailParseStatus.complete);
        expect(parsed.message!.body.plainText, isNull);
        final header = provider.header(
          provider.firstMessageId,
          'First Exchange message',
        );
        final message = parsed.message!;
        provider.messageGate = Completer<MailResult<MailMessage>>()
          ..complete(
            MailSuccess(
              MailMessage(
                raw: message.raw,
                envelope: message.envelope,
                body: message.body,
                attachments: message.attachments,
                localId: header.id,
                remoteIdentity: header.remote,
              ),
            ),
          );
        await tester.tap(find.text('First Exchange message'));
        await _pump(tester);
        await tester.tap(find.byTooltip(tooltip));
        await _pump(tester);
        expect(find.byType(StudioMailComposeDialog), findsOneWidget);
        final body = tester
            .widget<QudsWordEditor>(find.byType(QudsWordEditor))
            .controller
            .document
            .paragraphs
            .map((paragraph) => paragraph.text)
            .join('\n');
        expect(body, contains('Quoted Exchange HTML.'));
        expect(body, isNot(contains('hidden@example.test')));
        expect(body, isNot(contains('private-script-content')));
        expect(body, isNot(contains('private-style-content')));
        expect(provider.submissions, isEmpty);
        await tester.ensureVisible(find.text(_strings.mailDraftSaveClose));
        await tester.tap(find.text(_strings.mailDraftSaveClose));
        await _pump(tester);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final tooltip in [
    _strings.reply,
    _strings.replyAll,
    _strings.forward,
    _strings.mailForwardWithAttachments,
  ]) {
    testWidgets(
      'EWS $tooltip refuses a message with neither body nor attachments',
      (tester) async {
        late _Provider provider;
        await _show(
          tester,
          (configuration, credentials) =>
              provider = _Provider(configuration, credentials),
        );
        await _connect(tester);
        final source = provider.message();
        provider.messageGate = Completer<MailResult<MailMessage>>()
          ..complete(
            MailSuccess(
              MailMessage(
                raw: source.raw,
                envelope: source.envelope,
                body: const MailBody(),
                remoteIdentity: source.remoteIdentity,
                localId: source.localId,
              ),
            ),
          );
        await tester.tap(find.text('First Exchange message'));
        await _pump(tester);
        await tester.tap(find.byTooltip(tooltip));
        await _pump(tester);
        expect(find.byType(StudioMailComposeDialog), findsNothing);
        expect(find.text(_strings.mailPlainTextUnavailable), findsOneWidget);
        expect(provider.submissions, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'EWS retained uncertainty takes priority over invalid forward attachments',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials)
              ..outcome = MailSubmissionOutcome.uncertain,
      );
      await _connect(tester);
      await _compose(tester);
      expect(provider.submissions, hasLength(1));
      final source = provider.message();
      provider.messageGate = Completer<MailResult<MailMessage>>()
        ..complete(
          MailSuccess(
            MailMessage(
              raw: source.raw,
              envelope: source.envelope,
              body: source.body,
              attachments: [
                ...source.attachments,
                MailAttachment(
                  partPath: 'unsupported',
                  mediaType: 'message/rfc822',
                  displayName: 'private-source.eml',
                  content: MailBytes(Uint8List.fromList([1, 2, 3])),
                ),
              ],
              remoteIdentity: source.remoteIdentity,
              localId: source.localId,
            ),
          ),
        );
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);
      await tester.tap(find.byTooltip(_strings.mailForwardWithAttachments));
      await _pump(tester);
      expect(find.text(_strings.mailRetainedDraft), findsOneWidget);
      expect(
        find.text(_strings.mailForwardAttachmentsUnavailable),
        findsNothing,
      );
      expect(find.byType(StudioMailComposeDialog), findsNothing);
      expect(provider.submissions, hasLength(1));
      await tester.tap(find.byTooltip(_strings.compose));
      await _pump(tester);
      expect(
        tester
            .widget<TextField>(_composerField(_strings.subject))
            .controller!
            .text,
        'EWS send',
      );
      expect(find.text(_strings.mailRetryAcknowledgement), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, _strings.send),
            )
            .onPressed,
        isNull,
      );
      await tester.ensureVisible(find.text(_strings.mailDraftSaveClose));
      await tester.tap(find.text(_strings.mailDraftSaveClose));
      await _pump(tester);
      expect(provider.submissions, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EWS Reply all opens visible participants and preserves threading',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials)
              ..replyParticipants = true,
      );
      await _connect(tester);
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);
      await tester.tap(find.byTooltip(_strings.replyAll));
      await _pump(tester);
      expect(
        tester.widget<TextField>(_composerField(_strings.to)).controller!.text,
        'author@example.test, teammate@example.test',
      );
      expect(
        tester
            .widget<TextField>(_composerField(_strings.mailCc))
            .controller!
            .text,
        'copied@example.test',
      );
      expect(
        tester
            .widget<TextField>(_composerField(_strings.mailBcc))
            .controller!
            .text,
        isEmpty,
      );
      final send = find.widgetWithText(FilledButton, _strings.send);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await _pump(tester);
      final submission = provider.submissions.single;
      expect(submission.envelope.recipients, [
        'author@example.test',
        'teammate@example.test',
        'copied@example.test',
      ]);
      final message = const QudsMimeCodec()
          .parse(submission.wire.bytes)
          .message!;
      expect(message.envelope.inReplyTo, '<parent@example.test>');
      expect(message.envelope.references, [
        '<root@example.test>',
        '<parent@example.test>',
      ]);
      expect(message.envelope.bcc, isEmpty);
      expect(message.body.plainText, contains('A message from Exchange.'));
      expect(message.attachments, isEmpty);
      expect(
        utf8.decode(submission.wire.bytes),
        isNot(contains('hidden@example.test')),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EWS reply actions reject ambiguous source recipients before composition',
    (tester) async {
      late _Provider provider;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials)
              ..envelopeOverride = MailEnvelope(
                subject: 'First Exchange message',
                from: const [MailAddress('writer@example.test')],
                replyTo: const [
                  MailAddress('first@example.test,second@example.test'),
                ],
              ),
      );
      await _connect(tester);
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);
      for (final action in [_strings.reply, _strings.replyAll]) {
        await tester.tap(find.byTooltip(action));
        await _pump(tester);
        expect(find.byType(StudioMailComposeDialog), findsNothing);
        expect(
          find.text(_strings.mailReplyRecipientsUnavailable),
          findsOneWidget,
        );
        expect(provider.submissions, isEmpty);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('disposing during send ignores a late acceptance', (
    tester,
  ) async {
    late _Provider provider;
    final drafts = MemoryStudioMailDrafts();
    final gate = Completer<MailSubmissionResult>();
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials)..sendGate = gate,
      drafts: drafts,
    );
    await _connect(tester);
    await _compose(tester);
    expect(provider.submissions, hasLength(1));
    final attempt = provider.attempts.single;
    final preservedSaves = drafts.saved.length;
    await tester.tap(find.byTooltip(_strings.close));
    await _pump(tester);
    expect(provider.lastLease!.isCurrent, isFalse);
    expect(drafts.closes, 0);
    expect(drafts.saved, hasLength(preservedSaves));
    expect(drafts.records.values.single.submissionUncertain, isTrue);
    gate.complete(
      MailSubmissionResult(
        attemptId: attempt,
        outcome: MailSubmissionOutcome.accepted,
      ),
    );
    await _pump(tester);
    await _waitForHostDismissal(tester);
    expect(find.byType(StudioMailEwsDialog), findsNothing);
    expect(drafts.closes, 1);
    expect(drafts.clears, 1);
    expect(drafts.records, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Close drains accepted draft cleanup without recreating it', (
    tester,
  ) async {
    final drafts = MemoryStudioMailDrafts();
    late _GatedDraftCleanup owner;
    late _Provider provider;
    await _show(
      tester,
      (configuration, credentials) =>
          provider = _Provider(configuration, credentials),
      draftStoreFactory: (identity) async =>
          owner = _GatedDraftCleanup(await drafts.open(identity)),
    );
    addTearDown(() {
      if (!owner.clearGate.isCompleted) owner.clearGate.complete();
    });
    await _connect(tester);
    await _compose(tester);
    expect(provider.submissions, hasLength(1));
    expect(owner.clearCalls, 1);
    expect(drafts.clears, 0);
    final preservedSaves = drafts.saved.length;

    await tester.tap(find.byTooltip(_strings.close));
    await _pump(tester);
    expect(provider.lastLease!.isCurrent, isFalse);
    expect(find.byType(StudioMailEwsDialog), findsOneWidget);
    expect(owner.closeCalls, 0);
    expect(drafts.closes, 0);
    expect(drafts.saved, hasLength(preservedSaves));
    expect(drafts.records.values.single.submissionUncertain, isTrue);

    owner.clearGate.complete();
    await _pump(tester);
    await _waitForHostDismissal(tester);
    expect(find.byType(StudioMailEwsDialog), findsNothing);
    expect(owner.clearCalls, 1);
    expect(owner.closeCalls, 1);
    expect(drafts.closes, 1);
    expect(drafts.clears, 1);
    expect(drafts.records, isEmpty);
    expect(drafts.saved, hasLength(preservedSaves));
    expect(provider.submissions, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('provider exceptions stay redacted in connection feedback', (
    tester,
  ) async {
    await _show(
      tester,
      (configuration, credentials) =>
          _Provider(configuration, credentials)..failConnection = true,
    );
    await _connect(tester);
    expect(find.text(_strings.mailConnectionFailed), findsOneWidget);
    expect(
      find.textContaining('private-password-and-server-text'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'narrow Exchange layout keeps setup, message and actions usable',
    (tester) async {
      await _show(
        tester,
        (configuration, credentials) => _Provider(configuration, credentials),
        size: const Size(390, 720),
      );
      await _connect(tester);
      expect(find.byType(DropdownButton<MailMailboxId>), findsOneWidget);
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);
      expect(find.byType(MailMessageView), findsOneWidget);
      expect(find.byTooltip(_strings.backToMessages), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EWS archive action preserves the fetched original and provenance without sending or mutating',
    (tester) async {
      late _Provider provider;
      MailMessage? archived;
      var archiveCalls = 0;
      MailArchiveOrigin? provenance;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
        archiveWriter: (message, {required origin, cancellation}) async {
          archiveCalls++;
          archived = message;
          provenance = origin;
          return _archiveSuccess(message);
        },
      );
      await _connect(tester);
      final original = provider.message();
      provider.messageGate = Completer<MailResult<MailMessage>>();
      await tester.tap(find.text('First Exchange message'));
      await _pump(tester);
      expect(archived, isNull);
      provider.messageGate!.complete(MailSuccess(original));
      await _pump(tester);
      await tester.tap(find.byTooltip(_strings.archiveCurrentMessage));
      await _pump(tester);
      expect(archived, same(original));
      expect(archived!.raw.bytes, orderedEquals(original.raw.bytes));
      expect(archived!.envelope.bcc.single.address, 'hidden@example.test');
      expect(archived!.attachments.single.displayName, 'example.txt');
      expect(
        archived!.attachments.single.content.bytes,
        orderedEquals(utf8.encode('example')),
      );
      expect(provenance!.source, 'Exchange · reader@example.test');
      expect(provenance!.folder, 'Inbox');
      expect(provenance!.sourceMessageId, 'one');
      expect(provider.reads, 1);
      expect(provider.commands, _openedRead);
      expect(provider.submissions, isEmpty);
      expect(archiveCalls, 1);
      expect(find.text(_strings.archiveMessageStored), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'EWS folder archive uses the selected mailbox and a stable profile',
    (tester) async {
      late _Provider provider;
      MailArchiveProfile? profile;
      await _show(
        tester,
        (configuration, credentials) =>
            provider = _Provider(configuration, credentials),
        archiveFolderWriter:
            (
              value, {
              required cancellation,
              onProgress,
              required verboseDiagnostics,
            }) async {
              profile = value;
              return _folderReport();
            },
      );
      await _connect(tester);
      await tester.tap(_field('ews-message-one'));
      await _pump(tester);
      await tester.tap(find.byTooltip(_strings.archiveSelectedFolder));
      await _pump(tester);
      expect(profile, isNull);
      await tester.tap(find.byKey(const ValueKey('archive-folder-start')));
      await _pump(tester);
      expect(profile!.source, 'Exchange · reader@example.test');
      expect(profile!.folder, 'Inbox');
      expect(profile!.kind, MailArchiveProfileKind.mailbox);
      expect(profile!.includeSubfolders, isFalse);
      expect(profile!.id, startsWith('studio-mailbox:'));
      expect(provider.reads, 1);
      expect(provider.commands, _openedRead);
      expect(provider.submissions, isEmpty);
      expect(
        find.text(_strings.archiveFolderCounts(3, 1, 0, 2, 300)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('EWS selected message hashes an overlong opaque source ID', (
    tester,
  ) async {
    final originalId = 'opaque-EWS-value' * 160;
    MailArchiveOrigin? receivedOrigin;
    await _show(
      tester,
      (configuration, credentials) =>
          _Provider(configuration, credentials)..firstMessageId = originalId,
      archiveWriter: (message, {required origin, cancellation}) async {
        receivedOrigin = origin;
        return _archiveSuccess(message);
      },
    );
    await _connect(tester);
    await tester.tap(find.text('First Exchange message'));
    await _pump(tester);
    await tester.tap(find.byTooltip(_strings.archiveCurrentMessage));
    await _pump(tester);
    expect(
      receivedOrigin!.sourceMessageId,
      studioArchiveSourceMessageId(originalId),
    );
    expect(receivedOrigin!.sourceMessageId.length, 71);
    expect(tester.takeException(), isNull);
  });
}

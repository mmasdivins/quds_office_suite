import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' as mail;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';

import 'package:quds_office_studio/studio_mail_account_navigation.dart';
import 'package:quds_office_studio/studio_mail_draft_store.dart';
import 'package:quds_office_studio/studio_mail_ews.dart';
import 'package:quds_office_studio/studio_mail_rules_dialog.dart';
import 'package:quds_office_studio/studio_mail_submission.dart';
import 'package:quds_office_studio/studio_strings.dart';

import 'support/mail_draft_store.dart';

final class _FakeJmapProvider implements MailJmapProvider {
  _FakeJmapProvider(this.account);

  @override
  final MailAccountId account;

  final List<MailPreparedMessage> submitted = [];
  bool fetchMessageCalled = false;

  static const _ics =
      'BEGIN:VCALENDAR\r\n'
      'VERSION:2.0\r\n'
      'METHOD:REQUEST\r\n'
      'BEGIN:VEVENT\r\n'
      'UID:evt-jmap-1@example.com\r\n'
      'SUMMARY:Quarterly Planning\r\n'
      'DTSTART:20261222T090000Z\r\n'
      'DTEND:20261222T100000Z\r\n'
      'ORGANIZER;CN=Alice:mailto:alice@example.com\r\n'
      'ATTENDEE:mailto:user@example.com\r\n'
      'END:VEVENT\r\n'
      'END:VCALENDAR\r\n';

  @override
  Set<MailProviderSearchField> get searchFields => const {
    MailProviderSearchField.subject,
  };

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async => MailSuccess(
    MailCapabilities({MailCapability.mail, MailCapability.send, MailCapability.folders}),
  );

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async => MailSuccess([
    MailMailbox(
      id: MailMailboxId('mb-inbox', account: account),
      displayName: 'Inbox',
      isInbox: true,
      totalCount: 1,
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
          id: MailMessageId('msg-1'),
          remote: MailOpaqueIdentity(
            account: account,
            provider: MailProviderKind.jmap,
            value: 'jmap-1',
          ),
          envelope: MailEnvelope(
            subject: 'Invite: Quarterly Planning',
            from: const [
              MailAddress('alice@example.com', displayName: 'Alice'),
            ],
            to: const [MailAddress('user@example.com')],
            sentAt: DateTime.utc(2026, 12, 20, 12),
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
  }) async {
    fetchMessageCalled = true;
    return MailSuccess(
    MailMessage(
      localId: MailMessageId('msg-1'),
      remoteIdentity: identity,
      envelope: MailEnvelope(
        subject: 'Invite: Quarterly Planning',
        from: const [
          MailAddress('alice@example.com', displayName: 'Alice'),
        ],
        to: const [MailAddress('user@example.com')],
        sentAt: DateTime.utc(2026, 12, 20, 12),
      ),
      body: const MailBody(plainText: 'Please join quarterly planning.'),
      attachments: [
        MailAttachment(
          partPath: '2',
          displayName: 'invite.ics',
          mediaType: 'text/calendar',
          content: MailBytes(Uint8List.fromList(utf8.encode(_ics))),
        ),
      ],
      raw: MailBytes(Uint8List.fromList(utf8.encode('Subject: Invite\r\n\r\nHi'))),
    ),
  );
  }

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
      next: MailCursor(mailbox: mailbox, value: 'state-1'),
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

  @override
  Future<MailResult<MailMailbox>> createMailFolder({
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

  @override
  Future<MailResult<MailUnit>> renameMailFolder({
    required MailMailboxId mailbox,
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

  @override
  Future<MailResult<MailUnit>> deleteMailFolder({
    required MailMailboxId mailbox,
    required MailOperationLease lease,
  }) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

  @override
  Future<MailResult<MailProviderSearchResult>> search(
    MailProviderSearchRequest request, {
    required MailOperationLease lease,
  }) async => MailSuccess(
    MailProviderSearchResult(
      mailbox: request.mailbox,
      messages: const [],
      hasMore: false,
    ),
  );

  @override
  Future<MailResult<MailPushNotification>> waitForFolderChanges(
    MailMailboxId mailbox, {
    int heartbeatSeconds = 480,
    required MailOperationLease lease,
  }) async {
    final completer = Completer<MailResult<MailPushNotification>>();
    Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (!lease.isCurrent) {
        timer.cancel();
        if (!completer.isCompleted) {
          completer.complete(
            const MailFailure(MailProblem(MailProblemCode.cancelled)),
          );
        }
      }
    });
    return completer.future;
  }
}

final class _FakeServerRulesProvider implements MailServerRulesProvider {
  final List<MailServerRule> rules = [
    MailServerRule(
      id: 'r-1',
      displayName: 'Newsletters',
      senderContains: const ['news@example.com'],
      markAsRead: true,
    ),
  ];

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
      id: 'r-${rules.length + 1}',
      displayName: rule.displayName,
      enabled: rule.enabled,
      senderContains: rule.senderContains,
      subjectContains: rule.subjectContains,
      moveToFolderId: rule.moveToFolderId,
      markAsRead: rule.markAsRead,
      stopProcessingRules: rule.stopProcessingRules,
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

final class _FakeSmtpProvider implements MailSubmissionProvider {
  _FakeSmtpProvider(this.account, this.onSubmit);

  @override
  final MailAccountId account;
  final Future<void> Function(MailPreparedMessage message) onSubmit;

  @override
  Future<MailSubmissionResult> submit(
    MailPreparedMessage message, {
    required String attemptId,
    required MailOperationLease lease,
  }) async {
    await onSubmit(message);
    return MailSubmissionResult(
      attemptId: attemptId,
      outcome: MailSubmissionOutcome.accepted,
    );
  }
}

void main() {
  test('Task 12: JMAP navigation target validates https endpoint', () {
    final identity = StudioMailDraftAccount(
      provider: 'jmap',
      endpoint: 'https://api.fastmail.com/jmap/session',
      login: 'user@example.com',
      sender: 'user@example.com',
    );
    final record = MailLocalAccountRecord(
      id: identity.account.value,
      provider: MailProviderKind.jmap,
      endpoint: identity.endpoint,
      login: identity.login,
      sender: identity.sender,
      lastConnectedAt: DateTime.utc(2026, 12, 20),
    );
    final target = StudioMailAccountNavigationTarget.fromRecord(record);
    expect(target.provider, MailProviderKind.jmap);
    expect(target.providerLabel(StudioStrings(StudioLanguage.en)), 'JMAP');
  });

  testWidgets(
    'Tasks 12 & 13: JMAP Studio Mail connects and sends .ics iTIP RSVP reply',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      _FakeJmapProvider? createdProvider;
      final drafts = MemoryStudioMailDrafts();
      await tester.pumpWidget(
        MaterialApp(
          home: StudioMailEwsDialog.jmap(
            strings: StudioStrings(StudioLanguage.en),
            draftStoreFactory: drafts.open,
            jmapProviderFactory: (config, creds) {
              createdProvider = _FakeJmapProvider(config.account);
              return createdProvider!;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('jmap-endpoint')),
        'https://api.fastmail.com/jmap/session',
      );
      await tester.enterText(
        find.byKey(const ValueKey('jmap-login')),
        'user@example.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey('jmap-secret')),
        'fmu1-test-token',
      );
      await tester.tap(find.byKey(const ValueKey('jmap-connect')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(createdProvider, isNotNull);
      expect(find.text('Invite: Quarterly Planning'), findsWidgets);

      // Select message to open reader and display .ics iTIP RSVP bar.
      final rowFinder = find.byKey(const ValueKey('ews-message-msg-1'));
      expect(rowFinder, findsOneWidget);
      await tester.tap(rowFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(createdProvider!.fetchMessageCalled, isTrue);

      expect(
        find.byKey(const ValueKey('studio-mail-meeting-banner')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('mail-meeting-accept')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(createdProvider!.submitted, hasLength(1));
      final reply = createdProvider!.submitted.single;
      expect(reply.envelope.recipients, ['alice@example.com']);
      final wireText = utf8.decode(reply.wire.bytes);
      expect(wireText, contains('METHOD:REPLY'));
      expect(wireText, contains('PARTSTAT=ACCEPTED'));

      // Unmount widget cleanly so active push timer completes before teardown.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    },
  );

  testWidgets('Task 14: Server-side Inbox Rules dialog lists, creates, deletes', (
    tester,
  ) async {
    final provider = _FakeServerRulesProvider();
    final session = MailAccountSession(
      MailAccountId(
        'acc-rules',
        profile: MailProfileId('ews', hostId: 'mail.example.com'),
      ),
    );
    addTearDown(session.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showStudioServerRulesDialog(
                context,
                strings: StudioStrings(StudioLanguage.en),
                provider: provider,
                beginLease: session.begin,
              ),
              child: const Text('Open Rules'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Rules'));
    await tester.pumpAndSettle();

    expect(find.text('Newsletters'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('studio-server-rule-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('studio-server-rule-name')),
      'Alerts',
    );
    await tester.enterText(
      find.byKey(const ValueKey('studio-server-rule-subject')),
      '[ALERT]',
    );
    await tester.tap(find.byKey(const ValueKey('studio-server-rule-save')));
    await tester.pumpAndSettle();

    expect(find.text('Alerts'), findsOneWidget);
    expect(provider.rules, hasLength(2));

    await tester.tap(
      find.byKey(const ValueKey('studio-server-rule-delete-r-1')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Newsletters'), findsNothing);
    expect(provider.rules, hasLength(1));
  });

  test(
    'Task 15: submitStudioMailNativeOutbox routes OAuth account to SMTP XOAUTH2',
    () async {
      final mailAccount = mail.MailAccount.fromManualSettingsWithAuth(
        name: 'OAuth User',
        email: 'user@example.com',
        incomingHost: 'imap.example.com',
        outgoingHost: 'smtp.example.com',
        incomingPort: 993,
        outgoingPort: 465,
        incomingSocketType: mail.SocketType.ssl,
        outgoingSocketType: mail.SocketType.ssl,
        auth: mail.OauthAuthentication(
          'user@example.com',
          mail.OauthToken(
            accessToken: 'ya29.test-access-token',
            expiresIn: 3600,
            refreshToken: 'rt-1',
            scope: 'mail',
            tokenType: 'Bearer',
            created: DateTime.utc(2026, 12, 20),
          ),
        ),
      );
      final client = mail.MailClient(mailAccount);
      MailSmtpConfiguration? capturedConfig;
      String? capturedToken;
      MailPreparedMessage? capturedMessage;

      final prepared = MailPreparedMessage(
        account: MailAccountId(
          'acc-smtp',
          profile: MailProfileId('imap', hostId: 'smtp.example.com'),
        ),
        draftId: 'd-1',
        draftRevision: 1,
        wire: MailBytes(
          Uint8List.fromList(
            ascii.encode(
              'From: user@example.com\r\nTo: peer@example.com\r\nSubject: Hi\r\n\r\nBody\r\n',
            ),
          ),
        ),
        envelope: MailTransportEnvelope(
          sender: 'user@example.com',
          recipients: const ['peer@example.com'],
        ),
      );

      final result = await submitStudioMailNativeOutbox(
        client,
        prepared,
        attemptId: 'att-1',
        providerFilesSent: true,
        smtpFactory: ({required configuration, required credentialStore}) {
          capturedConfig = configuration;
          return _FakeSmtpProvider(configuration.account, (msg) async {
            capturedMessage = msg;
            final rec = await credentialStore.load(configuration.credential);
            if (rec case MailSuccess(:final value?)) {
              capturedToken = utf8.decode(value.opaqueData.bytes);
            }
          });
        },
      );

      expect(result.outcome, MailSubmissionOutcome.accepted);
      expect(capturedConfig, isNotNull);
      expect(capturedConfig!.authentication, MailImapAuthentication.xoauth2);
      expect(capturedConfig!.endpoint.host, 'smtp.example.com');
      expect(capturedConfig!.endpoint.port, 465);
      expect(capturedMessage, isNotNull);
      expect(capturedToken, 'ya29.test-access-token');
    },
  );

  testWidgets(
    'Task 16: Cloud setup forwards opt-in OAuth scopes and supports mobile hook',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      MailOAuthConfiguration? capturedConfig;
      await tester.pumpWidget(
        MaterialApp(
          home: StudioMailEwsDialog.cloud(
            strings: StudioStrings(StudioLanguage.en),
            service: MailCloudService.microsoft365,
            cloudAuthorizer:
                ({
                  required configuration,
                  required account,
                  required openBrowser,
                  required lease,
                  log,
                }) async {
                  capturedConfig = configuration;
                  return const MailFailure(
                    MailProblem(MailProblemCode.cancelled),
                  );
                },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('cloud-mailbox')),
        'user@contoso.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey('cloud-client-id')),
        '00000000-0000-0000-0000-000000000001',
      );
      await tester.tap(find.byKey(const ValueKey('cloud-scope-calendar')));
      await tester.tap(find.byKey(const ValueKey('cloud-scope-contacts')));
      await tester.tap(
        find.byKey(const ValueKey('cloud-scope-mailbox-settings')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('cloud-connect')));
      await tester.pumpAndSettle();

      expect(capturedConfig, isNotNull);
      expect(capturedConfig!.includeCalendar, isTrue);
      expect(capturedConfig!.includeContacts, isTrue);
      expect(capturedConfig!.includeMailboxSettings, isTrue);
    },
  );
}

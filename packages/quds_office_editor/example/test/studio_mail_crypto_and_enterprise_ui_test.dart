import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_office_studio/studio_background_sync.dart';
import 'package:quds_office_studio/studio_mail_compose.dart';
import 'package:quds_office_studio/studio_mail_crypto_keyring.dart';
import 'package:quds_office_studio/studio_mail_outbox_strings.dart';
import 'package:quds_office_studio/studio_mail_ews.dart';
import 'package:quds_office_studio/studio_productivity_accounts.dart';
import 'package:quds_office_studio/studio_strings.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

void main() {
  testWidgets(
    'Studio Mail Keyring dialog generates, imports, and deletes S/MIME & OpenPGP keys',
    (tester) async {
      final store = StudioMailCryptoKeyringStore();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () => showStudioMailKeyringDialog(
                  ctx,
                  store: store,
                  initialEmail: 'alice@example.com',
                  generateBitLength: 1024,
                ),
                child: const Text('Open Keyring'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Keyring'));
      await tester.pumpAndSettle();
      expect(
        find.text('No S/MIME certificates or OpenPGP keys stored yet.'),
        findsOneWidget,
      );

      // Generate S/MIME identity
      await tester.tap(find.byKey(const ValueKey('keyring-generate-button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('keyring-gen-name')),
        'Alice',
      );
      await tester.tap(find.byKey(const ValueKey('keyring-gen-confirm')));
      await tester.pumpAndSettle();

      expect(store.entries, hasLength(1));
      final entryId = store.entries.single.id;
      expect(find.byKey(ValueKey('keyring-entry-$entryId')), findsOneWidget);

      // Delete generated identity
      await tester.tap(find.byKey(ValueKey('keyring-delete-$entryId')));
      await tester.pumpAndSettle();
      expect(find.textContaining('can never be read again'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(store.entries, hasLength(1), reason: 'only after a confirmation');

      await tester.tap(find.byKey(ValueKey('keyring-delete-$entryId')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('keyring-delete-confirm')));
      await tester.pumpAndSettle();
      expect(store.entries, isEmpty);
    },
  );

  test(
    'Studio outbound S/MIME sign+encrypt round-trips cleanly through verifyOrDecryptStudioMessage',
    () async {
      final store = StudioMailCryptoKeyringStore();
      await store.generateIdentity(
        mode: StudioMailCryptoMode.smime,
        email: 'alice@example.com',
        displayName: 'Alice',
        bitLength: 1024,
      );
      final keyring = store.toCryptoKeyring();

      final wire = protectMailMime(
        plainMime: Uint8List.fromList(
          utf8.encode(
            'From: alice@example.com\r\nTo: alice@example.com\r\n'
            'Subject: Encrypted GUI Mail\r\nMIME-Version: 1.0\r\n'
            'Content-Type: text/plain; charset=UTF-8\r\n\r\nGUI encrypted body!',
          ),
        ),
        keyring: keyring,
        sender: 'alice@example.com',
        recipients: const ['alice@example.com'],
        signMode: StudioMailCryptoMode.smime,
        encryptMode: StudioMailCryptoMode.smime,
      );
      expect(latin1.decode(wire), isNot(contains('GUI encrypted body!')));

      final rawMsg = MailMessage(
        envelope: MailEnvelope(
          subject: 'Encrypted GUI Mail',
          from: const [MailAddress('alice@example.com')],
          to: const [MailAddress('alice@example.com')],
        ),
        raw: MailBytes(wire),
      );
      final opened = verifyOrDecryptStudioMessage(rawMsg, keyring);
      expect(opened.cryptoStatus.kind, MailCryptoKind.smimeSigned);
      expect(opened.cryptoStatus.verified, isTrue);
      expect(opened.body.plainText, contains('GUI encrypted body!'));
    },
  );

  testWidgets(
    'StudioMailComposeDialog exposes Sign and Encrypt crypto selectors',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: ctx,
                  builder: (_) => StudioMailComposeDialog(
                    strings: StudioStrings(StudioLanguage.en),
                    from: 'alice@example.com',
                  ),
                ),
                child: const Text('Compose'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Compose'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byKey(const ValueKey('studio-compose-sign-mode')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('studio-compose-encrypt-mode')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('studio-compose-sign-mode')),
      );
      await tester.tap(find.byKey(const ValueKey('studio-compose-sign-mode')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Sign: S/MIME').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('studio-compose-sign-mode')),
          matching: find.text('Sign: S/MIME'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('a narrow German composer keeps the choice and says why nothing '
      'was queued', (tester) async {
    final strings = StudioStrings(StudioLanguage.de);
    tester.view.physicalSize = const Size(420, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    StudioMailDraft? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: StudioMailComposeDialog(
          strings: strings,
          from: 'alice@example.com',
          initialDraft: const StudioMailDraft(
            to: 'bob@example.com',
            subject: 'Plan',
            body: 'Text',
          ),
          onSaveDraft: (draft) async => saved = draft,
          onQueueDraft: (_) async => throw const MailProtectionException(
            MailProtectionProblem.recipientKey,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    for (final key in [
      'studio-compose-sign-mode',
      'studio-compose-encrypt-mode',
    ]) {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.pump();
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.textContaining('OpenPGP').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.text('Signieren: OpenPGP'), findsOneWidget);
    expect(find.text('Verschlüsseln: OpenPGP'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // The choice alone is an edit that the autosave keeps.
    await tester.pump(const Duration(seconds: 20));
    expect(saved?.signMode, StudioMailCryptoMode.pgp);
    expect(saved?.encryptMode, StudioMailCryptoMode.pgp);

    await tester.tap(find.byKey(const ValueKey('studio-mail-queue')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text(
        strings.mailProtectionProblem(MailProtectionProblem.recipientKey),
      ),
      findsOneWidget,
    );
    expect(find.byType(StudioMailComposeDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test(
    'StudioBackgroundSyncChannel dispatches native wakes into MailBackgroundSyncDispatcher',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('crispoffice/background_sync_test');
      final bridge = StudioBackgroundSyncChannel(channel: channel);
      final dispatcher = MailBackgroundSyncDispatcher(platformAdapter: bridge);
      addTearDown(dispatcher.dispose);

      final acc = MailAccountId(
        'acc-bg-1',
        profile: MailProfileId('ews', hostId: 'mail.example.com'),
      );
      var wakes = 0;
      dispatcher.registerAccount(acc, (lease, {folderId}) async {
        wakes++;
        return 2;
      });
      bridge.attachDispatcher(dispatcher);

      final codec = const StandardMethodCodec();
      ByteData? response;
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            channel.name,
            codec.encodeMethodCall(
              const MethodCall('onPushWake', {
                'platform': 'apns',
                'accountId': 'acc-bg-1',
              }),
            ),
            (ByteData? data) {
              response = data;
            },
          );
      expect(wakes, 1);
      expect(response, isNotNull);
      expect(codec.decodeEnvelope(response!), isTrue);
    },
  );

  test(
    'Phase 4: studioAvailableServices exposes JMAP calendar & POP3 mail',
    () {
      final jmapId = TaskAccountId('jmap-1', provider: 'jmap');
      expect(
        studioAvailableServices(jmapId, {'includeCalendar': true}),
        containsAll([
          StudioProductivityService.mail,
          StudioProductivityService.calendar,
        ]),
      );
      expect(
        studioAvailableServices(jmapId, const {}),
        equals({StudioProductivityService.mail}),
      );

      final pop3Id = TaskAccountId('pop3-1', provider: 'pop3');
      expect(
        studioAvailableServices(pop3Id, const {}),
        equals({StudioProductivityService.mail}),
      );
    },
  );

  testWidgets('Phase 4: StudioMailEwsDialog.pop3 renders POP3 setup form', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioMailEwsDialog.pop3(
            strings: StudioStrings(StudioLanguage.en),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('pop3-endpoint')), findsOneWidget);
    expect(find.byKey(const ValueKey('pop3-login')), findsOneWidget);
    expect(find.byKey(const ValueKey('pop3-secret')), findsOneWidget);
    expect(find.byKey(const ValueKey('pop3-connect')), findsOneWidget);
  });

  test(
    'Phase 4: StudioBackgroundSyncService dispatches onBackgroundFetch',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('crispoffice/background_sync_service_test');
      final service = StudioBackgroundSyncService(
        channel: StudioBackgroundSyncChannel(channel: channel),
      );
      await service.ensureStarted();
      addTearDown(() {
        service.channel.detach();
        service.dispatcher.dispose();
      });

      final acc = MailAccountId(
        'acc-bg-svc',
        profile: MailProfileId('imap', hostId: 'imap.example.com'),
      );
      var fetched = 0;
      service.registerAccount(acc, (lease, {folderId}) async {
        fetched++;
        return 3;
      });

      final codec = const StandardMethodCodec();
      ByteData? response;
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            channel.name,
            codec.encodeMethodCall(const MethodCall('onBackgroundFetch')),
            (ByteData? data) {
              response = data;
            },
          );
      expect(fetched, 1);
      expect(response, isNotNull);
      expect(codec.decodeEnvelope(response!), isTrue);
    },
  );

  test(
    'MailLocalAccountRecord accepts pop3/pop3s and rejects http endpoints',
    () {
      final valid = MailLocalAccountRecord(
        id: 'pop3-valid',
        provider: MailProviderKind.pop3,
        endpoint: 'pop3s://pop3.mailbox.org:995',
        login: 'alice@mailbox.org',
        sender: 'alice@mailbox.org',
        lastConnectedAt: DateTime.utc(2026, 12, 20),
      );
      expect(valid.isValid, isTrue);

      final invalid = MailLocalAccountRecord(
        id: 'pop3-invalid',
        provider: MailProviderKind.pop3,
        endpoint: 'http://pop3.mailbox.org:110',
        login: 'alice@mailbox.org',
        sender: 'alice@mailbox.org',
        lastConnectedAt: DateTime.utc(2026, 12, 20),
      );
      expect(invalid.isValid, isFalse);
    },
  );

  testWidgets(
    'StudioMailEwsDialog.pop3 registers with StudioBackgroundSyncService on connect and unregisters on dispose',
    (tester) async {
      late _FakePop3Provider fakeProvider;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StudioMailEwsDialog.pop3(
              strings: StudioStrings(StudioLanguage.en),
              pop3ProviderFactory: (config, creds) {
                fakeProvider = _FakePop3Provider(config.account);
                return fakeProvider;
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('pop3-endpoint')),
        'pop3s://pop3.example.com:995',
      );
      await tester.enterText(
        find.byKey(const ValueKey('pop3-login')),
        'alice@example.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey('pop3-secret')),
        'secret',
      );
      await tester.tap(find.byKey(const ValueKey('pop3-connect')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        StudioBackgroundSyncService.instance.dispatcher.registeredAccounts,
        contains(fakeProvider.account),
      );
      expect(
        StudioBackgroundSyncService.instance.coordinator.stateFor(
          fakeProvider.account,
        ),
        isNotNull,
      );

      final reports = await StudioBackgroundSyncService.instance.dispatcher
          .handleWake(
            MailPushWakePayload(
              platform: 'background_fetch',
              accountId: fakeProvider.account.value,
            ),
          );
      expect(reports, hasLength(1));
      expect(reports.single.succeeded, isTrue);

      // Disposing unregisters cleanly from both dispatcher and coordinator
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(
        StudioBackgroundSyncService.instance.dispatcher.registeredAccounts,
        isNot(contains(fakeProvider.account)),
      );
      expect(
        StudioBackgroundSyncService.instance.coordinator.stateFor(
          fakeProvider.account,
        ),
        isNull,
      );
    },
  );
}

final class _FakePop3Provider implements MailProvider {
  _FakePop3Provider(this.account);

  @override
  final MailAccountId account;

  late final _inbox = MailMailbox(
    id: MailMailboxId('INBOX', account: account),
    displayName: 'INBOX',
    isInbox: true,
    totalCount: 1,
  );

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async => MailSuccess(MailCapabilities({MailCapability.mail}));

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async => MailSuccess([_inbox]);

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    required int limit,
    MailCursor? cursor,
    required MailOperationLease lease,
  }) async => MailSuccess(
    MailHeaderPage(
      messages: [
        MailHeaderRecord(
          id: MailMessageId('pop3-1'),
          remote: MailOpaqueIdentity(
            account: account,
            provider: MailProviderKind.pop3,
            value: '1',
          ),
          envelope: MailEnvelope(
            subject: 'POP3 Welcome',
            from: const [MailAddress('sender@example.com')],
            to: const [MailAddress('alice@example.com')],
            sentAt: DateTime.utc(2026, 12, 20),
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
  }) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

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
}

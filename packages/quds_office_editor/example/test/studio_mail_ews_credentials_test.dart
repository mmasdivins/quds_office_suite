import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_office_studio/credentials/secure_storage_file_io.dart';
import 'package:quds_office_studio/studio_credential_storage.dart';
import 'package:quds_office_studio/studio_mail_draft_store.dart';
import 'package:quds_office_studio/studio_mail_ews_credentials.dart';
import 'package:shared_preferences/shared_preferences.dart';

StudioMailDraftAccount _account({
  String endpoint = 'https://mail.example.test/EWS/Exchange.asmx',
  String domain = 'EXAMPLE',
  String login = 'reader',
  String sender = 'reader@example.test',
}) => StudioMailDraftAccount(
  provider: 'ews',
  endpoint: endpoint,
  login: jsonEncode([domain, login]),
  sender: sender,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const ntlm = MailEwsAuthentication.ntlm;
  const basic = MailEwsAuthentication.basic;
  bool active() => true;
  StudioCredentialStorage manager(SecureStorage backend) =>
      StudioCredentialStorage(systemStorageFactory: () async => backend);

  test(
    'saved EWS passwords are isolated by route and authentication method',
    () async {
      final backend = InMemorySecureStorage();
      final a = manager(backend);
      final b = manager(backend);
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      final identity = _account();
      final first = StudioMailEwsCredentials(a);
      await (await first.open(
        identity,
        ntlm,
      )).save('synthetic NTLM password', isCurrent: active);
      await (await first.open(
        identity,
        basic,
      )).save('synthetic Basic password', isCurrent: active);

      final reopened = StudioMailEwsCredentials(b);
      expect(
        (await reopened.open(identity, ntlm)).password,
        'synthetic NTLM password',
      );
      expect(
        (await reopened.open(identity, basic)).password,
        'synthetic Basic password',
      );
      for (final route in [
        _account(endpoint: 'https://mail2.example.test/EWS/Exchange.asmx'),
        _account(endpoint: 'https://mail.example.test/EWS/other.asmx'),
        _account(domain: 'OTHER'),
        _account(login: 'another'),
        _account(sender: 'alias@example.test'),
      ]) {
        expect((await reopened.open(route, ntlm)).password, isNull);
      }
      await (await reopened.open(identity, ntlm)).forget(isCurrent: active);
      expect((await first.open(identity, ntlm)).password, isNull);
      expect(
        (await first.open(identity, basic)).password,
        'synthetic Basic password',
      );
    },
  );

  test('Forget and password rotation invalidate older sign-ins', () async {
    final storage = manager(InMemorySecureStorage());
    addTearDown(storage.dispose);
    final repository = StudioMailEwsCredentials(storage);
    final identity = _account();
    final old = await repository.open(identity, ntlm);
    await (await repository.open(identity, ntlm)).forget(isCurrent: active);
    await expectLater(
      old.save('would restore', isCurrent: active),
      throwsStateError,
    );

    final fresh = await repository.open(identity, ntlm);
    await fresh.save('rotated', isCurrent: active);
    await expectLater(fresh.checkCurrent(), throwsStateError);
    expect((await repository.open(identity, ntlm)).password, 'rotated');
  });

  test(
    'an encrypted store reopens the password without plaintext on disk',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'crisp-ews-vault.',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/credentials.json');
      const master = 'fixture master for EWS vault';
      const password = 'fixture secret should be encrypted';
      final first = EncryptedFileStorage(file);
      await first.initialize(master);
      final firstManager = manager(first);
      addTearDown(firstManager.dispose);
      final identity = _account();
      await (await StudioMailEwsCredentials(
        firstManager,
      ).open(identity, ntlm)).save(password, isCurrent: active);
      expect(await file.readAsString(), isNot(contains(password)));
      final second = EncryptedFileStorage(file);
      await second.initialize(master, expectedExisting: true);
      final reopened = manager(second);
      addTearDown(reopened.dispose);
      expect(
        (await StudioMailEwsCredentials(
          reopened,
        ).open(identity, ntlm)).password,
        password,
      );
    },
  );

  test(
    'backend changes never redirect a pending write to the new store',
    () async {
      final storage = manager(InMemorySecureStorage());
      addTearDown(storage.dispose);
      final repository = StudioMailEwsCredentials(storage);
      final identity = _account();
      final initial = await repository.open(identity, ntlm);
      await initial.save('system fixture', isCurrent: active);
      final pending = await repository.open(identity, ntlm);
      await storage.select(StudioCredentialMode.session);
      await expectLater(
        pending.save('late write', isCurrent: active),
        throwsStateError,
      );
      expect((await repository.open(identity, ntlm)).password, isNull);
      await (await repository.open(
        identity,
        ntlm,
      )).save('temporary', isCurrent: active);
      await storage.select(StudioCredentialMode.system);
      expect(
        (await repository.open(identity, ntlm)).password,
        'system fixture',
      );
    },
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_cli/crispoffice_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory directory;
  late CredentialStores stores;
  late File password;
  late List<String?> signIns;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('crispoffice-stores');
    stores = CredentialStores(directory);
    password = File(p.join(directory.path, 'password'));
    await password.writeAsString('correct horse\nignored');
    signIns = [];
  });
  tearDown(() => directory.delete(recursive: true));

  Future<({int code, String out, String err})> run(
    List<String> arguments, {
    SecretStore? store,
  }) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runCrispOffice(
      arguments,
      output: out,
      errors: err,
      stores: () => stores,
      openStore: store == null ? null : () => store,
      askPassword: ({required create}) async => 'wrong',
      signIn: (account, {refreshToken, required show}) async {
        signIns.add(refreshToken);
        show(Uri.parse('https://login.example.test/'));
        return (refreshToken: 'token-${signIns.length}', lists: 2);
      },
    );
    return (code: code, out: '$out', err: '$err');
  }

  List<String> vault(List<String> arguments) => [
    '--vault-password-file',
    password.path,
    ...arguments,
  ];

  Future<void> addCalDav(List<String> options) async {
    final secret = File(p.join(directory.path, 'secret'));
    await secret.writeAsString(
      'CALDAV_URL=https://dav.example.test/\nCALDAV_LOGIN=ada\n'
      'CALDAV_PW=s3cret\n',
    );
    final result = await run([
      ...options, 'accounts', 'add', '--provider', 'caldav', //

      '--env-file', secret.path, '--no-check',
    ]);
    expect(result.err, isEmpty);
    expect(result.code, 0);
  }

  test(
    'the vault is selected for the app and keeps accounts encrypted',
    () async {
      final preferences = File(
        p.join(directory.path, 'shared_preferences.json'),
      );
      await preferences.writeAsString('{"flutter.other":"kept"}');
      expect((await run(vault(['credentials', 'use', 'vault']))).err, isEmpty);
      final saved =
          jsonDecode(await preferences.readAsString()) as Map<String, Object?>;
      expect(saved['flutter.other'], 'kept');
      expect(
        jsonDecode(
          saved['flutter.crispoffice.credentials.selection.v1']! as String,
        ),
        {'mode': 'encryptedVault', 'path': null},
      );

      await addCalDav(['--vault-password-file', password.path]);
      expect((await run(vault(['accounts', 'list']))).out, contains('ada'));
      expect(
        await stores.vaultFile.readAsString(),
        isNot(anyOf(contains('s3cret'), contains('dav.example.test'))),
      );
      final wrong = await run(['accounts', 'list']);
      expect(wrong.code, 1);
      expect(wrong.out, isEmpty);
    },
  );

  test('a missing vault is never created by accident', () async {
    final result = await run(vault(['--store', 'vault', 'accounts', 'list']));
    expect(result.code, 1);
    expect(result.err, contains('credentials use vault'));
    expect(stores.vaultFile.existsSync(), isFalse);
  });

  test('the session store refuses to save', () async {
    expect((await run(['credentials', 'use', 'session'])).code, 0);
    final result = await run([
      'accounts', 'add', '--provider', 'microsoft', '--client-id', //
      '11111111-2222-3333-4444-555555555555',
    ]);
    expect(result.code, 1);
    expect(result.err, contains('saves nothing'));
  });

  test('accounts can be copied to another store', () async {
    final system = MemorySecretStore();
    await system.update({
      AccountCatalog.key: jsonEncode({
        'active': null,
        'accounts': [
          {'provider': 'graph', 'client': 'c', 'id': 'one', 'writes': false},
        ],
      }),
      'crispoffice.tasks.refresh.one': 'token',
    });
    final result = await run(
      vault(['credentials', 'use', 'vault', '--copy']),
      store: system,
    );
    expect(result.err, isEmpty);
    expect(
      (await run(vault(['accounts', 'list']))).out,
      contains('Microsoft To Do'),
    );
    expect((await run(vault(['accounts', 'test', 'Microsoft To Do']))).code, 0);
    expect(signIns, ['token']);
  });

  test('a keychain file needs macOS and a path', () async {
    final result = await run(['credentials', 'use', 'keychain']);
    expect(result.code, 1);
    expect(
      (await stores.selected()).store,
      CredentialStore.system,
      reason: 'a store that does not work must not be selected',
    );
  });

  test('a cloud account is saved as the app saves it', () async {
    final store = MemorySecretStore();
    const id = '11111111-2222-3333-4444-555555555555';
    final add = [
      'accounts', 'add', '--provider', 'microsoft', '--client-id', id, //
    ];
    final first = await run(add, store: store);
    expect(first.err, contains('https://login.example.test/'));
    expect(first.out, isNot(contains('token-1')));
    final accounts = (await AccountCatalog(store).load()).accounts;
    final record = accounts.single.record;
    expect(record, {
      'provider': 'graph',
      'client': id,
      'writes': false,
      'id': matches(RegExp(r'^[0-9a-f]{32}$')),
    });
    final key = 'crispoffice.tasks.refresh.${record['id']}';
    expect(await store.read(key), 'token-1');

    // Signing in again renews the account.
    await run(add, store: store);
    expect((await AccountCatalog(store).load()).accounts, hasLength(1));
    expect(await store.read(key), 'token-2');

    // A service may replace the token when it is used.
    expect(
      (await run(['accounts', 'test', 'Microsoft To Do'], store: store)).code,
      0,
    );
    expect(signIns, [null, null, 'token-2']);
    expect(await store.read(key), 'token-3');

    await run(['accounts', 'remove', 'Microsoft To Do', '--yes'], store: store);
    expect(await store.read(key), isNull);
  });

  // Uses the real store of this computer, so it runs only where CI asks for it.
  final native = Platform.environment['CRISPOFFICE_TEST_NATIVE_STORE'];
  test('the native store keeps, replaces, and deletes values', () async {
    final SecretStore store = Platform.isMacOS
        ? MacKeychainStore(path: native)
        : LinuxSecretStore();
    await store.update({'test.first': 'grün', 'test.second': 'b'});
    await store.update({'test.first': 'größer', 'test.second': null});
    expect(await store.read('test.first'), 'größer');
    expect(await store.read('test.second'), isNull);
    await store.update({'test.first': null, 'test.absent': null});
    expect(await store.read('test.first'), isNull);
  }, skip: native == null || Platform.isWindows);

  final plugin = Platform.environment['CRISPOFFICE_TEST_KEYRING_PLUGIN'];
  test('the Linux app and the CLI share one keyring item', () async {
    Future<String> app(List<String> arguments) async {
      final result = await Process.run(plugin!, arguments);
      expect(result.stderr, isEmpty);
      expect(result.exitCode, 0);
      return result.stdout as String;
    }

    final store = LinuxSecretStore();
    await store.update({'from.cli': 'grün'});
    expect(await app(['read', 'from.cli']), 'grün');
    await app(['write', 'from.app', 'größer']);
    expect(await store.read('from.app'), 'größer');
    await store.update({'from.cli': null});
    expect(await app(['read', 'from.app']), 'größer');
  }, skip: plugin == null);

  test('the choice is saved in the settings of the Mac app', () async {
    final mac = CredentialStores(
      directory,
      macPreferences: p.join(directory.path, 'settings.plist'),
    );
    expect((await mac.selected()).store, CredentialStore.system);
    await mac.select((store: CredentialStore.keychain, keychain: '/a b.db'));
    final selected = await mac.selected();
    expect(selected.store, CredentialStore.keychain);
    expect(selected.keychain, '/a b.db');
  }, testOn: 'mac-os');
}

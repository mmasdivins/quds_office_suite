import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_credentials/crispoffice_credentials_io.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory directory;
  late File file;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('crispoffice-vault');
    file = File(p.join(directory.path, 'credential-vault.json'));
  });
  tearDown(() => directory.delete(recursive: true));

  // A low count keeps the tests fast; the count is stored in the vault.
  WebEncryptedStorage open() =>
      WebEncryptedStorage(FileStorageBackend(file), newVaultIterations: 2);

  test('a vault reopens with its password only', () async {
    final vault = open();
    expect(await vault.hasVault(), isFalse);
    await vault.initialize('master', expectedExisting: false);
    await vault.write('account', 'grün');
    expect(await file.readAsString(), isNot(contains('gr')));

    final again = open();
    expect(() => again.read('account'), throwsStateError);
    await expectLater(again.initialize('wrong'), throwsStateError);
    expect(() => again.read('account'), throwsStateError);
    await again.initialize('master', expectedExisting: true);
    expect(await again.read('account'), 'grün');
    expect(await again.read('missing'), isNull);
    await again.delete('account');
    expect(await vault.read('account'), isNull);
  });

  test('a value moved to another key is rejected', () async {
    final vault = open();
    await vault.initialize('master');
    await vault.write('first', 'value');
    final data = jsonDecode(await file.readAsString()) as Map<String, Object?>;
    data['crisp_enc_second'] = data['crisp_enc_first'];
    await file.writeAsString(jsonEncode(data));
    expect(await vault.read('first'), 'value');
    expect(() => vault.read('second'), throwsStateError);
  });

  test('a damaged file is kept', () async {
    await file.writeAsString('{');
    await expectLater(open().initialize('master'), throwsStateError);
    expect(await file.readAsString(), '{');
  });
}

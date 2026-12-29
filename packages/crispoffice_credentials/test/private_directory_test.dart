import 'dart:io';

import 'package:crispoffice_credentials/crispoffice_credentials_io.dart';
import 'package:test/test.dart';

void main() {
  test('only the user can open a private directory', () async {
    final directory = await createPrivateDirectory(
      Directory.systemTemp,
      'crispoffice-private-',
    );
    addTearDown(() => directory.delete(recursive: true));
    expect((await directory.stat()).mode & 0x1ff, 0x1c0);
    await File('${directory.path}/file').writeAsString('text');
  }, testOn: '!windows');
}

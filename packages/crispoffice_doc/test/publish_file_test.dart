import 'dart:io';
import 'dart:typed_data';

import 'package:crispoffice_doc/src/contract.dart';
import 'package:crispoffice_doc/src/publish_file.dart';
import 'package:test/test.dart';

void main() {
  test('publishes atomically without replacing a competing destination', () {
    final directory = Directory.systemTemp.createTempSync('crisp-publish-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final staged = File('${directory.path}/staged');
    final target = File('${directory.path}/target');
    final bytes = Uint8List.fromList(List.generate(8192, (i) => i % 256));
    staged.writeAsBytesSync(bytes);

    // A competing file appeared after the caller staged the complete output.
    target.writeAsStringSync('Keep this');
    expect(
      () => publishFile(staged, target, force: false),
      throwsA(
        isA<DocException>().having(
          (error) => error.code,
          'code',
          DocErrorCode.outputExists,
        ),
      ),
    );
    expect(target.readAsStringSync(), 'Keep this');
    target.deleteSync();
    publishFile(staged, target, force: false);
    expect(target.readAsBytesSync(), bytes);
  });
}

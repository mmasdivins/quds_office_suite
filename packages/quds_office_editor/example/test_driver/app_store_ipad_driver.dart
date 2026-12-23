import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

Future<void> main() {
  final directory = Directory(Platform.environment['QUDS_SHOTS_DIR']!)
    ..createSync(recursive: true);
  return integrationDriver(
    onScreenshot: (name, bytes, [arguments]) async {
      final image = File('${directory.path}/$name.png');
      await image.writeAsBytes(bytes);
      return bytes.isNotEmpty;
    },
  );
}

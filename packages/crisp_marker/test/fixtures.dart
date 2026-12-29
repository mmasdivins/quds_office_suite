import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:stream_channel/stream_channel.dart';

/// Reads the files for the tests, which may run in a browser.
Future<void> hybridMain(StreamChannel<Object?> channel) async {
  final package = await Isolate.resolvePackageUri(Uri.parse('package:crisp_marker/'));
  final folder = package!.resolve('../test/fixtures').toFilePath();
  channel.sink.add({
    'marker.json': File('$folder/marker.json').readAsStringSync(),
    for (final kind in ['lstm', 'gru'])
      'marker-$kind.gguf': base64.encode(File('$folder/marker-$kind.gguf').readAsBytesSync()),
  });
}

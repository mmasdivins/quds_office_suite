import 'dart:convert';
import 'dart:io';

import 'package:crisp_marker/crisp_marker.dart';

/// Marks each line of a file, and says how long that took:
/// `dart run tool/mark.dart MODEL.gguf IN.txt OUT.txt`
void main(List<String> arguments) {
  final [model, from, to] = arguments;
  final marker = Marker.read(File(model).readAsBytesSync());
  final lines = const LineSplitter().convert(File(from).readAsStringSync());
  final watch = Stopwatch()..start();
  final changes = marker.steps(lines).last!;
  watch.stop();
  File(to).writeAsStringSync(
    [for (final (i, l) in lines.indexed) '${applyChanges(l, changes[i])}\n'].join(),
  );
  final words = RegExp(r'\S+').allMatches(lines.join(' ')).length;
  stdout.writeln('$words words in ${watch.elapsedMilliseconds} ms');
}

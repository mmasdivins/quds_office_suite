import 'dart:convert';
import 'dart:io';

import 'package:crisp_marker/crisp_marker.dart';

/// Writes each word of a file with how sure the model is, one per line:
/// `dart run tool/doubts.dart MODEL.gguf IN.txt OUT.tsv`
///
/// The columns: line, start, end, sureness, word, and up to two other readings
/// of doubtful words.
void main(List<String> arguments) {
  final [model, from, to] = arguments;
  final marker = Marker.read(File(model).readAsBytesSync());
  final lines = const LineSplitter().convert(File(from).readAsStringSync());
  final out = StringBuffer();
  marker
      .steps(
        lines,
        onWord: (line, w) => out.writeln(
          [line, w.start, w.end, w.sure.toStringAsFixed(4), w.text, ...w.others].join('\t'),
        ),
      )
      .last;
  File(to).writeAsStringSync('$out');
}

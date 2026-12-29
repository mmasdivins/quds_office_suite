// How long reading the rules and adding marks take:  dart run benchmark/speed.dart
import 'dart:convert';
import 'dart:io';

import 'package:crisp_diacritics/crisp_diacritics.dart';

void main() {
  final shaped = jsonDecode(File('test/fixtures/shaped.json').readAsStringSync()) as Map<String, Object?>;
  for (final name in ['hebrew', 'greek', 'arabic']) {
    final watch = Stopwatch()..start();
    final rules = Diacritizer.read(File('lib/assets/$name.cdr').readAsBytesSync());
    print('$name: read in ${watch.elapsedMilliseconds} ms');
    final texts = [for (final pair in shaped[name]! as List<Object?>) (pair! as List<Object?>)[0]! as String];
    final words = texts.fold(0, (n, t) => n + t.split(' ').length);
    for (var round = 0; round < 3; round++) {
      watch.reset();
      texts.forEach(rules.changes);
      print('  $words words in ${watch.elapsedMilliseconds} ms');
    }
  }
}

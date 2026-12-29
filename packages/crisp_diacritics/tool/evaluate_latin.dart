import 'dart:convert';
import 'dart:io';

import 'package:crisp_diacritics/crisp_diacritics.dart';

/// Measures [LatinToArabic] on files with a Latin and an Arabic word per line, parted by a tab:
/// `dart run tool/evaluate_latin.dart [--errors] pairs.tsv …`. Hamza on alif, ة/ه and ى/ي count as the same in the
/// second set of figures, since writers of chat messages mix them.
void main(List<String> arguments) {
  final reader = LatinToArabic.read(File('lib/assets/arabic_words.xz').readAsBytesSync());
  final errors = arguments.contains('--errors');
  for (final path in arguments.where((a) => !a.startsWith('--'))) {
    var n = 0, exact = 0;
    final within = <int, int>{1: 0, 3: 0, 8: 0};
    final clock = Stopwatch()..start();
    for (final line in const LineSplitter().convert(File(path).readAsStringSync())) {
      final [latin, arabic] = line.split('\t');
      final found = [for (final s in reader.suggest(latin)) s.text];
      n++;
      if (found.firstOrNull == arabic) exact++;
      final at = found.map(_bare).toList().indexOf(_bare(arabic));
      for (final k in within.keys) {
        if (at >= 0 && at < k) within[k] = within[k]! + 1;
      }
      if (errors && at != 0) stdout.writeln('$latin\t$arabic\t${found.take(4).join(' ')}\t${at < 0 ? '-' : at + 1}');
    }
    String share(int k) => (100 * k / n).toStringAsFixed(1);
    stdout.writeln(
      '$path: $n words, first exactly right ${share(exact)} %; but for hamza, ة and ى: first ${share(within[1]!)} %, '
      'among three ${share(within[3]!)} %, among eight ${share(within[8]!)} %; '
      '${(clock.elapsedMicroseconds / n / 1000).toStringAsFixed(1)} ms a word',
    );
  }
}

String _bare(String word) =>
    word.replaceAll(RegExp('[أإآ]'), 'ا').replaceAll(RegExp(r'ة$'), 'ه').replaceAll(RegExp(r'ى$'), 'ي');

// Makes assets/readings/greek.xz, the Greek words with several forms of which
// none prevails in the texts that the rules of crisp-diacritics were made from.
// The rules get about a quarter of their places wrong.
//
//     dart run tool/greek_readings.dart <crisp-diacritics>/data
//
// The folder needs the corpora that scripts/prepare_greek_data.py of that
// repository writes, and the program xz.
import 'dart:io';
import 'dart:isolate';

import 'package:crisp_diacritics/crisp_diacritics.dart';

const _marks = {
  MarkKind.greekAccents,
  MarkKind.greekBreathings,
  MarkKind.greekOther,
};
const _acute = 0x301, _grave = 0x300, _circumflex = 0x342;
final _word = RegExp(r'[\p{Script=Greek}\p{M}]+', unicode: true);

/// A word is listed from [_from] places on if so many of them have not the most
/// frequent form. In frequent words the rules see more often from the words
/// beside them which form is meant.
const _from = 4, _frequent = 100, _divided = .1, _dividedFrequent = .25;

/// A form counts from so many places on.
const _places = 2, _share = .02;

Future<void> main(List<String> arguments) async {
  final data = arguments.single;
  final counts = await Future.wait([
    for (final (files, of) in [
      (['perseus', 'lxx', 'ud_perseus', 'ud_proiel'], 1),
      (['fathers'], 2), // Every other line: they are twice the others
    ])
      Isolate.run(
        () => _count([for (final f in files) '$data/greek_${f}_train.txt'], of),
      ),
  ]);
  final forms = <String, Map<String, int>>{};
  for (final part in counts) {
    part.forEach((form, n) {
      final word = forms[withoutMarks(form, _marks)] ??= {};
      word[form] = (word[form] ?? 0) + n;
    });
  }
  final lines = <String>[];
  for (final found in forms.values) {
    final total = found.values.fold(0, (a, b) => a + b);
    if (total < _from || found.length < 2) continue;
    final ranked = found.entries.toList()
      ..sort(
        (a, b) =>
            a.value == b.value ? a.key.compareTo(b.key) : b.value - a.value,
      );
    // An enclitic, or a number
    if (!_hasAccent(ranked.first.key)) continue;
    final others = total - ranked.first.value;
    if (ranked[1].value < _places ||
        others < total * (total > _frequent ? _dividedFrequent : _divided)) {
      continue;
    }
    final readings = [
      for (final MapEntry(key: form, value: n) in ranked.take(5))
        if (n >= _places && n >= _share * total && _hasAccent(form))
          compose(form),
    ];
    if (readings.length > 1) lines.add(readings.join(' '));
  }
  lines.sort();
  final file = File('assets/readings/greek')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('${lines.join('\n')}\n');
  final packed = await Process.run('xz', ['-9e', '-f', '-S', '.xz', file.path]);
  if (packed.exitCode != 0) throw StateError('xz: ${packed.stderr}');
  stdout.writeln('${lines.length} words');
}

bool _hasAccent(String form) => decompose(form).any(_isAccent);

bool _isAccent(int rune) =>
    rune == _acute || rune == _grave || rune == _circumflex;

/// How often each form stands in every [of]th line of [files].
Map<String, int> _count(List<String> files, int of) {
  final written = <String, int>{};
  for (final file in files) {
    for (final (i, line) in File(file).readAsLinesSync().indexed) {
      if (i % of != 0) continue;
      for (final match in _word.allMatches(line)) {
        final word = match[0]!;
        if (word.length > 1) written[word] = (written[word] ?? 0) + 1;
      }
    }
  }
  final out = <String, int>{};
  written.forEach((word, n) {
    final form = _alone(word);
    out[form] = (out[form] ?? 0) + n;
  });
  return out;
}

/// [word] as it stands alone: an acute for a grave, no second accent before an
/// enclitic; and without the marks of long and short vowels.
String _alone(String word) {
  var accents = 0;
  return String.fromCharCodes([
    for (final rune in decompose(word.toLowerCase()))
      if (_isAccent(rune)) ...[
        if (accents++ == 0) rune == _grave ? _acute : rune,
      ] else if (rune != 0x304 && rune != 0x306)
        rune,
  ]);
}

// Makes assets/readings/hebrew.xz, the Hebrew words that the rules of
// crisp-diacritics point wrongly in some places, with their readings.
//
//     dart run tool/hebrew_readings.dart <crisp-diacritics>/data
//
// The folder needs the corpora that scripts/prepare_hebrew_data.py of that
// repository writes, and the program xz. The readings are counted in the texts
// that the rules were made from. Two kinds of words need them:
//
// - Rarer words of which no form prevails there. The rules had little to learn
//   from, and get about four in ten of their places wrong.
// - Words that the rules pointed wrongly in texts that they were not made from:
//   the literary "dev" text and every other block of 2000 lines of the classical
//   and modern test texts.
//
// The other blocks, and the literary and Dicta test texts, stay unseen and tell
// how good the list is.
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crisp_diacritics/crisp_diacritics.dart';

const _marks = {MarkKind.hebrewPoints, MarkKind.hebrewAccents};
const _dagesh = 0x5BC, _meteg = 0x5BD, _vav = 0x5D5, _he = 0x5D4;
final _word = RegExp(r"[\p{L}\p{M}'’׳״]+", unicode: true);

/// The parts of the literary texts that are read side by side.
const _parts = 4;

/// A form with fewer places than this is taken for a slip of the pen, in a word
/// that is not rare. A second form counts from [_second] places on.
const _places = 3, _second = 2;
const _share = .02;

/// Rarer words have so many places, and so many of them have not the most
/// frequent form.
const _rareFrom = 4, _rareTo = 100, _divided = .25;

/// A word is offered with its readings if one of them would have mended so many
/// mistakes, and is in doubt if it would have done so in so many of its places.
const _offered = 2, _doubted = 3, _doubtedShare = .2;

/// A word in doubt is probably wrong if the rules get so many of its places
/// wrong. Words with the same share of places without the most frequent form
/// are taken together, and count as [_weight] places of the word itself.
const _likely = .4, _weight = 5;

Future<void> main(List<String> arguments) async {
  final data = arguments.single;
  final (counts, checks) = await (
    Future.wait([
      for (var i = 0; i < _parts; i++)
        Isolate.run(() => _count('$data/hebrew_literary_train.txt', i, _parts)),
      Isolate.run(() => _count('$data/hebrew_classical_train.txt', 0, 1)),
      Isolate.run(() => _count('$data/hebrew_modern_train.txt', 0, 1)),
    ]),
    Future.wait([
      for (var i = 0; i < 2; i++)
        Isolate.run(() => _check('$data/hebrew_literary_dev.txt', i, 2)),
      for (final kind in ['classical', 'modern'])
        Isolate.run(
          () => _check('$data/hebrew_${kind}_test.txt', 0, 1, half: true),
        ),
    ]),
  ).wait;

  final forms = <String, Map<String, int>>{};
  for (final part in counts) {
    part.forEach((form, n) {
      final word = forms[withoutMarks(form, _marks)] ??= {};
      word[form] = (word[form] ?? 0) + n;
    });
  }
  final all = <String, int>{}, wrong = <String, Map<String, int>>{};
  for (final (seen, mistakes) in checks) {
    seen.forEach((word, n) => all[word] = (all[word] ?? 0) + n);
    mistakes.forEach((want, n) {
      final word = wrong[withoutMarks(want, _marks)] ??= {};
      word[want] = (word[want] ?? 0) + n;
    });
  }

  final lines = <String>[];
  final inDoubt = <({String word, List<String> readings, int share})>[];
  for (final MapEntry(key: word, value: found) in forms.entries) {
    final (readings, divided, share) = _readings(found);
    final mistakes = wrong[word] ?? const {};
    final soft = readings.map(_soft).toSet();
    var mended = 0;
    mistakes.forEach((want, n) {
      if (soft.contains(_soft(want))) mended += n;
    });
    if (readings.length < 2 || !divided && mended < _offered) continue;
    final doubted =
        divided || mended >= _doubted && mended >= _doubtedShare * all[word]!;
    if (doubted) {
      inDoubt.add((word: word, readings: readings, share: share));
    } else {
      lines.add(readings.map(compose).join(' '));
    }
  }
  int places(String word) => all[word] ?? 0;
  int errors(String word) =>
      wrong[word]?.values.fold<int>(0, (a, b) => a + b) ?? 0;
  final placesOf = <int, int>{}, errorsOf = <int, int>{};
  for (final (:word, readings: _, :share) in inDoubt) {
    placesOf[share] = (placesOf[share] ?? 0) + places(word);
    errorsOf[share] = (errorsOf[share] ?? 0) + errors(word);
  }
  var likely = 0;
  for (final (:word, :readings, :share) in inDoubt) {
    final like = errorsOf[share]! / max(1, placesOf[share]!);
    final isLikely =
        errors(word) + _weight * like >= _likely * (places(word) + _weight);
    if (isLikely) likely++;
    lines.add('${isLikely ? '!' : '?'} ${readings.map(compose).join(' ')}');
  }
  final sign = RegExp('^[?!] ');
  lines.sort(
    (a, b) => a.replaceFirst(sign, '').compareTo(b.replaceFirst(sign, '')),
  );
  final file = File('assets/readings/hebrew')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('${lines.join('\n')}\n');
  final packed = await Process.run('xz', ['-9e', '-f', '-S', '.xz', file.path]);
  if (packed.exitCode != 0) throw StateError('xz: ${packed.stderr}');
  stdout.writeln(
    '${lines.length} words, ${inDoubt.length} of them in doubt, '
    '$likely probably wrong',
  );
}

/// How often each pointed form stands in every [of]th line from [first] on.
Map<String, int> _count(String file, int first, int of) {
  final out = <String, int>{};
  final lines = File(file).readAsLinesSync();
  for (var i = first; i < lines.length; i += of) {
    for (final match in _word.allMatches(lines[i])) {
      final word = match[0]!, bare = withoutMarks(word, _marks);
      if (bare == word || bare.length < 2) continue;
      final form = _form(word);
      out[form] = (out[form] ?? 0) + 1;
    }
  }
  return out;
}

/// How often each word stands in the text, and the forms that the rules miss.
(Map<String, int>, Map<String, int>) _check(
  String file,
  int first,
  int of, {
  bool half = false,
}) {
  final rules = Diacritizer.read(
    File('../../crisp_diacritics/lib/assets/hebrew.cdr').readAsBytesSync(),
  );
  final seen = <String, int>{}, mistakes = <String, int>{};
  final lines = File(file).readAsLinesSync();
  for (var i = first; i < lines.length; i += of) {
    if (half && (i ~/ 2000).isOdd) continue;
    final bare = withoutMarks(lines[i], _marks);
    final words = _word.allMatches(bare).toList();
    final want = _word.allMatches(lines[i]).toList();
    final have = _word.allMatches(rules.convert(bare)).toList();
    final known = _word
        .allMatches(
          rules.convert(bare, options: const {MarkOption.knownWordsOnly}),
        )
        .toList();
    if (want.length != words.length ||
        have.length != words.length ||
        known.length != words.length) {
      continue;
    }
    for (final (k, match) in words.indexed) {
      final word = match[0]!;
      // Guesses count as uncertain anyway.
      if (word.length < 2 || want[k][0] == word || known[k][0] != have[k][0]) {
        continue;
      }
      seen[word] = (seen[word] ?? 0) + 1;
      if (_essence(want[k][0]!) == _essence(have[k][0]!)) continue;
      final form = _form(want[k][0]!);
      mistakes[form] = (mistakes[form] ?? 0) + 1;
    }
  }
  return (seen, mistakes);
}

/// The forms that are frequent enough, the most frequent first, and only one of
/// those that differ in nothing but dagesh; and whether the word is a rarer one
/// of which no form prevails; and how many tenths of its places have not the
/// most frequent form.
(List<String>, bool, int) _readings(Map<String, int> forms) {
  final places = <String, int>{}, best = <String, String>{};
  final byCount = forms.entries.toList()
    ..sort(
      (a, b) => a.value == b.value ? a.key.compareTo(b.key) : b.value - a.value,
    );
  for (final MapEntry(key: form, value: n) in byCount) {
    // An edition that does not point its shins
    if (_bareShin.hasMatch(form)) continue;
    final soft = _soft(form);
    best[soft] ??= form;
    places[soft] = (places[soft] ?? 0) + n;
  }
  final total = places.values.fold(0, (a, b) => a + b);
  final ranked = places.entries.toList()
    ..sort(
      (a, b) => a.value == b.value ? a.key.compareTo(b.key) : b.value - a.value,
    );
  final rare = total >= _rareFrom && total <= _rareTo;
  final divided =
      rare &&
      ranked.length > 1 &&
      ranked[1].value >= _second &&
      total - ranked.first.value >= _divided * total;
  return (
    [
      for (final MapEntry(key: soft, value: n) in ranked.take(5))
        if (divided ? n >= _second : n >= _places && n >= _share * total)
          best[soft]!,
    ],
    divided,
    ranked.isEmpty ? 0 : 10 * (total - ranked.first.value) ~/ total,
  );
}

final _bareShin = RegExp('ש(?![\u05B0-\u05BC]*[\u05C1\u05C2])');

String _soft(String form) => _vowels(form.replaceAll('\u05BC', ''));

/// [form] without the special signs for qamats qatan and holam haser.
String _vowels(String form) =>
    form.replaceAll('\u05C7', '\u05B8').replaceAll('\u05BA', '\u05B9');

/// [word] without meteg, and with a dagesh in the first letter if it can have
/// one: that depends on the word before.
String _form(String word) {
  final runes = decompose(word).where((c) => c != _meteg).toList();
  if (!'בגדכפת'.runes.contains(runes.first)) return String.fromCharCodes(runes);
  final end = runes.indexWhere((c) => !isMark(c), 1);
  final marks = runes.sublist(1, end < 0 ? runes.length : end)..remove(_dagesh);
  return String.fromCharCodes(
    decompose(
      String.fromCharCodes([
        runes.first,
        ...marks,
        _dagesh,
        if (end > 0) ...runes.skip(end),
      ]),
    ),
  );
}

/// [word] without what editions leave out at will: dagesh, but not the dot of a
/// shuruq or mappiq, meteg, and the special signs for two vowels.
String _essence(String word) {
  final runes = decompose(word);
  final last = runes.lastIndexWhere((c) => !isMark(c));
  return _vowels(
    String.fromCharCodes([
      for (final (i, c) in runes.indexed)
        if (c != _meteg &&
            (c != _dagesh ||
                i > 0 && runes[i - 1] == _vav ||
                i > last && runes[last] == _he))
          c,
    ]),
  );
}

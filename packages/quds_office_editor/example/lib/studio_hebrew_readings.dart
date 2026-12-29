import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crisp_diacritics/crisp_diacritics.dart';

const _points = {MarkKind.hebrewPoints};
const _accents = {MarkKind.hebrewAccents};
const _dagesh = '\u05BC', _meteg = '\u05BD';

final _letters = RegExp(r'\P{M}\p{M}*', unicode: true);

List<String> _split(String word) => [
  for (final letter in _letters.allMatches(
    String.fromCharCodes(decompose(word)),
  ))
    letter[0]!,
];

/// The key under which a reading of [word] is remembered.
String studioHebrewKey(String word) =>
    withoutMarks(word, const {..._points, ..._accents});

/// [reading], which the user took instead of [marked], as it stands alone: if
/// the first letter had no dagesh in either, that is due to the word before.
String studioHebrewAlone(String reading, String marked) {
  final letters = _split(reading);
  if ('בגדכפת'.contains(letters.first[0]) &&
      !letters.first.contains(_dagesh) &&
      !_split(marked).first.contains(_dagesh)) {
    letters.first += _dagesh;
  }
  return compose(letters.join());
}

/// [alone], which [studioHebrewAlone] made, in place of [word], which the rules
/// make [marked]; null if other points are there already.
String? studioHebrewInPlace(String alone, String word, String marked) =>
    _fitting(word, marked, [alone]).firstOrNull;

/// Hebrew words that the rules point wrongly in some places, with their
/// readings, the most frequent first. `tool/hebrew_readings.dart` makes the
/// list and tells how. It has no meteg, and a dagesh in the first letter
/// wherever there can be one: that depends on the word before.
class StudioHebrewReadings {
  /// Reads [file], a list that is packed with xz; without one there are no
  /// readings.
  factory StudioHebrewReadings.read(Uint8List? file) => StudioHebrewReadings(
    file == null ? '' : utf8.decode(XZDecoder().decodeBytes(file)),
  );

  /// Reads [list], a word in each line, those in doubt after a question mark,
  /// and those that are probably wrong after an exclamation mark.
  StudioHebrewReadings(String list) {
    for (final line in const LineSplitter().convert(list)) {
      if (line.isEmpty) continue;
      final likely = line.startsWith('! ');
      final doubtful = likely || line.startsWith('? ');
      final readings = line.substring(doubtful ? 2 : 0).split(' ');
      final word = withoutMarks(readings.first, _points);
      _byWord[word] = readings;
      if (doubtful) _doubtful.add(word);
      if (likely) _likelyWrong.add(word);
    }
  }

  final _byWord = <String, List<String>>{};
  final _doubtful = <String>{}, _likelyWrong = <String>{};

  /// Whether the rules often confuse the readings of [word].
  bool isDoubtful(String word) =>
      _doubtful.contains(withoutMarks(word, _points));

  /// Whether the rules get [word] wrong in two of five places or more.
  bool isLikelyWrong(String word) =>
      _likelyWrong.contains(withoutMarks(word, _points));

  /// The readings of [word] that have the points it has already. [marked] is
  /// the reading that the rules chose; it is not among them.
  List<String> of(String word, String marked) {
    if (withoutMarks(word, _accents) != word) return const [];
    final found = _byWord[withoutMarks(word, _points)];
    if (found == null) return const [];
    final chosen = _split(marked).join().replaceAll(_meteg, '');
    return [
      for (final reading in _fitting(word, marked, found))
        if (_split(reading).join() != chosen) reading,
    ];
  }
}

/// Those of [readings] that have the points of [word], with a dagesh in the
/// first letter only if it can have one beside the word before.
List<String> _fitting(String word, String marked, List<String> readings) {
  final own = _split(word), chosen = _split(marked);
  // As in the rules' choice, whether the word before ends in a vowel
  final soft = marked != word && !chosen.first.contains(_dagesh);
  final out = <String>[];
  for (final reading in readings) {
    final letters = _split(reading);
    if (soft) letters[0] = letters[0].replaceFirst(_dagesh, '');
    var fits = true;
    for (final (i, letter) in own.indexed) {
      fits =
          fits &&
          letter.split('').every((m) => m == _meteg || letters[i].contains(m));
    }
    if (fits) out.add(compose(letters.join()));
  }
  return out;
}

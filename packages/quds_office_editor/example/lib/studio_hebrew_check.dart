import 'package:crisp_diacritics/crisp_diacritics.dart';

import 'studio_hebrew_readings.dart';

/// Why the points of a Hebrew word cannot be right.
enum StudioHebrewFault {
  /// Shin or sin has no dot, or both.
  shin,

  /// A letter has two vowels.
  twoVowels,

  /// Alef, he, chet or ayin has a dagesh.
  guttural,

  /// A consonant within the word has no vowel.
  noVowel,

  /// A letter in its final form has a vowel or dagesh that it cannot have.
  finalLetter,

  /// Chataf segol or patah is under another letter than a guttural.
  chataf,

  /// A guttural at the start has a simple shva.
  shva,

  /// The word starts with two shvas.
  twoShvas,

  /// The letter after the article or שֶׁ has no dagesh.
  article,

  /// The word has no points at all, though those around have.
  noPoints,

  /// One of the letters בגדכפת at the start has no dagesh, though the word
  /// before ends in a consonant or there is none.
  noDagesh,
}

const _dagesh = 0x5BC, _shva = 0x5B0, _hiriq = 0x5B4, _qamats = 0x5B8;
const _patah = 0x5B7, _segol = 0x5B6;
const _shinDot = 0x5C1, _sinDot = 0x5C2;
const _chatafs = {0x5B1, 0x5B2, 0x5B3};
const _marks = {MarkKind.hebrewPoints, MarkKind.hebrewAccents};

bool _isHolam(int mark) => mark == 0x5B9 || mark == 0x5BA;
bool _isVowel(int mark) => mark >= 0x5B0 && mark <= 0x5BB || mark == 0x5C7;

// A maqaf ends a word. Geresh and gershayim make abbreviations and numbers.
const _letter =
    r'[\u05D0-\u05EA][\u0591-\u05BD\u05BF\u05C1\u05C2\u05C4-\u05C7\u034F\u200D]*';
final _word = RegExp('(?:$_letter)+');
final _signs = RegExp(r'''['"’‘ʼ“”׳״*\[\](){}<>]''');
final _one = RegExp(_letter);

/// The last letter of the word before, if there is no pause.
final _before = RegExp('$_letter(?=[ \u05BE]\$)');

typedef _Sign = ({String letter, Set<int> vowels, bool dagesh, int dots});

List<_Sign> _parse(String word) {
  final out = <_Sign>[];
  var letter = '', vowels = <int>{}, dagesh = false, dots = 0;
  void add() {
    if (letter.isNotEmpty) {
      out.add((letter: letter, vowels: vowels, dagesh: dagesh, dots: dots));
    }
  }

  for (final rune in decompose(word)) {
    if (!isMark(rune) && rune != 0x34F && rune != 0x200D) {
      add();
      (letter, vowels, dagesh, dots) = (
        String.fromCharCode(rune),
        {},
        false,
        0,
      );
    } else if (_isVowel(rune)) {
      vowels.add(rune);
    } else if (rune == _dagesh) {
      dagesh = true;
    } else if (rune == _shinDot || rune == _sinDot) {
      dots++;
    }
  }
  add();
  return out;
}

/// The words of [text] whose points cannot be right, if most of its words have
/// points.
List<({int start, int end, StudioHebrewFault fault})> studioHebrewFaults(
  String text,
) {
  final words = _word.allMatches(text).toList();
  var pointed = 0, shins = 0, dotless = 0;
  for (final word in words) {
    final signs = _parse(word[0]!);
    if (signs.every((sign) => sign.vowels.isEmpty)) continue;
    pointed++;
    for (final sign in signs) {
      if (sign.letter != 'ש') continue;
      shins++;
      if (sign.dots == 0) dotless++;
    }
  }
  if (pointed == 0 || pointed * 2 < words.length) return const [];
  final bare = words.where((word) => _isBare(word[0]!)).length;
  final complete = words.length > 5 && bare * 10 <= words.length;
  // Some editions put a dot on sin only.
  final withoutDots = dotless > 3 && dotless * 2 > shins;
  final out = <({int start, int end, StudioHebrewFault fault})>[];
  for (final word in words) {
    if (word.start > 0 && _signs.hasMatch(text[word.start - 1]) ||
        word.end < text.length && _signs.hasMatch(text[word.end])) {
      continue;
    }
    final fault = complete && _isBare(word[0]!)
        ? StudioHebrewFault.noPoints
        : studioHebrewFault(word[0]!, text.substring(0, word.start));
    if (fault == null || withoutDots && fault == StudioHebrewFault.shin) {
      continue;
    }
    out.add((start: word.start, end: word.end, fault: fault));
  }
  return out;
}

bool _isBare(String word) {
  final signs = _parse(word);
  return signs.length > 1 &&
      signs.every((s) => s.vowels.isEmpty && !s.dagesh && s.dots == 0) &&
      !word.contains('יהוה');
}

/// What is impossible about [word] after [before], if anything.
StudioHebrewFault? studioHebrewFault(String word, String before) =>
    _find(_parse(word), before)?.$1;

/// The first fault of a word of [signs] and the number of the letter.
(StudioHebrewFault, int)? _find(List<_Sign> signs, String before) {
  if (signs.length < 2 || signs.every((s) => s.vowels.isEmpty && !s.dagesh)) {
    return null;
  }
  final bare = signs.map((s) => s.letter).join();
  final jerusalem = bare.endsWith('ירושלם');
  // The points of the divine name are those of another word.
  if (bare.contains('יהוה')) return null;
  for (final (i, s) in signs.indexed) {
    final last = i == signs.length - 1;
    final previous = i == 0 ? null : signs[i - 1].letter;
    final next = last ? null : signs[i + 1].letter;
    final guttural = 'אהחע'.contains(s.letter);
    if (s.letter == 'ש' &&
        s.dots != 1 &&
        // יִשָּׂשכָר, and a holam that is the dot of sin, too
        !(s.dots == 0 && (previous == 'ש' || s.vowels.any(_isHolam)))) {
      return (StudioHebrewFault.shin, i);
    }
    // יְרוּשָׁלִַם
    if (s.vowels.length > 1 && !(jerusalem && s.vowels.contains(_hiriq))) {
      return (StudioHebrewFault.twoVowels, i);
    }
    if (s.dagesh && guttural && !(last && s.letter == 'ה')) {
      return (StudioHebrewFault.guttural, i);
    }
    if (last && 'םןףץ'.contains(s.letter)) {
      // לֵכְןָ
      if (s.vowels.any((v) => s.letter != 'ן' || v != _qamats) ||
          s.dagesh && s.letter != 'ף') {
        return (StudioHebrewFault.finalLetter, i);
      }
    }
    // צִפֳּרִים, בָּרֲכוּ, and רִבֲבוֹת for the first of two like letters
    if (!guttural &&
        (s.vowels.contains(0x5B1) ||
            s.vowels.contains(0x5B2) && s.letter != next && s.letter != 'ר')) {
      return (StudioHebrewFault.chataf, i);
    }
    if (i == 0 && s.vowels.contains(_shva) && guttural) {
      return (StudioHebrewFault.shva, i);
    }
    if (i == 0 &&
        signs.length > 2 &&
        s.vowels.contains(_shva) &&
        signs[1].vowels.any((v) => v == _shva || _chatafs.contains(v)) &&
        // Foreign words, such as סְטְרוֹנְג
        !('סש'.contains(s.letter) && 'טפקמ'.contains(signs[1].letter))) {
      return (StudioHebrewFault.twoShvas, i);
    }
    if (!last && s.vowels.isEmpty && !_silent(signs, i)) {
      return (StudioHebrewFault.noVowel, i);
    }
  }
  final first = signs.first, second = signs[1];
  // Not after a he that asks (הַמְעַט) or that begins a verb (הַבְטָחָה), nor
  // in שֶׁמֶשׁ and שֶׁבַע; foreign words can have פ without a dagesh.
  final article =
      first.letter == 'ה' && first.vowels.contains(_patah) ||
      first.letter == 'ש' &&
          first.vowels.contains(_segol) &&
          !second.vowels.any(const {_segol, _patah}.contains);
  if (article &&
      signs.length > 2 &&
      !second.dagesh &&
      !second.vowels.contains(_shva) &&
      !'אהחערפו'.contains(second.letter)) {
    return (StudioHebrewFault.article, 1);
  }
  // Foreign words can start with פ and no dagesh.
  if ('בגדכת'.contains(first.letter) && !first.dagesh && _hard(before)) {
    return (StudioHebrewFault.noDagesh, 0);
  }
  return null;
}

/// Whether a word after [before] starts with a dagesh in any case.
bool _hard(String before) {
  final last = _before.firstMatch(before);
  if (last == null) return true;
  final sign = _parse(last[0]!).first;
  return !'אהוי'.contains(sign.letter) &&
      sign.vowels.every((vowel) => vowel == _shva);
}

/// Whether the letter at [i] of [signs], which has no vowel and is not the
/// last, needs none.
bool _silent(List<_Sign> signs, int i) {
  final s = signs[i], next = signs[i + 1];
  // Its vowel is written with a vav, after an alef in רְאוּבֵן as לָראוּבֵנִי.
  final vav = next.letter == 'א' && next.vowels.isEmpty && i + 2 < signs.length
      ? signs[i + 2]
      : next;
  if (vav.letter == 'ו' &&
      (vav.dagesh && vav.vowels.isEmpty || vav.vowels.any(_isHolam))) {
    return true;
  }
  final previous = i == 0 ? null : signs[i - 1];
  // יִשָּׂשכָר
  if (s.letter == 'ש' && previous?.letter == 'ש') return true;
  // עֲשָׂהאֵל
  if (s.letter == 'ה' &&
      'אצ'.contains(next.letter) &&
      previous != null &&
      previous.vowels.contains(_qamats)) {
    return true;
  }
  // The dot of shin is its holam, too: שָׁלשׁ
  if (next.letter == 'ש' && next.dots == 1) return true;
  // אִלְיון
  if (next.letter == 'ו' &&
      next.vowels.isEmpty &&
      i + 2 < signs.length &&
      signs[i + 2].letter != 'ו' &&
      'אי'.contains(s.letter) &&
      // חַטֹּאות
      !(previous?.vowels.any(_isHolam) ?? false)) {
    return false;
  }
  return s.letter == 'ו' ||
      s.letter == 'א' && i > 0 ||
      s.letter == 'י' && (i > 0 && !s.dagesh || next.letter == 'י');
}

/// What could be meant by [word], in which [studioHebrewFault] found something
/// after [before]: first what changes the fewest letters. [ruled] is what the
/// rules make of the word without its points.
List<String> studioHebrewRepairs(
  String word,
  String before,
  String ruled,
  StudioHebrewReadings list,
) {
  final found = _isBare(word)
      ? (StudioHebrewFault.noPoints, 0)
      : _find(_parse(word), before);
  if (found == null) return const [];
  final own = _clusters(word), out = <String>[];
  final bare = withoutMarks(word, _marks);
  final hard = _hard(before);
  final readings = [ruled, for (final reading in list.of(bare, ruled)) reading];
  // The faulty letters as in each of the readings
  for (final reading
      in found.$1 == StudioHebrewFault.noPoints ? const <String>[] : readings) {
    final letters = _clusters(reading);
    if (letters.length != own.length) continue;
    final made = [...own];
    for (var n = 0; n < own.length; n++) {
      if (_find(_parse(made.join()), before) case (_, final i)) {
        made[i] = _pointed(made[i], letters[i]);
      }
    }
    out.add(made.join());
  }
  // Without them, or with the sign that is missing
  final (fault, i) = found;
  void change(String Function(String letter) change) =>
      out.add([...own.take(i), change(own[i]), ...own.skip(i + 1)].join());
  String without(String letter, bool Function(int rune) drop) =>
      String.fromCharCodes(letter.runes.where((rune) => !drop(rune)));
  switch (fault) {
    case StudioHebrewFault.shin:
      for (final dot in const [_shinDot, _sinDot]) {
        change(
          (letter) =>
              without(letter, (r) => r == _shinDot || r == _sinDot) +
              String.fromCharCode(dot),
        );
      }
    case StudioHebrewFault.twoVowels:
      for (final vowel in own[i].runes.where(_isVowel)) {
        change((letter) => without(letter, (r) => _isVowel(r) && r != vowel));
      }
    case StudioHebrewFault.guttural:
      change((letter) => without(letter, (r) => r == _dagesh));
    case StudioHebrewFault.finalLetter:
      change((letter) => without(letter, (r) => r == _dagesh || _isVowel(r)));
    case StudioHebrewFault.noDagesh || StudioHebrewFault.article:
      change((letter) => letter + String.fromCharCode(_dagesh));
    case StudioHebrewFault.chataf:
      change(
        (letter) => String.fromCharCodes([
          for (final rune in letter.runes)
            _chatafs.contains(rune) ? _shva : rune,
        ]),
      );
    case StudioHebrewFault.noPoints ||
        StudioHebrewFault.shva ||
        StudioHebrewFault.twoShvas ||
        StudioHebrewFault.noVowel:
      break;
  }
  // The points of the readings, unless the fault says all, or the word has signs
  // of cantillation
  if (!const {
        StudioHebrewFault.shin,
        StudioHebrewFault.guttural,
        StudioHebrewFault.finalLetter,
        StudioHebrewFault.article,
        StudioHebrewFault.noDagesh,
      }.contains(fault) &&
      withoutMarks(word, const {MarkKind.hebrewAccents}) == word) {
    out.addAll([
      for (final reading in readings)
        if (hard && 'בגדכפת'.contains(reading[0]))
          _clusters(reading).indexed
              .map(
                (e) => e.$1 == 0 && !e.$2.contains('\u05BC')
                    ? '${e.$2}\u05BC'
                    : e.$2,
              )
              .join()
        else
          reading,
    ]);
  }
  return out
      .map(compose)
      .where(
        (form) =>
            form != compose(word) &&
            form != bare &&
            studioHebrewFault(form, before) == null,
      )
      .toSet()
      .take(6)
      .toList();
}

/// [letter] with the points of [other], and its own signs of cantillation.
String _pointed(String letter, String other) => String.fromCharCodes([
  ...other.runes,
  for (final rune in letter.runes.skip(1))
    if (!_isVowel(rune) &&
        rune != _dagesh &&
        rune != _shinDot &&
        rune != _sinDot)
      rune,
]);

List<String> _clusters(String word) => [
  for (final letter in _one.allMatches(String.fromCharCodes(decompose(word))))
    letter[0]!,
];

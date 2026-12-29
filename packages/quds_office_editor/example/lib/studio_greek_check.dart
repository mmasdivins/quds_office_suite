import 'package:crisp_diacritics/crisp_diacritics.dart';

import 'studio_greek_readings.dart';

/// What is impossible about the marks of a Greek word.
enum StudioGreekFault {
  /// A vowel or ρ at the start has no breathing, or υ or ρ the smooth one.
  breathing,

  /// A word has no accent that is not among those without one.
  noAccent,

  /// The accent is farther back than the third syllable from the end, or on
  /// that one before a long last one.
  tooFarBack,

  /// A circumflex on ε or ο, on the third syllable from the end, or on the last
  /// but one before a long last one.
  circumflex,

  /// An acute on a long last but one before a short last one.
  acute,

  /// A grave that is not on the last syllable, or not before another word.
  grave,

  /// An acute on the last syllable before a word that does not lean on it.
  acuteBeforeWord,

  /// Two accents, although no word follows that leans on this one.
  twoAccents,
}

const _acute = 0x301, _grave = 0x300, _circumflex = 0x342;
const _smooth = 0x313, _rough = 0x314, _diaeresis = 0x308, _iota = 0x345;
const _accents = {_acute, _grave, _circumflex};
const _marks = {
  MarkKind.greekAccents,
  MarkKind.greekBreathings,
  MarkKind.greekOther,
};

// Unicode counts some apostrophes and the sign of numbers as Greek, too.
const _first = r'(?![\u0374\u0375])(?=\p{L})\p{Script=Greek}';
const _letter = '(?:$_first|\\p{M})';
// The vowel signs of Hebrew and Arabic are marks, too, but no words.
final _word = RegExp(
  "$_first$_letter*(?!$_letter|['’ʼ᾽᾿ʹ΄\u0374])",
  unicode: true,
);
final _polytonic = RegExp('[\u0300\u0313\u0314\u0342]');
final _punctuation = RegExp('[.,;:·\u0387\u037e]');
final _nextWord = RegExp(r'^\s+[\p{Script=Greek}]', unicode: true);
final _pause = RegExp(r'^\s*[.,;:··!?]');
final _end = RegExp(r'^\s*$');

/// Words that lean on the one before, beside those of [studioBeforeEnclitic]:
/// shortened ones, those of Homer and Herodotus, and του and τῳ for τινός and
/// τινί.
final _leaning = RegExp(
  r"^\s+((τ|γ|μ|σ|θ|τιν|ποτ|ποθ|εστ|εισ|φημ|φησ|τοι)['’ʼ᾽᾿̓]|"
  r'(οι|κω|κη|κου|κοτε|σφι|σφιν|σφισιν?|σφεας?|σφεων|σφας|σφε|μιν|νιν|νυν|νυ|κεν?|κα|ρα|θην|'
  r'μευ|σεο|σευ|τευ|τεο|τεω|τεων|τω|του|πω|πη|ποι|ποθι|ποθεν|εσμεν|εστε|εσσι|'
  r'εις|φατε|φησ|ειμ)(?![\p{L}\p{M}]))',
  unicode: true,
);

/// Words of one syllable without an accent, beside those that lean on others.
const _proclitic = {
  ...{'ο', 'η', 'οι', 'αι', 'εν', 'ενς', 'εις', 'ες', 'εκ', 'εξ', 'εγ', 'ει'},
  ...{'ως', 'ου', 'ουκ', 'ουχ', 'ω', 'ευ'},
};

/// Words that end in one that leans on the rest, such as τούσδε, ὥσπερ, ἦπου.
final _compound = RegExp(
  r'(δε|τε|γε|περ|τοι|τις?|θε|χι|νυν|ουν|ποτε|^(ο|η|δη|ου|μη|ει)που)$',
);

/// Those that can have the circumflex on the third syllable from the end:
/// οἷόνπερ, τοῖσιδε and those with a part of two syllables.
final _circumflexed = RegExp(r'(δε|περ|γε|τοι)$');

/// Those whose last part has two syllables, such as ὧντινων.
final _longCompound = RegExp(
  '^(ο|η|α|ου|ω|οι|αι)[νσς]?(τιν(α|ος|ι|ες|ων|ας|οιν)|τισιν?)(περ|ουν)?\$',
);

/// Words with a long end that count as if it were short.
final _shortEnd = RegExp('(εω[ςν]?|γελως|κερως|ερως|πλεως)\$');

/// The words of [text] whose marks cannot be right. A text without breathings,
/// graves and circumflexes is Modern Greek or not marked, and has none.
List<({int start, int end, StudioGreekFault fault})> studioGreekFaults(
  String text,
) {
  if (!_polytonic.hasMatch(String.fromCharCodes(decompose(text)))) {
    return const [];
  }
  final out = <({int start, int end, StudioGreekFault fault})>[];
  final words = _word.allMatches(text).toList();
  var marked = 0;
  for (final word in words) {
    if (withoutMarks(word[0]!, _marks) != word[0]!) marked++;
  }
  // A few words in a text without marks
  if (marked * 2 < words.length) return const [];
  // Without punctuation, an acute can stand before a pause that is not seen.
  final unpunctuated = words.length > 7 && !_punctuation.hasMatch(text);
  for (final word in words) {
    // Part of a word with other signs, such as a papyrus
    if (word.start > 0 && '[(<{⟨-'.contains(text[word.start - 1])) continue;
    if (word.end < text.length && '])>}⟩-'.contains(text[word.end])) continue;
    final fault = studioGreekFault(word[0]!, text.substring(word.end));
    if (fault != null &&
        !(unpunctuated && fault == StudioGreekFault.acuteBeforeWord)) {
      out.add((start: word.start, end: word.end, fault: fault));
    }
  }
  return out;
}

typedef _Syllable = ({String vowels, Set<int> marks, int accents});

/// What is impossible about [word] before [after], if anything.
StudioGreekFault? studioGreekFault(String word, String after) {
  final bare = withoutMarks(word, _marks);
  // Headings and labels have no marks.
  if (bare.toLowerCase() != bare &&
      (bare.length == 1 ||
          bare.substring(1).toLowerCase() != bare.substring(1))) {
    return null;
  }
  final runes = decompose(word.toLowerCase());
  final syllables = _syllables(runes, capital: bare != bare.toLowerCase());
  if (syllables.isEmpty) return null;
  final all = syllables.length;
  final first = bare.toLowerCase()[0];
  const breathings = {_smooth, _rough};
  // δύ̓ for δύο: the sign at the end is an apostrophe.
  if (runes.last == _smooth && (all > 1 || runes.length > 2)) return null;
  if ('αεηιουω'.contains(first)) {
    final has = syllables.first.marks.intersection(breathings);
    if (has.isEmpty && word != bare) return StudioGreekFault.breathing;
    if (first == 'υ' && has.contains(_smooth)) {
      return StudioGreekFault.breathing;
    }
  }

  if (first == 'ρ' && word != bare && !runes.contains(_rough)) {
    return StudioGreekFault.breathing;
  }

  final places = [
    for (var i = 0; i < all; i++)
      if (syllables[i].accents > 0) all - 1 - i,
  ];
  // At the end of a line nobody knows what follows.
  final leaned =
      studioBeforeEnclitic(after) ||
      _leaning.hasMatch(
        withoutMarks(
          after.length > 40 ? after.substring(0, 40) : after,
          _marks,
        ).toLowerCase(),
      );
  final longCompound = _longCompound.hasMatch(bare.toLowerCase());
  final compound = longCompound || _compound.hasMatch(bare.toLowerCase());
  if (places.isEmpty) {
    final lower = bare.toLowerCase();
    return studioIsToneless(lower) ||
            all == 1 &&
                (lower.length == 1 ||
                    // κἀν
                    !'αεηιουω'.contains(first) &&
                        syllables.first.marks.contains(_smooth) ||
                    _proclitic.contains(lower) ||
                    _leaning.hasMatch(' $lower'))
        ? null
        : StudioGreekFault.noAccent;
  }
  if (places.length > 2 || syllables.any((s) => s.accents > 1)) {
    return StudioGreekFault.twoAccents;
  }
  if (places.length == 2 &&
      !(places.last == 0 && (leaned || _end.hasMatch(after)) || compound)) {
    return StudioGreekFault.twoAccents;
  }

  final place = places.first;
  final syllable = syllables[all - 1 - place];
  final accent = syllable.marks.firstWhere(_accents.contains);
  final last = syllables.last;
  final joined = _shortEnd.hasMatch(bare.toLowerCase());
  final longEnd =
      _isLong(last) && !(last.vowels == 'αι' || last.vowels == 'οι') && !joined;
  if (accent == _grave) {
    return place > 0 || _pause.hasMatch(after) ? StudioGreekFault.grave : null;
  }
  if (place > 2 || place == 2 && longEnd && !longCompound) {
    return place == 3 && (longCompound || joined)
        ? null
        : StudioGreekFault.tooFarBack;
  }
  if (accent == _circumflex) {
    if (syllable.vowels == 'ε' || syllable.vowels == 'ο') {
      return StudioGreekFault.circumflex;
    }
    if (place == 2 && !longCompound && !_circumflexed.hasMatch(bare) ||
        place == 1 && longEnd && !compound) {
      return StudioGreekFault.circumflex;
    }
  }
  if (accent == _acute) {
    if (place == 1 &&
        _isLong(syllable) &&
        _isShort(last) &&
        !compound &&
        // τοὔψον
        (all == 2 && 'αεηιουω'.contains(first) ||
            !syllable.marks.any(breathings.contains))) {
      return StudioGreekFault.acute;
    }
    if (place == 0 &&
        places.length == 1 &&
        !leaned &&
        _nextWord.hasMatch(after) &&
        bare.toLowerCase() != 'τις' &&
        bare.toLowerCase() != 'τι') {
      return StudioGreekFault.acuteBeforeWord;
    }
  }
  return null;
}

bool _isLong(_Syllable s) =>
    s.vowels.length == 2 ||
    s.vowels == 'η' ||
    s.vowels == 'ω' ||
    s.marks.contains(_iota) ||
    s.marks.contains(_circumflex);

bool _isShort(_Syllable s) => s.vowels == 'ε' || s.vowels == 'ο';

const _diphthongs = {'αι', 'ει', 'οι', 'υι', 'αυ', 'ευ', 'ηυ', 'ου', 'ωυ'};

/// The vowels of a word with their marks. Two vowels make one syllable if they
/// can and the marks do not part them.
List<_Syllable> _syllables(List<int> runes, {required bool capital}) {
  final letters = <(String, List<int>)>[];
  for (final rune in runes) {
    if (isMark(rune)) {
      if (letters.isNotEmpty) letters.last.$2.add(rune);
    } else {
      letters.add((String.fromCharCode(rune), []));
    }
  }
  final out = <_Syllable>[];
  _Syllable make(String vowels, List<int> marks) => (
    vowels: vowels,
    marks: marks.toSet(),
    accents: marks.where(_accents.contains).length,
  );
  for (var i = 0; i < letters.length; i++) {
    final (letter, marks) = letters[i];
    if (!'αεηιουω'.contains(letter)) continue;
    if (i + 1 < letters.length && marks.isEmpty) {
      final (next, nextMarks) = letters[i + 1];
      if (_diphthongs.contains('$letter$next') &&
          !nextMarks.contains(_diaeresis)) {
        out.add(make('$letter$next', nextMarks));
        i++;
        continue;
      }
    }
    // Ἅιδης, δίκηι: the iota is written beside the long vowel.
    if (i + 1 < letters.length &&
        letters[i + 1].$1 == 'ι' &&
        letters[i + 1].$2.isEmpty &&
        (i == 0 && capital && 'αηω'.contains(letter) && marks.isNotEmpty ||
            'ηω'.contains(letter) && !marks.any(_accents.contains))) {
      out.add(make(letter, [...marks, _iota]));
      i++;
      continue;
    }
    out.add(make(letter, marks));
  }
  return out;
}

/// What could be meant by [word], in which [fault] was found before [after]:
/// first what is likeliest. [ruled] is what the rules make of the bare word,
/// and [list] what [studioGreekList] read.
List<String> studioGreekRepairs(
  String word,
  String after,
  StudioGreekFault fault,
  String ruled, {
  Map<String, List<String>> list = const {},
}) {
  final bare = withoutMarks(word, _marks);
  final swapped = switch (fault) {
    StudioGreekFault.grave ||
    StudioGreekFault.circumflex => _with(word, (_, _) => _acute),
    StudioGreekFault.acuteBeforeWord => _with(word, (_, _) => _grave),
    StudioGreekFault.acute => _with(word, (_, _) => _circumflex),
    _ => null,
  };
  final breathing = decompose(
    word,
  ).where((rune) => rune == _smooth || rune == _rough).firstOrNull;
  final sure =
      fault == StudioGreekFault.grave ||
      fault == StudioGreekFault.acuteBeforeWord;
  return {
        if (sure) ?swapped,
        ruled,
        if (!sure) ?swapped,
        if (fault == StudioGreekFault.twoAccents) ...[
          _with(word, (i, accent) => i == 0 ? accent : null),
          _with(word, (i, accent) => i == 1 ? accent : null),
        ],
        ...studioGreekReadings(bare, after, list: list),
        // A breathing that can be right is not in question.
        for (final form in studioGreekForms(bare, after))
          if (fault == StudioGreekFault.breathing ||
              breathing == null ||
              decompose(form).contains(breathing))
            form,
      }
      .map((form) => _inContext(compose(form), after))
      .where((form) => form != word && studioGreekFault(form, after) == null)
      .toSet()
      .take(6)
      .toList();
}

/// [word] with an acute or grave at its end, as [after] calls for.
String _inContext(String word, String after) =>
    switch (studioGreekFault(word, after)) {
      StudioGreekFault.acuteBeforeWord => _with(word, (_, _) => _grave),
      StudioGreekFault.grave => _with(word, (_, _) => _acute),
      _ => word,
    };

/// [word] with other accents: [change] is told the number and the sign of each.
String _with(String word, int? Function(int number, int accent) change) {
  var number = 0;
  return compose(
    String.fromCharCodes([
      for (final rune in decompose(word))
        if (_accents.contains(rune)) ?change(number++, rune) else rune,
    ]),
  );
}

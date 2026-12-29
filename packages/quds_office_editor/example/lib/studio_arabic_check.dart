import 'package:crisp_diacritics/crisp_diacritics.dart';

/// Why the vowel signs of an Arabic word cannot be right.
enum StudioArabicFault {
  /// A letter has two vowels, or sukun beside a vowel or shadda.
  twoVowels,

  /// The word starts with a sukun.
  start,

  /// Tanwin stands within the word.
  tanwin,

  /// A word with the article has tanwin.
  articleTanwin,

  /// The hamza stands on the wrong side of the alif for its vowel.
  hamza,

  /// A sun letter after the article has no shadda, or the lam has a sukun.
  sunLetter,

  /// A moon letter after the article has a shadda.
  moonLetter,

  /// The letter before ta marbuta has another vowel than fatha.
  taMarbuta,

  /// Two letters in a row have a sukun.
  twoSukuns,

  /// The letter before an alif has a kasra, damma or sukun.
  alif,

  /// The word has only one form, and this is another.
  fixed,

  /// A noun with the article has no kasra at the end after a preposition.
  genitive,

  /// A noun with the article has a damma at the end after إِنَّ and its like.
  accusative,

  /// A verb has a damma at the end after لَمْ or لَنْ.
  mood,
}

const _fathatan = 0x64B, _dammatan = 0x64C, _kasratan = 0x64D;
const _fatha = 0x64E, _damma = 0x64F, _kasra = 0x650;
const _shadda = 0x651, _sukun = 0x652;
const _tanwin = {_fathatan, _dammatan, _kasratan};
const _vowels = {..._tanwin, _fatha, _damma, _kasra};

// A hamza on a line is a letter of its own in the Quran: شَيْـًٔا. An alif with
// the small circle is silent: نَبَؤُا۟.
const _marks =
    r'(?:[\u064B-\u065F\u0670\u06D6-\u06DC\u06E0-\u06E8\u06EA-\u06ED]'
    r'|\u0640(?![\u064B-\u0653]*\u0654)|[\u0627\u0648\u0649]\u06DF)*';
const _letter =
    '(?:[\\u0621-\\u063A\\u0641-\\u064A\\u0671]|\\u0640(?=[\\u064B-\\u0653]*\\u0654))$_marks';
final _word = RegExp('(?:$_letter)+');
final _one = RegExp(_letter);

/// The article, also after و, ف, ب and ك. Its lam has no vowel, other than that of
/// بَالِغ, but for الِاسْم.
final _article = RegExp('^[وف]?[بك]?[اٱ]ل');

typedef _Sign = ({String letter, List<int> vowels, int shaddas, int sukuns});

List<_Sign> _parse(String word) {
  final out = <_Sign>[];
  for (final match in _one.allMatches(word)) {
    final vowels = <int>[];
    var shaddas = 0, sukuns = 0;
    for (final rune in match[0]!.runes) {
      // What follows a small ya or a hamza above belongs to that: يُحْۦِىَ
      if (const {0x6E6, 0x6E7, 0x654}.contains(rune) &&
          vowels.length + sukuns > 0) {
        break;
      }
      if (_vowels.contains(rune)) vowels.add(rune);
      if (rune == _shadda) shaddas++;
      if (rune == _sukun) sukuns++;
    }
    out.add((
      letter: match[0]![0],
      vowels: vowels,
      shaddas: shaddas,
      sukuns: sukuns,
    ));
  }
  return out;
}

/// Letters of Persian, Urdu and others, whose words have other rules.
final _otherLetter = RegExp('[\u0672-\u06D3\u06D5]');
final _lastLetter = RegExp(r'[^\u064B-\u065F\u0670\s]');

bool _isPart(String text, int start, int end) {
  if (end < text.length && _otherLetter.hasMatch(text[end])) return true;
  var at = start - 1;
  while (at > 0 && !_lastLetter.hasMatch(text[at]) && text[at].trim() != '') {
    at--;
  }
  return at >= 0 && _otherLetter.hasMatch(text[at]);
}

/// Words with only one form, also after و and ف.
final _fixed = {
  for (final word in const [
    ...[
      'الَّذِي',
      'الَّتِي',
      'الَّذِينَ',
      'ذَلِكَ',
      'لِذَلِكَ',
      'كَذَلِكَ',
      'بِذَلِكَ',
      'تِلْكَ',
    ],
    ...[
      'هَذَا',
      'هَذِهِ',
      'لِهَذَا',
      'بِهَذَا',
      'هَؤُلَاءِ',
      'أُولَئِكَ',
      'هُنَاكَ',
      'هُنَالِكَ',
    ],
    ...[
      'أَنَّهُ',
      'أَنَّهَا',
      'أَنَّهُمْ',
      'لِأَنَّهُ',
      'لِأَنَّهَا',
      'لِأَنَّهُمْ',
      'بِأَنَّهُ',
      'بِأَنَّهَا',
    ],
    ...[
      'كَأَنَّهُ',
      'كَأَنَّهَا',
      'إِنَّهُ',
      'إِنَّهَا',
      'إِنَّهُمْ',
      'إِنَّمَا',
      'لَكِنَّهُ',
      'لَكِنَّهَا',
    ],
    ...['حَتَّى', 'كَيْفَ', 'أَيْضًا', 'لَيْسَ', 'لَيْسَتْ', 'حَيْثُ'],
    ...['نَحْنُ', 'مُنْذُ', 'سَوْفَ', 'لِمَاذَا', 'عِنْدَمَا', 'بَيْنَمَا'],
  ])
    _bare(word): word,
};

String _bare(String word) =>
    [for (final sign in _parse(word)) sign.letter].join();

/// Where [signs] are other than those of a word that has only one form.
int? _otherThanFixed(List<_Sign> signs) {
  final bare = signs.map((s) => s.letter).join();
  final joined = !_fixed.containsKey(bare) && 'وف'.contains(bare[0]);
  final form = _fixed[joined ? bare.substring(1) : bare];
  if (form == null) return null;
  if (joined && signs.first.vowels.any((vowel) => vowel != _fatha)) return 0;
  for (final (n, right) in _parse(form).indexed) {
    final i = joined ? n + 1 : n, s = signs[i];
    // Signs may be missing, and the last vowel may change before a pause or alif.
    // Some editions write وَاَلَّذِي; a shadda at the start is that of the word before.
    if (s.letter == 'ا' && i > 0 && s.shaddas == 0) continue;
    if (s.vowels.isEmpty && s.sukuns + s.shaddas == 0) continue;
    if (i > 0 && s.shaddas != right.shaddas) return i;
    if (i == signs.length - 1) continue;
    if (s.vowels.any((vowel) => !right.vowels.contains(vowel)) ||
        s.sukuns > 0 && right.sukuns == 0) {
      return i;
    }
  }
  return null;
}

/// The words of [text] whose vowel signs cannot be right.
List<({int start, int end, StudioArabicFault fault})> studioArabicFaults(
  String text,
) => [
  for (final word in _word.allMatches(text))
    if (studioArabicFault(word[0]!, text.substring(0, word.start))
        case final fault? when !_isPart(text, word.start, word.end))
      (start: word.start, end: word.end, fault: fault),
];

/// What is impossible about [word] after [before], if anything.
StudioArabicFault? studioArabicFault(String word, String before) =>
    (_find(_parse(word)) ?? _afterWord(word, before))?.$1;

final _before = RegExp('(?:$_letter)+(?= +\$)');

/// What is impossible about the end of [word] after the word before.
(StudioArabicFault, int)? _afterWord(String word, String before) {
  final previous = _before.stringMatch(
    before.length > 40 ? before.substring(before.length - 40) : before,
  );
  final signs = _parse(word), n = signs.length - 1;
  if (n < 2 || signs[n].vowels.isEmpty) return null;
  final bare = signs.map((s) => s.letter).join();
  final last = signs[n], damma = last.vowels.last == _damma;
  if (_article.hasMatch(bare) || bare.startsWith('لل')) {
    final noun =
        signs.skip(2).any((s) => s.shaddas > 0) ||
        signs.any((s) => s.letter == 'ل' && s.sukuns > 0);
    // لَلْحَقُّ
    if (!noun || _emphatic.hasMatch(word)) return null;
    // الْخَمْسَةَ عَشَرَ
    if (!damma && _numeral.hasMatch(bare)) return null;
    // With the preposition in the word: بِالْبَيْتِ, لِلْبَيْتِ
    final joined = RegExp('^[وف]?([بك]ا|ل)ل').hasMatch(bare);
    final after = previous != null && _isPreposition(previous);
    // المُسْلِمِينَ, الآنَ, الَّذِي
    if ((joined || after && RegExp('^[اٱ]ل').hasMatch(bare)) &&
        (damma || last.vowels.last == _fatha) &&
        !'نيىا'.contains(last.letter)) {
      return (StudioArabicFault.genitive, n);
    }
    if (damma && previous != null && _isInna(previous)) {
      return (StudioArabicFault.accusative, n);
    }
    return null;
  }
  // Not لَمْ يَكْتُبْهُ or لَمْ يَرُدُّ
  if (damma &&
      last.shaddas == 0 &&
      // لَمْ يَرْجُ
      !(n == 2 && signs[1].sukuns > 0) &&
      !'همو'.contains(last.letter) &&
      'يتنأ'.contains(bare[0]) &&
      previous != null &&
      _particle.hasMatch(previous)) {
    return (StudioArabicFault.mood, n);
  }
  return null;
}

final _emphatic = RegExp('^([وف]\u064E?)?ل\u064E');
final _numeral = RegExp(
  '(حادي|ثاني|ثالث|رابع|خامس|سادس|سابع|ثامن|تاسع|ثلاث|أربع|خمس|ست|سبع|'
  'ثماني|تسع)ة?\$',
);

/// لَمْ and لَنْ; not لِمَ
final _particle = RegExp('^[وفأ]?\u064E?ل\u064E?[من]\u0652\$');

// With their vowels, as مَنْ and عَلَى are others
bool _isPreposition(String word) => RegExp(
  '^([وف]\u064E?)?(ف\u0650?ي\u0652?|م\u0650ن[\u0652\u064E]?|ع\u064Eن[\u0652\u0650]?|[عإ][\u064E\u0650]?ل\u064E?ى)\$',
).hasMatch(word);

bool _isInna(String word) => RegExp(
  '^([وف]\u064E?)?(ل\u0650?|ك\u064E?)?([إأ][\u064E\u0650]?ن|ل\u064E?ك\u0650?ن)(\u0651\u064E|\u064E\u0651)\$',
).hasMatch(word);

/// The first fault of a word of [signs] and the number of the letter.
(StudioArabicFault, int)? _find(List<_Sign> signs) {
  if (signs.every((s) => s.vowels.isEmpty && s.shaddas + s.sukuns == 0)) {
    return null;
  }
  final bare = signs.map((s) => s.letter).join();
  final article = switch (_article.firstMatch(bare)) {
    // Not الْتِفَات and the like
    final match?
        when !bare.startsWith('ت', match.end) &&
            signs[match.end - 1].shaddas == 0 &&
            (signs[match.end - 1].vowels.isEmpty ||
                bare.startsWith('ا', match.end)) =>
      match.end,
    _ => 0,
  };
  // Foreign names can start with two consonants or have three in a row.
  final foreign = signs.last.sukuns > 0 || bare.contains('لكتر');
  for (final (i, s) in signs.indexed) {
    final last = i == signs.length - 1;
    final next = last ? null : signs[i + 1];
    bool has(int vowel) => s.vowels.contains(vowel);
    if (s.vowels.length + s.sukuns > 1 ||
        s.shaddas > 1 ||
        s.sukuns > 0 && s.shaddas > 0) {
      return (StudioArabicFault.twoVowels, i);
    }
    // بْنُ, and لْيَكُنْ after another word; in the Quran the shadda tells how the
    // word before ends.
    if (i == 0 &&
        !last &&
        !foreign &&
        s.sukuns > 0 &&
        bare != 'بن' &&
        !bare.startsWith('لي')) {
      return (StudioArabicFault.start, i);
    }
    if (s.vowels.any(_tanwin.contains)) {
      final alone =
          i == signs.length - 2 &&
          has(_fathatan) &&
          'اى'.contains(next!.letter);
      // عَمْرٍو
      if (!last && !alone && !bare.endsWith('عمرو')) {
        return (StudioArabicFault.tanwin, i);
      }
      if (article > 0 && i > article) {
        return (StudioArabicFault.articleTanwin, i);
      }
    }
    if (s.letter == 'إ' && (has(_fatha) || has(_damma) || s.sukuns > 0) ||
        s.letter == 'أ' && has(_kasra) && !last) {
      return (StudioArabicFault.hamza, i);
    }
    if (article > 0 && i == article && signs.length > article + 1) {
      final sun = 'تثدذرزسشصضطظلن'.contains(s.letter);
      if (sun &&
          (signs[i - 1].sukuns > 0 || s.shaddas == 0 && s.vowels.isNotEmpty)) {
        return (StudioArabicFault.sunLetter, i);
      }
      if (!sun && s.shaddas > 0) return (StudioArabicFault.moonLetter, i);
    }
    if (next == null) continue;
    if (next.letter == 'ة' &&
        (has(_kasra) || has(_damma) || s.sukuns > 0 && s.letter != 'ا')) {
      return (StudioArabicFault.taMarbuta, i);
    }
    if (s.sukuns > 0 && next.sukuns > 0 && i + 2 < signs.length && !foreign) {
      return (StudioArabicFault.twoSukuns, i + 1);
    }
    if (next.letter == 'ا' &&
        (has(_kasra) || has(_damma) || s.sukuns > 0) &&
        // Before a hamzat wasl: لِاجْتِمَاع, الْاسْم, عَبْدِالْعَزِيز
        !'بلكوف'.contains(s.letter) &&
        !bare.startsWith('ال', i + 1) &&
        !(s.letter == 'م' &&
            signs.length > i + 2 &&
            signs[i + 2].letter == 'ئ')) {
      return (StudioArabicFault.alif, i);
    }
  }
  if (_otherThanFixed(signs) case final i?) {
    return (StudioArabicFault.fixed, i);
  }
  return null;
}

/// What could be meant by [word], in which [studioArabicFault] found something
/// after [before]: first what changes the fewest letters. [ruled] is what the
/// rules make of the word without its vowel signs.
List<String> studioArabicRepairs(String word, String before, String ruled) {
  final signs = _parse(word);
  final found = _find(signs) ?? _afterWord(word, before);
  if (found == null) return const [];
  final (fault, i) = found;
  final own = [for (final letter in _one.allMatches(word)) letter[0]!];
  final start = word.indexOf(own.first);
  final out = <String>[];
  // [changed] letters, by their number
  void add(Map<int, String> changed) => out.add(
    word.substring(0, start) +
        [for (final (n, letter) in own.indexed) changed[n] ?? letter].join(),
  );
  String without(int n, bool Function(int rune) drop) =>
      String.fromCharCodes(own[n].runes.where((rune) => !drop(rune)));
  // The letter with another vowel, or none; the shadda comes first.
  String vowel(int n, int? vowel, {bool? shadda}) {
    final bare = without(
      n,
      (rune) => _vowels.contains(rune) || rune == _sukun || rune == _shadda,
    );
    return String.fromCharCodes([
      bare.runes.first,
      if (shadda ?? signs[n].shaddas > 0) _shadda,
      ?vowel,
      ...bare.runes.skip(1),
    ]);
  }

  int? short(int n) => switch (signs[n].vowels.lastOrNull) {
    _fathatan => _fatha,
    _dammatan => _damma,
    _kasratan => _kasra,
    final other => other,
  };

  // The faulty letter as in the rules
  final other = [for (final letter in _one.allMatches(ruled)) letter[0]!];
  if (other.length == own.length && _hasSigns(other[i])) add({i: other[i]});
  switch (fault) {
    case StudioArabicFault.twoVowels:
      for (final one in {...signs[i].vowels}) {
        add({i: vowel(i, one)});
      }
      add({i: vowel(i, _sukun, shadda: false)});
    case StudioArabicFault.start || StudioArabicFault.twoSukuns:
      for (final one in const [_fatha, _kasra, _damma]) {
        add({i: vowel(i, one)});
        if (i > 0) add({i - 1: vowel(i - 1, one)});
      }
    case StudioArabicFault.tanwin || StudioArabicFault.articleTanwin:
      add({i: vowel(i, short(i))});
      // The user's own vowel comes before that of the rules.
      out.insert(0, out.removeLast());
    case StudioArabicFault.hamza:
      final letter = signs[i].letter == 'إ' ? 'أ' : 'إ';
      add({i: letter + own[i].substring(1)});
      out.insert(0, out.removeLast());
      add({
        i: vowel(i, signs[i].letter == 'إ' ? _kasra : _fatha, shadda: false),
      });
    case StudioArabicFault.sunLetter:
      add({i - 1: vowel(i - 1, null), i: vowel(i, short(i), shadda: true)});
    case StudioArabicFault.moonLetter:
      add({i: vowel(i, short(i), shadda: false)});
    case StudioArabicFault.taMarbuta || StudioArabicFault.alif:
      add({i: vowel(i, _fatha)});
    case StudioArabicFault.fixed:
      out.clear();
      final bare = _bare(word);
      out.add(switch (_fixed[bare]) {
        final form? => form,
        null => '${bare[0]}\u064E${_fixed[bare.substring(1)]}',
      });
    case StudioArabicFault.genitive:
      out.clear();
      add({i: vowel(i, _kasra)});
    case StudioArabicFault.accusative:
      out.clear();
      add({i: vowel(i, _fatha)});
    case StudioArabicFault.mood:
      out.clear();
      final lan = _before.stringMatch(before)?.contains('ن') ?? false;
      add({i: vowel(i, lan ? _fatha : _sukun)});
  }
  if (fault.index < StudioArabicFault.fixed.index) out.add(ruled);
  final seen = {String.fromCharCodes(decompose(word))};
  return [
    for (final form in out)
      if (_hasSigns(form) &&
          studioArabicFault(form, before) == null &&
          seen.add(String.fromCharCodes(decompose(form))))
        form,
  ].take(6).toList();
}

bool _hasSigns(String text) => text.runes.any(
  (rune) => _vowels.contains(rune) || rune == _shadda || rune == _sukun,
);

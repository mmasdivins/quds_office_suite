import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crisp_diacritics/crisp_diacritics.dart';

/// Greek words with several readings, the most frequent first in ten works from
/// the sources of CrispFolio. An acute stands for the grave, too.
const _readings = [
  'αἴτια αἰτία',
  'ἀκοή ἀκοῇ',
  'ἄλλη ἄλλῃ',
  'ἆρ ἄρ',
  'ἄρα ἆρα',
  'αὗται αὐταί',
  'αὕτη αὐτῇ αὐτή αὑτῇ',
  'γῆ γῇ',
  'δεύτερα δευτέρα',
  'διανοίᾳ διάνοια',
  'διαφορά διάφορα διαφορᾷ',
  'διαφοράς διαφορᾶς',
  'διαφόρων διαφορῶν',
  'εἰμί εἰμι',
  'εἶπε εἰπέ',
  'εἰσί εἰσι',
  'εἰσιν εἰσίν',
  'ἑκάστη ἑκάστῃ',
  'ἑκάτερα ἑκατέρα ἑκατέρᾳ',
  'ἐνεργείᾳ ἐνέργεια',
  'ἑνί ἔνι',
  'ἐπιστημῶν ἐπιστήμων',
  'ἐστι ἔστι ἐστί',
  'ἐστιν ἔστιν ἐστίν',
  'ἕτερα ἑτέρα ἑτέρᾳ',
  'ἡ ἤ ᾖ ᾗ ἦ ἥ',
  'ἦν ἥν ἤν',
  'ἴδια ἰδίᾳ',
  'κοινῇ κοινή',
  'μία μιᾷ',
  'μονάς μόνας',
  'μόνῃ μόνη',
  'ὁ ὅ',
  'οἷα οἵα',
  'οἰκείᾳ οἰκεῖα οἰκεία',
  'ὅλη ὅλῃ',
  'ὅμοια ὁμοία',
  'ὄν ὅν',
  'ὁρᾷ ὅρα',
  'ὅρος ὄρος',
  'ὁρῶν ὅρων ὀρῶν',
  'ὅτε ὁτέ',
  'οὐ οὗ οὔ',
  'οὐδεμία οὐδεμιᾷ',
  'πάντῃ πάντη',
  'πῇ πῃ',
  'ποι ποῖ',
  'ποῖα ποιᾷ ποιά ποία',
  'ποίας ποιᾶς',
  'ποιόν ποῖον',
  'πολλή πολλῇ',
  'ποσόν πόσον',
  'ποτέ ποτε πότε',
  'που ποῦ πού',
  'πρότερα προτέρα προτέρᾳ',
  'πρώτη πρώτῃ',
  'πῶς πως',
  'σε σέ',
  'σοι σοί',
  'σοῦ σου',
  'τέχνη τέχνῃ',
  'τι τί',
  'τινα τινά τίνα',
  'τινας τινάς τίνας',
  'τινες τίνες τινές',
  'τινί τινι τίνι',
  'τινός τινος τίνος',
  'τινῶν τινων τίνων',
  'τις τίς',
  'τισι τισί τίσι',
  'τισιν τισίν τίσιν',
  'τότε τοτέ',
  'ὕλη ὕλῃ',
  'φαμέν φαμεν',
  'φασι φασί',
  'φασιν φασίν',
  'φημί φημι',
  'φής φῄς',
  'φησί φησι',
  'φησίν φησιν',
  'ὧν ὤν',
];

const _marks = {
  MarkKind.greekAccents,
  MarkKind.greekBreathings,
  MarkKind.greekOther,
};

String _bare(String word) => withoutMarks(word, _marks);

final Map<String, List<String>> _byWord = {
  for (final line in _readings)
    if (line.split(' ') case final readings) _bare(readings.first): readings,
};

/// Reads [file], a list that is packed with xz and that
/// `tool/greek_readings.dart` makes: rarer words, each with its readings in one
/// line, the most frequent first. The rules often confuse them.
Map<String, List<String>> studioGreekList(Uint8List file) => {
  for (final line in const LineSplitter().convert(
    utf8.decode(XZDecoder().decodeBytes(file)),
  ))
    if (line.split(' ') case final readings) _bare(readings.first): readings,
};

const _acutes = 'άέήίόύώἄἅἔἕἤἥἴἵὄὅὔὕὤὥᾴῄῴᾔᾕ';
const _graves = 'ὰὲὴὶὸὺὼἂἃἒἓἢἣἲἳὂὃὒὓὢὣᾲῂῲᾒᾓ';

/// Words that lean on the one before them, so that it keeps its acute.
final _enclitic = RegExp(
  r'^\s+(γε|τε|περ|τοι|με|μου|μοι|σε|σου|σοι|ειμι|εστιν?|εσμεν|εισιν?|φημι|'
  r'φησιν?|φαμεν|φασιν?|τις|τι|τιν(α|ος|ι|ες|ων|ας)|τισιν?|ποτε|που|πως|πη)'
  r'(?![\p{L}\p{M}])',
  unicode: true,
);
final _word = RegExp(r"^([\p{Script=Greek}\p{M}]+)(['’ʼ᾽]?)$", unicode: true);
final _wordNext = RegExp(r'^\s+\p{L}', unicode: true);
final _vowel = RegExp('[αεηιουω]');

/// As much of [text] as an enclitic needs, without marks.
String _start(String text) =>
    _bare(text.length > 40 ? text.substring(0, 40) : text);

/// Whether [after] begins with a word that leans on the one before.
bool studioBeforeEnclitic(String after) => _enclitic.hasMatch(_start(after));

/// Whether [bare], a word without marks, can be without an accent.
bool studioIsToneless(String bare) =>
    _toneless.contains(bare) || _enclitic.hasMatch(' $bare');

/// The readings of [word], which stands before [after], as far as its marks
/// allow them. With [graves], the last acute before another word is a grave.
/// [list] is what [studioGreekList] read.
List<String> studioGreekReadings(
  String word,
  String after, {
  bool graves = true,
  Map<String, List<String>> list = const {},
}) {
  final match = _word.firstMatch(word);
  if (match == null) return const [];
  final letters = match[1]!, bare = _bare(letters);
  final key = bare.toLowerCase(), found = _byWord[key] ?? list[key];
  return found == null || _isHeading(bare)
      ? const []
      : _written(match, bare, found, after, graves: graves);
}

/// The forms that the rules of accentuation allow for [word], if it has several
/// syllables, no accent and is not one that may stay so. A breathing stays.
List<String> studioGreekForms(String word, String after, {bool graves = true}) {
  final match = _word.firstMatch(word);
  if (match == null || match[2]!.isNotEmpty) return const [];
  final letters = match[1]!, bare = _bare(letters), lower = bare.toLowerCase();
  if (withoutMarks(letters, const {MarkKind.greekAccents}) != letters ||
      _isHeading(bare) ||
      _byWord.containsKey(lower) ||
      _toneless.contains(lower)) {
    return const [];
  }
  final forms = _forms(lower, leaned: _enclitic.hasMatch(_start(after)));
  return _written(match, bare, forms, after, graves: graves);
}

/// Enclitics that are not in [_readings], and numbers such as ια.
final _toneless = {
  ...'εσμεν εστε εστον φατε φατον ποθεν ποθι τινοιν σφισι σφισιν σφωιν'.split(
    ' ',
  ),
  for (final ten in 'ικλμνξοπ'.split(''))
    for (final one in 'αεηι'.split('')) '$ten$one',
};

final _syllable = RegExp('αι|ει|οι|υι|αυ|ευ|ηυ|ου|[αεηιουω]');

/// The accent stands on one of the last three syllables: on the third from the
/// end only if the last one is short. The circumflex needs a long vowel in one
/// of the last two, and in the last but one a short last. Whether α, ι and υ
/// are long the letters do not tell, so both are there. Before an enclitic,
/// with [leaned], some have a second accent.
List<String> _forms(String word, {required bool leaned}) {
  final all = _syllable.allMatches(word).toList();
  if (all.length < 2) return const [];
  bool short(Match m) => m[0] == 'ε' || m[0] == 'ο';
  bool long(Match m) => m[0]!.length == 2 || m[0] == 'η' || m[0] == 'ω';
  final last = all.last, before = all[all.length - 2];
  final shortEnd =
      !long(last) ||
      (last[0] == 'αι' || last[0] == 'οι') && last.end == word.length;
  final places = [
    if (all.length > 2 &&
        (shortEnd || word.endsWith('εως') || word.endsWith('εων')))
      (all[all.length - 3], _acute),
    if (!(long(before) && !long(last) && short(last))) (before, _acute),
    if (!short(before) && shortEnd) (before, _circumflex),
    (last, _acute),
    if (!short(last)) (last, _circumflex),
    // λυθῇ
    if (word.endsWith('η')) (last, '$_circumflex$_iota'),
  ];
  final first = all.first;
  final breathings = first.start == 0
      ? word[0] == 'υ'
            ? const [_rough]
            : const [_smooth, _rough]
      : word[0] == 'ρ'
      ? const [_rough]
      : const [''];
  return [
    for (final breathing in breathings)
      for (final (syllable, accent) in places)
        _marked(
          word,
          {
            if (breathing.isNotEmpty)
              first.start == 0 ? first.end : 1: breathing,
          },
          {
            syllable.end: accent,
            // ἄνθρωπός τις, δῶρόν τι
            if (leaned &&
                syllable != last &&
                (syllable != before || accent == _circumflex))
              last.end: _acute,
          },
        ),
  ];
}

const _smooth = '\u0313', _rough = '\u0314';
const _acute = '\u0301', _circumflex = '\u0342', _iota = '\u0345';

/// [word] with marks behind the letters that end at these places.
String _marked(
  String word,
  Map<int, String> breathing,
  Map<int, String> accents,
) {
  final out = StringBuffer();
  for (var i = 0; i < word.length; i++) {
    out
      ..write(word[i])
      ..write(breathing[i + 1] ?? '')
      ..write(accents[i + 1] ?? '');
  }
  return compose('$out');
}

/// Whether [bare] has capitals after its first letter. Such words have no marks.
bool _isHeading(String bare) =>
    bare.length > 1 && bare.substring(1) != bare.substring(1).toLowerCase();

/// [readings] as they stand in a text in place of [word], before [after].
List<String> _written(
  Match word,
  String bare,
  List<String> readings,
  String after, {
  required bool graves,
}) {
  final letters = word[1]!;
  final first = bare[0], capital = first != first.toLowerCase();
  final grave =
      graves &&
      word[2]!.isEmpty &&
      _wordNext.hasMatch(after) &&
      !_enclitic.hasMatch(_start(after));
  final out = <String>[];
  for (var reading in readings) {
    if (letters != bare && !_fits(letters.toLowerCase(), reading)) continue;
    if (grave && reading != 'τίς' && reading != 'τί') {
      reading = _withGrave(reading);
    }
    if (capital) {
      final upper = reading[0].toUpperCase();
      if (upper.length != 1) continue; // ᾗ would become two letters
      reading = '$upper${reading.substring(1)}';
    }
    out.add('$reading${word[2]}');
  }
  return out;
}

/// The key under which a reading of [word] is remembered.
String studioGreekKey(String word) => _bare(word).toLowerCase();

/// [reading] as it stands alone: without capitals, with an acute for a grave
/// and without the second accent before an enclitic.
String studioGreekAlone(String reading) {
  var accents = 0;
  return compose(
    String.fromCharCodes([
      for (final rune in decompose(reading.toLowerCase()))
        if (rune != 0x300 && rune != 0x301 && rune != 0x342)
          rune
        else if (accents++ == 0)
          rune == 0x300 ? 0x301 : rune,
    ]),
  );
}

/// [alone], which [studioGreekAlone] made, in place of [word] before [after];
/// null if other marks are there already.
String? studioGreekInPlace(
  String alone,
  String word,
  String after, {
  bool graves = true,
}) {
  final match = _word.firstMatch(word);
  if (match == null || _isHeading(_bare(match[1]!))) return null;
  return _written(
    match,
    _bare(match[1]!),
    [alone],
    after,
    graves: graves,
  ).firstOrNull;
}

/// Whether [reading] has the breathing and iota subscript of [word].
bool _fits(String word, String reading) {
  const accents = {MarkKind.greekAccents};
  return withoutMarks(word, accents) == withoutMarks(reading, accents);
}

/// [reading] with a grave if its last syllable has the acute.
String _withGrave(String reading) {
  for (var i = reading.length - 1; i >= 0; i--) {
    final at = _acutes.indexOf(reading[i]);
    if (at >= 0) return reading.replaceRange(i, i + 1, _graves[at]);
    if (_vowel.hasMatch(_bare(reading[i]))) break;
  }
  return reading;
}

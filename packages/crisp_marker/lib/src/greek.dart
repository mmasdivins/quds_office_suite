import 'package:crisp_diacritics/crisp_diacritics.dart' show compose;
// Not public there.
// ignore: implementation_imports
import 'package:crisp_diacritics/src/unicode.dart' show combiningClass;

/// What a model for Greek does not say: where an acute is a grave.
const grave = 0x300, acute = 0x301;

/// Whether [mark] is an acute, a grave or a circumflex.
bool isTone(int mark) => mark == acute || mark == grave || mark == 0x342;

const _vowels = {0x3B1, 0x3B5, 0x3B7, 0x3B9, 0x3BF, 0x3C5, 0x3C9};

/// Whether [letter] is a vowel without marks, small or capital.
bool isGreekVowel(int letter) => _vowels.contains(letter < 0x3B1 ? letter + 0x20 : letter);

bool isApostrophe(int c) => c == 0x27 || c == 0x2019 || c == 0x1FBD || c == 0x2BC || c == 0x1FBF;

/// Words that lean on the one before them when they have no accent. The article
/// and the pronoun οἱ look the same, so that is left out.
const _enclitic = {
  'μου', 'μοι', 'με', 'σου', 'σοι', 'σε', 'μιν', 'νιν', 'σφι', 'σφιν', 'σφισι', 'σφισιν', 'σφε', //
  'σφεας', 'σφεων', 'σφας', 'σφων', 'τις', 'τι', 'τινος', 'του', 'τινι', 'τω', 'τινα', 'τινε', //
  'τινοιν', 'τινες', 'τινων', 'τισι', 'τισιν', 'τινας', 'που', 'ποι', 'ποθεν', 'ποθι', 'ποτε', //
  'πω', 'πως', 'πη', 'γε', 'τε', 'τοι', 'περ', 'νυν', 'κε', 'κεν', 'ρα', 'θην', 'ειμι', 'εστι', //
  'εστιν', 'εσμεν', 'εστε', 'εισι', 'εισιν', 'φημι', 'φησι', 'φησιν', 'φαμεν', 'φατε', 'φασι', //
  'φασιν', //
};

/// What is left of them where the last vowel is lost.
const _elided = {
  'τ', 'θ', 'γ', 'μ', 'σ', 'κ', 'ρ', 'ποτ', 'ποθ', 'τιν', 'εστ', 'εσθ', 'φημ', 'φησ', //
};

/// Whether [word], in small letters without marks, leans on the word before it.
/// Asked only of words without an accent.
bool isEnclitic(String word, {required bool elided}) =>
    (elided ? _elided : _enclitic).contains(word);

/// Whether an accent of [word] never turns grave: τίς and τί.
bool staysAcute(String word) => word == 'τις' || word == 'τι';

/// [letter] with [marks] as one character, if there is one. What stands below,
/// such as the dot of an editor, comes first.
String greekLetter(int letter, Iterable<int> marks) {
  int rank(int m) => switch (m) {
    0x313 || 0x314 => 2,
    grave || acute || 0x342 => 3,
    0x345 => 4,
    _ => combiningClass(m) < 230 ? 0 : 1,
  };
  final sorted = [for (final (i, m) in marks.indexed) (rank(m), i, m)]
    ..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  return compose(String.fromCharCodes([letter, for (final (_, _, m) in sorted) m]));
}

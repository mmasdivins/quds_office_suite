import 'diacritizer.dart';
import 'unicode.dart';

/// The Greek letters of Beta Code. The ASCII case says nothing: a capital is
/// marked with `*`, as in `*logos`.
const _letters = {
  'a': 'α',
  'b': 'β',
  'g': 'γ',
  'd': 'δ',
  'e': 'ε',
  'z': 'ζ',
  'h': 'η',
  'q': 'θ',
  'i': 'ι',
  'k': 'κ',
  'l': 'λ',
  'm': 'μ',
  'n': 'ν',
  'c': 'ξ',
  'o': 'ο',
  'p': 'π',
  'r': 'ρ',
  's': 'σ',
  'j': 'ς',
  't': 'τ',
  'u': 'υ',
  'f': 'φ',
  'x': 'χ',
  'y': 'ψ',
  'w': 'ω',
  'v': 'ϝ',
};

/// The marks that stand after a letter, as combining characters.
const _marks = {
  ')': '\u0313', // smooth breathing
  '(': '\u0314', // rough breathing
  '/': '\u0301', // acute
  '\\': '\u0300', // grave
  '=': '\u0342', // circumflex
  '|': '\u0345', // iota subscript
  '+': '\u0308', // diaeresis
};

/// The order marks are composed in: breathing, diaeresis, accent, iota
/// subscript. Greek letters have precomposed forms only in this order.
const _order = ['\u0313', '\u0314', '\u0308', '\u0300', '\u0301', '\u0342', '\u0345'];

/// Converts Greek in Beta Code to Unicode: `a)/nqrwpos` is ἄνθρωπος and
/// `*logos` is Λόγος.
///
/// Marks may stand in any order and before or after their letter, as some
/// sources write them; they are put in the canonical order and composed. Text
/// that is not Greek passes through as it is.
String betaCodeToGreek(String source) {
  final out = StringBuffer();
  var upper = false;
  var base = '';
  final marks = <String>[];
  final rawMarks = <String>[];

  void flush() {
    if (base.isEmpty) return;
    marks.sort((a, b) => _order.indexOf(a).compareTo(_order.indexOf(b)));
    out
      ..write(upper ? base.toUpperCase() : base)
      ..writeAll(marks);
    base = '';
    marks.clear();
    rawMarks.clear();
    upper = false;
  }

  void flushStrayUpper() {
    if (!upper) return;
    out
      ..write('*')
      ..writeAll(rawMarks);
    marks.clear();
    rawMarks.clear();
    upper = false;
  }

  for (final c in source.split('')) {
    if (c == '*') {
      flush();
      flushStrayUpper();
      upper = true;
    } else if (_letters[c.toLowerCase()] case final letter?) {
      flush();
      base = letter;
    } else if (_marks[c] case final mark?) {
      if (base.isEmpty && !upper) {
        out.write(c);
      } else {
        marks.add(mark);
        rawMarks.add(c);
      }
    } else {
      flush();
      flushStrayUpper();
      out.write(c);
    }
  }
  flush();
  flushStrayUpper();
  return _finalSigma(compose(out.toString()));
}

const _greekToBeta = {
  'α': 'a',
  'β': 'b',
  'γ': 'g',
  'δ': 'd',
  'ε': 'e',
  'ζ': 'z',
  'η': 'h',
  'θ': 'q',
  'ι': 'i',
  'κ': 'k',
  'λ': 'l',
  'μ': 'm',
  'ν': 'n',
  'ξ': 'c',
  'ο': 'o',
  'π': 'p',
  'ρ': 'r',
  'σ': 's',
  'ς': 's',
  'τ': 't',
  'υ': 'u',
  'φ': 'f',
  'χ': 'x',
  'ψ': 'y',
  'ω': 'w',
  'ϝ': 'v',
};

const _markToBeta = {0x0313: ')', 0x0314: '(', 0x0308: '+', 0x0300: r'\', 0x0301: '/', 0x0342: '=', 0x0345: '|'};

const _betaMarkRank = {0x0313: 0, 0x0314: 1, 0x0308: 2, 0x0300: 3, 0x0301: 4, 0x0342: 5, 0x0345: 6};

/// Converts Unicode polytonic Greek to canonical Beta Code: `ἄνθρωπος` is
/// `a)/nqrwpos` and `Ἀχιλῆος` is `*)axilh=os`.
///
/// Capitals place breathing and accent marks between `*` and the letter, with
/// iota subscript (`|`) after the letter (Perseus / TLG convention). Non-Greek
/// characters pass through unchanged.
String greekToBetaCode(String source) {
  final runes = decompose(source);
  final out = StringBuffer();
  var i = 0;
  while (i < runes.length) {
    final baseRune = runes[i++];
    final marks = <int>[];
    while (i < runes.length && isMark(runes[i])) {
      marks.add(runes[i++]);
    }
    final ch = String.fromCharCode(baseRune);
    final lower = ch.toLowerCase();
    final beta = _greekToBeta[lower];
    if (beta == null) {
      out.write(ch);
      for (final m in marks) {
        out.writeCharCode(m);
      }
      continue;
    }
    final isUpper = ch != lower;
    marks.sort((a, b) => (_betaMarkRank[a] ?? 99).compareTo(_betaMarkRank[b] ?? 99));
    final betaMarks = <String>[];
    var hasSubscript = false;
    for (final m in marks) {
      if (m == 0x0345) {
        hasSubscript = true;
      } else if (_markToBeta[m] case final sym?) {
        betaMarks.add(sym);
      }
    }
    if (isUpper) {
      out
        ..write('*')
        ..writeAll(betaMarks)
        ..write(beta);
      if (hasSubscript) out.write('|');
    } else {
      out
        ..write(beta)
        ..writeAll(betaMarks);
      if (hasSubscript) out.write('|');
    }
  }
  return out.toString();
}

/// What [betaCodeToGreek] changes in [text], word by word, in order. [start] and
/// [end] limit it to a part of the text.
List<TextChange> betaCodeChanges(String text, {int start = 0, int? end}) => [
  for (final word in RegExp(r'\S+').allMatches(text.substring(start, end)))
    if (betaCodeToGreek(word[0]!) case final greek when greek != word[0])
      TextChange(start + word.start, start + word.end, greek),
];

/// A sigma at the end of a word is written ς.
String _finalSigma(String text) =>
    text.replaceAllMapped(RegExp(r'σ(?![\p{Script=Greek}\p{M}])', unicode: true), (_) => 'ς');

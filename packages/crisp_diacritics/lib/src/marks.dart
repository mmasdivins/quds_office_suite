import 'diacritizer.dart';
import 'unicode.dart';

/// The scripts whose marks are optional in writing.
enum MarkedScript { hebrew, arabic, greek }

/// The kinds of marks that [removalOf] can take away.
enum MarkKind {
  /// Vowel points, dagesh and mappiq, the dots of shin and sin, rafe.
  hebrewPoints(MarkedScript.hebrew),

  /// Cantillation accents (te'amim), meteg, paseq and the dots above and below
  /// letters.
  hebrewAccents(MarkedScript.hebrew),

  /// Short vowels, tanwin, shadda, sukun and the dagger alef.
  arabicVowels(MarkedScript.arabic),

  /// Pause marks and other signs for reciting the Quran.
  arabicRecitation(MarkedScript.arabic),

  /// Acute, grave and circumflex.
  greekAccents(MarkedScript.greek),

  /// Smooth and rough breathing.
  greekBreathings(MarkedScript.greek),

  /// Iota subscript, diaeresis, macron and breve.
  greekOther(MarkedScript.greek);

  const MarkKind(this.script);

  final MarkedScript script;
}

bool isPitchAccent(int rune) => rune == 0x300 || rune == 0x301 || rune == 0x342;

/// The kind of mark that [rune] is after a letter of [script], or null for one
/// that belongs to the spelling, such as the hamza above an alef.
MarkKind? _kindOf(int rune, MarkedScript script) => switch (script) {
  MarkedScript.hebrew => switch (rune) {
    0x5BD || 0x5C4 || 0x5C5 => MarkKind.hebrewAccents,
    >= 0x5B0 && <= 0x5BC || 0x5BF || 0x5C1 || 0x5C2 || 0x5C7 || 0xFB1E => MarkKind.hebrewPoints,
    >= 0x591 && <= 0x5AF => MarkKind.hebrewAccents,
    _ => null,
  },
  MarkedScript.arabic => switch (rune) {
    >= 0x64B && <= 0x652 || 0x656 || 0x657 || 0x670 || >= 0x8F0 && <= 0x8F2 => MarkKind.arabicVowels,
    >= 0x6D6 && <= 0x6DC ||
    0x6DF ||
    >= 0x6E0 && <= 0x6E4 ||
    0x6E7 ||
    0x6E8 ||
    >= 0x6EA && <= 0x6ED ||
    0x658 ||
    >= 0x8D4 && <= 0x8E1 => MarkKind.arabicRecitation,
    _ => null,
  },
  MarkedScript.greek => switch (rune) {
    0x300 || 0x301 || 0x342 => MarkKind.greekAccents,
    0x313 || 0x314 => MarkKind.greekBreathings,
    0x345 || 0x308 || 0x304 || 0x306 => MarkKind.greekOther,
    _ => null,
  },
};

/// The script of [rune], if it is one of those with optional marks.
MarkedScript? scriptOf(int rune) => switch (rune) {
  >= 0x5D0 && <= 0x5F2 || >= 0xFB1D && <= 0xFB4F => MarkedScript.hebrew,
  >= 0x620 && <= 0x64A ||
  >= 0x66E && <= 0x6D3 ||
  0x6D5 ||
  >= 0x6EE && <= 0x6EF ||
  >= 0x6FA && <= 0x6FF ||
  >= 0x750 && <= 0x77F ||
  >= 0x8A0 && <= 0x8C9 => MarkedScript.arabic,
  >= 0x370 && <= 0x3E1 || >= 0x1F00 && <= 0x1FFF => MarkedScript.greek,
  _ => null,
};

/// Whether [text] has letters of [script].
bool hasLetters(String text, MarkedScript script) => text.runes.any((r) => scriptOf(r) == script);

/// What to change in [text] to take away the marks of [kinds], in order. Only
/// marks on letters of their own script go: an acute in *café* stays.
///
/// [start] and [end] limit the changes to a part of the text while still
/// reading the script of any letter just before [start].
///
/// The paseq (׀) is a character of its own and goes with the Hebrew accents,
/// together with the space before it.
List<TextChange> removalOf(String text, Set<MarkKind> kinds, {int start = 0, int? end}) {
  final stop = end ?? text.length;
  final changes = <TextChange>[];
  MarkedScript? script;
  var at = 0;
  var space = false;
  final runes = text.runes.toList();
  for (var i = 0; i < runes.length && at < stop; i++) {
    final rune = runes[i];
    final runeEnd = at + (rune > 0xFFFF ? 2 : 1);
    final inRange = at >= start && runeEnd <= stop;
    // A sign between two words goes with the space before it, if that space is in range.
    final from = space && at - 1 >= start && (i + 1 == runes.length || runes[i + 1] == 0x20) ? at - 1 : at;
    if (isMark(rune)) {
      // Pause marks may stand after a space.
      if (inRange && kinds.contains(_kindOf(rune, script ?? MarkedScript.arabic))) {
        changes.add(TextChange(from, runeEnd, ''));
      }
    } else if (rune == 0x5C0) {
      if (inRange && kinds.contains(MarkKind.hebrewAccents)) {
        changes.add(TextChange(from, runeEnd, ''));
      }
    } else if (rune == 0x6E5 || rune == 0x6E6) {
      // Small waw and yeh are letters to Unicode.
      if (inRange && kinds.contains(MarkKind.arabicRecitation)) {
        changes.add(TextChange(at, runeEnd, ''));
      }
    } else {
      script = scriptOf(rune);
      if (inRange && (script == MarkedScript.greek || script == MarkedScript.hebrew)) {
        // Letters that hold their marks: ἄ, שׁ
        final parts = decompose(String.fromCharCode(rune));
        final kept = [
          for (final (j, part) in parts.indexed)
            if (j == 0 || !kinds.contains(_kindOf(part, script!))) part,
        ];
        if (kept.length < parts.length) {
          changes.add(TextChange(at, runeEnd, compose(String.fromCharCodes(kept))));
        }
      }
    }
    space = rune == 0x20;
    at = runeEnd;
  }
  return changes;
}

/// [text] without the marks of [kinds]. Optional [start] and [end] limit
/// removal to a part of the text.
String withoutMarks(String text, Set<MarkKind> kinds, {int start = 0, int? end}) =>
    applyChanges(text, removalOf(text, kinds, start: start, end: end));

import 'unicode_data.g.dart';

final Map<int, (int, int)> _pairs = {
  for (var i = 0; i < decompositionPairs.length; i += 4)
    decompositionPairs[i]: (decompositionPairs[i + 1], decompositionPairs[i + 2]),
};
final Map<int, int> _singles = {
  for (var i = 0; i < decompositionSingles.length; i += 2) decompositionSingles[i]: decompositionSingles[i + 1],
};
final Map<(int, int), int> _compose = {
  for (var i = 0; i < decompositionPairs.length; i += 4)
    if (decompositionPairs[i + 3] == 1) (decompositionPairs[i + 1], decompositionPairs[i + 2]): decompositionPairs[i],
};

int _markClass(int rune) {
  if (rune < 0x300) return 0;
  var low = 0, high = markRuns.length ~/ 3 - 1;
  while (low <= high) {
    final mid = (low + high) >> 1;
    if (rune < markRuns[mid * 3]) {
      high = mid - 1;
    } else if (rune > markRuns[mid * 3 + 1]) {
      low = mid + 1;
    } else {
      return markRuns[mid * 3 + 2];
    }
  }
  return 0;
}

/// Whether [rune] is a nonspacing or enclosing mark: accents, Hebrew points
/// and cantillation, Arabic vowel signs.
bool isMark(int rune) => _markClass(rune) != 0;

/// The place of a mark in canonical order, and 0 for all that stays where it is.
int combiningClass(int rune) {
  final c = _markClass(rune);
  return c == 255 ? 0 : c;
}

void _decompose(int rune, List<int> out) {
  if (rune < 0xC0) {
    out.add(rune);
    return;
  }
  final pair = _pairs[rune];
  if (pair != null) {
    _decompose(pair.$1, out);
    _decompose(pair.$2, out);
    return;
  }
  final single = _singles[rune];
  single == null ? out.add(rune) : _decompose(single, out);
}

/// Canonical decomposition with marks in canonical order. Hangul syllables and
/// CJK compatibility ideographs are left as they are.
List<int> decompose(String text) {
  final out = <int>[];
  for (final rune in text.runes) {
    _decompose(rune, out);
  }
  // Insertion sort inside each run of marks: runs are a handful long.
  for (var i = 1; i < out.length; i++) {
    final c = combiningClass(out[i]);
    if (c == 0) continue;
    final rune = out[i];
    var j = i;
    while (j > 0 && combiningClass(out[j - 1]) > c) {
      out[j] = out[j - 1];
      j--;
    }
    out[j] = rune;
  }
  return out;
}

/// Canonical composition (NFC), with the same exceptions as [decompose].
String compose(String text) {
  final runes = decompose(text);
  final out = <int>[];
  var starter = -1;
  var lastClass = 0;
  for (final rune in runes) {
    final c = combiningClass(rune);
    if (starter >= 0) {
      final blocked = out.length - 1 != starter && (lastClass == 0 || lastClass >= c);
      if (!blocked) {
        final composed = _compose[(out[starter], rune)];
        if (composed != null) {
          out[starter] = composed;
          continue;
        }
      }
    }
    if (c == 0) starter = out.length;
    lastClass = c;
    out.add(rune);
  }
  return String.fromCharCodes(out);
}

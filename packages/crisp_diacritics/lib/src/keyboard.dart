import 'keyboard_data.g.dart';
import 'unicode.dart';

/// What to do at the caret: delete [delete] UTF-16 code units before it, then
/// insert [insert].
class KeyEdit {
  const KeyEdit(this.insert, {this.delete = 0});

  final int delete;
  final String insert;

  String applyTo(String before) => before.substring(0, before.length - delete) + insert;

  @override
  bool operator ==(Object other) => other is KeyEdit && other.delete == delete && other.insert == insert;

  @override
  int get hashCode => Object.hash(delete, insert);

  @override
  String toString() => 'KeyEdit($insert, delete: $delete)';
}

/// The rows of a keyboard by the W3C codes of their keys, which name the place
/// of a key whatever is printed on it.
const keyboardRows = [
  [
    'Backquote', 'Digit1', 'Digit2', 'Digit3', 'Digit4', 'Digit5', 'Digit6', 'Digit7', 'Digit8', 'Digit9', //
    'Digit0', 'Minus', 'Equal',
  ],
  [
    'KeyQ', 'KeyW', 'KeyE', 'KeyR', 'KeyT', 'KeyY', 'KeyU', 'KeyI', 'KeyO', 'KeyP', 'BracketLeft', //
    'BracketRight', 'Backslash',
  ],
  ['KeyA', 'KeyS', 'KeyD', 'KeyF', 'KeyG', 'KeyH', 'KeyJ', 'KeyK', 'KeyL', 'Semicolon', 'Quote'],
  ['IntlBackslash', 'KeyZ', 'KeyX', 'KeyC', 'KeyV', 'KeyB', 'KeyN', 'KeyM', 'Comma', 'Period', 'Slash'],
  ['Space'],
];

/// A keyboard layout.
class KeyboardLayout {
  const KeyboardLayout._(this.id, this.language, this.name, this._keys, {this.marksFollow = false});

  /// All layouts: Arabic, Persian, Urdu, Ottoman, Hebrew, Greek, Syriac, Coptic.
  static final List<KeyboardLayout> all = [
    for (final (id, language, name, keys) in keyboardData) ...[
      KeyboardLayout._(id, language, name, keys),
      if (id == 'greek-polytonic')
        const KeyboardLayout._('greek-beta', 'grc', 'Greek, Beta Code', _betaCode, marksFollow: true),
    ],
  ];

  static KeyboardLayout? byId(String id) => all.where((l) => l.id == id).firstOrNull;

  final String id;

  /// ISO 639 code: `ar`, `fa`, `ur`, `ota`, `he`, `hbo`, `grc`, `syc`, `cop`.
  final String language;
  final String name;
  final Map<String, List<String>> _keys;

  /// Whether marks are typed after their letter, as in Beta Code, and not
  /// before it, as with dead keys.
  final bool marksFollow;

  bool get isRightToLeft => const {'ar', 'fa', 'ur', 'ota', 'he', 'hbo', 'syc'}.contains(language);

  /// Whether some keys write another character with AltGr.
  bool get hasAltGr => _keys.values.any((levels) => levels.skip(2).any((c) => c.isNotEmpty));

  /// What the key [code] writes: a character, several, or a mark. Empty if the
  /// key does nothing, null if the layout does not have it.
  String? character(String code, {bool shift = false, bool altGr = false}) {
    final written = _level(code, shift, altGr);
    return written == null || !_isDead(written) ? written : written.substring(1);
  }

  /// Whether the mark on the key [code] waits for its letter.
  bool isDeadKey(String code, {bool shift = false, bool altGr = false}) => _isDead(_level(code, shift, altGr) ?? '');

  String? _level(String code, bool shift, bool altGr) {
    final levels = _keys[code];
    if (levels == null) return null;
    final level = (shift ? 1 : 0) + (altGr ? 2 : 0);
    return level < levels.length ? levels[level] : '';
  }

  static bool _isDead(String written) => written.length > 1 && written.startsWith('\u25CC');
}

/// Greek letters on the keys of a US keyboard, with the marks of Beta Code.
const _betaCode = {
  'Backquote': ['`', '~'],
  'Digit1': ['1', '!'],
  'Digit2': ['2', '@'],
  'Digit3': ['3', '#'],
  'Digit4': ['4', r'$'],
  'Digit5': ['5', '%'],
  'Digit6': ['6', '^'],
  'Digit7': ['7', '&'],
  'Digit8': ['8', '*'],
  'Digit9': ['9', '\u0314', '', '('],
  'Digit0': ['0', '\u0313', '', ')'],
  'Minus': ['-', '_'],
  'Equal': ['\u0342', '\u0308', '=', '+'],
  'KeyQ': ['θ', 'Θ'],
  'KeyW': ['ω', 'Ω'],
  'KeyE': ['ε', 'Ε'],
  'KeyR': ['ρ', 'Ρ'],
  'KeyT': ['τ', 'Τ'],
  'KeyY': ['ψ', 'Ψ'],
  'KeyU': ['υ', 'Υ'],
  'KeyI': ['ι', 'Ι'],
  'KeyO': ['ο', 'Ο'],
  'KeyP': ['π', 'Π'],
  'BracketLeft': ['[', '{'],
  'BracketRight': [']', '}'],
  'Backslash': ['\u0300', '\u0345', r'\', '|'],
  'KeyA': ['α', 'Α'],
  'KeyS': ['σ', 'Σ'],
  'KeyD': ['δ', 'Δ'],
  'KeyF': ['φ', 'Φ'],
  'KeyG': ['γ', 'Γ'],
  'KeyH': ['η', 'Η'],
  'KeyJ': ['ς', 'Σ'],
  'KeyK': ['κ', 'Κ'],
  'KeyL': ['λ', 'Λ'],
  'Semicolon': [';', ':', '·'],
  'Quote': ['’', '"', "'"],
  'IntlBackslash': ['«', '»'],
  'KeyZ': ['ζ', 'Ζ'],
  'KeyX': ['χ', 'Χ'],
  'KeyC': ['ξ', 'Ξ'],
  'KeyV': ['ϝ', 'Ϝ'],
  'KeyB': ['β', 'Β'],
  'KeyN': ['ν', 'Ν'],
  'KeyM': ['μ', 'Μ'],
  'Comma': [',', '<'],
  'Period': ['.', '>'],
  'Slash': ['\u0301', '?', '/'],
  'Space': [' '],
};

/// Types with a [KeyboardLayout]: keeps the dead keys that wait for a letter,
/// and puts marks on the letter before the caret where the layout asks for it.
class KeyboardComposer {
  KeyboardComposer(this.layout);

  KeyboardLayout layout;
  String _waiting = '';

  /// The marks that were typed and wait for their letter, or empty.
  String get waiting => _waiting;

  /// Forgets the marks that wait. Returns whether there were any, so that a
  /// backspace that did this need not delete a letter.
  bool cancel() {
    final had = _waiting.isNotEmpty;
    _waiting = '';
    return had;
  }

  /// What to do when the key [code] is pressed after the text [before], of
  /// which the last word is enough. Null if the layout does not have the key.
  KeyEdit? press(String code, {bool shift = false, bool altGr = false, String before = ''}) {
    final written = layout.character(code, shift: shift, altGr: altGr);
    if (written == null) return null;
    if (written.isEmpty) return const KeyEdit('');
    if (layout.isDeadKey(code, shift: shift, altGr: altGr)) {
      _waiting += written;
      return const KeyEdit('');
    }
    return type(written, before: before);
  }

  /// What to do when [text] is chosen, by a key or from a palette.
  KeyEdit type(String text, {String before = ''}) {
    if (text.isEmpty) return const KeyEdit('');
    if (_waiting.isNotEmpty) {
      final marks = _waiting;
      _waiting = '';
      if (text == ' ') return KeyEdit(_standAlone(marks));
      var letter = text;
      for (final mark in marks.runes) {
        letter = addMark(letter, mark).applyTo(letter);
      }
      return _withSigma(letter, before);
    }
    final rune = text.runes.length == 1 ? text.runes.first : 0;
    if (isMark(rune)) return addMark(before, rune);
    return _withSigma(text, before);
  }

  /// In Beta Code there is one key for sigma: at the end of a word it is ς.
  KeyEdit _withSigma(String text, String before) {
    if (!layout.marksFollow || text.isEmpty) return KeyEdit(text);
    final greek = _isGreek(text.runes.first);
    if (greek && before.endsWith('ς')) return KeyEdit('σ$text', delete: 1);
    if (!greek && before.endsWith('σ')) {
      final runes = before.runes.toList();
      var prev = runes.length - 2;
      while (prev >= 0 && isMark(runes[prev])) {
        prev--;
      }
      if (prev >= 0 && _isGreek(runes[prev])) {
        return KeyEdit('ς$text', delete: 1);
      }
    }
    return KeyEdit(text);
  }

  static bool _isGreek(int rune) => rune >= 0x370 && rune <= 0x3FF || rune >= 0x1F00 && rune <= 0x1FFF;
}

/// Marks of which a Greek letter has one of each group.
const _greekGroups = [
  {0x313, 0x314},
  {0x308},
  {0x300, 0x301, 0x342},
  {0x345},
  {0x304, 0x306},
];

/// The order in which Unicode composes them.
int _greekRank(int mark) => switch (mark) {
  0x304 || 0x306 => 0,
  0x308 => 1,
  0x313 || 0x314 => 2,
  0x300 || 0x301 || 0x342 => 3,
  0x345 => 4,
  _ => 5,
};

/// Puts [mark] on the letter at the end of [before].
///
/// On a Greek letter it takes the place of a mark with which it cannot stand,
/// so an acute replaces a circumflex; a mark that is there already is taken
/// away. In other scripts the mark is added unless the letter has it, and the
/// dots of shin and sin replace each other.
KeyEdit addMark(String before, int mark) {
  final text = String.fromCharCode(mark);
  final runes = before.runes.toList();
  var start = runes.length;
  while (start > 0 && isMark(runes[start - 1])) {
    start--;
  }
  if (start == 0 || runes[start - 1] <= 0x20) return KeyEdit(text);
  start--;
  final old = String.fromCharCodes(runes.sublist(start));
  final parts = decompose(old);
  final letter = parts.first;
  final marks = parts.sublist(1);
  if (letter >= 0x370 && letter <= 0x3FF) {
    final group = _greekGroups.firstWhere((g) => g.contains(mark), orElse: () => {mark});
    final had = marks.contains(mark);
    marks.removeWhere(group.contains);
    if (!had) marks.add(mark);
    marks.sort((a, b) => _greekRank(a) - _greekRank(b));
    return KeyEdit(compose(String.fromCharCodes([letter, ...marks])), delete: old.length);
  }
  if (marks.contains(mark)) return const KeyEdit('');
  if (mark == 0x5C1 || mark == 0x5C2) {
    final other = mark == 0x5C1 ? 0x5C2 : 0x5C1;
    if (marks.remove(other)) {
      return KeyEdit(String.fromCharCodes([letter, mark, ...marks]), delete: old.length);
    }
  }
  if (letter < 0x250) return KeyEdit(compose('$old$text'), delete: old.length);
  return KeyEdit(text);
}

/// Marks without a letter, as characters of their own.
String _standAlone(String marks) => switch (marks) {
  '\u0301' => '\u00B4',
  '\u0300' => '`',
  '\u0342' => '\u1FC0',
  '\u0313' => '\u1FBF',
  '\u0314' => '\u1FFE',
  '\u0308' => '\u00A8',
  '\u0345' => '\u037A',
  '\u0304' => '\u00AF',
  '\u0306' => '\u02D8',
  '\u0308\u0301' => '\u0385',
  '\u0308\u0300' => '\u1FED',
  '\u0308\u0342' => '\u1FC1',
  '\u0313\u0301' => '\u1FCE',
  '\u0313\u0300' => '\u1FCD',
  '\u0313\u0342' => '\u1FCF',
  '\u0314\u0301' => '\u1FDE',
  '\u0314\u0300' => '\u1FDD',
  '\u0314\u0342' => '\u1FDF',
  _ => '\u00A0$marks',
};

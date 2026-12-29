import 'dart:async';

import 'package:crisp_diacritics/crisp_diacritics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

/// Takes typed text: a document editor or a focused text field.
abstract interface class StudioTypingTarget {
  /// The text before the caret, or null when nothing can be typed.
  String? get textBeforeCaret;

  /// Deletes [delete] UTF-16 units before the caret, then types [text].
  void typeText(String text, {int delete = 0});

  /// Tells when text or caret change.
  Listenable get changes;
}

/// A word that was typed in Latin letters, with the ways to write it in Arabic.
@immutable
final class StudioArabicWord {
  const StudioArabicWord(this.latin, this.spellings, {this.written});

  final String latin;
  final List<String> spellings;

  /// What stands in the text in its place, or null while it is still typed.
  final String? written;
}

final class _DocumentTarget implements StudioTypingTarget {
  const _DocumentTarget(this.controller);
  final OfficeController controller;

  @override
  Listenable get changes => controller;

  @override
  String? get textBeforeCaret => controller.textBeforeCaret;

  @override
  void typeText(String text, {int delete = 0}) =>
      controller.typeText(text, delete: delete);
}

/// A text field of the app: search, dialogs, mail.
final class _FieldTarget implements StudioTypingTarget {
  const _FieldTarget(this.state);
  final EditableTextState state;

  @override
  Listenable get changes => state.widget.controller;

  @override
  String? get textBeforeCaret {
    final value = state.textEditingValue;
    final selection = value.selection;
    // Passwords are typed on the keyboard that everyone knows.
    if (state.widget.readOnly || state.widget.obscureText) return null;
    if (!selection.isValid) return value.text;
    return selection.isCollapsed ? selection.textBefore(value.text) : '';
  }

  @override
  void typeText(String text, {int delete = 0}) {
    if (textBeforeCaret == null) return;
    final value = state.textEditingValue;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    final range = selection.isCollapsed
        ? TextRange(
            start: (selection.start - delete).clamp(0, selection.start),
            end: selection.start,
          )
        : selection;
    // As a user's edit, so that formatters and onChanged run.
    state.userUpdateTextEditingValue(
      TextEditingValue(
        text: value.text.replaceRange(range.start, range.end, text),
        selection: TextSelection.collapsed(offset: range.start + text.length),
      ),
      SelectionChangedCause.keyboard,
    );
    state.bringIntoView(state.textEditingValue.selection.extent);
  }
}

/// Types with the layouts of Arabic, Persian, Hebrew, Greek and other scripts,
/// on the screen or on the keys of the computer.
///
/// The system's own layout stays as it is: while [usesHardwareKeys] is on, the
/// place of a pressed key decides what it writes. Shortcuts keep working.
class StudioScriptKeyboard extends ChangeNotifier {
  StudioScriptKeyboard({
    required this.document,
    this.isActive,
    required this.loadArabic,
    this.onArabicFailed,
    String layoutId = defaultLayoutId,
  }) : _composer = KeyboardComposer(
         KeyboardLayout.byId(layoutId) ?? KeyboardLayout.all.first,
       ),
       _latin = layoutId == arabicInLatinLetters {
    FocusManager.instance
      ..addEarlyKeyEventHandler(_onKey)
      ..addListener(_follow);
  }

  static const defaultLayoutId = 'hebrew-biblical';

  /// Stands for no layout: what is typed on the usual keyboard in Latin
  /// letters becomes Arabic, `mar7aba` for example مرحبا.
  static const arabicInLatinLetters = 'arabic-latin';

  static final List<String> layoutIds = [
    arabicInLatinLetters,
    for (final layout in KeyboardLayout.all) layout.id,
  ];

  /// Reads the words for [arabicInLatinLetters].
  final Future<LatinToArabic> Function() loadArabic;
  final void Function(Object error)? onArabicFailed;

  /// The document that the screen keyboard types into when nothing has focus.
  final OfficeController? Function() document;

  /// Whether pressed keys may write with the layout now.
  final bool Function()? isActive;

  final KeyboardComposer _composer;

  KeyboardLayout get layout => _composer.layout;

  /// The spellings that the user has chosen for words in Latin letters. They
  /// come before those of the word list. The latest is the last.
  Map<String, String> get learned => _learned;
  Map<String, String> _learned = const {};
  set learned(Map<String, String> spellings) {
    if (mapEquals(spellings, _learned)) return;
    _learned = Map.unmodifiable(spellings);
    notifyListeners();
  }

  static const maxLearned = 500;

  /// Remembers [spelling] for [latin].
  void learn(String latin, String spelling) {
    if (_learned[latin] == spelling || !LatinToArabic.isReadable(latin)) return;
    learned = _with(_learned, latin, spelling);
  }

  static Map<String, String> _with(
    Map<String, String> map,
    String key,
    String value,
  ) {
    final all = {...map}..remove(key);
    all[key] = value;
    return {
      for (final e in all.entries.skip(
        all.length > maxLearned ? all.length - maxLearned : 0,
      ))
        e.key: e.value,
    };
  }

  /// The readings with marks that the user has chosen for Greek and Hebrew
  /// words that the rules do not know, by their letters. The latest is the last.
  Map<String, String> get readings => _readings;
  Map<String, String> _readings = const {};
  set readings(Map<String, String> readings) {
    if (mapEquals(readings, _readings)) return;
    _readings = Map.unmodifiable(readings);
    notifyListeners();
  }

  /// Remembers [reading] for [letters].
  void learnReading(String letters, String reading) {
    if (_readings[letters] == reading || !isReading(letters, reading)) return;
    readings = _with(_readings, letters, reading);
  }

  /// Whether [reading] is [letters] with marks.
  static bool isReading(String letters, String reading) =>
      letters.isNotEmpty &&
      reading.length <= 128 &&
      reading != letters &&
      withoutMarks(reading, _marks) == letters;

  static const _marks = {
    MarkKind.greekAccents,
    MarkKind.greekBreathings,
    MarkKind.greekOther,
    MarkKind.hebrewPoints,
    MarkKind.hebrewAccents,
  };

  /// Whether Arabic is typed in Latin letters, not with [layout].
  bool get usesLatinLetters => _latin;
  bool _latin;

  /// The id of [layout], or [arabicInLatinLetters].
  String get layoutId => _latin ? arabicInLatinLetters : layout.id;
  set layoutId(String value) {
    if (value == layoutId) return;
    _composer.cancel();
    _latin = value == arabicInLatinLetters;
    if (KeyboardLayout.byId(value) case final layout?) {
      _composer.layout = layout;
    }
    _follow();
    notifyListeners();
  }

  /// Whether the computer's keys type with [layout].
  bool get usesHardwareKeys => _usesHardwareKeys;
  bool _usesHardwareKeys = false;
  set usesHardwareKeys(bool value) {
    if (value == _usesHardwareKeys) return;
    _usesHardwareKeys = value;
    _composer.cancel();
    _follow();
    notifyListeners();
  }

  /// Marks typed with dead keys that wait for their letter.
  String get waiting => _composer.waiting;

  @override
  void dispose() {
    FocusManager.instance
      ..removeEarlyKeyEventHandler(_onKey)
      ..removeListener(_follow);
    _followed?.removeListener(_read);
    super.dispose();
  }

  static EditableTextState? get _focusedField {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return null;
    if (context is StatefulElement && context.state is EditableTextState) {
      return context.state as EditableTextState;
    }
    return context.findAncestorStateOfType<EditableTextState>();
  }

  /// The document that has the focus: the open one, or the text of a message.
  static OfficeController? get _focusedDocument {
    OfficeController? found;
    FocusManager.instance.primaryFocus?.context?.visitAncestorElements((
      element,
    ) {
      found = switch (element.widget) {
        QudsWordEditor(:final controller) => controller,
        QudsSheetEditor(:final controller) => controller,
        QudsSlideEditor(:final controller) => controller,
        _ => null,
      };
      return found == null;
    });
    return found;
  }

  StudioTypingTarget? _target({required bool focused}) {
    if (_focusedField case final field?) return _FieldTarget(field);
    if (_focusedDocument case final editor?) return _DocumentTarget(editor);
    if (focused) return null;
    return switch (document()) {
      final controller? => _DocumentTarget(controller),
      null => null,
    };
  }

  LatinToArabic? _arabic;
  bool _loading = false, _writing = false;
  Listenable? _followed;

  /// The word in Latin letters before the caret, or the one that was replaced
  /// last, if [usesLatinLetters].
  StudioArabicWord? get word => _word;
  StudioArabicWord? _word;

  bool get _readsLatin => _latin && _usesHardwareKeys;

  /// Watches what is typed into, while Latin letters are read.
  void _follow() {
    final changes = _readsLatin ? _target(focused: false)?.changes : null;
    if (!identical(changes, _followed)) {
      _followed?.removeListener(_read);
      _followed = changes?..addListener(_read);
      _show(null);
    }
    if (_readsLatin && _arabic == null && !_loading) unawaited(_load());
    if (_readsLatin) _read();
  }

  Future<void> _load() async {
    _loading = true;
    try {
      _arabic = await loadArabic();
      if (_followed != null) _read();
    } on Object catch (error) {
      onArabicFailed?.call(error);
    } finally {
      _loading = false;
    }
  }

  void _show(StudioArabicWord? word) {
    if (identical(word, _word)) return;
    _word = word;
    notifyListeners();
  }

  void _read() {
    if (_writing || _arabic == null) return;
    final before = _target(focused: false)?.textBeforeCaret ?? '';
    final latin = LatinToArabic.wordAtEnd(before);
    if (latin == _word?.latin && _word?.written == null) return;
    if (latin == null) {
      final written = _word?.written;
      if (written == null || _tailAfter(written, before) == null) _show(null);
      return;
    }
    final word = _wordFor(latin);
    // Its Latin letters were taken back.
    if (_word?.latin == latin && _word?.written == latin) return;
    _show(word);
  }

  StudioArabicWord? _wordFor(String latin) {
    final spellings = {
      ?_learned[latin],
      for (final s in _arabic!.suggest(latin)) s.text,
    };
    return spellings.isEmpty
        ? null
        : StudioArabicWord(latin, spellings.toList());
  }

  /// The space or sign behind [written] at the end of [before], or null when
  /// something else stands there.
  static String? _tailAfter(String written, String before) {
    for (final length in const [0, 1]) {
      final end = before.length - length;
      if (end < written.length) break;
      final tail = before.substring(end);
      if (before.substring(0, end).endsWith(written) &&
          !RegExp(r'\p{L}', unicode: true).hasMatch(tail)) {
        return tail;
      }
    }
    return null;
  }

  /// Writes [spelling] in place of [word], which may be one of its Arabic
  /// spellings or its Latin letters.
  void choose(String spelling) {
    final word = _word, target = _target(focused: false);
    final before = target?.textBeforeCaret;
    if (word == null || target == null || before == null) return;
    final now = word.written ?? word.latin;
    final tail = _tailAfter(now, before);
    if (tail == null) return;
    if (spelling != word.latin &&
        (spelling != word.spellings.first ||
            _learned.containsKey(word.latin))) {
      learn(word.latin, spelling);
    }
    _replace(target, word, now, spelling, tail);
  }

  void _replace(
    StudioTypingTarget target,
    StudioArabicWord word,
    String old,
    String spelling,
    String tail, {
    String? newTail,
  }) {
    _writing = true;
    try {
      target.typeText(
        '$spelling${newTail ?? tail}',
        delete: old.length + tail.length,
      );
    } finally {
      _writing = false;
    }
    _show(StudioArabicWord(word.latin, word.spellings, written: spelling));
  }

  static final _enter = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.tab,
  };

  /// A space or sign takes the likeliest spelling of the word before it,
  /// Escape gives the Latin letters back.
  KeyEventResult _onLatinKey(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (_arabic == null ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final target = _target(focused: true);
    final before = target?.textBeforeCaret;
    if (target == null || before == null) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      final word = _word, written = word?.written;
      if (word == null || written == null || written == word.latin) {
        return KeyEventResult.ignored;
      }
      final tail = _tailAfter(written, before);
      if (tail == null) return KeyEventResult.ignored;
      _replace(target, word, written, word.latin, tail);
      return KeyEventResult.handled;
    }
    final enter = _enter.contains(event.logicalKey);
    final sign = event.character;
    if (!enter && (sign == null || !' .,;:?!'.contains(sign) || sign.isEmpty)) {
      return KeyEventResult.ignored;
    }
    final latin = LatinToArabic.wordAtEnd(before);
    // What was taken back stays.
    if (latin == null || _word?.written == latin) return KeyEventResult.ignored;
    final word = _wordFor(latin);
    if (word == null) return KeyEventResult.ignored;
    final spelling = word.spellings.first;
    _replace(
      target,
      word,
      latin,
      spelling,
      '',
      newTail: enter || sign == ' ' && LatinToArabic.joinsNext(spelling)
          ? ''
          : arabicPunctuation[sign] ?? sign,
    );
    return enter ? KeyEventResult.ignored : KeyEventResult.handled;
  }

  /// Whether the screen keyboard has something to type into.
  bool get canType => _target(focused: false)?.textBeforeCaret != null;

  /// The key [code] of the keyboard on the screen.
  void press(String code, {bool shift = false, bool altGr = false}) =>
      _press(_target(focused: false), code, shift: shift, altGr: altGr);

  bool _press(
    StudioTypingTarget? target,
    String code, {
    required bool shift,
    required bool altGr,
  }) {
    final before = target?.textBeforeCaret;
    if (target == null || before == null) return false;
    final edit = _composer.press(
      code,
      shift: shift,
      altGr: altGr,
      before: before,
    );
    if (edit == null) return false;
    _apply(target, edit);
    return true;
  }

  /// A character chosen from a palette. A mark goes on the letter before the
  /// caret.
  void insert(String text) {
    final target = _target(focused: false);
    final before = target?.textBeforeCaret;
    if (target == null || before == null) return;
    final rune = text.runes.length == 1 ? text.runes.first : 0;
    _apply(
      target,
      _composer.waiting.isEmpty && isMark(rune)
          ? addMark(before, rune)
          : _composer.type(text, before: before),
    );
  }

  void _apply(StudioTypingTarget target, KeyEdit edit) {
    if (edit.insert.isNotEmpty || edit.delete > 0) {
      target.typeText(edit.insert, delete: edit.delete);
    }
    notifyListeners();
  }

  /// Takes back a waiting mark, or the last mark or letter before the caret.
  void backspace() {
    if (_composer.cancel()) {
      notifyListeners();
      return;
    }
    final target = _target(focused: false);
    final before = target?.textBeforeCaret;
    if (target == null || before == null) return;
    // One code point, so that a wrong point can be replaced; a precomposed
    // Greek letter goes as a whole.
    target.typeText(
      '',
      delete: before.isEmpty
          ? 0
          : String.fromCharCode(before.runes.last).length,
    );
    notifyListeners();
  }

  KeyEventResult _onKey(KeyEvent event) {
    if (!_usesHardwareKeys ||
        event is KeyUpEvent ||
        !(isActive?.call() ?? true)) {
      return KeyEventResult.ignored;
    }
    if (_latin) return _onLatinKey(event);
    final keyboard = HardwareKeyboard.instance;
    final apple =
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.iOS;
    // Windows reports AltGr as Control with the right Alt key.
    final altGr =
        keyboard.isPhysicalKeyPressed(PhysicalKeyboardKey.altRight) ||
        apple && keyboard.isAltPressed;
    if (keyboard.isMetaPressed ||
        !altGr && (keyboard.isControlPressed || keyboard.isAltPressed) ||
        altGr && apple && keyboard.isControlPressed) {
      return KeyEventResult.ignored;
    }
    final code = studioKeyCodes[event.physicalKey];
    if (code == null) {
      if (event.logicalKey == LogicalKeyboardKey.backspace) {
        if (!_composer.cancel()) return KeyEventResult.ignored;
        notifyListeners();
        return KeyEventResult.handled;
      }
      final modifier = _modifiers.contains(event.physicalKey);
      if (!modifier && _composer.cancel()) notifyListeners();
      return KeyEventResult.ignored;
    }
    if (altGr && !layout.hasAltGr) return KeyEventResult.ignored;
    var shift = keyboard.isShiftPressed;
    if (keyboard.lockModesEnabled.contains(KeyboardLockMode.capsLock)) {
      final small = layout.character(code, altGr: altGr) ?? '';
      final capital = layout.character(code, shift: true, altGr: altGr) ?? '';
      if (small != capital && small.toUpperCase() == capital) shift = !shift;
    }
    final typed = _press(
      _target(focused: true),
      code,
      shift: shift,
      altGr: altGr,
    );
    return typed ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  static final _modifiers = {
    PhysicalKeyboardKey.shiftLeft,
    PhysicalKeyboardKey.shiftRight,
    PhysicalKeyboardKey.altLeft,
    PhysicalKeyboardKey.altRight,
    PhysicalKeyboardKey.controlLeft,
    PhysicalKeyboardKey.controlRight,
    PhysicalKeyboardKey.capsLock,
  };
}

/// The W3C code of each key that writes, as [KeyboardLayout] names them.
final Map<PhysicalKeyboardKey, String> studioKeyCodes = {
  PhysicalKeyboardKey.backquote: 'Backquote',
  PhysicalKeyboardKey.digit1: 'Digit1',
  PhysicalKeyboardKey.digit2: 'Digit2',
  PhysicalKeyboardKey.digit3: 'Digit3',
  PhysicalKeyboardKey.digit4: 'Digit4',
  PhysicalKeyboardKey.digit5: 'Digit5',
  PhysicalKeyboardKey.digit6: 'Digit6',
  PhysicalKeyboardKey.digit7: 'Digit7',
  PhysicalKeyboardKey.digit8: 'Digit8',
  PhysicalKeyboardKey.digit9: 'Digit9',
  PhysicalKeyboardKey.digit0: 'Digit0',
  PhysicalKeyboardKey.minus: 'Minus',
  PhysicalKeyboardKey.equal: 'Equal',
  PhysicalKeyboardKey.keyQ: 'KeyQ',
  PhysicalKeyboardKey.keyW: 'KeyW',
  PhysicalKeyboardKey.keyE: 'KeyE',
  PhysicalKeyboardKey.keyR: 'KeyR',
  PhysicalKeyboardKey.keyT: 'KeyT',
  PhysicalKeyboardKey.keyY: 'KeyY',
  PhysicalKeyboardKey.keyU: 'KeyU',
  PhysicalKeyboardKey.keyI: 'KeyI',
  PhysicalKeyboardKey.keyO: 'KeyO',
  PhysicalKeyboardKey.keyP: 'KeyP',
  PhysicalKeyboardKey.bracketLeft: 'BracketLeft',
  PhysicalKeyboardKey.bracketRight: 'BracketRight',
  PhysicalKeyboardKey.backslash: 'Backslash',
  PhysicalKeyboardKey.keyA: 'KeyA',
  PhysicalKeyboardKey.keyS: 'KeyS',
  PhysicalKeyboardKey.keyD: 'KeyD',
  PhysicalKeyboardKey.keyF: 'KeyF',
  PhysicalKeyboardKey.keyG: 'KeyG',
  PhysicalKeyboardKey.keyH: 'KeyH',
  PhysicalKeyboardKey.keyJ: 'KeyJ',
  PhysicalKeyboardKey.keyK: 'KeyK',
  PhysicalKeyboardKey.keyL: 'KeyL',
  PhysicalKeyboardKey.semicolon: 'Semicolon',
  PhysicalKeyboardKey.quote: 'Quote',
  PhysicalKeyboardKey.intlBackslash: 'IntlBackslash',
  PhysicalKeyboardKey.keyZ: 'KeyZ',
  PhysicalKeyboardKey.keyX: 'KeyX',
  PhysicalKeyboardKey.keyC: 'KeyC',
  PhysicalKeyboardKey.keyV: 'KeyV',
  PhysicalKeyboardKey.keyB: 'KeyB',
  PhysicalKeyboardKey.keyN: 'KeyN',
  PhysicalKeyboardKey.keyM: 'KeyM',
  PhysicalKeyboardKey.comma: 'Comma',
  PhysicalKeyboardKey.period: 'Period',
  PhysicalKeyboardKey.slash: 'Slash',
  PhysicalKeyboardKey.space: 'Space',
};

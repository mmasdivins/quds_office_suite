import 'package:crisp_diacritics/crisp_diacritics.dart';
import 'package:flutter/material.dart';

import 'studio_strings.dart';

/// A word whose marks change letter by letter. The letters stay.
class StudioReading {
  StudioReading(this.script, String word) {
    for (final rune in decompose(word)) {
      if (_isOptional(rune) && letters.isNotEmpty) {
        marks.last.add(rune);
      } else if (isMark(rune) && letters.isNotEmpty) {
        letters.last += String.fromCharCode(rune);
      } else {
        letters.add(String.fromCharCode(rune));
        marks.add({});
      }
    }
  }

  final MarkedScript script;

  /// Each with the marks that belong to its spelling.
  final List<String> letters = [];
  final List<Set<int>> marks = [];

  Set<MarkKind> get _optional => {
    for (final kind in MarkKind.values)
      if (kind.script == script &&
          kind != MarkKind.hebrewAccents &&
          kind != MarkKind.arabicRecitation)
        kind,
  };

  late final String _any = switch (script) {
    MarkedScript.hebrew => 'א',
    MarkedScript.arabic => 'ب',
    MarkedScript.greek => 'α',
  };

  bool _isOptional(int rune) =>
      isMark(rune) &&
      withoutMarks('$_any${String.fromCharCode(rune)}', _optional) == _any;

  /// What a mark stands on when it is shown alone: Arabic fonts put it on a
  /// tatweel, others on a dotted circle.
  String get carrier => switch (script) {
    MarkedScript.arabic => '\u0640',
    _ => '\u25CC',
  };

  /// The marks to choose from, with their names.
  late final List<PaletteCharacter> palette = [
    for (final group in paletteFor(switch (script) {
      MarkedScript.hebrew => 'he',
      MarkedScript.arabic => 'ar',
      MarkedScript.greek => 'grc',
    }))
      for (final one in group.characters)
        if (one.text.length == 1 && _isOptional(one.text.runes.single)) one,
  ];

  static final _letter = RegExp(r'^\p{L}', unicode: true);

  /// Whether letter [i] can have marks, unlike an apostrophe.
  bool canMark(int i) => _letter.hasMatch(letters[i]);

  /// Marks of which a letter has one at most.
  static const _exclusive = [
    // Acute, grave, circumflex; breathings; macron, breve
    {0x301, 0x300, 0x342},
    {0x313, 0x314},
    {0x304, 0x306},
    // Hebrew vowels; dagesh, rafe; shin, sin
    {
      0x5B0, 0x5B1, 0x5B2, 0x5B3, 0x5B4, 0x5B5, 0x5B6, 0x5B7, 0x5B8, //
      0x5B9, 0x5BA, 0x5BB, 0x5C7,
    },
    {0x5BC, 0x5BF},
    {0x5C1, 0x5C2},
    // Arabic vowels, tanwin and sukun
    {0x64B, 0x64C, 0x64D, 0x64E, 0x64F, 0x650, 0x652, 0x656, 0x657},
  ];

  /// Puts [mark] on letter [i], in place of others of its kind, or takes it
  /// away.
  void toggle(int i, int mark) {
    final own = marks[i];
    if (own.remove(mark)) return;
    for (final group in _exclusive) {
      if (group.contains(mark)) own.removeAll(group);
    }
    own.add(mark);
  }

  String letter(int i) =>
      compose('${letters[i]}${String.fromCharCodes(marks[i])}');

  @override
  String toString() => compose(
    [
      for (final (i, letter) in letters.indexed)
        '$letter${String.fromCharCodes(marks[i])}',
    ].join(),
  );
}

/// Lets the user set the marks of [word]; null if they cancel.
Future<String?> showStudioReadingEditor(
  BuildContext context, {
  required String word,
  required MarkedScript script,
  required StudioLanguage language,
}) {
  final direction = Directionality.of(context);
  return showDialog<String>(
    context: context,
    builder: (_) => Directionality(
      textDirection: direction,
      child: _ReadingEditor(word: word, script: script, language: language),
    ),
  );
}

class _ReadingEditor extends StatefulWidget {
  const _ReadingEditor({
    required this.word,
    required this.script,
    required this.language,
  });

  final String word;
  final MarkedScript script;
  final StudioLanguage language;

  @override
  State<_ReadingEditor> createState() => _ReadingEditorState();
}

class _ReadingEditorState extends State<_ReadingEditor> {
  late final _reading = StudioReading(widget.script, widget.word);
  late int _at = [
    for (var i = 0; i < _reading.letters.length; i++)
      if (_reading.canMark(i)) i,
  ].first;

  static const _style = TextStyle(
    fontFamily: 'Liberation Serif',
    fontFamilyFallback: ['Noto Naskh Arabic', 'Noto Serif Hebrew'],
    fontSize: 22,
    height: 1.5,
  );

  String _t(String en, String de, String ar) => switch (widget.language) {
    StudioLanguage.en => en,
    StudioLanguage.de => de,
    StudioLanguage.ar => ar,
  };

  @override
  Widget build(BuildContext context) {
    final direction = widget.script == MarkedScript.greek
        ? TextDirection.ltr
        : TextDirection.rtl;
    Widget row(List<Widget> children) => Directionality(
      textDirection: direction,
      child: Wrap(spacing: 4, runSpacing: 4, children: children),
    );
    return AlertDialog(
      title: Text(_t('My own reading', 'Eigene Lesart', 'قراءة خاصة بي')),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$_reading',
              key: const ValueKey('studio-own-reading'),
              textAlign: TextAlign.center,
              textDirection: direction,
              style: _style.copyWith(fontSize: 34),
            ),
            const SizedBox(height: 12),
            Text(_t('Letter', 'Buchstabe', 'الحرف')),
            const SizedBox(height: 4),
            row([
              for (var i = 0; i < _reading.letters.length; i++)
                if (_reading.canMark(i))
                  ChoiceChip(
                    key: ValueKey('studio-own-letter-$i'),
                    showCheckmark: false,
                    label: Text(_reading.letter(i), style: _style),
                    selected: i == _at,
                    onSelected: (_) => setState(() => _at = i),
                  ),
            ]),
            const SizedBox(height: 12),
            Text(_t('Its marks', 'Seine Zeichen', 'علاماته')),
            const SizedBox(height: 4),
            row([
              for (final mark in _reading.palette)
                FilterChip(
                  key: ValueKey(
                    'studio-own-mark-${mark.text.runes.single.toRadixString(16)}',
                  ),
                  showCheckmark: false,
                  tooltip: mark.name,
                  label: Text(
                    '${_reading.carrier}${mark.text}',
                    semanticsLabel: mark.name,
                    style: _style,
                  ),
                  selected: _reading.marks[_at].contains(
                    mark.text.runes.single,
                  ),
                  onSelected: (_) => setState(
                    () => _reading.toggle(_at, mark.text.runes.single),
                  ),
                ),
            ]),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_t('Cancel', 'Abbrechen', 'إلغاء')),
        ),
        FilledButton(
          key: const ValueKey('studio-own-reading-take'),
          onPressed: () => Navigator.pop(context, '$_reading'),
          child: Text(_t('Use', 'Übernehmen', 'استخدام')),
        ),
      ],
    );
  }
}

import 'package:crisp_marker/crisp_marker.dart';
import 'package:flutter/material.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

/// A word that the model was not sure about, in one of the marked texts.
class StudioDoubtfulWord {
  StudioDoubtfulWord(this.text, this.word);

  /// The number of the text.
  final int text;
  final MarkedWord word;

  /// The model's choice and its other readings.
  late final List<String> readings = [word.text, ...word.others];

  /// Which of [readings] the user takes.
  int choice = 0;

  /// The other places of the word, which get the reading that the user takes
  /// for this one, except those that the user has [settled].
  List<StudioDoubtfulWord> repeats = const [];
  bool settled = false;

  /// Of the word, if there are words of several scripts.
  TextDirection? direction;

  /// Why the word is in doubt, if there is something to say.
  String? note;
}

/// The other words of [words] with the same letters as [word], for which the model
/// also has the reading that the user takes for [word], but which are read
/// otherwise until now.
List<StudioDoubtfulWord> studioReadOtherwise(
  List<String> texts,
  List<StudioDoubtfulWord> words,
  StudioDoubtfulWord word,
) {
  String letters(StudioDoubtfulWord w) =>
      texts[w.text].substring(w.word.start, w.word.end);
  final own = letters(word), reading = word.readings[word.choice];
  return [
    for (final w in words)
      if (w != word &&
          w.word.text == word.word.text &&
          w.readings[w.choice] != reading &&
          w.readings.contains(reading) &&
          letters(w) == own)
        w,
  ];
}

/// Takes [reading] for [word], and offers it for those of [words] with the same
/// letters, too.
void studioAddReading(
  List<String> texts,
  List<StudioDoubtfulWord> words,
  StudioDoubtfulWord word,
  String reading,
) {
  String letters(StudioDoubtfulWord w) =>
      texts[w.text].substring(w.word.start, w.word.end);
  final own = letters(word);
  for (final w in {word, ...words}) {
    if (letters(w) == own && !w.readings.contains(reading)) {
      w.readings.add(reading);
    }
  }
  word.choice = word.readings.indexOf(reading);
}

/// [changes] with the readings that the user has chosen.
List<List<OfficeTextChange>> studioWithReadings(
  List<String> texts,
  List<List<OfficeTextChange>> changes,
  Iterable<StudioDoubtfulWord> words,
) {
  final others = <int, List<StudioDoubtfulWord>>{};
  for (final w in words) {
    if (w.choice > 0) (others[w.text] ??= []).add(w);
  }
  return [
    for (final (i, list) in changes.indexed)
      if (others[i] case final chosen?) _with(texts[i], list, chosen) else list,
  ];
}

List<OfficeTextChange> _with(
  String text,
  List<OfficeTextChange> changes,
  List<StudioDoubtfulWord> words,
) {
  words.sort((a, b) => a.word.start - b.word.start);
  final out = <OfficeTextChange>[];
  var next = 0;
  for (final entry in words) {
    final word = entry.word;
    while (next < changes.length && changes[next].start < word.start) {
      out.add(changes[next++]);
    }
    while (next < changes.length && changes[next].start < word.end) {
      next++;
    }
    for (final c in word.changesTo(entry.readings[entry.choice], text)) {
      out.add((start: c.start, end: c.end, text: c.text));
    }
  }
  return out..addAll(changes.skip(next));
}

final _letter = RegExp(r'\p{L}', unicode: true);
final _rightToLeft = RegExp('[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFC]');

/// The direction of most letters of [text]: a Hebrew word in a German sentence
/// must not turn that around.
TextDirection studioDirectionOf(String text) =>
    _rightToLeft.allMatches(text).where((m) => _letter.hasMatch(m[0]!)).length *
            2 >
        _letter.allMatches(text).length
    ? TextDirection.rtl
    : TextDirection.ltr;

/// The words with their readings, each with the text around it.
class StudioMarkerReview extends StatefulWidget {
  const StudioMarkerReview({
    super.key,
    required this.title,
    required this.introduction,
    required this.everywhere,
    required this.direction,
    required this.texts,
    required this.words,
    this.header,
    this.write,
    this.writeTooltip,
    this.same,
    this.places,
    this.lookup,
    this.lookupTooltip,
  }) : assert((same == null) == (places == null));

  /// These stand above the words and scroll with them.
  final String title, introduction;

  /// What the button says that takes a reading for so many other words.
  final String Function(int words) everywhere;

  /// Of the texts.
  final TextDirection direction;
  final List<String> texts;
  final List<StudioDoubtfulWord> words;

  /// Stands below the introduction.
  final Widget? header;

  /// Asks for a reading that is not among those of a word, if the user can give
  /// one, and what its button says.
  final Future<String?> Function(StudioDoubtfulWord word)? write;
  final String? writeTooltip;

  /// The reading of [word] as it stands in the place of [other], one of its
  /// repeats; null if it does not fit there.
  final String? Function(StudioDoubtfulWord word, StudioDoubtfulWord other)?
  same;

  /// What the button says that shows so many repeats of a word.
  final String Function(int places)? places;

  /// Optional dictionary picker for one occurrence.
  final Future<String?> Function(StudioDoubtfulWord word)? lookup;
  final String? lookupTooltip;

  @override
  State<StudioMarkerReview> createState() => _StudioMarkerReviewState();
}

class _StudioMarkerReviewState extends State<StudioMarkerReview> {
  final _directions = <String, TextDirection>{};

  static const _style = TextStyle(
    fontFamily: 'Liberation Serif',
    fontFamilyFallback: ['Noto Naskh Arabic', 'Noto Serif Hebrew'],
    fontSize: 20,
    height: 1.5,
  );

  /// The word that was changed last.
  StudioDoubtfulWord? _last;

  /// The words whose repeats are shown.
  final _open = <StudioDoubtfulWord>{};

  /// The words that have a row, and how many of their repeats are there to show.
  /// A repeat has a row of its own if its first place is not in the list.
  List<(StudioDoubtfulWord, int)> _rows() {
    final all = widget.words.toSet();
    final repeats = {for (final word in all) ...word.repeats};
    return [
      for (final word in widget.words)
        if (!repeats.contains(word)) ...[
          (word, word.repeats.where(all.contains).length),
          if (_open.contains(word))
            for (final other in word.repeats)
              if (all.contains(other)) (other, 0),
        ],
    ];
  }

  void _take(StudioDoubtfulWord entry, int choice) {
    entry
      ..choice = choice
      ..settled = true;
    _last = entry;
    for (final other in entry.repeats) {
      if (other.settled) continue;
      final reading = widget.same?.call(entry, other);
      if (reading == null) continue;
      if (!other.readings.contains(reading)) other.readings.add(reading);
      other.choice = other.readings.indexOf(reading);
    }
  }

  Future<void> _write(
    StudioDoubtfulWord entry,
    Future<String?> Function(StudioDoubtfulWord) pick,
  ) async {
    final reading = await pick(entry);
    if (reading == null || !mounted) return;
    setState(() {
      studioAddReading(widget.texts, widget.words, entry, reading);
      _take(entry, entry.choice);
    });
  }

  /// Up to [_context] characters before and after a word, cut at spaces.
  static const _context = 40;

  static String _before(String text, int start) {
    if (start <= _context) return text.substring(0, start);
    final from = text.indexOf(' ', start - _context);
    return '… ${text.substring(from < 0 || from >= start ? start : from + 1, start)}';
  }

  static String _after(String text, int end) {
    if (text.length - end <= _context) return text.substring(end);
    final to = text.lastIndexOf(' ', end + _context);
    return '${text.substring(end, to < end ? end : to)} …';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final rows = _rows();
    return ListView.separated(
      key: const ValueKey('studio-marker-review'),
      itemCount: rows.length + 1,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, row) {
        if (row == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 16),
                Text(widget.introduction),
                if (widget.header case final header?) ...[
                  const SizedBox(height: 12),
                  header,
                ],
              ],
            ),
          );
        }
        final i = row - 1;
        final (entry, repeats) = rows[i];
        final word = entry.word;
        final text = widget.texts[entry.text];
        final others = entry == _last
            ? studioReadOtherwise(widget.texts, widget.words, entry)
            : const <StudioDoubtfulWord>[];
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Directionality(
            textDirection: entry.direction ?? widget.direction,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    style: _style.copyWith(
                      fontSize: 15,
                      color: colors.onSurfaceVariant,
                    ),
                    children: [
                      TextSpan(text: _before(text, word.start)),
                      TextSpan(
                        text: text.substring(word.start, word.end),
                        style: TextStyle(
                          color: colors.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      TextSpan(text: _after(text, word.end)),
                    ],
                  ),
                  textDirection: _directions[text] ??= studioDirectionOf(text),
                ),
                if (entry.note case final note?)
                  Directionality(
                    textDirection: Directionality.of(context),
                    child: Text(
                      note,
                      key: ValueKey('studio-reading-$i-note'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final (k, reading) in entry.readings.indexed)
                      ChoiceChip(
                        key: ValueKey('studio-reading-$i-${k + 1}'),
                        label: Text(reading, style: _style),
                        selected: entry.choice == k,
                        onSelected: (_) => setState(() => _take(entry, k)),
                      ),
                    if (widget.lookup != null)
                      IconButton(
                        key: ValueKey('studio-reading-$i-lookup'),
                        tooltip: widget.lookupTooltip,
                        icon: const Icon(Icons.menu_book_outlined, size: 20),
                        onPressed: () => _write(entry, widget.lookup!),
                      ),
                    if (widget.write != null)
                      IconButton(
                        key: ValueKey('studio-reading-$i-own'),
                        tooltip: widget.writeTooltip,
                        icon: const Icon(Icons.edit_outlined, size: 20),
                        onPressed: () => _write(entry, widget.write!),
                      ),
                  ],
                ),
                if (repeats > 0)
                  TextButton.icon(
                    key: ValueKey('studio-reading-$i-places'),
                    icon: Icon(
                      _open.contains(entry)
                          ? Icons.expand_less
                          : Icons.expand_more,
                    ),
                    onPressed: () => setState(() {
                      if (!_open.remove(entry)) _open.add(entry);
                    }),
                    label: Text(widget.places!(repeats)),
                  ),
                if (others.isNotEmpty)
                  TextButton(
                    key: const ValueKey('studio-reading-everywhere'),
                    onPressed: () => setState(() {
                      final reading = entry.readings[entry.choice];
                      for (final w in others) {
                        w
                          ..choice = w.readings.indexOf(reading)
                          ..settled = true;
                      }
                    }),
                    child: Text(widget.everywhere(others.length)),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

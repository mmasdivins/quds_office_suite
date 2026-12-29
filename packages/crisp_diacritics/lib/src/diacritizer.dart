import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'gsub.dart';
import 'marks.dart';
import 'unicode.dart';

/// Replaces the UTF-16 code units from [start] to [end] with [text].
class TextChange {
  const TextChange(this.start, this.end, this.text);

  final int start, end;
  final String text;

  @override
  bool operator ==(Object other) =>
      other is TextChange && other.start == start && other.end == end && other.text == text;

  @override
  int get hashCode => Object.hash(start, end, text);

  @override
  String toString() => 'TextChange($start, $end, $text)';
}

/// [source] with [changes], which must be in order and apart, carried out.
String applyChanges(String source, Iterable<TextChange> changes) {
  final out = StringBuffer();
  var at = 0;
  for (final change in changes) {
    out
      ..write(source.substring(at, change.start))
      ..write(change.text);
    at = change.end;
  }
  out.write(source.substring(at));
  return out.toString();
}

/// How much [Diacritizer] adds.
enum Amount {
  full,

  /// Hebrew without dagesh and mappiq in consonants (the point of shuruq
  /// stays), Greek with breathings, diaeresis and iota subscript but without
  /// accents, Arabic without the vowel signs at the end of words, which tell
  /// case and mood.
  reduced,
}

/// How [Diacritizer] treats what cannot be settled by rules.
enum MarkOption {
  /// Hebrew: words that the lexicon lacks stay bare, such as names and loan
  /// words. Guesses at them are seldom right in every point.
  knownWordsOnly,

  /// Hebrew: the Tetragrammaton stays without points.
  divineNameBare,

  /// Hebrew: only dagesh, mappiq and the dots of shin and sin (matches font
  /// `ss05`; vowel points and the shuruq dot of vav are omitted).
  dageshAndShinOnly,

  /// Greek: every word that could have a grave gets an acute. For texts without
  /// punctuation, where nothing tells which words stand before a pause.
  acuteForGrave,

  /// Hebrew: prefer readings from the Kaufmann tradition of the Mishnah
  /// (font feature `ss06`). Existing marks retain priority.
  mishnah,

  /// Greek: skip words with a precomposed marked vowel or rho (ss08).
  /// Use the default instead to restore pitch on partly marked words.
  bareWordsOnly,
}

/// Adds Hebrew points or Greek accents to a text by the rules of the Crisp
/// Diacritics fonts, or Arabic vowel signs by those of Tashkeel Kitab, so that
/// the text says what the font would show.
///
/// Marks that are already there stay. Reading the rules takes a moment, so
/// keep the object.
class Diacritizer {
  Diacritizer._(this.script, this._table, this._characters, this._markers, this._blank);

  /// Reads a rules file: `hebrew.cdr`, `greek.cdr` or `arabic.cdr` in `lib/assets`.
  factory Diacritizer.read(Uint8List file) {
    final Uint8List data;
    try {
      data = XZDecoder().decodeBytes(file);
    } catch (error) {
      throw FormatException('Not a rules file: $error');
    }
    if (data.length < 8 || ascii.decode(data.sublist(0, 4), allowInvalid: true) != 'CDR1') {
      throw const FormatException('Not a rules file');
    }
    final headerEnd = 8 + ByteData.sublistView(data).getUint32(4);
    final header = jsonDecode(utf8.decode(data.sublist(8, headerEnd))) as Map<String, Object?>;
    final characters = {
      for (final MapEntry(:key, :value) in (header['characters']! as Map<String, Object?>).entries)
        int.parse(key): value! as int,
    };
    return Diacritizer._(
      switch (header['script']) {
        'grek' => MarkedScript.greek,
        'arab' => MarkedScript.arabic,
        _ => MarkedScript.hebrew,
      },
      GsubTable(
        Uint8List.sublistView(data, headerEnd),
        glyphCount: header['glyphs']! as int,
        marks: (header['marks']! as List<Object?>).cast<int>(),
        lookups: (header['lookups']! as List<Object?>).cast<int>(),
        options: {
          for (final MapEntry(:key, :value) in (header['options'] as Map<String, Object?>? ?? const {}).entries)
            key: (value! as List<Object?>).cast<int>(),
        },
      ),
      characters,
      {
        for (final MapEntry(:key, :value) in (header['markers']! as Map<String, Object?>).entries)
          int.parse(key): value! as String,
      },
      header['blank']! as int,
    );
  }

  final MarkedScript script;
  final GsubTable _table;
  final Map<int, int> _characters;
  final Map<int, String> _markers;
  final int _blank;
  late final Map<int, int> _runes = {
    for (final MapEntry(key: rune, value: glyph) in _characters.entries)
      if (isMark(rune)) glyph: rune,
  };

  /// [text] with the marks added.
  String convert(String text, {Amount amount = Amount.full, Set<MarkOption> options = const {}}) =>
      applyChanges(text, changes(text, amount: amount, options: options));

  /// What to change in [text] to add the marks, in order. Give a whole
  /// sentence or paragraph: the rules look at the words around.
  ///
  /// [start] and [end] limit the changes to a part of the text, while the rest
  /// still tells how to read it.
  List<TextChange> changes(
    String text, {
    int start = 0,
    int? end,
    Amount amount = Amount.full,
    Set<MarkOption> options = const {},
  }) {
    if (!hasLetters(text, script)) return const [];
    final clusters = _clustersOf(text);
    final glyphs = <int>[], sources = <int>[];
    for (final (i, cluster) in clusters.indexed) {
      for (final rune in cluster.runes) {
        glyphs.add(_characters[rune] ?? (isMark(rune) ? _blank : 0));
        sources.add(i);
      }
    }
    final run = GlyphRun(glyphs, sources);
    _table.apply(run, options: options.map((o) => o.name));

    final result = <TextChange>[];
    var at = 0;
    for (final (i, cluster) in clusters.indexed) {
      final from = at;
      while (at < run.sources.length && run.sources[at] == i) {
        at++;
      }
      if (cluster.start < start || cluster.end > (end ?? text.length)) continue;
      if (at - from == cluster.runes.length) {
        // Rules only add marks, apart from hiding a second shin dot.
        if (!run.glyphs.getRange(from, at).any(_markers.containsKey)) continue;
      }
      final added = _addedTo(cluster, run.glyphs.getRange(from, at), amount, options);
      if (script == MarkedScript.arabic && amount == Amount.reduced && _endsWord(clusters, i)) {
        added.removeWhere((r) => r != 0x651 && r != 0x670);
      }
      // Tanwin typed on the alef after the letter: كتاباً
      if (script == MarkedScript.arabic && i + 1 < clusters.length && clusters[i + 1].runes.skip(1).contains(0x64B)) {
        added.remove(0x64B);
      }
      if (added.isEmpty) continue;
      final before = text.substring(cluster.start, cluster.end);
      final after = compose('$before${String.fromCharCodes(added)}');
      // Greek marks for which the letter has no form, such as an iota subscript on a consonant.
      if (script == MarkedScript.greek && after.runes.length > 1 && cluster.runes.length == 1) continue;
      if (after == before) continue;
      result.add(
        after.startsWith(before)
            ? TextChange(cluster.end, cluster.end, after.substring(before.length))
            : TextChange(cluster.start, cluster.end, after),
      );
    }
    return result;
  }

  bool _endsWord(List<_Cluster> clusters, int i) =>
      i + 1 == clusters.length || scriptOf(clusters[i + 1].runes.first) != MarkedScript.arabic;

  List<int> _addedTo(_Cluster cluster, Iterable<int> glyphs, Amount amount, Set<MarkOption> options) {
    final there = decompose(String.fromCharCodes(cluster.runes));
    final added = <int>[];
    for (final glyph in glyphs) {
      final marker = _markers[glyph];
      if (marker != null) {
        added.addAll(marker.runes);
      } else if (_runes[glyph] case final rune? when !there.contains(rune)) {
        added.add(rune);
      }
    }
    // A shin has one dot: that which was typed.
    if (there.contains(0x5C1) || there.contains(0x5C2)) added.removeWhere((r) => r == 0x5C1 || r == 0x5C2);
    if (script == MarkedScript.hebrew && (amount == Amount.reduced || options.contains(MarkOption.dageshAndShinOnly))) {
      // Only a vav with no other vowel bears a shuruq. In תְּצַוֶּה the dot
      // is a consonantal dagesh, so ss01 hides it and ss05 keeps it.
      bool isVowel(int r) => (r >= 0x5B0 && r <= 0x5BB) || r == 0x5C7;
      final shuruq = there.first == 0x5D5 && !there.any(isVowel) && !added.any(isVowel);
      if (options.contains(MarkOption.dageshAndShinOnly)) {
        added.removeWhere((r) => r != 0x5C1 && r != 0x5C2 && (r != 0x5BC || shuruq));
      }
      if (amount == Amount.reduced && !shuruq) added.removeWhere((r) => r == 0x5BC);
    }
    if (script == MarkedScript.greek && amount == Amount.reduced) added.removeWhere(isPitchAccent);
    return added;
  }

  /// The letters of [text] with their marks, in the form in which the rules
  /// expect them.
  List<_Cluster> _clustersOf(String text) {
    final clusters = <_Cluster>[];
    var at = 0;
    for (final rune in text.runes) {
      final end = at + (rune > 0xFFFF ? 2 : 1);
      if (_isInvisible(rune)) {
        // Joiners and direction marks do not part a word.
      } else if (isMark(rune) && clusters.isNotEmpty) {
        clusters.last
          ..runes.add(rune)
          ..end = end;
      } else {
        clusters.add(_Cluster(at, end, [rune]));
      }
      at = end;
    }
    for (final cluster in clusters) {
      if (cluster.runes.length == 1 && cluster.runes.first < 0x370) continue;
      if (script != MarkedScript.hebrew) {
        cluster.runes = compose(String.fromCharCodes(cluster.runes)).runes.toList();
      } else if (cluster.runes.length > 2) {
        // The order in which a shaper puts them: dot of the shin, dagesh, vowel, accents.
        int rank(int rune) => switch (rune) {
          0x5C1 || 0x5C2 => 1,
          0x5BC => 2,
          0x5BF => 3,
          >= 0x5B0 && <= 0x5C7 => 4,
          _ => 5,
        };
        final marks = cluster.runes.sublist(1).indexed.toList()
          ..sort((a, b) => rank(a.$2) != rank(b.$2) ? rank(a.$2) - rank(b.$2) : a.$1 - b.$1);
        cluster.runes = [cluster.runes.first, for (final (_, mark) in marks) mark];
      }
    }
    return clusters;
  }
}

bool _isInvisible(int rune) =>
    rune == 0xAD ||
    (rune >= 0x200B && rune <= 0x200F) ||
    (rune >= 0x202A && rune <= 0x202E) ||
    (rune >= 0x2060 && rune <= 0x2069) ||
    rune == 0xFEFF;

class _Cluster {
  _Cluster(this.start, this.end, this.runes);

  final int start;
  int end;
  List<int> runes;
}

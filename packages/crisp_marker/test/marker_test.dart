import 'dart:convert';

import 'package:crisp_diacritics/crisp_diacritics.dart' show compose, decompose;
import 'package:crisp_marker/crisp_marker.dart';
import 'package:crisp_marker/src/gguf.dart';
import 'package:test/test.dart';

/// Tiny models with random weights, and what PyTorch makes of them. The scripts
/// of CrispEmbed in tools/diacritics write such models.
void main() {
  // Browsers cannot read files.
  late final Map<Object?, Object?> files;
  setUpAll(() async {
    files = await spawnHybridUri('fixtures.dart').stream.first as Map<Object?, Object?>;
  });

  for (final kind in ['lstm', 'gru']) {
    late final Marker marker;
    late final String text, marked;
    setUpAll(() {
      marker = Marker.read(base64.decode(files['marker-$kind.gguf']! as String));
      final expected = jsonDecode(files['marker.json']! as String) as Map<String, dynamic>;
      {'text': text as String, 'marked': marked as String} = expected[kind] as Map<String, dynamic>;
    });

    test('$kind: the marks are those of the original', () {
      final changes = marker.changes(text);
      expect(applyChanges(text, changes), marked);
      for (final c in changes) {
        expect(c.text, startsWith(text[c.start]));
        expect(c.text.length, greaterThan(c.end - c.start));
      }
    });

    test('$kind: what is marked stays', () {
      expect(applyChanges(marked, marker.changes(marked)), marked);
    });

    test('$kind: only the range changes, and is read with the rest', () {
      final all = marker.changes(text), end = text.length ~/ 2;
      expect(marker.changes(text, start: 3, end: end), [
        for (final c in all)
          if (c.start >= 3 && c.end <= end) c,
      ]);
      expect(marker.changes('$text ...', start: text.length), isEmpty);
    });

    test('$kind: texts do not change each other', () {
      final texts = ['ab', text, '', '𝔸 $text', 'cab abc', '. ,', text.substring(5)];
      expect(marker.steps(texts).last, [for (final t in texts) marker.changes(t)]);
    });

    test('$kind: words come with a second reading and how sure the model is', () {
      for (final source in [text, '𝔸𝔸 $text', marked, 'a\u{640}b, c-ab']) {
        final words = <MarkedWord>[];
        final changes = marker.steps([source], onWord: (i, w) => words.add(w)).last!.single;
        final all = applyChanges(source, changes);
        expect(
          [for (final w in words) ...w.changesTo(w.text, source)],
          [
            for (final c in changes)
              if (c.text != source.substring(c.start, c.end)) c,
          ],
        );
        var end = 0;
        for (final w in words) {
          expect(w.start, greaterThanOrEqualTo(end));
          end = w.end;
          expect(all, contains(w.text));
          expect(w.sure, inInclusiveRange(0, 1));
          expect(w.isDoubtful, w.others.isNotEmpty);
          if (w.isDoubtful) expect(w.sure, lessThan(Marker.doubtful));
          expect({w.text, ...w.others}, hasLength(1 + w.others.length));
          expect(w.others.length, lessThanOrEqualTo(2));
          for (final other in w.others) {
            final made = applyChanges(source, w.changesTo(other, source));
            // Only marks are added.
            expect(made.substring(w.start), startsWith(other));
            expect(source.substring(w.start, w.end).runes.every(other.runes.contains), isTrue);
          }
        }
        expect(words.any((w) => w.isDoubtful), isTrue);
        expect(() => words.first.changesTo('', source), throwsArgumentError);
      }
      // Outside the range nothing is told.
      final some = <MarkedWord>[];
      marker
          .steps([text], ranges: [(start: 3, end: text.length ~/ 2)], onWord: (_, w) => some.add(w))
          .last;
      expect(some.every((w) => w.start >= 3 && w.end <= text.length ~/ 2), isTrue);
    });

    test('$kind: places count in UTF-16', () {
      for (final c in marker.changes('𝔸𝔸 $text')) {
        expect('𝔸𝔸 $text'.substring(c.start, c.end), startsWith(c.text[0]));
      }
    });
  }

  group('Greek', () {
    // The tiny model with Greek letters and marks. What it says means nothing.
    late final Marker marker;
    const letters = 'αβγδεζηθικλμνξοπρσςτυφχψω .';
    const text =
        'εν αρχη ην ο λογος και ο λογος ην προς τον θεον, και θεος ην ο λογος. '
        'ανθρωπος τις εστι σοφος  τε και καλος, αλλʼ ουκ αγαθος δʼ ην, εαν δʼ η';
    setUpAll(() {
      final file = GgufFile(base64.decode(files['marker-gru.gguf']! as String));
      file.values
        ..remove('diacritizer.char.spaces')
        ..addAll({
          'diacritizer.language': 'grc',
          'diacritizer.char.codepoints': letters.runes.toList(),
          'diacritizer.char.ids': [for (var i = 0; i < letters.length; i++) i % 5 + 1],
          'diacritizer.char.skip': [0x300, 0x301, 0x313, 0x314, 0x342, 0x345],
          'diacritizer.head.marks.letters': 'αεηιορυω'.runes.toList(),
          'diacritizer.head.marks.labels': [
            '', '\u0301', '\u0342', '\u0313', '\u0313\u0301', '\u0345\u0342', //
          ],
        });
      marker = Marker(file);
    });
    String mark(String text) => applyChanges(text, marker.changes(text));
    String only(String text, Set<int> marks) =>
        compose(String.fromCharCodes(decompose(text).where((r) => !marks.contains(r))));
    const tones = {0x300, 0x301, 0x342}, all = {...tones, 0x313, 0x314, 0x345};

    test('letters stay, and letters with marks are one character', () {
      final marked = mark(text);
      expect(marked, isNot(text));
      expect(only(marked, all), text);
      expect(compose(marked), marked);
      expect(mark(marked), marked);
      // Texts may have letters and marks apart.
      final apart = String.fromCharCodes(decompose(marked));
      expect(compose(mark(apart)), marked);
    });

    test('a word that has its accent gets no second one', () {
      final marked = mark('ἄνθρωπος καὶ λόγος σοφῶν');
      expect(only(marked, {0x313, 0x314, 0x345}), 'άνθρωπος καὶ λόγος σοφῶν');
      expect(marked, isNot(contains('\u0313')));
    });

    test('an acute on the last syllable is a grave before another word', () {
      final marked = mark(text), words = RegExp(r'[^\s.,ʼ]+').allMatches(marked).toList();
      const enclitic = {'τις', 'εστι', 'τε'};
      var graves = 0;
      for (final (i, m) in words.indexed) {
        final word = decompose(m[0]!), next = i + 1 < words.length ? words[i + 1] : null;
        final before =
            next != null &&
            only(m[0]!, all) != 'τις' &&
            marked.substring(m.end, next.start).trim().isEmpty &&
            !enclitic.contains(only(next[0]!, all.difference(tones)));
        final vowel = word.lastIndexWhere((r) => 'αεηιουω'.runes.contains(r));
        for (final (at, r) in word.indexed) {
          if (r == 0x300) {
            expect(before && at > vowel, isTrue, reason: m[0]);
            graves++;
          }
          if (r == 0x301) expect(before && at > vowel, isFalse, reason: m[0]);
        }
      }
      expect(graves, greaterThan(0));
    });

    test('a word that lost its only vowel is a word', () {
      // Whatever the model says of the first word, its acute is a grave.
      var graves = 0;
      for (final word in ['εα', 'οα', 'ηυ', 'αι', 'ωα', 'υο', 'ιε', 'αο']) {
        final marked = mark('$word δʼ ην');
        final marks = decompose(marked.split(' ').first);
        expect(marks.last, isNot(0x301), reason: marked);
        if (marks.contains(0x300)) graves++;
      }
      expect(graves, greaterThan(0));
    });

    test('an editor may have set dots below', () {
      final marked = mark('α\u0323ν ο\u0323δος');
      expect(compose(marked), marked);
      expect('\u0323'.allMatches(String.fromCharCodes(decompose(marked))), hasLength(2));
    });

    test('other readings keep one accent', () {
      final words = <MarkedWord>[];
      marker.steps([text], onWord: (_, w) => words.add(w)).last;
      // Not δʼ, which the model has no marks for.
      expect(words, hasLength(text.split(RegExp(r'\s+')).where((w) => w != 'δʼ').length));
      int accents(String s) => decompose(s).where(tones.contains).length;
      var others = 0;
      for (final w in words) {
        for (final other in w.others) {
          others++;
          expect(only(other, all), text.substring(w.start, w.end));
          expect(compose(other), other);
          expect(accents(other), lessThanOrEqualTo(accents(w.text) < 1 ? 1 : accents(w.text)));
        }
      }
      expect(others, greaterThan(words.length ~/ 2));
    });
  });

  test('other files are refused', () {
    expect(() => Marker.read(utf8.encode('not a model, only some text')), throwsFormatException);
  });

  test('the models are pinned', () {
    for (final m in markerModels) {
      expect(
        m.source,
        matches(RegExp(r'^https://huggingface\.co/.+/resolve/[0-9a-f]{40}/.+\.gguf$')),
      );
      expect(m.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
    }
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:crisp_diacritics/crisp_diacritics.dart';
import 'package:test/test.dart';

/// The first mistakes of [convert] on pairs of a text and what HarfBuzz makes of it with the font.
List<String> _differences(List<Object?> pairs, String Function(String) convert) => [
  for (final pair in pairs.cast<List<Object?>>())
    if (convert(pair[0]! as String) case final got when compose(got) != compose(pair[1]! as String))
      '${pair[0]}\n  got  $got\n  font ${pair[1]}',
];

void main() {
  final hebrew = Diacritizer.read(File('lib/assets/hebrew.cdr').readAsBytesSync());
  final greek = Diacritizer.read(File('lib/assets/greek.cdr').readAsBytesSync());
  final arabic = Diacritizer.read(File('lib/assets/arabic.cdr').readAsBytesSync());
  final shaped = jsonDecode(File('test/fixtures/shaped.json').readAsStringSync()) as Map<String, Object?>;

  group('writes what the font shows', () {
    for (final (name, rules) in [('hebrew', hebrew), ('greek', greek), ('arabic', arabic)]) {
      test(name, () {
        final pairs = shaped[name]! as List<Object?>;
        final wrong = _differences(pairs, rules.convert);
        expect(wrong.take(5).join('\n'), isEmpty, reason: '${wrong.length} of ${pairs.length}');
      });
    }
  });

  test('Mishnah readings keep manual points and combine with other display options', () {
    const m = MarkOption.mishnah;
    expect(compose(hebrew.convert('רבי אינו הלל')), compose('רַבִּי אֵינוֹ הִלֵּל'));
    expect(compose(hebrew.convert('רבי אינו הלל', options: {m})), compose('רְבִּי אֵינוּ הֶלֵּל'));
    expect(compose(hebrew.convert('רבי יהוה', options: {m, MarkOption.divineNameBare})), compose('רְבִּי יהוה'));
    expect(compose(hebrew.convert('רבי אינו', options: {m}, amount: Amount.reduced)), compose('רְבִי אֵינוּ'));
    expect(compose(hebrew.convert('רַבי', options: {m})), contains('רַ'));
  });

  test('short Greek forms preserve the selected breathing and resolve in context', () {
    for (final (source, expected) in [
      ('Ὠ ανδρες', 'Ὦ ἄνδρες'),
      ('ἠ καλος', 'ἢ καλός'),
      ('ᾩ', 'ᾯ'),
      ('Ἠν ο λογος', 'Ἦν ὁ λόγος'),
      ('ἑν και', 'ἓν καί'),
      ('οὐκ ἐστιν', 'οὐκ ἔστιν'),
      ('το εν', 'τὸ ἕν'),
      ('το εν τω κοσμω', 'τὸ ἐν τῷ κόσμῳ'),
      ('η γαρ γνωσις', 'ἡ γὰρ γνῶσις'),
      ('εστιν η ουκ εστιν', 'ἐστιν ἢ οὐκ ἔστιν'),
    ]) {
      expect(compose(greek.convert(source)), expected);
      expect(compose(greek.convert(String.fromCharCodes(decompose(source)))), expected);
    }
  });

  test('says where each mark goes', () {
    expect(greek.changes('ο λογος'), const [TextChange(0, 1, 'ὁ'), TextChange(3, 4, 'ό')]);
    expect(hebrew.changes('ברא').first, const TextChange(1, 1, '\u05B8\u05BC'));
  });

  test('a part of the text is read with the rest', () {
    const text = 'ανθρωπος τις';
    expect(applyChanges(text, greek.changes(text, start: 0, end: 8)), 'ἄνθρωπός τις');
    expect(applyChanges(text, greek.changes('ανθρωπος', start: 0, end: 8)), 'ἄνθρωπος τις');
    expect(greek.changes(text, start: 9), isEmpty);
  });

  test('changes nothing the second time', () {
    for (final (text, rules) in [('ανθρωπος τις δωρον μου', greek), ('בראשית ברא אלהים את השמים', hebrew)]) {
      final once = rules.convert(text);
      expect(once, isNot(text));
      expect(rules.changes(once), isEmpty);
    }
  });

  test('reduced marks', () {
    expect(greek.convert('εν αρχη ην ο λογος', amount: Amount.reduced), 'ἐν ἀρχῃ ἠν ὁ λογος');
    expect(compose(hebrew.convert('בראשית שוב', amount: Amount.reduced)), compose('בְרֵאשִׁית שׁוּב'));
  });

  test('a consonantal vav loses its dagesh in reduced mode, a shuruq stays', () {
    expect(compose(hebrew.convert('תצוה', amount: Amount.reduced)), compose('תְצַוֶה'));
    expect(compose(hebrew.convert('תצוה', options: {MarkOption.dageshAndShinOnly})), compose('תּצוּה'));
    expect(compose(hebrew.convert('שוב', amount: Amount.reduced)), compose('שׁוּב'));
  });

  test('hyphen variants retain the same Hebrew context, doubled apostrophes protect abbreviations', () {
    for (final separator in ['־', '-', '‐', '‑', '\u00A0']) {
      final text = 'על פני תהום'.replaceAll(' ', separator);
      expect(compose(hebrew.convert(text)), compose('עַל פְּנֵי תְהוֹם'.replaceAll(' ', separator)));
    }
    for (final abbr in ["רש''י", 'רמב’’ם', 'חז׳׳ל']) {
      expect(hebrew.convert(abbr), abbr);
    }
  });

  test('a typed point on the last letter does not make an unknown word known', () {
    const known = {MarkOption.knownWordsOnly};
    expect(hebrew.convert('קליאטשקאָ', options: known), 'קליאטשקאָ');
    expect(compose(hebrew.convert('מלךְ', options: known)), compose('מֶלֶךְ'));
  });

  test('Arabic without the endings that tell the case', () {
    expect(compose(arabic.convert('ذهب الرجل إلى المدرسة')), compose('ذَهَبَ الرَّجُلُ إِلَى الْمَدْرَسَةِ'));
    expect(
      compose(arabic.convert('ذهب الرجل إلى المدرسة', amount: Amount.reduced)),
      compose('ذَهَب الرَّجُل إِلَى الْمَدْرَسَة'),
    );
  });

  test('tanwin that was typed on the alef is not written twice', () {
    expect(compose(arabic.convert('قرأت كتاباً')), compose('قَرَأْتُ كِتَاباً'));
  });

  test('unknown words and the name of God can stay bare', () {
    const text = 'סעראדאריו יהוה מלך';
    expect(hebrew.convert(text).split(' ').first, isNot('סעראדאריו'));
    final careful = hebrew.convert(text, options: {MarkOption.knownWordsOnly, MarkOption.divineNameBare});
    expect(careful, startsWith('סעראדאריו יהוה מ'));
    expect(withoutMarks(careful, {MarkKind.hebrewPoints}), text);
    expect(careful, isNot(text));
  });

  test('only dagesh and shin dots (ss05)', () {
    const opts = {MarkOption.dageshAndShinOnly};
    expect(compose(hebrew.convert('הדברים האלה', options: opts)), compose('הדּברים האלּה'));
    expect(compose(hebrew.convert('שמע ישראל', options: opts)), compose('שׁמע ישׂראל'));
    expect(compose(hebrew.convert('שוב', options: opts)), compose('שׁוב'));
    expect(compose(hebrew.convert('וצונו', options: opts)), compose('וצוּנו'));
  });

  test('preserve editorial readings beside bare words', () {
    const opts = {MarkOption.bareWordsOnly};
    expect(greek.convert('ἁ ἀγαθος, ανθρωπος', options: opts), 'ἁ ἀγαθος, ἄνθρωπος');
    expect(greek.convert('Ανθρωπῳ τιμῃ', options: opts), 'Ανθρωπῳ τιμῃ');
  });

  test('distinguish labels, initials and ambiguous tou after a marked word', () {
    const opts = {MarkOption.bareWordsOnly};
    expect(greek.convert('τῷ Ζ Η Θ Ι', options: opts), 'τῷ Ζ Η Θ Ι');
    expect(greek.convert('τὸ Ηθος', options: opts), 'τὸ Ἦθος');
    expect(greek.convert('ἕνεκά του', options: opts), 'ἕνεκά του');
    expect(greek.convert('περὶ του', options: opts), 'περὶ τοῦ');
  });

  test('texts without punctuation get no grave', () {
    expect(greek.convert('αυτον και θεον ειδεν'), contains('ὸ'));
    expect(greek.convert('αυτον και θεον ειδεν', options: {MarkOption.acuteForGrave}), 'αὐτόν καί θεόν εἶδεν');
  });

  test('other scripts, joiners and direction marks stay', () {
    expect(greek.changes('Hello, шалом 123 שלום'), isEmpty);
    expect(hebrew.convert('\u200Fשלום\u200F, x'), '\u200F${hebrew.convert('שלום')}\u200F, x');
    expect(greek.convert('😀 λογος'), '😀 λόγος');
    expect(hebrew.convert(''), '');
  });

  test('a file that holds no rules', () {
    expect(() => Diacritizer.read(utf8.encode('nothing')), throwsFormatException);
  });
}

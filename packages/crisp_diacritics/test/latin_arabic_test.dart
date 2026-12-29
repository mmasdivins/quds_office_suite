import 'dart:io';

import 'package:crisp_diacritics/crisp_diacritics.dart';
import 'package:test/test.dart';

void main() {
  final reader = LatinToArabic.read(File('lib/assets/arabic_words.xz').readAsBytesSync());
  String? first(String word) => reader.suggest(word).firstOrNull?.text;

  test('sentences', () {
    for (final (latin, arabic) in const [
      ('mar7aba keef 7alak', 'مرحبا كيف حالك'),
      ('qul huwa allahu a7ad', 'قل هو الله أحد'),
      ('bismillah al-rahman al-raheem', 'بسم الله الرحمن الرحيم'),
      ('assalamu alaikum, ya akhi!', 'السلام عليكم، يا أخي!'),
      ('ana w enta', 'أنا وأنت'),
      ('el walad raa7 3al madrasa', 'الولد راح عالمدرسة'),
      ('shu ra2yak?', 'شو رأيك؟'),
      ('مرحبا salam 123', 'مرحبا سلام 123'),
    ]) {
      expect(reader.convert(latin), arabic, reason: latin);
    }
  });

  test('everyday, standard and religious words', () {
    const words = {
      'keef': 'كيف', 'biddi': 'بدي', 'nroo7': 'نروح', 'ms2ool': 'مسؤول', 'maktaba': 'مكتبة', '3oloom': 'علوم', //
      'walkitab': 'والكتاب', 'shukran': 'شكرا', '7abibi': 'حبيبي', 'sayyarat': 'سيارات', 'madrasa': 'مدرسة',
      'kitaab': 'كتاب', 'jannah': 'جنة', 'masjid': 'مسجد', 'rasool': 'رسول', 'alfatiha': 'الفاتحة', 'ramadan': 'رمضان',
      '5obz': 'خبز', 'mumtaz': 'ممتاز', 'ibrahim': 'إبراهيم', 'Muhammad': 'محمد', 'dimashq': 'دمشق',
    };
    for (final MapEntry(key: latin, value: arabic) in words.entries) {
      expect(first(latin), arabic, reason: latin);
    }
  });

  test('the list of words that the rules were tuned with', () {
    final pairs = [
      for (final line in File('test/fixtures/latin_arabic.tsv').readAsLinesSync())
        if (line.isNotEmpty) line.split('\t'),
    ];
    var first = 0, third = 0;
    for (final pair in pairs) {
      final at = reader.suggest(pair[0]).indexWhere((s) => s.text == pair[1]);
      if (at == 0) first++;
      if (at >= 0 && at < 3) third++;
    }
    expect(first / pairs.length, greaterThan(.88));
    expect(third / pairs.length, greaterThan(.95));
  });

  test('phrases in many spellings', () {
    for (final latin in ['inshallah', 'Inshaallah', 'in sha allah', 'enshallah', "insha'allah", 'inshaa2 allah']) {
      expect(reader.convert(latin), 'إن شاء الله', reason: latin);
    }
    for (final latin in ['alhamdulillah', 'el7amdulillah', 'al hamdu lillah', 'al-hamdulillah']) {
      expect(reader.convert(latin), 'الحمد لله', reason: latin);
    }
  });

  test('finds the word that is being typed', () {
    for (final (text, word) in const [
      ('mar7aba', 'mar7aba'),
      ('مرحبا keef', 'keef'),
      ('"kitab', 'kitab'),
      ('lemma:kitab', 'kitab'),
      ('qala in sha allah', 'in sha allah'),
      ('al-kitab', 'al-kitab'),
      ('الkitab', 'kitab'),
      ('mar7aba ', null),
      ('a OR', null),
      ('kitab NEAR/5', null),
      ('über', null),
      ('someone@example', null),
      ('2024', null),
      ('', null),
    ]) {
      expect(LatinToArabic.wordAtEnd(text), word, reason: text);
    }
    expect(LatinToArabic.wordAtEnd('in sha allah', phrase: false), 'allah');
    expect(reader.suggest('in sha allah').first.text, 'إن شاء الله');
  });

  test('offers other spellings, each once', () {
    final found = reader.suggest('salam', limit: 5);
    expect(found, hasLength(5));
    expect(found.map((s) => s.text).toSet(), hasLength(5));
    for (var i = 1; i < found.length; i++) {
      expect(found[i].cost, greaterThanOrEqualTo(found[i - 1].cost));
    }
    expect(reader.suggest('malik').map((s) => s.text), containsAll(['ملك', 'مالك']));
  });

  test('capitals mark emphatic letters, except the first of a word', () {
    expect(first('waSl'), 'وصل');
    expect(first('Salam'), first('salam'));
    expect(first('SALAM'), first('salam'));
  });

  test('spells what the list lacks', () {
    final found = reader.suggest('zaxborbani');
    expect(found, isNotEmpty);
    expect(found.first.source, ArabicSource.spelled);
  });

  test('leaves alone what it cannot read', () {
    for (final text in ['', '123', '...', "'", 'über', 'a' * 40, 'שלום']) {
      expect(reader.suggest(text), isEmpty, reason: text);
      expect(reader.convert(text), text);
    }
    expect(reader.suggest('salam', limit: 0), isEmpty);
  });

  test('long words end soon', () {
    final clock = Stopwatch()..start();
    for (final word in [
      'aaaaaaaaaaaaaaaaaaaaaaaa',
      'eieieieieieieieieieieiei',
      '2a2a2a2a2a2a2a2a2a2a2a2a',
      'bababababababababababab',
    ]) {
      reader.suggest(word);
    }
    expect(clock.elapsedMilliseconds, lessThan(4000));
  });

  test('refuses other files', () {
    expect(() => LatinToArabic.read(File('pubspec.yaml').readAsBytesSync()), throwsFormatException);
  });

  test('a part of a text is changed word by word', () {
    const text = 'Say mar7aba, keef 7alak today';
    final changes = reader.changes(text, start: 4, end: 23);
    expect(applyChanges(text, changes), 'Say مرحبا، كيف حالك today');
    expect(changes.length, greaterThan(1));
  });

  test('proclitics keep their space before unconverted or out-of-range words', () {
    expect(reader.convert('w 123'), 'و 123');
    const longWord = 'aaaaaaaaaaaaaaaaaaaaaaaaa';
    expect(reader.convert('w $longWord'), 'و $longWord');
    const text = 'el walad';
    expect(applyChanges(text, reader.changes(text, start: 0, end: 5)), 'ال walad');
  });

  test('URLs, emails, dotted names and snake_case stay untouched while sentence-final words convert', () {
    expect(reader.convert('mar7aba, https://example.com/test'), 'مرحبا، https://example.com/test');
    expect(reader.convert('salam user@example.com'), 'سلام user@example.com');
    expect(reader.convert('w https://example.com'), 'و https://example.com');
    expect(reader.convert('file_name foo.bar mar7aba.'), 'file_name foo.bar مرحبا.');
  });
}

import 'package:crisp_diacritics/crisp_diacritics.dart';
import 'package:test/test.dart';

/// Types [keys] on the layout [id], as `KeyA` or `^KeyA` with Shift, `~KeyA` with AltGr.
String type(String id, String keys, {String before = ''}) {
  final composer = KeyboardComposer(KeyboardLayout.byId(id)!);
  var text = before;
  for (final key in keys.split(' ')) {
    final code = key.replaceAll(RegExp('[~^]'), '');
    text = composer.press(code, shift: key.contains('^'), altGr: key.contains('~'), before: text)!.applyTo(text);
  }
  return text;
}

void main() {
  test('every layout has the letters of its language', () {
    const letters = {
      'ar': 'ابتثجحخدذرزسشصضطظعغفقكلمنهويءأإآةىؤئ',
      'fa': 'ابپتثجچحخدذرزژسشصضطظعغفقکگلمنوهیءآ',
      'ur': 'ابپتٹثجچحخدڈذرڑزژسشصضطظعغفقکگلمنںوہھءیے',
      'he': 'אבגדהוזחטיכךלמםנןסעפףצץקרשת',
      'hbo': 'אבגדהוזחטיכךלמםנןסעפףצץקרשת',
      'grc': 'αβγδεζηθικλμνξοπρσςτυφχψωΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ',
      'syc': 'ܐܒܓܕܗܘܙܚܛܝܟܠܡܢܣܥܦܨܩܪܫܬ',
      'cop': 'ⲁⲃⲅⲇⲉⲍⲏⲑⲓⲕⲗⲙⲛⲝⲟⲡⲣⲥⲧⲩⲫⲭⲯⲱϣϥϧϩϫϭϯ',
    };
    for (final layout in KeyboardLayout.all) {
      final written = {
        for (final code in keyboardRows.expand((row) => row))
          for (final shift in [false, true])
            for (final altGr in [false, true]) ...?layout.character(code, shift: shift, altGr: altGr)?.split(''),
      };
      final missing = (letters[layout.language] ?? '').split('').where((c) => !written.contains(c));
      expect(missing, isEmpty, reason: layout.id);
      expect(layout.character('Space'), ' ', reason: layout.id);
    }
    expect({for (final l in KeyboardLayout.all) l.id}.length, KeyboardLayout.all.length);
  });

  test('Arabic, Persian and Hebrew keys', () {
    expect(type('arabic', 'KeyS KeyG KeyH KeyL'), 'سلام');
    expect(type('persian', '^Space'), '\u200C');
    expect(type('hebrew', 'KeyA KeyK KeyU KeyO'), 'שלום');
    expect(type('hebrew-biblical', 'KeyC ^Equal ^KeyS'), 'ב\u05BC\u05B0');
  });

  test('dead keys wait for their letter', () {
    final composer = KeyboardComposer(KeyboardLayout.byId('greek-polytonic')!);
    expect(composer.press('Semicolon'), const KeyEdit(''));
    expect(composer.waiting, '\u0301');
    expect(composer.press('KeyA'), const KeyEdit('ά'));
    expect(composer.waiting, '');
    expect(type('greek-polytonic', '^Semicolon Semicolon KeyA'), 'ἄ');
    expect(type('greek-polytonic', 'Semicolon ^Semicolon KeyA'), 'ἄ');
    expect(type('greek-polytonic', 'BracketRight BracketLeft ^Quote KeyV'), 'ᾧ');
    expect(type('greek-polytonic', 'Semicolon Space'), '´');
  });

  test('backspace can take back a dead key', () {
    final composer = KeyboardComposer(KeyboardLayout.byId('greek-polytonic')!)..press('Quote');
    expect(composer.cancel(), isTrue);
    expect(composer.cancel(), isFalse);
    expect(composer.press('KeyA'), const KeyEdit('α'));
  });

  test('Beta Code: marks after the letter, one key for sigma', () {
    expect(type('greek-beta', 'KeyA ^Digit0 Slash KeyN KeyQ KeyR KeyW KeyP KeyO KeyS'), 'ἄνθρωποσ');
    expect(type('greek-beta', 'KeyL KeyO Slash KeyG KeyO KeyS Space KeyS'), 'λόγος σ');
    expect(type('greek-beta', 'KeyO', before: 'λογος'), 'λογοσο');
    expect(type('greek-beta', '^KeyA ^Digit9 Slash'), 'Ἅ');
    expect(type('greek-beta', '~Slash ~^Digit9'), '/(');
  });

  test('a Greek mark takes the place of one with which it cannot stand', () {
    expect(addMark('ἀρχη', 0x301).applyTo('ἀρχη'), 'ἀρχή');
    expect(addMark('ἀρχή', 0x342).applyTo('ἀρχή'), 'ἀρχῆ');
    expect(addMark('ἀρχῆ', 0x345).applyTo('ἀρχῆ'), 'ἀρχῇ');
    expect(addMark('ἀρχῇ', 0x342).applyTo('ἀρχῇ'), 'ἀρχῃ');
    expect(addMark('ἁ', 0x313).applyTo('ἁ'), 'ἀ');
  });

  test('Hebrew marks', () {
    expect(addMark('ש', 0x5C1).applyTo('ש'), 'ש\u05C1');
    expect(addMark('ש\u05C1\u05B8', 0x5C2).applyTo('ש\u05C1\u05B8'), 'ש\u05C2\u05B8');
    expect(addMark('ב\u05BC', 0x5BC), const KeyEdit(''));
    expect(addMark('', 0x5B0), const KeyEdit('\u05B0'));
    expect(addMark('א ', 0x5B0), const KeyEdit('\u05B0'));

    final composer = KeyboardComposer(KeyboardLayout.byId('hebrew-biblical')!);
    expect(composer.type('\u05C2', before: 'ש\u05C1\u05B8').applyTo('ש\u05C1\u05B8'), 'ש\u05C2\u05B8');
    expect(composer.type('\u05BC', before: 'ב\u05BC'), const KeyEdit(''));
  });

  test('Beta Code composer handles empty text and NFD accented sigma', () {
    final composer = KeyboardComposer(KeyboardLayout.byId('greek-beta')!);
    expect(composer.type('', before: 'λογοσ'), const KeyEdit(''));
    expect(composer.type(' ', before: 'λο\u0301γοσ').applyTo('λο\u0301γοσ'), 'λο\u0301γος ');
    expect(composer.type(' ', before: 'ο\u0301σ').applyTo('ο\u0301σ'), 'ο\u0301ς ');
  });

  test('palettes', () {
    for (final layout in KeyboardLayout.all) {
      final groups = paletteFor(layout.language);
      expect(groups, isNotEmpty, reason: layout.id);
      final all = [for (final g in groups) ...g.characters.map((c) => c.text)];
      expect(all.toSet().length, all.length, reason: layout.id);
    }
    expect(paletteFor('en'), isEmpty);
  });
}

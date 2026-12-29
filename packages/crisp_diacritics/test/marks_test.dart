import 'package:crisp_diacritics/crisp_diacritics.dart';
import 'package:test/test.dart';

void main() {
  const accented = 'בְּרֵאשִׁ֖ית בָּרָ֣א אֱלֹהִ֑ים';

  test('Hebrew points and accents go separately', () {
    expect(withoutMarks(accented, {MarkKind.hebrewAccents}), 'בְּרֵאשִׁית בָּרָא אֱלֹהִים');
    expect(withoutMarks(accented, {MarkKind.hebrewPoints, MarkKind.hebrewAccents}), 'בראשית ברא אלהים');
    expect(withoutMarks('אוֹר ׀ יוֹם', {MarkKind.hebrewAccents}), 'אוֹר יוֹם');
    expect(withoutMarks('\uFB2Aלום', {MarkKind.hebrewPoints}), 'שלום');
    expect(withoutMarks('על־פני', MarkKind.values.toSet()), 'על־פני');
  });

  test('Arabic vowel signs go, hamza and madda stay', () {
    expect(withoutMarks('الْقُرْآنُ', {MarkKind.arabicVowels}), 'القرآن');
    expect(withoutMarks('سُؤَالٌ', {MarkKind.arabicVowels}), 'سؤال');
    expect(withoutMarks('ا\u0654\u064E', {MarkKind.arabicVowels}), 'ا\u0654');
    expect(withoutMarks('رَيْبَ ۛ فِيهِ', {MarkKind.arabicRecitation}), 'رَيْبَ فِيهِ');
    expect(withoutMarks('بِهِۦ', {MarkKind.arabicRecitation}), 'بِهِ');
  });

  test('Greek marks by kind, composed or not', () {
    expect(withoutMarks('ἐν ἀρχῇ ἦν', {MarkKind.greekAccents}), 'ἐν ἀρχῃ ἠν');
    expect(withoutMarks('ἐν ἀρχῇ ἦν', {MarkKind.greekAccents, MarkKind.greekBreathings}), 'εν αρχῃ ην');
    expect(
      withoutMarks('ἐν ἀρχῇ ἦν', {MarkKind.greekAccents, MarkKind.greekBreathings, MarkKind.greekOther}),
      'εν αρχη ην',
    );
    expect(withoutMarks('α\u0313\u0301', {MarkKind.greekAccents}), 'α\u0313');
  });

  test('other scripts keep their accents', () {
    expect(withoutMarks('café, naïve, e\u0301, й', MarkKind.values.toSet()), 'café, naïve, e\u0301, й');
  });

  test('changes say what was where', () {
    expect(removalOf('בָּא', {MarkKind.hebrewPoints}), const [TextChange(1, 2, ''), TextChange(2, 3, '')]);
    expect(removalOf('ὁ', {MarkKind.greekBreathings}), const [TextChange(0, 1, 'ο')]);
  });

  test('a part of the text loses its marks without touching the rest', () {
    const hebrew = 'בְּרֵאשִׁית בָּרָא אֱלֹהִים';
    final midStart = hebrew.indexOf('בָּרָא');
    final midEnd = midStart + 'בָּרָא'.length;
    expect(
      applyChanges(hebrew, removalOf(hebrew, {MarkKind.hebrewPoints}, start: midStart, end: midEnd)),
      'בְּרֵאשִׁית ברא אֱלֹהִים',
    );
    // Starting right on a combining mark still knows the script of the preceding letter.
    expect(applyChanges('בָּא', removalOf('בָּא', {MarkKind.hebrewPoints}, start: 1, end: 3)), 'בא');
    // Paseq at start does not delete the space before start.
    const paseq = 'אוֹר ׀ יוֹם';
    final pIdx = paseq.indexOf('׀');
    expect(applyChanges(paseq, removalOf(paseq, {MarkKind.hebrewAccents}, start: pIdx)), 'אוֹר  יוֹם');
    // Partial Greek range.
    const greek = 'ἐν ἀρχῇ ἦν ὁ λόγος';
    expect(
      withoutMarks(greek, {MarkKind.greekAccents, MarkKind.greekBreathings}, start: 3, end: 7),
      'ἐν αρχῃ ἦν ὁ λόγος',
    );
  });
}

import 'package:crisp_diacritics/crisp_diacritics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PDF export has a face for every script of the keyboards', () async {
    await StudioFiles.installBundledAssets();
    for (final text in const [
      'בְּרֵאשִׁ֖ית בָּרָ֣א אֱלֹהִ֑ים',
      'ܒ݁ܪܺܫܺܝܬ݂ ܐܝܬܰܘܗ̱ܝ',
      'Ϩⲛ ⲧⲉϩⲟⲩⲉⲓⲧⲉ',
      'گچپژ ٹڈڑے ڭ',
      'ἐν ἀρχῇ ἦν ὁ λόγος',
      '⟦ὁ⟧ ⟨λόγος⟩ ⁝ ⸏ ⸀ἐν ⸂ἀρχῇ⸃',
    ]) {
      final fonts = StudioFiles.exportFontSetCovering([text]);
      final faces = [?fonts.primary, ...fonts.fallbacks];
      expect(
        text.runes.where(
          (rune) =>
              rune > 0x20 && !faces.any((face) => face.glyphIdFor(rune) != 0),
        ),
        isEmpty,
        reason: text,
      );
    }
  });

  test('every sign of the palettes can be drawn and exported', () {
    final signs = {
      for (final layout in KeyboardLayout.all)
        for (final group in paletteFor(layout.language))
          for (final sign in group.characters) sign.text,
    }.join();
    final fonts = StudioFiles.exportFontSetCovering([signs]);
    final faces = [?fonts.primary, ...fonts.fallbacks];
    expect(
      signs.runes
          .where((rune) => !Uax9Bidi.isInvisibleFormat(rune))
          .where((rune) => !faces.any((face) => face.glyphIdFor(rune) != 0))
          .map((rune) => 'U+${rune.toRadixString(16)}'),
      isEmpty,
    );
  });
}

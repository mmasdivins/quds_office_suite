import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_fonts.dart';
import 'package:quds_office_studio/studio_ribbon_preferences.dart';
import 'package:quds_office_studio/studio_settings.dart';
import 'package:quds_office_studio/suite_workspace.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(StudioFonts.register);

  testWidgets('End paints the caret after the words on the sample line', (
    tester,
  ) async {
    final preferences = StudioRibbonPreferences(persist: false);
    await tester.binding.setSurfaceSize(const Size(1440, 1000));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      preferences.dispose();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SuiteWorkspace(
          ribbonPreferences: preferences,
          settingsStore: StudioSettingsStore(
            backend: MemoryStudioSettingsBackend(),
          ),
        ),
      ),
    );
    await tester.pump();
    final word = tester.widget<QudsWordEditor>(find.byType(QudsWordEditor));
    final controller = word.controller;
    controller.proofing.enabled = false;
    final paragraphs = controller.document.paragraphs.toList();
    final index = paragraphs.indexWhere(
      (paragraph) =>
          paragraph.text.contains('The document surface, ribbon and'),
    );
    final paragraph = paragraphs[index];
    final end = paragraph.text.indexOf(' save path');
    final line = controller.laidOut.pages
        .expand((page) => page.lines)
        .firstWhere((line) => identical(line.sourceParagraph, paragraph));
    expect(CaretEngine.logicalSpan(line).max, end);

    controller.caret
      ..paragraphIndex = index
      ..logicalIndex = end - 3
      ..collapseSelection();
    controller.requestEditingFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(controller.caret.logicalIndex, end);

    final canvas = find.byType(WordCanvas).first;
    final color = tester.widget<WordCanvas>(canvas).config.theme.caret;
    final painted = color.withValues(alpha: (color.a * .78).clamp(.45, .9));
    final lastGlyph = line.glyphs.last;
    expect(
      canvas,
      paints..something((method, arguments) {
        if (method != #drawPath ||
            (arguments[1] as Paint).color.toARGB32() != painted.toARGB32()) {
          return false;
        }
        final rect = (arguments[0] as Path).getBounds();
        return (rect.left - lastGlyph.x - lastGlyph.advance).abs() < 1 &&
            rect.top < lastGlyph.y &&
            rect.bottom > lastGlyph.y;
      }),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}

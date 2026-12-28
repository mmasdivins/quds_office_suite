import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

// Run it with --enable-impeller too: Impeller, the default renderer on Windows,
// used to erase the whole underline of small text while Skia painted it.
void main() {
  setUpAll(OfficeHostFonts.ensureRegistered);

  const text = 'Hyperlink typography gypq';

  for (final points in [8, 11, 24]) {
    testWidgets('underlining a selection paints a line at $points pt', (
      tester,
    ) async {
      final controller = WordEditorController(
        document: WmlDocument.empty(text: text),
      );
      addTearDown(controller.dispose);

      Future<({int width, Uint8List rgba})> render() async {
        final key = UniqueKey();
        await tester.pumpWidget(
          MaterialApp(
            home: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 800,
                  height: 500,
                  child: QudsWordEditor(controller: controller),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(key),
        );
        return (await tester.runAsync(() async {
          final image = await boundary.toImage();
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          final result = (width: image.width, rgba: data!.buffer.asUint8List());
          image.dispose();
          return result;
        }))!;
      }

      controller.caret
        ..selectionAnchorParagraph = 0
        ..selectionAnchor = 0
        ..paragraphIndex = 0
        ..logicalIndex = text.length;
      controller.applyRunFormat((p) => p.fontSizeHalfPoints = points * 2);
      final before = await render();
      controller.applyRunFormat((p) => p.underline = WmlUnderline.single);
      final after = await render();

      // Longest row of pixels that underlining made darker.
      var longest = 0;
      for (var row = 0; row < after.rgba.length; row += after.width * 4) {
        var darker = 0;
        for (var i = row; i < row + after.width * 4; i += 4) {
          if (before.rgba[i] - after.rgba[i] > 40) darker++;
        }
        if (darker > longest) longest = darker;
      }
      final glyphs = controller.documentLaidOut.pages.first.lines.first.glyphs;
      final width = glyphs.last.x + glyphs.last.advance - glyphs.first.x;
      expect(longest, greaterThan(width * 0.8));
    });
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_pdf_gallery.dart';
import 'package:quds_office_studio/studio_pdf_gallery_dialog.dart';
import 'package:quds_office_studio/studio_ribbon_preferences.dart';
import 'package:quds_office_studio/studio_settings.dart';
import 'package:quds_office_studio/studio_strings.dart';
import 'package:quds_office_studio/studio_window.dart';
import 'package:quds_office_studio/suite_workspace.dart';

/// Choices of several are one menu, not rows of buttons.
void main() {
  testWidgets('the function guide lists one category', (tester) async {
    final previous = StudioWindow.supported;
    StudioWindow.supported = false;
    final preferences = StudioRibbonPreferences(persist: false);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 900);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      preferences.dispose();
      StudioWindow.supported = previous;
      tester.view.reset();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SuiteWorkspace(
          initialWorkbook: (name: 'Open.xlsx', workbook: SmlWorkbook()),
          ribbonPreferences: preferences,
          settingsStore: StudioSettingsStore(
            backend: MemoryStudioSettingsBackend(),
          ),
        ),
      ),
    );
    Future<void> frames() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
    }

    await frames();
    await tester.tap(
      find.byTooltip(const StudioStrings(StudioLanguage.en).spreadsheets).first,
    );
    await frames();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f3);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await frames();
    final categories = find.byKey(const ValueKey('studio-function-category'));
    expect(categories, findsOneWidget);
    int rows() => tester
        .widget<ListView>(
          find
              .descendant(
                of: find.byType(AlertDialog),
                matching: find.byWidgetPredicate(
                  (w) => w is ListView && w.semanticChildCount != null,
                ),
              )
              .first,
        )
        .semanticChildCount!;
    final all = rows();
    await tester.tap(categories);
    await frames();
    final items = find.byType(DropdownMenuItem<FormulaFnCategory?>);
    expect(items.evaluate().length, greaterThan(1));
    await tester.tap(items.last);
    await frames();
    expect(rows(), lessThan(all));
    expect(rows(), greaterThan(0));
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('the PDF gallery lists one group of templates', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PdfSampleGalleryDialog(arabic: false, accent: Colors.red),
        ),
      ),
    );
    await tester.pumpAndSettle();
    String title(String group) =>
        StudioPdfGallery.templateGroupTitle(group, false);
    final finance = StudioPdfGallery.all.firstWhere(
      (sample) =>
          sample.kind == StudioPdfSampleKind.templates &&
          sample.group == 'finance',
    );
    expect(find.text(finance.title(false)), findsNothing);
    await tester.tap(find.byKey(const ValueKey('studio-pdf-template-group')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(title('finance')).last);
    await tester.pumpAndSettle();
    expect(find.text(finance.title(false)), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}

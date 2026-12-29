import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_find_pane.dart';
import 'package:quds_office_studio/studio_strings.dart';

Future<void> _open(WidgetTester tester, OfficeController controller) async {
  tester.view
    ..physicalSize = const Size(360, 900)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: StudioFindPane(
          controller: controller,
          strings: const StudioStrings(StudioLanguage.en),
          accent: Colors.green,
          replaceMode: true,
          onReplaceMode: (_) {},
          onClose: () {},
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _type(WidgetTester tester, String query, String next) async {
  await tester.enterText(find.byType(TextField).first, query);
  await tester.pump(const Duration(milliseconds: 200));
  // The search is done before its replacement is typed.
  await tester.enterText(find.byType(TextField).last, next);
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _press(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(OutlinedButton, label));
  await tester.pump();
}

void main() {
  testWidgets('Replace takes what was typed after the search', (tester) async {
    final controller = WordEditorController(
      document: WmlDocument.empty(text: 'one two one two one'),
    );
    await _open(tester, controller);
    await _type(tester, 'one', 'a one');
    String text() => controller.document.paragraphs.first.text;

    await _press(tester, 'Replace');
    expect(text(), 'a one two one two one');
    // The new text has the word, too, and is passed over.
    expect(find.text('2 of 3'), findsOneWidget);
    await _press(tester, 'Next');
    await _press(tester, 'Replace');
    expect(text(), 'a one two one two a one');

    controller.undo();
    await _press(tester, 'Replace all');
    expect(find.text('3 replaced'), findsOneWidget);
  });

  testWidgets('formulas of a sheet are changed on request', (tester) async {
    final controller = SheetEditorController();
    final sheet = controller.sheet
      ..cellA1('A1').value = 2
      ..cellA1('B1').value = 5
      ..cellA1('C1').formula = 'A1*10';
    controller.recalculateWorkbook();
    await _open(tester, controller);
    await _type(tester, 'A1', 'B1');
    expect(find.text('No matches'), findsOneWidget);
    await tester.tap(find.text('More >>'));
    await tester.pump();
    await tester.tap(find.text('Look in formulas'));
    await tester.pump();
    expect(find.text('1 of 1'), findsOneWidget);
    await _press(tester, 'Replace all');
    expect(sheet.cellA1('C1').value, 50);
  });
}

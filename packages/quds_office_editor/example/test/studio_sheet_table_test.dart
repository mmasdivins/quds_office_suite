import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_sheet_dialogs.dart';
import 'package:quds_office_studio/studio_strings.dart';

Future<SheetEditorController> _open(
  WidgetTester tester, {
  StudioLanguage language = StudioLanguage.en,
}) async {
  final sheet = SmlWorksheet(name: 'Data', sheetId: 1);
  for (final (cell, value) in [
    ('A1', 'Item'),
    ('B1', 'Count'),
    ('A2', 'Pens'),
    ('B2', 10),
    ('A3', 'Bags'),
    ('B3', 5),
  ]) {
    sheet.cellA1(cell).value = value;
  }
  sheet.cellA1('D1').formula = '=SUM(Table1[Count])';
  final controller = SheetEditorController(
    workbook: SmlWorkbook(sheets: [sheet]),
  )..addTable();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showStudioSheetTable(
            context,
            controller: controller,
            language: language,
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return controller;
}

Finder _key(String name) => find.byKey(ValueKey('sheet-$name'));

void main() {
  testWidgets('name, colors and totals of a table are changed', (tester) async {
    final controller = await _open(tester);
    final table = controller.activeTable!;
    await tester.enterText(_key('table-name'), 'my table');
    await tester.tap(_key('dialog-apply'));
    await tester.pump();
    expect(find.textContaining('begins with a letter'), findsOneWidget);
    await tester.enterText(_key('table-name'), 'Items');
    await tester.tap(_key('table-style-TableStyleMedium10'));
    await tester.tap(_key('table-totals'));
    await tester.tap(_key('table-rows'));
    await tester.pump();
    await tester.tap(_key('dialog-apply'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(table.name, 'Items');
    expect(table.styleName, 'TableStyleMedium10');
    expect(table.bandedRows, isFalse);
    expect(table.range.end.a1, 'B4');
    expect(controller.sheet.cellA1('A4').value, 'Total');
    expect(controller.sheet.cellA1('B4').value, 15);
    expect(controller.sheet.cellA1('D1').formula, '=SUM(Items[Count])');
  });

  testWidgets('a table without room keeps the dialog open', (tester) async {
    final controller = await _open(tester, language: StudioLanguage.de);
    controller.sheet.cellA1('A4').value = 'Notiz';
    await tester.tap(_key('table-totals'));
    await tester.pump();
    await tester.tap(_key('dialog-apply'));
    await tester.pump();
    expect(
      find.text('Die Zeile unter der Tabelle ist nicht leer.'),
      findsOneWidget,
    );
    await tester.tap(_key('table-remove'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(controller.sheet.tables, isEmpty);
    expect(controller.sheet.cellA1('D1').value, 15);
    controller.undo();
    expect(controller.sheet.tables, hasLength(1));
  });
}

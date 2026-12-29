import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_sheet_tabs.dart';
import 'package:quds_office_studio/studio_strings.dart';

Future<SheetEditorController> _open(
  WidgetTester tester, {
  bool locked = false,
  StudioLanguage language = StudioLanguage.en,
}) async {
  final controller = SheetEditorController(
    workbook: SmlWorkbook(
      sheets: [
        for (final (index, name) in ['One', 'Two', 'Old', 'Three'].indexed)
          SmlWorksheet(name: name, sheetId: index + 1, hidden: name == 'Old'),
      ],
    )..locksStructure = locked,
  );
  controller.workbook.sheets[1].cellA1('A1').formula = 'One!A1+1';
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => StudioSheetTabs(
              controller: controller,
              strings: StudioStrings(language),
              accent: Colors.green,
              foreground: Colors.black,
              dark: false,
              enabled: true,
              run: (operation) => operation(),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return controller;
}

List<String> _names(SheetEditorController controller) => [
  for (final sheet in controller.workbook.sheets) sheet.name,
];

Future<void> _choose(WidgetTester tester, String tab, String item) async {
  await tester.longPress(find.text(tab));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('sheets are shown, added, copied and deleted', (tester) async {
    final controller = await _open(tester);
    expect(find.text('Old'), findsNothing);
    await tester.tap(find.text('Three'));
    await tester.pump();
    expect(controller.activeSheetIndex, 3);
    await tester.tap(find.text('One'));
    await tester.pump();
    await tester.tap(find.byTooltip('New sheet'));
    await tester.pumpAndSettle();
    expect(_names(controller), ['One', 'Sheet5', 'Two', 'Old', 'Three']);
    expect(controller.sheet.name, 'Sheet5');
    await _choose(tester, 'Two', 'Duplicate');
    expect(_names(controller)[3], 'Two (2)');
    expect(controller.sheet.cellA1('A1').value, 1);
    await _choose(tester, 'One', 'Delete');
    expect(controller.sheet.name, 'Two (2)');
    expect(controller.sheet.cellA1('A1').formula, '#REF!+1');
    for (var i = 0; i < 3; i++) {
      controller.undo();
    }
    await tester.pumpAndSettle();
    expect(_names(controller), ['One', 'Two', 'Old', 'Three']);
    expect(controller.sheet.name, 'One');
    expect(find.text('Sheet5'), findsNothing);
  });

  testWidgets('a double click renames, if the name is free', (tester) async {
    final controller = await _open(tester);
    await tester.tap(find.text('One'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('One'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'two');
    await tester.tap(find.text('Rename'));
    await tester.pump();
    expect(find.text('Another sheet has this name.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'a/b');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.textContaining('1 to 31'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'First sheet');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('First sheet'), findsOneWidget);
    expect(
      controller.workbook.sheets[1].cellA1('A1').formula,
      "'First sheet'!A1+1",
    );
    controller.undo();
    await tester.pump();
    expect(find.text('One'), findsOneWidget);
  });

  testWidgets('sheets are moved, hidden, shown and colored', (tester) async {
    final controller = await _open(tester);
    // Passes over the hidden one.
    await _choose(tester, 'Two', 'Move back');
    expect(_names(controller), ['One', 'Old', 'Three', 'Two']);
    await _choose(tester, 'Two', 'Hide');
    expect(find.text('Two'), findsNothing);
    expect(controller.sheet.name, 'Three');
    await _choose(tester, 'Three', 'Show hidden…');
    await tester.tap(find.text('Old'));
    await tester.pumpAndSettle();
    expect(controller.sheet.name, 'Old');
    await _choose(tester, 'Old', 'Tab color…');
    await tester.tap(find.bySemanticsLabel('0070C0'));
    await tester.pumpAndSettle();
    expect(controller.sheet.tabColorRgb, '0070C0');
    controller.undo();
    expect(controller.sheet.tabColorRgb, isNull);
  });

  testWidgets('a mouse drags sheets to another place', (tester) async {
    final controller = await _open(tester);
    final start = tester.getCenter(find.text('One'));
    final mouse = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    final target = tester.getCenter(find.text('Three'));
    for (var step = 1; step <= 10; step++) {
      await mouse.moveTo(Offset.lerp(start, target, step / 10)!);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await mouse.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 300));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(_names(controller), ['Two', 'Old', 'Three', 'One']);
    controller.undo();
    expect(_names(controller), ['One', 'Two', 'Old', 'Three']);
  });

  testWidgets('a file can forbid all of that', (tester) async {
    final controller = await _open(tester, locked: true);
    expect(find.byTooltip('New sheet'), findsNothing);
    await tester.longPress(find.text('Two'));
    await tester.pumpAndSettle();
    expect(find.text('Delete'), findsNothing);
    controller.deleteSheet(0);
    expect(_names(controller), hasLength(4));
    expect(
      studioSheetProblem(StudioLanguage.de, controller.lastValidationError!),
      'Die Blätter dieser Datei sind geschützt.',
    );
  });

  testWidgets('new sheets have a German name in German', (tester) async {
    final controller = await _open(tester, language: StudioLanguage.de);
    await tester.tap(find.byTooltip('Neues Blatt'));
    await tester.pump();
    expect(controller.sheet.name, 'Tabelle5');
  });
}

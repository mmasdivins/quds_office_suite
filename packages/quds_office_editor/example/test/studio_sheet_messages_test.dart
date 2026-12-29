import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_ribbon_preferences.dart';
import 'package:quds_office_studio/studio_strings.dart';
import 'package:quds_office_studio/suite_workspace.dart';

Future<SheetEditorController> _studio(
  WidgetTester tester,
  SmlWorkbook workbook,
) async {
  await tester.binding.setSurfaceSize(const Size(1500, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final preferences = StudioRibbonPreferences(persist: false);
  addTearDown(preferences.dispose);
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  await tester.pumpWidget(
    MaterialApp(
      home: SuiteWorkspace(
        initialWorkbook: (name: 'Open.xlsx', workbook: workbook),
        ribbonPreferences: preferences,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(
    find.byTooltip(const StudioStrings(StudioLanguage.en).spreadsheets).first,
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  return tester
      .widget<QudsSheetEditor>(find.byType(QudsSheetEditor))
      .controller;
}

void main() {
  testWidgets('refused input is explained', (tester) async {
    final book = SmlWorkbook();
    book.firstSheet.cellA1('A1').value = 'fixed';
    book.firstSheet.cellA1('A2').value = 'open';
    book.firstSheet.cellA1('A2').locked = false;
    book.firstSheet.protection = SmlSheetProtection();
    book.firstSheet.validations.addAll([
      SmlDataValidation(
        range: SmlRange.parse('A2'),
        kind: SmlValidationKind.list,
        formula1: 'open,closed',
        error: 'Only open or closed!',
      ),
      SmlDataValidation(
        range: SmlRange.parse('B2'),
        kind: SmlValidationKind.whole,
        formula1: '1',
        formula2: '9',
        error: 'Rather a small number.',
        errorStyle: 'warning',
      ),
    ]);
    book.firstSheet.cellA1('B2').locked = false;
    final controller = await _studio(tester, book);

    controller.beginCellEdit(initial: 'x', replace: true);
    await tester.pump();
    expect(find.text('The sheet is protected.'), findsOneWidget);

    controller.moveSelectionTo(SmlCellRef.parse('A2'));
    controller.beginCellEdit(initial: 'maybe', replace: true);
    controller.commitCellEdit();
    await tester.pumpAndSettle();
    expect(find.text('Only open or closed!'), findsOneWidget);
    expect(find.text('The sheet is protected.'), findsNothing);
    expect(controller.sheet.cellA1('A2').value, 'open');

    // A warning does not keep the value out.
    controller.moveSelectionTo(SmlCellRef.parse('B2'));
    controller.beginCellEdit(initial: '20', replace: true);
    controller.commitCellEdit();
    await tester.pumpAndSettle();
    expect(find.text('Rather a small number.'), findsOneWidget);
    expect(controller.sheet.cellA1('B2').value, 20);
  });

  testWidgets('the status bar sums up the selected cells', (tester) async {
    final book = SmlWorkbook();
    for (final (row, value) in [2, 4, 'x', 6].indexed) {
      book.firstSheet.cell(SmlCellRef(0, row)).value = value;
    }
    final controller = await _studio(tester, book);
    expect(find.textContaining('Sum: '), findsNothing);
    controller.selection
      ..selectCell(const SmlCellRef(0, 0))
      ..extendTo(const SmlCellRef(0, 3));
    controller.refresh();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Sum: 12 · Average: 4 · Count: 4'),
      findsOneWidget,
    );
    controller.sheet.hiddenRows.add(3);
    controller.selection.extendTo(const SmlCellRef(0, 9));
    controller.refresh();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Sum: 6 · Average: 3 · Count: 3'),
      findsOneWidget,
    );
  });

  test('every reason that a sheet gives is translated', () {
    for (final message in [
      SheetEditorController.protectedMessage,
      SheetEditorController.invalidMessage,
      SheetEditorController.occupiedMessage,
      'Incorrect password.',
      for (final problem in SmlStructureProblem.values)
        '${SmlStructureError(problem).message}',
    ]) {
      for (final language in [StudioLanguage.de, StudioLanguage.ar]) {
        expect(studioSheetProblem(language, message), isNot(message));
      }
    }
    expect(studioSheetProblem(StudioLanguage.de, 'My rule'), 'My rule');
  });
}

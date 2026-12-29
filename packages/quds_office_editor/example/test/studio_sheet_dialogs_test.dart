import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_sheet_dialogs.dart';
import 'package:quds_office_studio/studio_strings.dart';

SheetEditorController _controller([Map<String, Object?> cells = const {}]) {
  final book = SmlWorkbook()..formulaLocale = 'de';
  for (final MapEntry(:key, :value) in cells.entries) {
    final cell = book.firstSheet.cellA1(key);
    value is String && value.startsWith('=')
        ? cell.formula = value
        : cell.value = value;
  }
  FormulaEvaluator.recalculate(book);
  final controller = SheetEditorController(workbook: book);
  addTearDown(controller.dispose);
  return controller;
}

void _select(SheetEditorController controller, String range) {
  final area = SmlRange.parse(range);
  controller.selection
    ..selectCell(area.start)
    ..extendTo(area.end);
}

Future<void> _open(
  WidgetTester tester,
  Future<void> Function(BuildContext context) show, {
  bool rtl = false,
}) async {
  // A phone: everything has to be within reach there.
  tester.view
    ..physicalSize = const Size(390, 780)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () => show(context),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _choose(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

Future<void> _apply(WidgetTester tester) async {
  await tester.tap(_key('sheet-dialog-apply'));
  await tester.pumpAndSettle();
}

void main() {
  Future<void> rules(WidgetTester tester, SheetEditorController c) => _open(
    tester,
    (context) => showStudioSheetValidation(
      context,
      controller: c,
      language: StudioLanguage.de,
    ),
  );

  testWidgets('a list of allowed values is made, edited and removed', (
    tester,
  ) async {
    final c = _controller();
    _select(c, 'B2:B9');
    await rules(tester, c);
    expect(_key('sheet-validation-remove'), findsNothing);
    await _apply(tester);
    expect(find.text('Geben Sie mindestens einen Wert ein.'), findsOneWidget);
    await tester.enterText(_key('sheet-validation-items'), 'offen\n\n fertig ');
    await tester.enterText(_key('sheet-validation-error'), 'Nur diese!');
    await _apply(tester);
    final rule = c.sheet.validations.single;
    expect(rule.formula1, 'offen,fertig');
    expect(rule.range.end.a1, 'B9');
    expect(rule.error, 'Nur diese!');
    expect(rule.onlyWarns, isFalse);
    expect(c.validationItems(SmlCellRef.parse('B5')), ['offen', 'fertig']);

    // One of the cells gets another list.
    c.moveSelectionTo(SmlCellRef.parse('B4'));
    await rules(tester, c);
    expect(find.text('offen\nfertig'), findsOneWidget);
    await tester.enterText(_key('sheet-validation-items'), 'a, b\nc');
    await _apply(tester);
    expect(find.textContaining('keine Kommas'), findsOneWidget);
    await tester.enterText(
      _key('sheet-validation-items'),
      List.filled(60, 'fünf5').join('\n'),
    );
    await _apply(tester);
    expect(find.textContaining('255 Zeichen'), findsOneWidget);
    await tester.enterText(_key('sheet-validation-items'), r'=$H$1:$H$9');
    await _apply(tester);
    expect(c.validationAt(SmlCellRef.parse('B4'))!.formula1, r'=$H$1:$H$9');
    expect(c.validationAt(SmlCellRef.parse('B5'))!.formula1, 'offen,fertig');

    await rules(tester, c);
    await tester.tap(_key('sheet-validation-remove'));
    await tester.pumpAndSettle();
    expect(c.validationAt(SmlCellRef.parse('B4')), isNull);
    expect(c.validationAt(SmlCellRef.parse('B3')), isNotNull);
  });

  testWidgets('limits are read as written in German', (tester) async {
    final c = _controller();
    c.moveSelectionTo(SmlCellRef.parse('A1'));
    await rules(tester, c);
    await _choose(tester, 'sheet-validation-kind', 'Datumswerte');
    await tester.enterText(_key('sheet-validation-first'), '31.12.2026');
    await tester.enterText(_key('sheet-validation-second'), 'morgen');
    await _apply(tester);
    expect(find.textContaining('Geben Sie ein Datum'), findsOneWidget);
    await tester.enterText(_key('sheet-validation-second'), '1.1.2026');
    await _apply(tester);
    expect(find.textContaining('weniger als die untere'), findsOneWidget);
    await _choose(tester, 'sheet-validation-operator', 'höchstens');
    expect(_key('sheet-validation-second'), findsNothing);
    await _choose(tester, 'sheet-validation-style', 'Mit Warnung annehmen');
    await _apply(tester);
    final rule = c.sheet.validations.single;
    expect(rule.formula1, '46387');
    expect(rule.formula2, isEmpty);
    expect(rule.operator, SmlValidationOperator.lessThanOrEqual);
    expect(rule.errorStyle, 'warning');

    // A file does not say so, but Excel would show no message otherwise.
    expect(rule.showErrorMessage, isTrue);
    await rules(tester, c);
    await _choose(tester, 'sheet-validation-kind', 'Was eine Formel zulässt');
    await tester.enterText(_key('sheet-validation-first'), 'A1>(');
    await _apply(tester);
    expect(find.text('Diese Formel ist nicht lesbar.'), findsOneWidget);
    await tester.enterText(_key('sheet-validation-first'), 'A1>B1');
    await _apply(tester);
    expect(c.sheet.validations.single.formula1, 'A1>B1');

    // Any value and no note: no rule is left.
    await rules(tester, c);
    await _choose(tester, 'sheet-validation-kind', 'Jeden Wert');
    await _apply(tester);
    expect(c.sheet.validations, isEmpty);
  });

  testWidgets('a sheet gets a password and loses it again', (tester) async {
    final c = _controller();
    Future<void> open() => _open(
      tester,
      (context) => showStudioSheetProtection(
        context,
        controller: c,
        language: StudioLanguage.en,
      ),
    );
    // Hashing happens in another isolate, in real time.
    Future<void> submit(bool Function() done) async {
      await tester.tap(_key('sheet-dialog-apply'));
      await tester.runAsync(() async {
        for (var i = 0; i < 400 && !done(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
    }

    await open();
    await tester.enterText(_key('sheet-password'), 'secret');
    await _apply(tester);
    expect(find.text('The passwords are not the same.'), findsOneWidget);
    await tester.enterText(_key('sheet-password-again'), 'secret');
    await submit(() => c.sheet.protection?.enabled ?? false);
    expect(c.sheet.protection!.needsPassword, isTrue);
    expect(find.byType(AlertDialog), findsNothing);

    await open();
    await tester.enterText(_key('sheet-password'), 'Secret');
    await submit(() => find.text('Incorrect password.').evaluate().isNotEmpty);
    expect(c.sheet.protection!.enabled, isTrue);
    await tester.enterText(_key('sheet-password'), 'secret');
    await submit(() => !c.sheet.protection!.enabled);
    expect(c.sheet.protection!.enabled, isFalse);

    // Without a password there is nothing to ask.
    c.protectSheet();
    await open();
    expect(find.byType(AlertDialog), findsNothing);
    expect(c.sheet.protection!.enabled, isFalse);
  });

  testWidgets('a goal is sought, or the cells stay as they are', (
    tester,
  ) async {
    final c = _controller({'A1': 10, 'B1': '=A1*A1'});
    _select(c, 'A1:B1');
    await _open(
      tester,
      (context) => showStudioGoalSeek(
        context,
        controller: c,
        language: StudioLanguage.de,
      ),
    );
    // The formula and the value that it needs were found among the selected.
    expect(find.text('B1'), findsOneWidget);
    expect(find.text('A1'), findsOneWidget);
    await _apply(tester);
    expect(find.text('Geben Sie eine Zahl ein.'), findsOneWidget);
    await tester.enterText(_key('sheet-goal-value'), '-1');
    await _apply(tester);
    expect(find.textContaining('kein Wert für A1'), findsOneWidget);
    expect(c.sheet.cellA1('A1').value, 10);
    await tester.enterText(_key('sheet-goal-changing'), 'B1');
    await _apply(tester);
    expect(find.textContaining('verloren ginge'), findsOneWidget);
    await tester.enterText(_key('sheet-goal-changing'), 'a1');
    await tester.enterText(_key('sheet-goal-value'), '2,25');
    await _apply(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(c.sheet.cellA1('A1').asNumber, closeTo(1.5, 1e-5));
  });

  testWidgets('a table is shown before it is read', (tester) async {
    final c = _controller();
    c.moveSelectionTo(SmlCellRef.parse('B2'));
    Future<void> open(List<int> bytes, StudioLanguage language) => _open(
      tester,
      (context) => showStudioCsvImport(
        context,
        controller: c,
        language: language,
        bytes: Uint8List.fromList(bytes),
        name: 'Liste.csv',
      ),
    );
    // As German Excel saves it: semicolons, and not in Unicode.
    await open([
      ...'Stra'.codeUnits,
      0xDF,
      ...'e;Preis\r\nA;1,50'.codeUnits,
    ], StudioLanguage.de);
    expect(find.text('Straße'), findsOneWidget);
    expect(find.textContaining('2 Zeilen ab B2'), findsOneWidget);
    await _apply(tester);
    expect(c.sheet.cellA1('B2').value, 'Straße');
    expect(c.sheet.cellA1('C3').value, 1.5);

    // Arabic in the encoding of Windows.
    await open([
      0xE3,
      0xD1,
      0xCD,
      0xC8,
      0xC7,
      ...','.codeUnits,
      0x31,
    ], StudioLanguage.ar);
    expect(find.text('مرحبا'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();

    await open(utf8.encode('שלום,007'), StudioLanguage.en);
    await tester.tap(_key('sheet-csv-typed'));
    await tester.pump();
    await _apply(tester);
    expect(c.sheet.cellA1('B2').value, 'שלום');
    expect(c.sheet.cellA1('C2').value, '007');

    await open(utf8.encode('a,"b'), StudioLanguage.en);
    expect(find.textContaining('not closed'), findsOneWidget);
  });

  testWidgets('a summary stands beside its table', (tester) async {
    final c = _controller({
      'A1': 'Ort',
      'B1': 'Betrag',
      'A2': 'Wien',
      'B2': 2,
      'A3': 'Bern',
      'B3': 3,
      'A4': 'Wien',
      'B4': 5,
      'D2': 'belegt',
    });
    _select(c, 'A1:B4');
    await _open(
      tester,
      (context) => showStudioSheetSummary(
        context,
        controller: c,
        language: StudioLanguage.de,
      ),
    );
    await _apply(tester);
    Object? at(String cell) => c.sheet.cellA1(cell).value;
    expect(at('A1'), 'Ort');
    expect(at('D2'), 'belegt');
    expect(
      [at('E1'), at('F1'), at('E2'), at('F2'), at('E3'), at('F3')],
      ['Ort', 'Summe von Betrag', 'Bern', 3, 'Wien', 7],
    );
    expect([at('E4'), at('F4')], ['Gesamtergebnis', 10]);

    // Within the pivot table, the dialog changes it.
    await _open(
      tester,
      (context) => showStudioSheetSummary(
        context,
        controller: c,
        language: StudioLanguage.de,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('sheet-summary-function')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Größter Wert').last);
    await tester.pumpAndSettle();
    await _apply(tester);
    expect([at('F1'), at('F3')], ['Größter Wert: Betrag', 5]);
    c.undo();
    expect(at('F3'), 7);
    c.undo();
    expect(at('F1'), isNull);

    c.moveSelectionTo(SmlCellRef.parse('H9'));
    await _open(
      tester,
      (context) => showStudioSheetSummary(
        context,
        controller: c,
        language: StudioLanguage.de,
      ),
    );
    expect(find.textContaining('Markieren Sie zuerst'), findsOneWidget);
  });
}

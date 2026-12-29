import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/main.dart';
import 'package:quds_office_studio/studio_chrome.dart';
import 'package:quds_office_studio/studio_find_pane.dart';
import 'package:quds_office_studio/studio_strings.dart';
import 'package:quds_office_studio/studio_print_dialog.dart';

const _error = 'Correct the current cell before continuing.';

SheetEditorController _controller() {
  final controller = SheetEditorController(
    workbook: SmlWorkbook(
      sheets: [
        SmlWorksheet(name: 'Budget', sheetId: 1)
          ..cellA1('A1').value = 5
          ..cellA1('B2').value = 'Needle first',
        SmlWorksheet(name: 'Summary', sheetId: 2)
          ..cellA1('B2').value = 'Needle second',
      ],
    ),
    config: const OfficeSurfaceConfig(autofocus: false),
  );
  addTearDown(controller.dispose);
  return controller;
}

void _type(SheetEditorController controller, String text) {
  controller.cellEditor.bridge.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    ),
  );
}

void _rejectDraft(SheetEditorController controller) {
  controller.selection.selectCell(const SmlCellRef(0, 0));
  controller.sheet.cellA1('A1')
    ..formula = null
    ..value = 5
    ..type = SmlCellType.number;
  controller.sheet.validations.add(
    SmlDataValidation(
      range: SmlRange.parse('A1'),
      kind: SmlValidationKind.whole,
      formula1: '1',
      formula2: '10',
    ),
  );
  controller.beginCellEdit();
  _type(controller, 'invalid');
}

Future<void> _pane(
  WidgetTester tester,
  SheetEditorController controller,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: StudioFindPane(
          controller: controller,
          strings: const StudioStrings(StudioLanguage.en),
          accent: Colors.green,
          replaceMode: false,
          onReplaceMode: (_) {},
          onClose: () {},
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<SheetEditorController> _studio(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1440, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(const QudsOfficeStudioApp());
  await tester.pump();
  // Worksheet navigation does not exercise the background Word proofreader.
  // Keep its asynchronous provider timeouts out of these focused UI tests.
  final word = tester.widget<QudsWordEditor>(find.byType(QudsWordEditor));
  word.controller.proofing.enabled = false;
  word.controller.proofing.configure(OfficeProofingService(providers: []));
  expect(find.byTooltip('Language'), findsOneWidget);
  await tester.pump();
  await tester.tap(find.byTooltip('Spreadsheets').first);
  await tester.pump();
  final editor = tester.widget<QudsSheetEditor>(find.byType(QudsSheetEditor));
  // Embedded input rejects synthetic updates until its editor owns focus.
  editor.focusNode!.requestFocus();
  await tester.pump();
  expect(editor.focusNode!.hasPrimaryFocus, isTrue);
  return editor.controller;
}

void main() {
  group('the font ribbon', () {
    const extraFamily = 'A Demo Typeface';
    const nativeFamily = 'American Typewriter';

    setUpAll(() async {
      final font = await rootBundle.load(
        'packages/quds_office_editor/fonts/LiberationMono-Regular.ttf',
      );
      await OfficeHostFonts.registerFamily(
        family: extraFamily,
        faces: [font],
        aliases: ['Demo Typeface Alias'],
      );
      OfficeHostFonts.addPlatformFamilies([nativeFamily]);
    });

    testWidgets('offers registered faces in Documents and Spreadsheets', (
      tester,
    ) async {
      final sheet = await _studio(tester);
      final combo = find.byWidgetPredicate(
        (widget) =>
            widget is StudioCombo<String> &&
            widget.items.contains('Liberation Mono'),
      );
      final sheetFonts = tester.widget<StudioCombo<String>>(combo);
      expect(sheetFonts.items, containsAll([extraFamily, nativeFamily]));
      expect(sheetFonts.items, isNot(contains('Demo Typeface Alias')));
      await tester.tap(combo);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final search = find.widgetWithText(TextField, 'Search fonts');
      await tester.enterText(search, 'unavailable typeface');
      await tester.pump();
      expect(find.text('No matching fonts'), findsOneWidget);
      await tester.enterText(search, 'typewriter');
      await tester.pump();
      expect(find.text(extraFamily), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(sheet.sheet.cell(sheet.activeCell).fontFamily, nativeFamily);
      expect(
        PaintRunText.familyFor(text: 'Example', runFamily: nativeFamily),
        nativeFamily,
      );

      await tester.tap(find.byTooltip('Documents').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final wordFonts = tester.widget<StudioCombo<String>>(combo);
      expect(
        wordFonts.items,
        containsAll(['Aptos', extraFamily, nativeFamily]),
      );
      await tester.tap(combo);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text(extraFamily));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final word = tester.widget<QudsWordEditor>(find.byType(QudsWordEditor));
      expect(word.controller.activeRunProps.asciiFont, extraFamily);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets('Cmd+W closes only the active file after the save guard', (
    tester,
  ) async {
    final controller = await _studio(tester);
    final cell = controller.activeCell;
    controller.beginCellEdit();
    _type(controller, 'test draft');

    Future<void> closeWithKeyboard() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    final closed = find.byKey(const ValueKey<String>('studio-closed-file'));
    await closeWithKeyboard();
    expect(find.text('Save changes?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.sheet.cell(cell).asString, 'test draft');
    expect(closed, findsNothing);

    await closeWithKeyboard();
    await tester.tap(find.text('Don’t Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(closed, findsOneWidget);
    expect(find.byType(QudsSheetEditor), findsNothing);

    await tester.tap(find.byTooltip('Documents').first);
    await tester.pump();
    expect(find.byType(QudsWordEditor), findsOneWidget);
    await tester.tap(find.byTooltip('Spreadsheets').first);
    await tester.pump();
    expect(closed, findsOneWidget);

    await tester.tap(find.descendant(of: closed, matching: find.text('New')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(QudsSheetEditor), findsOneWidget);
    expect(controller.sheet.cell(cell).asString, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets(
    'Option+Enter inserts a literal cell break and Enter navigates without editing',
    (tester) async {
      final controller = await _studio(tester);
      final cell = const SmlCellRef(1, 5);
      controller.moveSelectionTo(cell);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(controller.activeCell.a1, 'B7');
      expect(controller.cellEditor.editing, isFalse);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(controller.activeCell.a1, cell.a1);

      controller.beginCellEdit(initial: 'First');
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      expect(controller.formulaBarText, 'First\n');
      _type(controller, 'First\nSecond');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(controller.sheet.cell(cell).asString, 'First\nSecond');
      expect(controller.activeCell.a1, 'B7');
      final xlsx = SheetSerializer().writeBytes(controller.workbook);
      final opened = SheetDeserializer().readBytes(xlsx);
      expect(opened.firstSheet.cell(cell).asString, 'First\nSecond');
      expect(
        opened.styles!.wrapAt(opened.firstSheet.cell(cell).styleIndex),
        isTrue,
      );

      final bar = find.byKey(const ValueKey<String>('sheet-formula-input'));
      await tester.tap(bar);
      await tester.pump();
      tester.testTextInput.enterText('One');
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      expect(controller.formulaBarText, 'One\n');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(controller.sheet.cell(SmlCellRef(1, 6)).asString, 'One\n');

      if (controller.workbook.sheets.length < 2) {
        controller.workbook.sheets.add(
          SmlWorksheet(name: 'Second', sheetId: 2),
        );
      }
      controller.setActiveSheet(0);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(controller.activeSheetIndex, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'print and export shortcuts show preview before sending the selected layout',
    (tester) async {
      const channel = MethodChannel('net.nfet.printing');
      const codec = StandardMethodCodec();
      var requests = 0;
      PdfFile? printed;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'printPdf') return null;
        requests++;
        final args = Map<Object?, Object?>.from(call.arguments as Map);
        await messenger.handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(MethodCall('onLayout', args)),
          (reply) {
            final pdf = codec.decodeEnvelope(reply!) as Uint8List;
            printed = PdfFile.open(pdf);
          },
        );
        await messenger.handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(
            MethodCall('onCompleted', {'job': args['job'], 'completed': false}),
          ),
          (_) {},
        );
        return 1;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _studio(tester);
      final menus = tester.widget<PlatformMenuBar>(
        find.byType(PlatformMenuBar),
      );
      final file = menus.menus.whereType<PlatformMenu>().firstWhere(
        (menu) => menu.label == 'File',
      );
      final items = file.menus.whereType<PlatformMenuItemGroup>().expand(
        (group) => group.members.whereType<PlatformMenuItem>(),
      );
      final print = items.firstWhere((item) => item.label == 'Print…');
      final export = items.firstWhere((item) => item.label == 'Export PDF…');
      expect((print.shortcut as SingleActivator).shift, isFalse);
      expect((export.shortcut as SingleActivator).shift, isTrue);
      expect(
        (export.shortcut as SingleActivator).trigger,
        LogicalKeyboardKey.keyP,
      );
      Future<void> waitForPreview(bool Function() ready) async {
        await tester.runAsync(() async {
          final deadline = DateTime.now().add(const Duration(seconds: 60));
          while (!ready() && DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
            await tester.pump();
          }
          expect(ready(), isTrue);
        });
      }

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(StudioPrintDialog), findsOneWidget);
      expect(requests, 0);
      final orientation = find.descendant(
        of: find.ancestor(
          of: find.text('Orientation'),
          matching: find.byType(InputDecorator),
        ),
        matching: find.byWidgetPredicate(
          (widget) => widget is DropdownButton<(bool?,)>,
        ),
      );
      await tester.tap(orientation);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Landscape').last);
      await tester.pump();
      final preview = find.byType(PdfPageThumb);
      await waitForPreview(() {
        final widget = tester.widgetList<PdfPageThumb>(preview).firstOrNull;
        return widget != null &&
            widget.list.page.width > widget.list.page.height;
      });
      final expected = tester.widget<PdfPageThumb>(preview).list.page;
      expect(requests, 0);
      await tester.tap(find.widgetWithText(FilledButton, 'Print'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(requests, 1);
      expect(printed!.pageAt(0).width, expected.width);
      expect(printed!.pageAt(0).height, expected.height);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.widgetWithText(FilledButton, 'Export PDF'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(requests, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets('the spreadsheet fx bar edits the active cell as a text field', (
    tester,
  ) async {
    final controller = await _studio(tester);
    final bar = find.byKey(const ValueKey<String>('sheet-formula-input'));
    expect(bar, findsOneWidget);
    expect(find.text('fx'), findsOneWidget);
    final cell = controller.activeCell;

    await tester.tap(bar);
    await tester.pump();
    final field = tester.widget<EditableText>(bar);
    expect(field.focusNode.hasPrimaryFocus, isTrue);
    tester.testTextInput.enterText('42');
    await tester.pump();
    expect(controller.formulaBarText, '42');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(controller.sheet.cell(cell).asString, '42');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'find pane retains a rejected first search and shows correction',
    (tester) async {
      final controller = _controller();
      await _pane(tester, controller);
      _rejectDraft(controller);
      await tester.enterText(find.byType(TextField).first, 'Needle');
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.text(_error), findsOneWidget);
      expect(controller.findSession.hits, isEmpty);
      expect(controller.findSession.index, -1);
      expect(controller.activeSheetIndex, 0);
      expect(controller.formulaBarText, 'invalid');
      controller.cancelCellEdit();
      await tester.pump();
      expect(find.text(_error), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('result click changes its cursor only after draft acceptance', (
    tester,
  ) async {
    final controller = _controller();
    controller.find(const OfficeFindOptions(query: 'Needle'));
    await _pane(tester, controller);
    _rejectDraft(controller);
    final revision = controller.contentRevision;
    await tester.tap(find.text('Summary!B2'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text(_error), findsOneWidget);
    expect(controller.findSession.index, 0);
    expect(controller.activeSheetIndex, 0);
    expect(controller.selection.focus.a1, 'A1');
    expect(controller.formulaBarText, 'invalid');
    expect(controller.contentRevision, revision);
    _type(controller, '8');
    await tester.tap(find.text('Summary!B2'));
    await tester.pump();
    expect(controller.activeSheetIndex, 1);
    expect(controller.selection.focus.a1, 'B2');
    expect(controller.findSession.index, 1);
    expect(controller.workbook.firstSheet.cellA1('A1').value, 8);
    expect(find.text(_error), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final action in ['Next', 'Previous', 'F3']) {
    testWidgets('find pane $action handles rejected navigation', (
      tester,
    ) async {
      final controller = _controller();
      controller.find(const OfficeFindOptions(query: 'Needle'));
      await _pane(tester, controller);
      _rejectDraft(controller);
      if (action == 'F3') {
        await tester.sendKeyEvent(LogicalKeyboardKey.f3);
      } else {
        await tester.tap(find.text(action));
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text(_error), findsOneWidget);
      expect(controller.findSession.index, 0);
      expect(controller.activeSheetIndex, 0);
      expect(controller.cellEditor.editing, isTrue);
      expect(controller.formulaBarText, 'invalid');
      if (action == 'Next') {
        await tester.enterText(find.byType(TextField).first, 'second');
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(find.text('More >>'));
        await tester.pump();
        await tester.tap(find.text('Match case'));
        await tester.pump();
        expect(controller.findSession.options!.query, 'Needle');
        expect(controller.findSession.options!.matchCase, isFalse);
        _type(controller, '8');
        await tester.tap(find.text('Next'));
        await tester.pump();
        expect(controller.findSession.options!.query, 'second');
        expect(controller.findSession.options!.matchCase, isTrue);
        expect(controller.findSession.hits, hasLength(1));
        expect(controller.findSession.index, 0);
        expect(controller.activeSheetIndex, 1);
        expect(find.text(_error), findsNothing);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('studio worksheet tab keeps a rejected draft available', (
    tester,
  ) async {
    final controller = await _studio(tester);
    _rejectDraft(controller);
    expect(controller.formulaBarText, 'invalid');
    final before = controller.contentRevision;
    await tester.tap(find.text('Roster').last);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text(_error), findsOneWidget);
    expect(controller.activeSheetIndex, 0);
    expect(controller.cellEditor.editing, isTrue);
    expect(controller.formulaBarText, 'invalid');
    expect(controller.contentRevision, before);
    _type(controller, '7');
    await tester.tap(find.text('Roster').last);
    await tester.pump();
    expect(controller.sheet.name, 'Roster');
    expect(controller.workbook.firstSheet.cellA1('A1').value, 7);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('studio Reload sample explicitly resets a same-index worksheet', (
    tester,
  ) async {
    final controller = await _studio(tester);
    final previous = controller.workbook;
    controller.selection.selectCell(const SmlCellRef(2, 3));
    controller.beginCellEdit();
    _type(controller, 'draft to discard');
    controller.viewport.origin = const Offset(70, 80);
    await tester.tap(find.byKey(const ValueKey('ribbon-tab-file')));
    await tester.pump();
    await tester.tap(find.byTooltip('Reload sample'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Save changes?'), findsOneWidget);
    expect(controller.workbook, same(previous));
    await tester.tap(find.widgetWithText(TextButton, 'Don’t Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(controller.workbook, isNot(same(previous)));
    expect(controller.activeSheetIndex, 0);
    expect(controller.selection.focus.a1, 'A1');
    expect(controller.cellEditor.editing, isFalse);
    expect(controller.viewport.origin, Offset.zero);
    expect(controller.selectedDrawingIndex, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('studio New leaves the open workbook and its draft alone', (
    tester,
  ) async {
    final controller = await _studio(tester);
    final previous = controller.workbook;
    controller.selection.selectCell(const SmlCellRef(2, 3));
    controller.beginCellEdit();
    _type(controller, 'draft to keep');
    controller.viewport.origin = const Offset(70, 80);
    await tester.tap(find.byKey(const ValueKey('ribbon-tab-file')));
    await tester.pump();
    await tester.tap(find.byTooltip('New'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    expect(find.text('Save changes?'), findsNothing);

    final fresh = tester
        .widget<QudsSheetEditor>(find.byType(QudsSheetEditor))
        .controller;
    expect(fresh, isNot(same(controller)));
    expect(fresh.selection.focus.a1, 'A1');
    expect(fresh.cellEditor.editing, isFalse);
    expect(fresh.viewport.origin, Offset.zero);
    expect(controller.workbook, same(previous));
    final draft = controller.cellEditor.editing
        ? controller.formulaBarText
        : controller.sheet.cell(const SmlCellRef(2, 3)).value;
    expect(draft, 'draft to keep');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_chrome.dart';
import 'package:quds_office_studio/studio_ribbon_preferences.dart';
import 'package:quds_office_studio/suite_workspace.dart';

import 'support/studio_test_settings.dart';

Finder _key(String value) => find.byKey(ValueKey(value));

Future<void> _frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pump();
}

Future<WordEditorController> _studio(
  WidgetTester tester,
  StudioRibbonPreferences preferences, {
  Size size = const Size(1280, 900),
  double textScale = 1,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await _frames(tester);
    preferences.dispose();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(fontFamily: 'Liberation Sans'),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: SuiteWorkspace(ribbonPreferences: preferences),
    ),
  );
  await _frames(tester);
  final word = tester
      .widget<QudsWordEditor>(find.byType(QudsWordEditor))
      .controller;
  word.proofing.enabled = false;
  word.proofing.configure(OfficeProofingService(providers: []));
  word.document = WmlDocument.empty(text: 'Insert here.');
  word.refresh();
  await _frames(tester);
  return word;
}

Future<void> _selectInsert(WidgetTester tester) async {
  await tester.ensureVisible(_key('ribbon-tab-insert'));
  await tester.tap(_key('ribbon-tab-insert'));
  await _frames(tester);
}

Future<void> _menu(WidgetTester tester, String id, String command) async {
  final menu = _key('ribbon-menu-word-insert-$id');
  final scrollable = find.descendant(
    of: find.byType(StudioRibbonStrip),
    matching: find.byType(Scrollable),
  );
  if (menu.evaluate().isEmpty) {
    await tester.scrollUntilVisible(menu, 180, scrollable: scrollable);
  }
  await tester.ensureVisible(menu);
  await tester.tap(menu);
  await _frames(tester);
  final item = find.widgetWithText(MenuItemButton, command);
  await tester.ensureVisible(item);
  await tester.tap(item);
  await _frames(tester);
}

List<String> _groupIds(WidgetTester tester) => tester
    .widget<StudioRibbonStrip>(find.byType(StudioRibbonStrip))
    .groups
    .map((group) => group.id)
    .toList();

Future<void> _tapLayoutCommand(WidgetTester tester, String label) async {
  final button = find.byTooltip(label);
  final ribbon = find.descendant(
    of: find.byType(StudioRibbonStrip),
    matching: find.byType(Scrollable),
  );
  if (button.evaluate().isEmpty) {
    await tester.scrollUntilVisible(button, 180, scrollable: ribbon);
  }
  await tester.ensureVisible(button);
  await tester.tap(button);
  await _frames(tester);
}

void main() {
  testWidgets(
    'hovering the table grid selects a size and inserts empty cells',
    (tester) async {
      final word = await _studio(
        tester,
        StudioRibbonPreferences(persist: false),
      );
      await _selectInsert(tester);
      await tester.tap(_key('ribbon-menu-word-insert-table'));
      await _frames(tester);
      final cell = _key('word-table-size-3-5');
      expect(cell, findsOneWidget);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final position = tester.getCenter(cell);
      await mouse.addPointer(location: position);
      await mouse.moveTo(position + const Offset(1, 0));
      await _frames(tester);
      expect(find.text('5 × 3'), findsOneWidget);
      await tester.tap(cell);
      await mouse.removePointer();
      await _frames(tester);
      final table = word.document.sections.single.blocks
          .whereType<WmlTable>()
          .single;
      expect(table.grid, hasLength(5));
      expect(table.rows, hasLength(3));
      expect(
        WordTree.paragraphs([
          table,
        ]).every((paragraph) => paragraph.text.isEmpty),
        isTrue,
      );
      expect(word.tableAtCaret?.col, 0);
    },
  );

  testWidgets('Documents Table menu and Layout ribbon open table dialogs', (
    tester,
  ) async {
    final word = await _studio(tester, StudioRibbonPreferences(persist: false));
    await _selectInsert(tester);
    await _menu(tester, 'table', 'Draw Table…');
    expect(_key('word-table-drawing-surface'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await _frames(tester);
    await _menu(tester, 'table', 'Insert Table…');
    await tester.tap(find.widgetWithText(FilledButton, 'Insert'));
    await _frames(tester);
    expect(word.isInTable, isTrue);
    await tester.tap(_key('ribbon-tab-layout'));
    await _frames(tester);
    expect(_groupIds(tester), contains('table-layout'));
    final tableLayout = find.byTooltip('Table Layout…');
    await tester.ensureVisible(tableLayout);
    await tester.tap(tableLayout);
    await _frames(tester);
    expect(find.widgetWithText(AlertDialog, 'Table Layout…'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await _frames(tester);
    final cellLayout = find.byTooltip('Cell Layout…');
    await tester.ensureVisible(cellLayout);
    await tester.tap(cellLayout);
    await _frames(tester);
    expect(find.widgetWithText(AlertDialog, 'Cell Layout…'), findsOneWidget);
  });

  testWidgets('Documents Layout ribbon splits and joins body tables', (
    tester,
  ) async {
    final word = await _studio(tester, StudioRibbonPreferences(persist: false));
    word.insertTable(rows: 3, columns: 1, focusFirstCell: true);
    word.moveTableCell(forward: true);
    await _frames(tester);
    expect(word.tableAtCaret?.row, 1);
    await tester.tap(_key('ribbon-tab-layout'));
    await _frames(tester);

    final tables = word.document.sections.single.blocks.whereType<WmlTable>();
    await _tapLayoutCommand(tester, 'Split Table');
    expect(find.text('No added heading'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Split'));
    await _frames(tester);
    expect(tables.map((table) => table.rows.length), [1, 2]);
    expect(word.tableAtCaret?.table, same(tables.last));
    await _tapLayoutCommand(tester, 'Join with Previous Table');
    expect(tables.single.rows, hasLength(3));
    word.undo();
    expect(tables.map((table) => table.rows.length), [1, 2]);
  });

  testWidgets('Documents Layout ribbon sorts rows under a chosen header', (
    tester,
  ) async {
    final word = await _studio(tester, StudioRibbonPreferences(persist: false));
    word.insertTable(
      rows: 3,
      columns: 1,
      focusFirstCell: true,
      cellText: (row, _) => ['Name', 'Zulu', 'Amber'][row],
    );
    await _frames(tester);
    await tester.tap(_key('ribbon-tab-layout'));
    await _frames(tester);
    await _tapLayoutCommand(tester, 'Sort Table Rows…');
    final header = find.widgetWithText(TextFormField, 'Keep top rows');
    await tester.ensureVisible(header);
    await tester.enterText(header, '1');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _frames(tester);
    List<String> values() => WordTree.paragraphs([
      word.document.sections.single.blocks.whereType<WmlTable>().single,
    ]).map((p) => p.text).toList();
    expect(values(), ['Name', 'Amber', 'Zulu']);
    word.undo();
    expect(values(), ['Name', 'Zulu', 'Amber']);
  });

  testWidgets('Documents Layout ribbon splits a cell into three rows', (
    tester,
  ) async {
    final word = await _studio(tester, StudioRibbonPreferences(persist: false));
    word.insertTable(rows: 2, columns: 2, focusFirstCell: true);
    await _frames(tester);
    await tester.tap(_key('ribbon-tab-layout'));
    await _frames(tester);
    await _tapLayoutCommand(tester, 'Split Cell…');
    await tester.enterText(find.widgetWithText(TextFormField, 'Rows'), '3');
    await tester.enterText(find.widgetWithText(TextFormField, 'Columns'), '1');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _frames(tester);
    final table = word.document.sections.single.blocks
        .whereType<WmlTable>()
        .single;
    expect(table.rows, hasLength(4));
    expect(table.rows.take(3).map((row) => row.cells.last.vMerge), [
      WmlVMerge.restart,
      WmlVMerge.cont,
      WmlVMerge.cont,
    ]);
  });

  testWidgets(
    'compact Insert menus execute table and footnote commands with undo',
    (tester) async {
      final preferences = StudioRibbonPreferences(persist: false);
      final word = await _studio(tester, preferences);
      await _selectInsert(tester);
      expect(_groupIds(tester), [
        'insert',
        'illustrations',
        'text',
        'references',
        'zotero',
        'equations',
        'mailings',
        'scripts',
      ]);
      expect(find.text('Add/Edit citation'), findsNothing);
      expect(find.byTooltip('Add/Edit citation (Ctrl+Alt+C)'), findsOneWidget);
      expect(find.text('Spreadsheets'), findsNothing);
      expect(find.byTooltip('Spreadsheets'), findsOneWidget);

      await _menu(tester, 'table', '2×2');
      expect(
        word.document.sections
            .expand((section) => section.blocks)
            .whereType<WmlTable>(),
        hasLength(1),
      );
      expect(word.isDirty, isTrue);
      await tester.tap(_key('ribbon-tab-home'));
      await _frames(tester);
      expect(_groupIds(tester), contains('table'));
      await _selectInsert(tester);
      await tester.tap(find.byTooltip('Undo'));
      await _frames(tester);
      expect(
        word.document.sections
            .expand((section) => section.blocks)
            .whereType<WmlTable>(),
        isEmpty,
      );

      await _menu(tester, 'notes', 'Footnote');
      expect(word.document.footnotes, hasLength(1));
      expect(word.isDirty, isTrue);
      await tester.tap(find.byTooltip('Undo'));
      await _frames(tester);
      expect(word.document.footnotes, isEmpty);

      await _menu(tester, 'charts', 'Column');
      expect(word.document.visuals, hasLength(1));
      expect(word.selectedVisual?.visual.kind, OfficeVisualKind.chartColumn);
      await tester.tap(_key('ribbon-tab-home'));
      await _frames(tester);
      expect(_groupIds(tester), contains('chart-design'));
      await tester.tap(find.byTooltip('Undo'));
      await _frames(tester);
      expect(word.document.visuals, isEmpty);
      preferences.setVisible('tabs.word', 'design', false);
      await _selectInsert(tester);
      final equation = find.byTooltip('Equation');
      await tester.ensureVisible(equation);
      await tester.tap(equation);
      await _frames(tester);
      expect(word.selectedEquation, isNotNull);
      expect(_key('ribbon-tab-design'), findsNothing);
      expect(
        tester.widget<StudioTabChip>(_key('ribbon-tab-home')).selected,
        isTrue,
      );
      expect(
        _groupIds(tester),
        containsAll(['tools', 'symbols', 'structures']),
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'customization hides and orders groups, switches labels, and restores defaults',
    (tester) async {
      final preferences = StudioRibbonPreferences(persist: false);
      await _studio(tester, preferences);
      await _selectInsert(tester);
      await tester.tap(_key('studio-customize-ribbon'));
      await _frames(tester);
      expect(_key('studio-ribbon-customization'), findsOneWidget);
      await tester.tap(_key('ribbon-visible-groups.word.insert-illustrations'));
      await tester.tap(_key('ribbon-up-groups.word.insert-text'));
      await tester.tap(_key('ribbon-setting-command-labels'));
      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      await _frames(tester);
      expect(_groupIds(tester).take(3), ['insert', 'text', 'references']);
      expect(_groupIds(tester), isNot(contains('illustrations')));
      expect(find.text('Picture'), findsOneWidget);
      expect(preferences.showCommandLabels, isTrue);

      await tester.tap(find.byTooltip('Spreadsheets'));
      await _frames(tester);
      await _selectInsert(tester);
      expect(_groupIds(tester), contains('illustrations'));
      await tester.tap(find.byTooltip('Documents'));
      await _frames(tester);
      await _selectInsert(tester);
      expect(_groupIds(tester), isNot(contains('illustrations')));

      await tester.tap(_key('studio-customize-ribbon'));
      await _frames(tester);
      await tester.tap(_key('ribbon-reset'));
      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      await _frames(tester);
      expect(_groupIds(tester), [
        'insert',
        'illustrations',
        'text',
        'references',
        'zotero',
        'equations',
        'mailings',
        'scripts',
      ]);
      expect(preferences.showCommandLabels, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'hidden tabs recover selection and collapsed ribbon can always be expanded',
    (tester) async {
      final preferences = StudioRibbonPreferences(persist: false);
      await _studio(tester, preferences);
      await _selectInsert(tester);
      await tester.tap(_key('studio-customize-ribbon'));
      await _frames(tester);
      await tester.tap(_key('ribbon-visible-tabs.word-insert'));
      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      await _frames(tester);
      expect(_key('ribbon-tab-insert'), findsNothing);
      expect(
        tester.widget<StudioTabChip>(_key('ribbon-tab-home')).selected,
        isTrue,
      );
      await tester.tap(_key('studio-collapse-ribbon'));
      await _frames(tester);
      expect(find.byType(StudioRibbonStrip), findsNothing);
      expect(_key('studio-customize-ribbon'), findsOneWidget);
      await tester.tap(_key('ribbon-tab-home'));
      await _frames(tester);
      expect(find.byType(StudioRibbonStrip), findsOneWidget);
      expect(preferences.collapsed, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'compact commands and customization work in narrow Arabic at large text scale',
    (tester) async {
      final preferences = StudioRibbonPreferences(persist: false);
      final previousErrorHandler = FlutterError.onError;
      FlutterError.onError = (details) {
        debugPrint(details.toString());
        previousErrorHandler?.call(details);
      };
      addTearDown(() => FlutterError.onError = previousErrorHandler);
      await _studio(
        tester,
        preferences,
        size: const Size(500, 1000),
        textScale: 1.6,
      );
      await configureStudioForTest(tester, language: StudioLanguage.ar);
      await _selectInsert(tester);
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('المزيد من الأوامر'), findsOneWidget);
      await _menu(tester, 'table', '٢×٢');
      expect(tester.takeException(), isNull);
      await tester.tap(_key('studio-customize-ribbon'));
      await _frames(tester);
      expect(_key('studio-ribbon-customization'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.widgetWithText(FilledButton, 'تم'));
      await _frames(tester);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'Insert menus support Escape, outside controls and keyboard selection',
    (tester) async {
      final preferences = StudioRibbonPreferences(persist: false);
      final word = await _studio(tester, preferences);
      await _selectInsert(tester);
      final editor = tester.widget<QudsWordEditor>(find.byType(QudsWordEditor));
      editor.focusNode!.requestFocus();
      await _frames(tester);
      final textMenu = _key('ribbon-menu-word-insert-text');
      await tester.ensureVisible(textMenu);
      await tester.tap(textMenu);
      await _frames(tester);
      expect(find.widgetWithText(MenuItemButton, 'Heading 1'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _frames(tester);
      expect(find.widgetWithText(MenuItemButton, 'Heading 1'), findsNothing);
      expect(word.document.paragraphs.single.text, 'Insert here.');
      await tester.tap(_key('studio-customize-ribbon'));
      await _frames(tester);
      expect(_key('studio-ribbon-customization'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      await _frames(tester);

      // A direct click on another ribbon control should also act immediately.
      await tester.tap(textMenu);
      await _frames(tester);
      await tester.tap(_key('studio-customize-ribbon'));
      await _frames(tester);
      expect(_key('studio-ribbon-customization'), findsOneWidget);
      expect(find.widgetWithText(MenuItemButton, 'Heading 1'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      await _frames(tester);

      await tester.tap(textMenu);
      await _frames(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _frames(tester);
      expect(
        word.document.paragraphs.any(
          (paragraph) => paragraph.text == 'New subheading',
        ),
        isTrue,
      );
      expect(find.widgetWithText(MenuItemButton, 'Heading 2'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('all application tabs retain unique reachable groups', (
    tester,
  ) async {
    final preferences = StudioRibbonPreferences(persist: false);
    await _studio(tester, preferences);
    for (final app in ['Documents', 'Spreadsheets', 'Presentations', 'PDF']) {
      await tester.tap(find.byTooltip(app));
      await _frames(tester);
      final tabs = tester
          .widgetList<StudioTabChip>(find.byType(StudioTabChip))
          .toList();
      for (final tab in tabs) {
        await tester.ensureVisible(find.byKey(tab.key!));
        await tester.tap(find.byKey(tab.key!));
        await _frames(tester);
        final groups = _groupIds(tester);
        expect(groups, isNotEmpty, reason: '$app / ${tab.label}');
        expect(
          groups.toSet(),
          hasLength(groups.length),
          reason: '$app / ${tab.label}',
        );
      }
    }
    expect(tester.takeException(), isNull);
  });
}

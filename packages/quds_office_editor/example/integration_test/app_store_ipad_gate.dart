import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/main.dart';
import 'package:quds_office_studio/studio_ribbon_preferences.dart';
import 'package:quds_office_studio/studio_settings.dart';
import 'package:quds_office_studio/studio_strings.dart';
import 'package:quds_office_studio/suite_workspace.dart';

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var frame = 0; frame < 60 && finder.evaluate().isEmpty; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsOneWidget);
  await tester.pump(const Duration(milliseconds: 500));
  expect(tester.takeException(), isNull);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const strings = StudioStrings(StudioLanguage.en);

  testWidgets('Capture CrispOffice workspaces on an Apple mobile device', (
    tester,
  ) async {
    expect(Platform.isIOS, isTrue);
    final physicalSize = tester.view.physicalSize;
    expect(
      Size(physicalSize.shortestSide, physicalSize.longestSide),
      const Size(
        int.fromEnvironment('SCREENSHOT_WIDTH', defaultValue: 2064) * 1.0,
        int.fromEnvironment('SCREENSHOT_HEIGHT', defaultValue: 2752) * 1.0,
      ),
    );

    final ribbon = StudioRibbonPreferences(persist: false);
    addTearDown(ribbon.dispose);
    await tester.pumpWidget(
      QudsOfficeStudioApp(
        home: SuiteWorkspace(
          ribbonPreferences: ribbon,
          settingsStore: StudioSettingsStore(
            backend: MemoryStudioSettingsBackend(),
          ),
        ),
      ),
    );

    final word = find.byType(QudsWordEditor);
    await _waitFor(tester, word);
    await binding.takeScreenshot('01-documents');

    final spreadsheet = find.byTooltip(strings.spreadsheets).hitTestable();
    expect(spreadsheet, findsWidgets);
    await tester.tap(spreadsheet.first);
    final sheet = find.byType(QudsSheetEditor);
    await _waitFor(tester, sheet);
    final sheetController = tester.widget<QudsSheetEditor>(sheet).controller;
    sheetController.selection.selectCell(const SmlCellRef(5, 3));
    sheetController.refresh();
    await tester.pump();
    expect(tester.takeException(), isNull);
    await binding.takeScreenshot('02-spreadsheets');

    final presentations = find.byTooltip(strings.presentations);
    expect(presentations, findsWidgets);
    await tester.ensureVisible(presentations.first);
    await tester.pump();
    expect(presentations.hitTestable(), findsWidgets);
    await tester.tap(presentations.hitTestable().first);
    final slides = find.byType(QudsSlideEditor);
    await _waitFor(tester, slides);
    await binding.takeScreenshot('03-presentations');
  });
}

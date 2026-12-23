import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as paths;
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_pdf_surface.dart';
import 'package:quds_office_studio/studio_recent_files.dart';
import 'package:quds_office_studio/studio_ribbon_preferences.dart';
import 'package:quds_office_studio/studio_settings.dart';
import 'package:quds_office_studio/studio_window.dart';
import 'package:quds_office_studio/suite_workspace.dart';

final class _Picker extends FilePicker {
  File? input;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => FilePickerResult([
    PlatformFile(
      name: paths.basename(input!.path),
      path: input!.path,
      size: input!.lengthSync(),
    ),
  ]);
}

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  late Directory directory;
  late _Picker picker;

  File write(String name, Uint8List bytes) =>
      File(paths.join(directory.path, name))..writeAsBytesSync(bytes);

  Future<void> start(WidgetTester tester) async {
    directory = Directory.systemTemp.createTempSync('crisp-tabs');
    FilePicker.platform = picker = _Picker();
    final supported = StudioWindow.supported;
    StudioWindow.supported = false;
    final preferences = StudioRibbonPreferences(persist: false);
    await tester.binding.setSurfaceSize(const Size(1440, 1000));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      preferences.dispose();
      FilePicker.platform = FilePickerIO();
      StudioWindow.supported = supported;
      await tester.binding.setSurfaceSize(null);
      directory.deleteSync(recursive: true);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SuiteWorkspace(
          ribbonPreferences: preferences,
          settingsStore: StudioSettingsStore(
            backend: MemoryStudioSettingsBackend(),
          ),
          recentFiles: StudioRecentFiles(MemoryStudioSettingsBackend()),
        ),
      ),
    );
    await tester.pump();
    tester
            .widget<QudsWordEditor>(find.byType(QudsWordEditor))
            .controller
            .proofing
            .enabled =
        false;
  }

  Future<void> frames(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
    final deadline = Stopwatch()..start();
    while (deadline.elapsed < const Duration(seconds: 15)) {
      await tester.pump(const Duration(milliseconds: 25));
      if (ready()) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    fail('The workspace did not reach the expected document state.');
  }

  Future<void> fileAction(WidgetTester tester, String id) async {
    await tester.tap(find.byKey(const ValueKey('desktop-file-menu')));
    await frames(tester);
    await tester.tap(find.byKey(ValueKey('desktop-file-$id')));
    await frames(tester);
  }

  Finder tab(int index) => find.byKey(ValueKey('document-tab-$index'));
  Finder close(int index) => find.byKey(ValueKey('document-tab-close-$index'));
  final strip = find.byKey(const ValueKey('studio-document-tabs'));

  Future<void> cycle(WidgetTester tester, {bool back = false}) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await frames(tester);
  }

  testWidgets('workbooks keep cells, selection, zoom and drafts per tab', (
    tester,
  ) async {
    await start(tester);
    File book(String name, String value) {
      final controller = SheetEditorController(workbook: SmlWorkbook())
        ..beginCellEdit(initial: value, replace: true)
        ..commitCellEdit();
      final file = write(name, controller.saveBytes());
      controller.dispose();
      return file;
    }

    SheetEditorController sheet() =>
        tester.widget<QudsSheetEditor>(find.byType(QudsSheetEditor)).controller;
    String first() => '${sheet().sheet.cell(const SmlCellRef(0, 0)).value}';

    picker.input = book('One.xlsx', 'one');
    await fileAction(tester, 'open');
    await waitFor(
      tester,
      () =>
          find.byType(QudsSheetEditor).evaluate().isNotEmpty &&
          first().contains('one'),
    );
    await frames(tester);
    // The untouched sample gave way, so there is nothing to switch to.
    expect(strip, findsNothing);
    final one = sheet();
    one.selection.selectCell(const SmlCellRef(2, 4));
    one.viewport.scale = 1.5;
    one.beginCellEdit(initial: 'unfinished', replace: true);
    await frames(tester);

    picker.input = book('Two.xlsx', 'two');
    await fileAction(tester, 'open');
    await waitFor(tester, () => first().contains('two'));
    await frames(tester);
    expect(find.text('Save changes?'), findsNothing);
    expect(sheet(), isNot(same(one)));
    expect(tab(1), findsOneWidget);
    expect(tab(2), findsNothing);

    await tester.tap(tab(0));
    await frames(tester);
    expect(sheet(), same(one));
    expect(one.activeCell.a1, const SmlCellRef(2, 4).a1);
    expect(one.viewport.scale, 1.5);
    expect(one.cellEditor.formulaBar, 'unfinished');
    expect(one.isDirty, isTrue);

    await cycle(tester);
    expect(first(), contains('two'));
    await cycle(tester, back: true);
    expect(sheet(), same(one));

    // Closing an unchanged background tab asks nothing and stays put.
    await tester.tap(close(1));
    await frames(tester);
    expect(find.text('Save changes?'), findsNothing);
    expect(sheet(), same(one));
    expect(strip, findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets('presentations and their speaker notes stay separate', (
    tester,
  ) async {
    await start(tester);
    await tester.tap(find.byTooltip('Presentations'));
    await frames(tester);
    SlideEditorController slides() =>
        tester.widget<QudsSlideEditor>(find.byType(QudsSlideEditor)).controller;

    await fileAction(tester, 'new');
    final first = slides();
    expect(strip, findsNothing);
    first.setSpeakerNotes('first notes');
    await frames(tester);
    await fileAction(tester, 'new');
    final second = slides();
    expect(second, isNot(same(first)));
    expect(find.text('Presentation2.pptx'), findsWidgets);
    second.setSpeakerNotes('second notes');
    await frames(tester);
    expect(first.slide.notes, 'first notes');

    await tester.tap(tab(0));
    await frames(tester);
    expect(slides(), same(first));
    expect(first.canUndo, isTrue);
    expect(second.slide.notes, 'second notes');

    // The changed background document is shown for its save question.
    await tester.tap(close(1));
    await frames(tester);
    expect(
      find.text('Save changes to "Presentation2.pptx" before closing it?'),
      findsOneWidget,
    );
    expect(slides(), same(second));
    await tester.tap(find.text('Cancel'));
    await frames(tester);
    expect(tab(1), findsOneWidget);

    await tester.tap(tab(0));
    await frames(tester);
    await tester.tap(tab(1), buttons: kMiddleMouseButton);
    await frames(tester);
    await tester.tap(find.text('Don’t Save'));
    await frames(tester);
    expect(slides(), same(first));
    expect(strip, findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets('a second PDF opens beside the first at its own page', (
    tester,
  ) async {
    await start(tester);
    PdfViewerController pdf() => tester
        .widget<StudioPdfSurface>(find.byType(StudioPdfSurface))
        .controller;
    bool shows(String name) =>
        find.byType(StudioPdfSurface).evaluate().isNotEmpty &&
        find.textContaining(name).evaluate().isNotEmpty &&
        find.textContaining('Opening').evaluate().isEmpty;

    picker.input = write('One.pdf', studioSamplePdf());
    await fileAction(tester, 'open');
    await waitFor(tester, () => shows('One.pdf'));
    await frames(tester);
    final one = pdf();
    one.goToPage(one.pageCount - 1);
    one.viewport.scale = 1.4;
    await frames(tester);
    final page = one.pageIndex;
    final scale = one.viewport.scale;

    picker.input = write('Two.pdf', studioSamplePdf());
    await fileAction(tester, 'open');
    await waitFor(tester, () => shows('Two.pdf') && !identical(pdf(), one));
    await frames(tester);

    await cycle(tester);
    expect(pdf(), same(one));
    expect(one.pageIndex, page);
    expect(one.viewport.scale, scale);

    // A damaged file changes nothing about the open documents.
    picker.input = write('Broken.pdf', Uint8List.fromList([1, 2, 3]));
    await fileAction(tester, 'open');
    await waitFor(
      tester,
      () => find.textContaining('damaged').evaluate().isNotEmpty,
    );
    expect(pdf(), same(one));
    expect(tab(2), findsNothing);

    // An open file is shown again instead of being opened twice.
    picker.input = File(paths.join(directory.path, 'Two.pdf'));
    await fileAction(tester, 'open');
    await waitFor(tester, () => !identical(pdf(), one));
    expect(tab(2), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets('new documents are numbered and reachable by keyboard', (
    tester,
  ) async {
    await start(tester);
    WordEditorController word() =>
        tester.widget<QudsWordEditor>(find.byType(QudsWordEditor)).controller;
    await fileAction(tester, 'new');
    await fileAction(tester, 'new');
    await fileAction(tester, 'new');
    final third = word();
    for (final name in ['Document1.docx', 'Document2.docx', 'Document3.docx']) {
      expect(
        find.descendant(of: strip, matching: find.text(name)),
        findsOneWidget,
      );
    }
    await cycle(tester);
    expect(word(), isNot(same(third)));
    await cycle(tester, back: true);
    expect(word(), same(third));
    expect(third.document.paragraphs.single.text, 'New document');
    expect(tester.takeException(), isNull);
  }, variant: windows);
}

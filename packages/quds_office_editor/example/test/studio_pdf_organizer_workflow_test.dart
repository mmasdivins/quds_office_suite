import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart'
    show CheckboxListTile, TextField, TextFormField;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/main.dart';
import 'package:quds_office_studio/studio_files.dart';
import 'package:quds_office_studio/studio_pdf_organizer.dart';
import 'package:quds_office_studio/studio_pdf_surface.dart';

import 'support/pdf_interactive_fixture.dart';

class _Picker extends FilePicker {
  _Picker({this.input});

  File? input;
  String? destination;
  final names = <String?>[];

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
  }) async {
    final source = input;
    if (source == null) return null;
    return FilePickerResult([
      PlatformFile(
        name: StudioFiles.nameOf(source.path),
        path: source.path,
        size: source.lengthSync(),
      ),
    ]);
  }

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    expect(allowedExtensions, ['pdf']);
    names.add(fileName);
    return destination;
  }
}

Future<void> _pump(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 12));
  do {
    await Future<void>.delayed(const Duration(milliseconds: 12));
    await tester.pump(const Duration(milliseconds: 24));
    if (condition()) return;
  } while (DateTime.now().isBefore(deadline));
  fail('Timed out waiting for the PDF workflow');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => FilePicker.platform = FilePickerIO());

  test(
    'copy export protects all sources, including symbolic and hard links',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'pdf-export-paths-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final primary = File('${directory.path}/primary.pdf')
        ..writeAsStringSync('primary');
      final external = File('${directory.path}/external.pdf')
        ..writeAsStringSync('external');
      final symbolic = Link('${directory.path}/symbolic.pdf')
        ..createSync(external.path);
      final hard = File('${directory.path}/hard.pdf');
      expect((await Process.run('ln', [external.path, hard.path])).exitCode, 0);
      final previous = FilePicker.platform;
      final picker = _Picker();
      FilePicker.platform = picker;
      addTearDown(() => FilePicker.platform = previous);
      final bytes = Uint8List.fromList([1, 2, 3]);

      Future<bool> save() => StudioFiles.save(
        bytes: bytes,
        fileName: 'copy.pdf',
        ensureExtension: true,
        sourcePath: primary.path,
        additionalSourcePaths: [external.path],
      );
      for (final path in [
        '${directory.path}/primary',
        external.path,
        symbolic.path,
        hard.path,
      ]) {
        picker.destination = path;
        await expectLater(save(), throwsA(isA<StudioExportSourceCollision>()));
      }
      expect(primary.readAsStringSync(), 'primary');
      expect(external.readAsStringSync(), 'external');
      picker.destination = '${directory.path}/copy';
      expect(await save(), isTrue);
      expect(File('${directory.path}/copy.pdf').readAsBytesSync(), bytes);
    },
    skip: Platform.isWindows,
  );

  testWidgets(
    'Studio saves an extracted PDF and retains the original dirty editor and view',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.menu,
        (_) async => null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.menu, null),
      );
      final directory = Directory.systemTemp.createTempSync('studio-organize-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final bytes = File(
        'test/fixtures/pdf_navigation/source.pdf',
      ).readAsBytesSync();
      final source = File('${directory.path}/reference.pdf')
        ..writeAsBytesSync(bytes);
      final destination = File('${directory.path}/result.pdf');
      final previous = FilePicker.platform;
      final picker = _Picker(input: source);
      FilePicker.platform = picker;
      addTearDown(() => FilePicker.platform = previous);

      await tester.binding.setSurfaceSize(const Size(1440, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const QudsOfficeStudioApp());
      await _pump(tester);
      final surface = find.byType(StudioPdfSurface);
      await tester.runAsync(() async {
        final key = defaultTargetPlatform == TargetPlatform.macOS
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await tester.sendKeyDownEvent(key);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
        await tester.sendKeyUpEvent(key);
        await _waitFor(tester, () {
          final widget =
              surface.evaluate().firstOrNull?.widget as StudioPdfSurface?;
          return widget?.controller.pageCount == 4;
        });
      });
      await _pump(tester);

      final controller = tester.widget<StudioPdfSurface>(surface).controller;
      final page = controller.file!
          .resolveNamedDestination('Named section')!
          .pageIndex;
      controller.goToPage(page);
      expect(
        controller.replaceDocumentInfo(const PdfDocInfo(title: 'Pending edit')),
        isTrue,
      );
      await _pump(tester);
      final activeFile = controller.file;
      final viewport = (
        controller.pageIndex,
        controller.viewport.origin,
        controller.viewport.scale,
      );

      final dialog = find.byType(PdfPageOrganizerDialog);
      Future<void> openOrganizer() async {
        await tester.runAsync(() async {
          await tester.tap(
            find.byTooltip('Organize pages…').hitTestable().first,
          );
          await _waitFor(tester, () => dialog.evaluate().isNotEmpty);
        });
        await _pump(tester);
      }

      await openOrganizer();
      expect(tester.widget<PdfPageOrganizerDialog>(dialog).initialPage, page);
      final extract = find.descendant(
        of: dialog,
        matching: find.text('Extract selected pages'),
      );
      Future<void> clickExtractUntil(bool Function() finished) async {
        await tester.runAsync(() async {
          await tester.tap(extract);
          await _waitFor(tester, finished);
        });
        await _pump(tester);
      }

      // Cancel the native save dialog, then try the original file name.
      await clickExtractUntil(() => picker.names.length == 1);
      expect(dialog, findsOneWidget);
      picker.destination = source.path;
      const collision = 'Choose a destination different from the source PDFs.';
      await clickExtractUntil(() => find.text(collision).evaluate().isNotEmpty);
      expect(source.readAsBytesSync(), bytes);

      picker.destination = destination.path;
      await clickExtractUntil(
        () => destination.existsSync() && dialog.evaluate().isEmpty,
      );
      expect(picker.names, List.filled(3, 'reference-extracted.pdf'));
      final exported = PdfFile.open(destination.readAsBytesSync());
      expect(exported.pageCount, 1);
      expect(exported.pageAt(0).label, activeFile!.pageAt(page).label);
      expect(exported.info.title, 'Pending edit');
      expect(controller.file, same(activeFile));
      expect(controller.isDirty, isTrue);
      expect(controller.canUndo, isTrue);
      expect((
        controller.pageIndex,
        controller.viewport.origin,
        controller.viewport.scale,
      ), viewport);
      expect(source.readAsBytesSync(), bytes);

      await openOrganizer();
      Future<void> command(String name) async {
        await tester.tap(
          find.descendant(of: dialog, matching: find.byTooltip(name)),
        );
        await _pump(tester);
      }

      await command('Move earlier');
      await command('Rotate left');
      await command('Duplicate pages');
      await command('Insert blank page');
      final otherBytes = PdfToolbox.reorder(bytes, [2]);
      final other = File('${directory.path}/supplement.pdf')
        ..writeAsBytesSync(otherBytes);
      picker.input = other;
      await tester.runAsync(() async {
        await command('Add PDF files');
        await _waitFor(
          tester,
          () => find.text('supplement.pdf').evaluate().isNotEmpty,
        );
      });
      await _pump(tester);
      final create = find.byKey(const ValueKey('pdf-organizer-save'));
      picker.destination = other.path;
      await tester.runAsync(() async {
        await tester.tap(create);
        await _waitFor(
          tester,
          () => find.text(collision).evaluate().isNotEmpty,
        );
      });
      await _pump(tester);
      expect(other.readAsBytesSync(), otherBytes);

      final assembled = File('${directory.path}/combined.pdf');
      picker.destination = assembled.path;
      await tester.runAsync(() async {
        await tester.tap(create);
        await _waitFor(
          tester,
          () => assembled.existsSync() && dialog.evaluate().isEmpty,
        );
      });
      await _pump(tester);
      final combined = PdfFile.open(assembled.readAsBytesSync());
      expect(combined.pageCount, 7);
      expect(combined.pageAt(0).rotate, 0);
      expect(combined.pageAt(1).rotate, 0);
      expect(combined.displayList(0).plainText, contains('Named destination'));
      expect(
        combined.displayList(1).plainText,
        combined.displayList(0).plainText,
      );
      expect(combined.displayList(2).plainText, isEmpty);
      expect(combined.displayList(3).plainText, contains('Section-1'));
      expect(combined.displayList(4).plainText, contains('navigation fixture'));
      expect(combined.displayList(5).plainText, contains('Section-1'));
      expect(combined.displayList(6).plainText, contains('final page'));
      expect(combined.info.title, 'Pending edit');
      expect(controller.file, same(activeFile));
      expect(source.readAsBytesSync(), bytes);

      final output = Platform.environment['CRISP_PDF_ORGANIZER_OUTPUT'];
      if (output != null) {
        source.copySync('$output/source.pdf');
        destination.copySync('$output/extracted.pdf');
        other.copySync('$output/supplement.pdf');
        assembled.copySync('$output/combined.pdf');
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(tester);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );

  testWidgets('unlock, retry, and save a protected PDF byte for byte', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('studio-unlock-pdf-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final picker = _Picker(
      input: File(
        '../../quds_office_engine/test/fixtures/pdf_security/r6-unicode.pdf',
      ),
    );
    final bytes = picker.input!.readAsBytesSync();
    _withPicker(tester, picker);
    await tester.pumpWidget(const QudsOfficeStudioApp());
    await _pump(tester);

    final oldPdfSurface = find.byType(StudioPdfSurface).evaluate().firstOrNull;
    final oldPdf =
        (oldPdfSurface?.widget as StudioPdfSurface?)?.controller.file;
    final input = find.byKey(const ValueKey('pdf-open-password'));
    await _withFileShortcut(
      tester,
      LogicalKeyboardKey.keyO,
      () => input.evaluate().isNotEmpty,
    );
    await _pump(tester);
    await tester.tap(find.text('Cancel'));
    await _pump(tester);
    expect(input, findsNothing);
    final restored = find.byType(StudioPdfSurface).evaluate().firstOrNull;
    expect(restored != null, oldPdfSurface != null);
    expect(
      (restored?.widget as StudioPdfSurface?)?.controller.file,
      same(oldPdf),
    );

    await _withFileShortcut(
      tester,
      LogicalKeyboardKey.keyO,
      () => input.evaluate().isNotEmpty,
    );
    await _pump(tester);
    await tester.enterText(input, 'incorrect attempt');
    await tester.runAsync(() async {
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _waitFor(
        tester,
        () => find.text('Incorrect password.').evaluate().isNotEmpty,
      );
    });
    final field = tester.widget<TextField>(input);
    expect(field.controller!.text, isEmpty);
    expect(field.obscureText, isTrue);
    await tester.enterText(input, 'Rätsel-北');
    await tester.runAsync(() async {
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _waitFor(tester, () => input.evaluate().isEmpty);
    });
    await _pump(tester);
    final controller = tester
        .widget<StudioPdfSurface>(find.byType(StudioPdfSurface))
        .controller;
    expect(controller.file!.permissions!.revision, 6);
    expect(controller.canCopyText, isTrue);
    controller.selectAll();
    expect(controller.copySelection(), isNotEmpty);
    expect(controller.canEditPdfDocument, isFalse);
    expect(controller.extractPages([0]), isNull);
    controller.addNote(
      const PdfRect(x: 12, y: 12, width: 20, height: 20),
      'blocked',
    );
    controller.insertBlankPage(1);
    expect(controller.pageCount, 1);
    expect(controller.file!.annotsOn(0), isEmpty);
    expect(controller.isDirty, isFalse);

    expect(await tester.runAsync(controller.saveBytesAsync), bytes);
    final passwordProtected = controller.file;
    picker.input = File(
      '../../quds_office_engine/test/fixtures/pdf_security/r6-empty.pdf',
    );
    await _withFileShortcut(
      tester,
      LogicalKeyboardKey.keyO,
      () => !identical(
        tester
            .widget<StudioPdfSurface>(find.byType(StudioPdfSurface))
            .controller,
        controller,
      ),
    );
    expect(input, findsNothing);
    // The second file has its own tab; the unlocked one stays open.
    expect(controller.file, same(passwordProtected));
    final second = tester
        .widget<StudioPdfSurface>(find.byType(StudioPdfSurface))
        .controller;
    expect(second.file!.permissions!.canPrint, isTrue);
    expect(second.file!.permissions!.canPrintHighQuality, isFalse);
    expect(second.canCopyText, isFalse);
    second.selectAll();
    expect(second.copySelection(), isEmpty);

    final copy = File('${directory.path}/copy.pdf');
    final original = picker.input!.readAsBytesSync();
    picker.destination = copy.path;
    await _withFileShortcut(
      tester,
      LogicalKeyboardKey.keyS,
      () => copy.existsSync() && copy.lengthSync() == original.length,
      shift: true,
    );
    expect(copy.readAsBytesSync(), original);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('edit shared form fields and preview layers before organizing', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync(
      'studio-interactive-pdf-',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    final source = File('${directory.path}/interactive.pdf')
      ..writeAsBytesSync(interactivePdfFixture());
    final picker = _Picker(input: source);
    _withPicker(tester, picker);
    await tester.pumpWidget(const QudsOfficeStudioApp());
    await _pump(tester);
    final surface = find.byType(StudioPdfSurface);
    await _withFileShortcut(tester, LogicalKeyboardKey.keyO, () {
      final widget =
          surface.evaluate().firstOrNull?.widget as StudioPdfSurface?;
      return widget?.controller.pageCount == 2;
    });
    await _pump(tester);
    final controller = tester.widget<StudioPdfSurface>(surface).controller;
    expect(controller.lists.first.plainText, contains('FIXED MARK'));
    expect(controller.lists.first.plainText, isNot(contains('DETAIL MARK')));
    final oldRevision = controller.contentRevision;
    await tester.tap(find.byTooltip('Layers…').hitTestable().first);
    await _pump(tester);
    final details = find.widgetWithText(CheckboxListTile, 'Details');
    final locked = find.widgetWithText(CheckboxListTile, 'Fixed layer');
    expect(tester.widget<CheckboxListTile>(locked).onChanged, isNull);
    await tester.tap(details);
    await _pump(tester);
    expect(controller.lists.first.plainText, contains('DETAIL MARK'));
    expect(controller.contentRevision, oldRevision);
    await tester.tap(find.text('Reset visibility'));
    await _pump(tester);
    expect(controller.lists.first.plainText, isNot(contains('DETAIL MARK')));
    await tester.tap(find.text('Done'));
    await _pump(tester);

    final link = controller.lists.first.hotspots
        .firstWhere((spot) => spot.action.layerAction != null)
        .action;
    controller.followLink(link);
    expect(controller.lists.first.plainText, contains('DETAIL MARK'));
    controller.resetLayers();

    await tester.tap(find.byTooltip('Form fields…').hitTestable().first);
    await _pump(tester);
    await tester.enterText(find.byType(TextFormField), 'Updated recipient');
    await _pump(tester);
    await tester.tap(find.text('Apply'));
    await _pump(tester);
    final form = controller.file!.form.fields.single;
    expect(form.value, 'Updated recipient');
    expect(
      controller.lists.every(
        (page) => page.plainText.contains('Updated recipient'),
      ),
      isTrue,
    );
    expect(form.widgets.map((widget) => widget.pageIndex), [0, 1]);
    expect(controller.canUndo, isTrue);
    controller.undo();
    expect(form.value, 'Initial');
    controller.redo();
    expect(form.value, 'Updated recipient');
    expect(controller.isDirty, isTrue);

    final dialog = find.byType(PdfPageOrganizerDialog);
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Organize pages…').hitTestable().first);
      await _waitFor(tester, () => dialog.evaluate().isNotEmpty);
    });
    await _pump(tester);
    await tester.tap(find.byTooltip('Duplicate pages'));
    await _pump(tester);
    final target = File('${directory.path}/organized.pdf');
    picker.destination = target.path;
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('pdf-organizer-save')));
      await _waitFor(
        tester,
        () => target.existsSync() && dialog.evaluate().isEmpty,
      );
    });
    await _pump(tester);
    final organized = PdfFile.open(target.readAsBytesSync());
    expect(organized.pageCount, 3);
    expect(organized.form.fields.single.value, 'Updated recipient');
    expect(
      organized.form.fields.single.widgets.map((widget) => widget.pageIndex),
      [0, 1, 2],
    );
    expect(organized.layers.map((layer) => layer.visible), [false, true]);
    expect(organized.layers.last.locked, isTrue);
    expect(
      PdfFile.open(source.readAsBytesSync()).form.fields.single.value,
      'Initial',
    );
    expect(controller.isDirty, isTrue);

    final output = Platform.environment['CRISP_PDF_INTERACTIVE_OUTPUT'];
    if (output != null) {
      source.copySync('$output/source.pdf');
      target.copySync('$output/organized.pdf');
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}

void _withPicker(WidgetTester tester, _Picker picker) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.menu, (_) async => null);
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.menu, null),
  );
  final previous = FilePicker.platform;
  FilePicker.platform = picker;
  addTearDown(() => FilePicker.platform = previous);
  tester.view.physicalSize = const Size(1440, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _withFileShortcut(
  WidgetTester tester,
  LogicalKeyboardKey key,
  bool Function() finished, {
  bool shift = false,
}) async {
  await tester.runAsync(() async {
    final modifier = defaultTargetPlatform == TargetPlatform.macOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(modifier);
    await _waitFor(tester, finished);
  });
  await _pump(tester);
}

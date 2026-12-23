import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_about.dart';
import 'package:quds_office_studio/studio_chrome.dart';
import 'package:quds_office_studio/studio_desktop_menu.dart';
import 'package:quds_office_studio/studio_pdf_surface.dart';
import 'package:quds_office_studio/studio_ribbon_preferences.dart';
import 'package:quds_office_studio/studio_recent_files.dart';
import 'package:quds_office_studio/studio_settings.dart';
import 'package:quds_office_studio/studio_window.dart';
import 'package:quds_office_studio/suite_workspace.dart';

class _Picker extends FilePicker {
  int saves = 0;
  int opens = 0;
  FilePickerResult? picked;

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
    saves++;
    return null;
  }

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
    opens++;
    return picked;
  }
}

Future<void> _frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}

Future<WordEditorController> _studio(
  WidgetTester tester, {
  StudioRecentFiles? recentFiles,
  Size size = const Size(1440, 1000),
  bool offlineMail = false,
}) async {
  final preferences = StudioRibbonPreferences(persist: false);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await _frames(tester);
    preferences.dispose();
    await tester.binding.setSurfaceSize(null);
  });
  await tester.pumpWidget(
    MaterialApp(
      home: SuiteWorkspace(
        ribbonPreferences: preferences,
        recentFiles: recentFiles,
        mailBuilder: offlineMail
            ? (_, chrome) => Builder(
                builder: (context) => Column(
                  children: [
                    chrome(context),
                    const Text('Offline mail fixture'),
                  ],
                ),
              )
            : null,
      ),
    ),
  );
  await _frames(tester);
  final controller = tester
      .widget<QudsWordEditor>(find.byType(QudsWordEditor))
      .controller;
  controller.proofing.enabled = false;
  controller.proofing.configure(OfficeProofingService(providers: []));
  controller.document = WmlDocument.empty(text: 'Keep my document');
  controller.refresh();
  await _frames(tester);
  return controller;
}

Future<void> _fileAction(WidgetTester tester, String id) async {
  await tester.tap(find.byKey(const ValueKey('desktop-file-menu')));
  await _frames(tester);
  await tester.tap(find.byKey(ValueKey('desktop-file-$id')));
  await _frames(tester);
}

void main() {
  tearDown(() {
    FilePicker.platform = FilePickerIO();
    StudioWindow.supported = false;
    StudioWindow.fullscreen = false;
  });

  testWidgets('Mail and editor switches preserve each open editor', (
    tester,
  ) async {
    final word = await _studio(tester, offlineMail: true);
    word.insertText('Unsaved word edit');
    final wordText = word.document.paragraphs.first.text;
    await _frames(tester);
    await tester.tap(find.byKey(const ValueKey('ribbon-tab-review')));
    await _frames(tester);

    Finder switcher(IconData icon) => find.byWidgetPredicate(
      (widget) => widget is StudioAppSwitcher && widget.icon == icon,
    );
    Future<void> switchEditor(IconData icon) async {
      await tester.tap(switcher(icon));
      await _frames(tester);
    }

    Element? mailContent;
    Future<void> openMail() async {
      await tester.tap(find.byKey(const ValueKey('studio-organizer-menu')));
      await _frames(tester);
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<int>, 'Mail'));
      await _frames(tester);
      final content = find.text('Offline mail fixture').hitTestable();
      expect(content, findsOneWidget);
      final element = tester.element(content);
      mailContent ??= element;
      expect(element, same(mailContent));
    }

    final editors = <(IconData, Type, Object Function(Widget))>[
      (
        Icons.description_outlined,
        QudsWordEditor,
        (w) => (w as QudsWordEditor).controller,
      ),
      (
        Icons.grid_on_outlined,
        QudsSheetEditor,
        (w) => (w as QudsSheetEditor).controller,
      ),
      (
        Icons.slideshow_outlined,
        QudsSlideEditor,
        (w) => (w as QudsSlideEditor).controller,
      ),
      (
        Icons.picture_as_pdf_outlined,
        StudioPdfSurface,
        (w) => (w as StudioPdfSurface).controller,
      ),
    ];
    for (final (icon, type, controllerOf) in editors) {
      await switchEditor(icon);
      final editor = find.byType(type);
      final controller = controllerOf(tester.widget(editor));
      await openMail();
      await switchEditor(icon);
      expect(controllerOf(tester.widget(editor)), same(controller));
    }
    await switchEditor(Icons.description_outlined);
    expect(word.document.paragraphs.first.text, wordText);
    expect(word.canUndo, isTrue);
    expect(
      find.byKey(const ValueKey('ribbon-strip-word-review')),
      findsOneWidget,
    );
  });

  testWidgets(
    'blank space before the title-bar buttons drags a wide Windows window',
    (tester) async {
      StudioWindow.supported = true;
      const channel = MethodChannel('window_manager');
      final messenger = tester.binding.defaultBinaryMessenger;
      final windowCalls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        windowCalls.add(call.method);
        if (call.method == 'isFullScreen') return false;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _studio(tester, size: const Size(1600, 1000));

      final commands = tester.getRect(
        find.byKey(const ValueKey('studio-title-actions-scroll')),
      );
      final settings = tester.getRect(find.byTooltip('Settings').first);
      expect(settings.left - commands.right, greaterThan(40));
      await tester.dragFrom(
        Offset(settings.left - 20, commands.center.dy),
        const Offset(-25, 30),
      );
      await _frames(tester);
      expect(
        windowCalls.where((method) => method == 'startDragging'),
        hasLength(1),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('editor-specific ribbon tabs expose the desktop file actions', (
    tester,
  ) async {
    final picker = _Picker();
    FilePicker.platform = picker;
    await _studio(tester, size: const Size(760, 960));
    var expectedPickers = 0;
    for (final (label, icon) in [
      ('Document', Icons.description_outlined),
      ('Workbook', Icons.grid_on_outlined),
      ('Presentation', Icons.slideshow_outlined),
      ('PDF', Icons.picture_as_pdf_outlined),
    ]) {
      final switcher = find.byWidgetPredicate(
        (widget) => widget is StudioAppSwitcher && widget.icon == icon,
      );
      await tester.ensureVisible(switcher);
      await tester.tap(switcher);
      await _frames(tester);
      final tab = find.byKey(const ValueKey('ribbon-tab-file'));
      expect(
        find.descendant(of: tab, matching: find.text(label)),
        findsOneWidget,
      );
      await tester.tap(tab);
      await _frames(tester);
      final native = tester.widget<StudioNativeMenus>(
        find.byType(StudioNativeMenus),
      );
      final actions = native.fileGroups.expand((group) => group);
      for (final action in actions) {
        final command = find.byKey(ValueKey('ribbon-file-${action.id}'));
        expect(command, findsOneWidget, reason: '$label ${action.id}');
        expect(
          tester.widget<StudioCmd>(command).onPressed != null,
          action.onSelected != null,
          reason: '$label ${action.id} availability',
        );
      }
      final saveAs = find.byKey(const ValueKey('ribbon-file-save-as'));
      await tester.ensureVisible(saveAs);
      expectedPickers++;
      await tester.runAsync(() async {
        await tester.tap(saveAs);
        for (
          var index = 0;
          index < 160 && picker.saves < expectedPickers;
          index++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
      await _frames(tester);
      expect(picker.saves, expectedPickers, reason: label);
    }
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('the Windows File menu owns Print in the window', (tester) async {
    await _studio(tester);
    await tester.tap(find.byKey(const ValueKey('ribbon-tab-file')));
    await _frames(tester);
    expect(find.byKey(const ValueKey('ribbon-file-print')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('desktop-file-menu')));
    await _frames(tester);
    final print = find.byKey(const ValueKey('desktop-file-print'));
    expect(print, findsOneWidget);
    expect(tester.widget<MenuItemButton>(print).onPressed, isNotNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'touch Share hands a copy of the active edits to the share sheet',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('crisp-file-share');
      addTearDown(() => dir.deleteSync(recursive: true));
      final messenger = tester.binding.defaultBinaryMessenger;
      const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
      const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
      MethodCall? shared;
      messenger.setMockMethodCallHandler(pathChannel, (_) async => dir.path);
      messenger.setMockMethodCallHandler(shareChannel, (call) async {
        shared = call;
        return '';
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(pathChannel, null);
        messenger.setMockMethodCallHandler(shareChannel, null);
      });
      final word = await _studio(tester, size: const Size(760, 960));
      word.insertText('Shared revision');
      await _frames(tester);
      await tester.tap(find.byKey(const ValueKey('ribbon-tab-file')));
      await _frames(tester);
      final share = find.byKey(const ValueKey('ribbon-file-share'));
      await tester.ensureVisible(share);
      await tester.runAsync(() async {
        await tester.tap(share);
        for (var index = 0; index < 120 && shared == null; index++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
      expect(shared?.method, 'share');
      final arguments = shared!.arguments as Map<Object?, Object?>;
      expect(arguments['originWidth'], greaterThan(0));
      final path = (arguments['paths'] as List<Object?>).single! as String;
      final package = OpcPackage.openBytes(File(path).readAsBytesSync());
      expect(
        package.getPart('/word/document.xml')!.readText(),
        contains('Shared revision'),
      );
      expect(path, endsWith('.docx'));
      expect(word.isDirty, isTrue);
      expect(word.canUndo, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  test('recent files persist in order and de-duplicate opened paths', () async {
    final backend = MemoryStudioSettingsBackend();
    final history = StudioRecentFiles(backend);
    await Future.wait([
      history.remember('/Example/first.xlsx', 'first.xlsx'),
      history.remember('/Example/second.pdf', 'second.pdf'),
      history.remember('/Example/first.xlsx', 'first.xlsx'),
    ]);
    final reloaded = StudioRecentFiles(backend);
    expect((await reloaded.read()).map((file) => file.name), [
      'first.xlsx',
      'second.pdf',
    ]);
    await reloaded.clear();
    expect(await history.read(), isEmpty);
  });

  testWidgets('recent files persist and release macOS bookmark access', (
    tester,
  ) async {
    final channel = StudioRecentFiles.channel;
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'bookmark' => 'saved-bookmark',
        'begin' => {'path': '/Example/moved.xlsx', 'token': 'scope-token'},
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final backend = MemoryStudioSettingsBackend();
    final history = StudioRecentFiles(backend);
    await history.remember('/Example/original.xlsx', 'original.xlsx');
    final reopened = StudioRecentFiles(backend);
    final access = await reopened.begin((await reopened.read()).single);
    expect(access.path, '/Example/moved.xlsx');
    await access.close();
    expect(calls.map((call) => (call.method, call.arguments)), [
      ('bookmark', '/Example/original.xlsx'),
      ('begin', 'saved-bookmark'),
      ('end', 'scope-token'),
    ]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Open and Recent reopen a legacy workbook as an XLSX copy', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('crisp-recent-xls');
    addTearDown(() => dir.deleteSync(recursive: true));
    final legacy = File('${dir.path}/legacy.xls');
    final bytes = Uint8List.fromList(
      utf8.encode(
        '<html><table><tr><td>Legacy example</td><td>42</td></tr></table></html>',
      ),
    );
    legacy.writeAsBytesSync(bytes);
    final picker = _Picker()
      ..picked = FilePickerResult([
        PlatformFile(name: 'legacy.xls', path: legacy.path, size: bytes.length),
      ]);
    FilePicker.platform = picker;
    final recent = StudioRecentFiles(MemoryStudioSettingsBackend());
    await _studio(tester, recentFiles: recent);

    SheetEditorController? sheet() {
      final finder = find.byType(QudsSheetEditor);
      if (finder.evaluate().isEmpty) return null;
      return tester.widget<QudsSheetEditor>(finder).controller;
    }

    Future<void> waitForLegacy() async {
      for (
        var i = 0;
        i < 160 && sheet()?.sheet.cellA1('A1').asString != 'Legacy example';
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump(const Duration(milliseconds: 24));
      }
      expect(sheet()?.sheet.cellA1('A1').asString, 'Legacy example');
      await _frames(tester);
    }

    await _fileAction(tester, 'open');
    await waitForLegacy();
    expect((await recent.read()).single.path, legacy.path);
    expect(find.textContaining('legacy.xlsx'), findsWidgets);
    await _fileAction(tester, 'save');
    expect(picker.saves, 1);
    expect(legacy.readAsBytesSync(), bytes);

    await _fileAction(tester, 'new');
    expect(sheet()?.sheet.cellA1('A1').asString, isNot('Legacy example'));
    await _fileAction(tester, 'recent-files');
    await tester.tap(find.widgetWithText(ListTile, 'legacy.xls'));
    await _frames(tester);
    await waitForLegacy();
    expect(picker.opens, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Save As cancellation keeps the document, dirty state and undo', (
    tester,
  ) async {
    final picker = _Picker();
    FilePicker.platform = picker;
    final word = await _studio(tester);
    word.insertText('Unsaved ');
    await _frames(tester);
    final document = word.document;
    final revision = word.contentRevision;
    await _fileAction(tester, 'save-as');
    expect(picker.saves, 1);
    expect(identical(word.document, document), isTrue);
    expect(word.contentRevision, revision);
    expect(word.isDirty, isTrue);
    expect(word.canUndo, isTrue);
    expect(
      find.textContaining('CrispOffice product brief.docx*'),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'New keeps dirty work in its tab and starts without its history',
    (tester) async {
      final word = await _studio(tester);
      word.insertText('Unsaved ');
      await _frames(tester);
      final previous = word.document;
      await _fileAction(tester, 'new');
      expect(find.text('Save changes?'), findsNothing);
      final created = tester
          .widget<QudsWordEditor>(find.byType(QudsWordEditor))
          .controller;
      expect(created, isNot(same(word)));
      expect(created.isDirty, isFalse);
      expect(created.canUndo, isFalse);
      expect(find.text('Document1.docx'), findsWidgets);
      expect(identical(word.document, previous), isTrue);
      expect(word.isDirty, isTrue);
      expect(word.canUndo, isTrue);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'A spreadsheet that cannot be read leaves the open draft and editor alone',
    (tester) async {
      final picker = _Picker()
        ..picked = FilePickerResult(<PlatformFile>[
          PlatformFile(
            name: 'replacement.xlsx',
            size: 1,
            bytes: Uint8List.fromList(<int>[0]),
          ),
        ]);
      FilePicker.platform = picker;
      final word = await _studio(tester);
      final document = word.document;
      await tester.tap(find.byTooltip('Spreadsheets'));
      await _frames(tester);
      final sheet = tester
          .widget<QudsSheetEditor>(find.byType(QudsSheetEditor))
          .controller;
      sheet.beginCellEdit(initial: 'Unsaved cell', replace: true);
      await _frames(tester);
      expect(sheet.isDirty, isTrue);
      await tester.tap(find.byTooltip('Documents'));
      await _frames(tester);
      await _fileAction(tester, 'open');
      for (
        var attempt = 0;
        attempt < 200 && find.byType(QudsWordEditor).evaluate().isEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
      await _frames(tester);
      expect(picker.opens, 1);
      expect(find.text('Save changes?'), findsNothing);
      expect(identical(word.document, document), isTrue);
      expect(sheet.isDirty, isTrue);
      expect(sheet.cellEditor.formulaBar, 'Unsaved cell');
      expect(find.byType(QudsWordEditor), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'macOS opens native dialogs safely and disables modal File actions',
    (tester) async {
      StudioWindow.supported = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      const windowChannel = MethodChannel('window_manager');
      final shown = Completer<void>();
      final windowCalls = <String>[];
      messenger.setMockMethodCallHandler(windowChannel, (call) async {
        windowCalls.add(call.method);
        if (call.method == 'isMinimized') {
          return false;
        }
        if (call.method == 'show') {
          await shown.future;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(
        SystemChannels.menu,
        (call) async => null,
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(windowChannel, null);
        messenger.setMockMethodCallHandler(SystemChannels.menu, null);
      });
      final picker = _Picker();
      FilePicker.platform = picker;
      await _studio(tester);
      expect(
        find.byKey(const ValueKey('native-traffic-light-space')),
        findsOneWidget,
      );
      expect(find.byType(StudioCaptionButton), findsNothing);
      expect(find.byType(StudioFileMenu), findsNothing);
      expect(find.byType(PlatformMenuBar), findsOneWidget);
      final before = tester.widget<StudioNativeMenus>(
        find.byType(StudioNativeMenus),
      );
      expect(
        before.fileGroups
            .expand((group) => group)
            .every((action) => action.onSelected != null),
        isTrue,
      );
      before.onSettings();
      await _frames(tester);
      expect(windowCalls.where((method) => method == 'show'), hasLength(1));
      expect(find.byType(AlertDialog), findsNothing);
      before.onAbout();
      expect(windowCalls.where((method) => method == 'show'), hasLength(1));
      shown.complete();
      await _frames(tester);
      expect(windowCalls.where((method) => method == 'focus'), hasLength(1));
      expect(find.byType(AlertDialog), findsOneWidget);
      final during = tester.widget<StudioNativeMenus>(
        find.byType(StudioNativeMenus),
      );
      expect(
        during.fileGroups
            .expand((group) => group)
            .every((action) => action.onSelected == null),
        isTrue,
      );
      // Stale native/shortcut callbacks must also check the current route.
      before.fileGroups.first
          .singleWhere((action) => action.id == 'open')
          .onSelected!();
      await _frames(tester);
      expect(picker.opens, 0);
      expect(tester.takeException(), isNull);
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await _frames(tester);
      before.onAbout();
      await _frames(tester);
      expect(find.byType(StudioAboutDialog), findsOneWidget);
      expect(windowCalls.where((method) => method == 'show'), hasLength(2));
      expect(windowCalls.where((method) => method == 'focus'), hasLength(2));
      final close = find.byKey(const ValueKey('studio-about-close'));
      expect(close.hitTestable(), findsOneWidget);
      await tester.tap(close);
      await _frames(tester);
      expect(find.byType(StudioAboutDialog), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

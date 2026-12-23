import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as paths;
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_document_recovery.dart';
import 'package:quds_office_studio/studio_document_session.dart';
import 'package:quds_office_studio/studio_recent_files.dart';
import 'package:quds_office_studio/studio_ribbon_preferences.dart';
import 'package:quds_office_studio/studio_settings.dart';
import 'package:quds_office_studio/studio_window.dart';
import 'package:quds_office_studio/suite_workspace.dart';

final class _WordPicker extends FilePicker {
  File? input;
  String? destination;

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
    final file = input;
    if (file == null) return null;
    return FilePickerResult([
      PlatformFile(
        name: paths.basename(file.path),
        path: file.path,
        size: file.lengthSync(),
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
  }) async => destination;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Windows canvas routes images and DOCX drops by file type', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('crisp-win-drop-');
    final image = File(paths.join(directory.path, 'image.png'))
      ..writeAsBytesSync(PngBytes.studioCard(width: 40, height: 20));
    final docx = File(paths.join(directory.path, 'Dropped.DOCX'))
      ..writeAsBytesSync(
        WordSerializer().writeBytes(WmlDocument.empty(text: 'Dropped report')),
      );
    final preferences = StudioRibbonPreferences(persist: false);
    await tester.binding.setSurfaceSize(const Size(1440, 1000));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      preferences.dispose();
      await tester.binding.setSurfaceSize(null);
      directory.deleteSync(recursive: true);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SuiteWorkspace(
          initialWord: (name: 'Draft.docx', document: WmlDocument.empty()),
          settingsStore: StudioSettingsStore(
            backend: MemoryStudioSettingsBackend(),
          ),
          ribbonPreferences: preferences,
          recentFiles: StudioRecentFiles(MemoryStudioSettingsBackend()),
        ),
      ),
    );
    await tester.pump();
    final editor = find.byType(QudsWordEditor);
    WordEditorController word() =>
        tester.widget<QudsWordEditor>(editor).controller;
    word().proofing.enabled = false;
    final canvas = find.descendant(
      of: editor,
      matching: find.byType(DropTarget),
    );
    final workspace = find.ancestor(
      of: editor,
      matching: find.byType(DropTarget),
    );
    Future<void> drop(File file, bool Function() ready) async {
      final point = tester.getCenter(canvas);
      final details = DropDoneDetails(
        files: [DropItemFile(file.path, name: paths.basename(file.path))],
        localPosition: tester.getSize(canvas).center(Offset.zero),
        globalPosition: point,
      );
      final targets = [
        tester.widget<DropTarget>(workspace),
        tester.widget<DropTarget>(canvas),
      ];
      await tester.runAsync(() async {
        for (final target in targets) {
          target.onDragDone!(details);
        }
        final elapsed = Stopwatch()..start();
        while (!ready() && elapsed.elapsed < const Duration(seconds: 10)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump(const Duration(milliseconds: 20));
        }
      });
      expect(ready(), isTrue);
      expect(find.textContaining('Some images could not'), findsNothing);
      expect(find.textContaining('Drop a supported document'), findsNothing);
    }

    await drop(image, () => word().document.inlineVisuals.isNotEmpty);
    await drop(
      docx,
      () => word().document.paragraphs.first.text == 'Dropped report',
    );
    expect(find.text('Dropped.DOCX'), findsWidgets);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  test('replacement invalidates callbacks from the previous untitled file', () {
    final session = StudioDocumentSession<Object>('Document1.docx');
    final original = session.documentId;
    final controller = Object();
    session.controller = controller;

    session.replace('Document1.docx');

    expect(session.owns(original), isFalse);
    expect(session.owns(session.documentId), isTrue);
    expect(session.controller, same(controller));
    expect(session.writablePath, isNull);
    expect(session.matchesPath(null), isFalse);
  });

  test('converted source and save destination have distinct lifetimes', () {
    final session = StudioDocumentSession<Object>('Book1.xlsx');
    session.replace('Example.xlsx', sourceIdentity: '/files/Example.xls');
    final document = session.documentId;

    expect(session.matchesPath('/files/Example.xls'), isTrue);
    expect(session.writablePath, isNull);

    session.recordSave(
      '/files/Example.xlsx',
      name: 'Example.xlsx',
      sourceIdentity: '/files/Example.xlsx',
    );

    expect(session.matchesPath('/files/Example.xls'), isFalse);
    expect(session.matchesPath('/files/Example.xlsx'), isTrue);
    expect(session.writablePath, '/files/Example.xlsx');
    expect(session.owns(document), isTrue);
  });

  test('replacing a file releases its scoped access exactly once', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final released = <String>[];
    messenger.setMockMethodCallHandler(StudioRecentFiles.channel, (call) async {
      expect(call.method, 'end');
      released.add(call.arguments as String);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(StudioRecentFiles.channel, null),
    );
    final session = StudioDocumentSession<Object>('Document1.docx');
    const scoped = StudioRecentAccess('/files/a.docx', 'scope');
    session.replace(
      'a.docx',
      sourceIdentity: scoped.path,
      writablePath: scoped.path,
      access: scoped,
    );
    session.recordSave(
      scoped.path,
      name: 'a.docx',
      sourceIdentity: scoped.path,
    );
    expect(session.hasAccess(scoped), isTrue);

    session.replace('Document1.docx');
    session.releaseAccess();

    expect(session.hasAccess(scoped), isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(released, ['scope']);
  });

  test(
    'two recovery copies survive a restart and resolve independently',
    () async {
      final directory = await Directory.systemTemp.createTemp('word-recovery');
      addTearDown(() => directory.delete(recursive: true));
      final writer = StudioDocumentRecovery(directory);
      final serializer = WordSerializer();
      Uint8List snapshot(String content) =>
          serializer.writeBytes(WmlDocument.empty(text: content));

      final first = await writer.write(
        'Notes.docx',
        snapshot('First unsaved edit'),
      );
      final second = await writer.write(
        'Notes.docx',
        snapshot('Second unsaved edit'),
      );
      expect(first, isNot(second));
      await writer.write(
        'Notes.docx',
        snapshot('Updated first edit'),
        id: first,
      );
      final partial = await directory.createTemp('writing-');
      await File(paths.join(partial.path, 'copy')).writeAsString('interrupted');

      final nextLaunch = StudioDocumentRecovery(directory);
      final copies = {
        for (final copy in await nextLaunch.list()) copy.id: copy,
      };
      expect(copies.keys, unorderedEquals([first, second]));
      Future<String> recover(String id) async => WordDeserializer()
          .readBytes(await nextLaunch.read(copies[id]!))
          .paragraphs
          .single
          .text;
      expect(await recover(first), 'Updated first edit');
      expect(await recover(second), 'Second unsaved edit');

      await nextLaunch.delete(copies[first]!);
      expect((await nextLaunch.list()).single.id, second);
      expect(await recover(second), 'Second unsaved edit');
    },
  );

  testWidgets('same-editor documents save, close and recover independently', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync(
      'crisp-multi-session',
    );
    final serializer = WordSerializer();
    File write(String name, String content) =>
        File(paths.join(directory.path, name))..writeAsBytesSync(
          serializer.writeBytes(WmlDocument.empty(text: content)),
        );
    final first = write('First.docx', 'First original');
    final second = write('Second.docx', 'Second original');
    final firstBytes = first.readAsBytesSync();
    final recoveryDirectory = Directory(paths.join(directory.path, 'recovery'));
    final recovery = StudioDocumentRecovery(recoveryDirectory);
    final picker = _WordPicker()..input = first;
    FilePicker.platform = picker;
    final supported = StudioWindow.supported;
    StudioWindow.supported = false;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.menu, (_) async => null);
    final preferences = StudioRibbonPreferences(persist: false);
    await tester.binding.setSurfaceSize(const Size(1440, 1000));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      preferences.dispose();
      FilePicker.platform = FilePickerIO();
      StudioWindow.supported = supported;
      messenger.setMockMethodCallHandler(SystemChannels.menu, null);
      await tester.binding.setSurfaceSize(null);
      directory.deleteSync(recursive: true);
    });

    Future<void> startWorkspace() => tester.pumpWidget(
      MaterialApp(
        home: SuiteWorkspace(
          ribbonPreferences: preferences,
          settingsStore: StudioSettingsStore(
            backend: MemoryStudioSettingsBackend(),
          ),
          recentFiles: StudioRecentFiles(MemoryStudioSettingsBackend()),
          documentRecovery: StudioDocumentRecovery(recoveryDirectory),
        ),
      ),
    );
    await startWorkspace();
    await tester.pump();

    WordEditorController word() =>
        tester.widget<QudsWordEditor>(find.byType(QudsWordEditor)).controller;
    String? text() => find.byType(QudsWordEditor).evaluate().length == 1
        ? word().document.paragraphs.first.text
        : null;
    Future<void> waitFor(bool Function() ready) async {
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

    Future<void> command(String name) async {
      final command = find.byKey(ValueKey('ribbon-file-$name'));
      if (command.evaluate().isEmpty) {
        await tester.tap(find.byKey(const ValueKey('ribbon-tab-file')));
        await tester.pump(const Duration(milliseconds: 350));
      }
      await tester.ensureVisible(command);
      await tester.tap(command);
      await tester.pump(const Duration(milliseconds: 350));
    }

    Future<void> keyboard(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
    }

    void edit(String replacement) {
      word()
        ..selectAll()
        ..insertText(replacement);
    }

    word().proofing.enabled = false;
    await command('open');
    await waitFor(() => text() == 'First original');
    final firstController = word();
    edit('First unsaved');

    picker.input = second;
    await command('open');
    await waitFor(() => text() == 'Second original');
    final secondController = word();
    expect(secondController, isNot(same(firstController)));
    edit('Second saved');

    picker.destination = first.path;
    await command('save-as');
    await waitFor(
      () => find
          .text('That file is already open in another document.')
          .evaluate()
          .isNotEmpty,
    );
    expect(first.readAsBytesSync(), firstBytes);
    expect(secondController.isDirty, isTrue);

    await keyboard(LogicalKeyboardKey.keyS);
    await waitFor(() => !secondController.isDirty);
    await tester.pump(const Duration(milliseconds: 350));

    await tester.tap(find.byKey(const ValueKey('document-tab-0')));
    await waitFor(() => text() != null && identical(word(), firstController));
    expect(text(), 'First unsaved');
    expect(firstController.isDirty, isTrue);

    // Reopening an existing path selects its retained controller.
    await command('open');
    await waitFor(() => text() != null && identical(word(), secondController));
    expect(text(), 'Second saved');

    await keyboard(LogicalKeyboardKey.keyW);
    await waitFor(() => text() != null && identical(word(), firstController));
    expect(text(), 'First unsaved');
    expect(firstController.isDirty, isTrue);
    expect(find.byKey(const ValueKey('studio-closed-file')), findsNothing);

    await command('open');
    await waitFor(() => text() == 'Second saved');
    expect(word(), isNot(same(secondController)));
    expect(word().isDirty, isFalse);
    expect(firstController.document.paragraphs.first.text, 'First unsaved');
    expect(firstController.isDirty, isTrue);

    Future<void> checkpoint(int count) async {
      await command('create-recovery-copy');
      final deadline = Stopwatch()..start();
      while (deadline.elapsed < const Duration(seconds: 15)) {
        await tester.pump(const Duration(milliseconds: 25));
        final copies = await tester.runAsync(recovery.list);
        if (copies?.length == count) {
          // The copy is on disk before the app has finished saving.
          await waitFor(
            () => find.textContaining('Saving ').evaluate().isEmpty,
          );
          await tester.pump(const Duration(milliseconds: 350));
          return;
        }
      }
      fail('The workspace did not write recovery copy $count.');
    }

    edit('Second unsaved recovery edit');
    await checkpoint(1);
    await tester.tap(find.byKey(const ValueKey('document-tab-0')));
    await waitFor(() => text() == 'First unsaved');
    await checkpoint(2);
    // Drop all live controllers before opening the on-disk recovery copies.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await startWorkspace();
    await tester.pump();

    Future<void> restore(String name, String content) async {
      await command('restore-recovery-copy');
      await waitFor(() => find.text(name).evaluate().isNotEmpty);
      await tester.tap(find.text(name).last);
      await waitFor(() => text() == content);
    }

    await restore('First.docx', 'First unsaved');
    final restoredFirst = word();
    await restore('Second.docx', 'Second unsaved recovery edit');
    expect(word(), isNot(same(restoredFirst)));
    expect(restoredFirst.document.paragraphs.first.text, 'First unsaved');
    expect(first.readAsBytesSync(), firstBytes);
    expect(
      WordDeserializer()
          .readBytes(second.readAsBytesSync())
          .paragraphs
          .first
          .text,
      'Second saved',
    );

    await keyboard(LogicalKeyboardKey.keyW);
    await waitFor(() => find.text('Save changes?').evaluate().isNotEmpty);
    expect(text(), 'Second unsaved recovery edit');
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 350));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('dropping a file alias preserves edits in the open document', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('crisp-session-test');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File(paths.join(directory.path, 'original.docx'));
    final Uint8List bytes = WordSerializer().writeBytes(
      WmlDocument.empty(text: 'Original document'),
    );
    file.writeAsBytesSync(bytes);
    final alias = Platform.isWindows
        ? paths.join(directory.path, '.', 'original.docx')
        : paths.join(directory.path, 'alias.docx');
    // A Windows symlink may require elevated privileges.
    if (!Platform.isWindows) {
      Link(alias).createSync(file.path);
    }

    final supported = StudioWindow.supported;
    StudioWindow.supported = false;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.menu, (_) async => null);
    var grants = 0;
    final released = <String>[];
    messenger.setMockMethodCallHandler(StudioRecentFiles.channel, (call) async {
      switch (call.method) {
        case 'begin':
          grants++;
          return {
            'path': grants == 1 ? file.path : alias,
            'token': 'drop-$grants',
          };
        case 'end':
          released.add(call.arguments as String);
        case 'bookmark':
          break;
      }
      return null;
    });
    final preferences = StudioRibbonPreferences(persist: false);
    await tester.binding.setSurfaceSize(const Size(1440, 1000));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      preferences.dispose();
      StudioWindow.supported = supported;
      messenger.setMockMethodCallHandler(SystemChannels.menu, null);
      messenger.setMockMethodCallHandler(StudioRecentFiles.channel, null);
      await tester.binding.setSurfaceSize(null);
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

    WordEditorController word() =>
        tester.widget<QudsWordEditor>(find.byType(QudsWordEditor)).controller;
    word().proofing.enabled = false;

    Future<void> drop(String path, {bool withBookmark = false}) async {
      final target = tester.widget<DropTarget>(find.byType(DropTarget).first);
      await tester.runAsync(() async {
        target.onDragDone!(
          DropDoneDetails(
            files: [
              DropItemFile(
                path,
                name: paths.basename(path),
                extraAppleBookmark: withBookmark
                    ? Uint8List.fromList([1])
                    : null,
              ),
            ],
            localPosition: Offset.zero,
            globalPosition: Offset.zero,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 25));
      });
    }

    Future<void> waitFor(bool Function() ready) async {
      final elapsed = Stopwatch()..start();
      while (elapsed.elapsed < const Duration(seconds: 15)) {
        await tester.pump(const Duration(milliseconds: 20));
        if (ready()) return;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      fail('The workspace did not finish opening the dropped document.');
    }

    await drop(file.path, withBookmark: true);
    await waitFor(
      () =>
          find.byType(QudsWordEditor).evaluate().length == 1 &&
          word().document.paragraphs.first.text == 'Original document',
    );
    await tester.pump();
    expect(word().document.paragraphs.first.text, 'Original document');
    expect(grants, 1);
    expect(released, isEmpty);

    final controller = word();
    controller.selectAll();
    controller.insertText('Edited document');
    expect(controller.isDirty, isTrue);
    await tester.pump();

    await drop(alias, withBookmark: true);
    await waitFor(() => released.contains('drop-2'));
    expect(released, ['drop-2']);

    expect(find.byType(AlertDialog), findsNothing);
    expect(word(), same(controller));
    expect(controller.document.paragraphs.first.text, 'Edited document');
    expect(controller.isDirty, isTrue);

    final otherDirectory = Directory(paths.join(directory.path, 'other'))
      ..createSync();
    final other = File(paths.join(otherDirectory.path, 'original.docx'))
      ..writeAsBytesSync(bytes);
    await drop(other.path);
    await waitFor(
      () =>
          find.byType(QudsWordEditor).evaluate().length == 1 &&
          !identical(word(), controller),
    );
    await tester.pump(const Duration(milliseconds: 350));
    // A different file gets its own tab, so there is nothing to ask.
    expect(find.byType(AlertDialog), findsNothing);
    expect(word().document.paragraphs.first.text, 'Original document');
    expect(controller.document.paragraphs.first.text, 'Edited document');
    expect(controller.isDirty, isTrue);
    expect(released, ['drop-2']);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(released, ['drop-2', 'drop-1']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}

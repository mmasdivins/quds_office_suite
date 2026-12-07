import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

/// Desktop editing basics: IME view id, caret on blank lines, scroll to the
/// caret, theme selection, word / line / document navigation and pasting
/// pictures copied in other applications.
void main() {
  Future<void> pumpEditor(
    WidgetTester tester,
    WordEditorController controller, {
    double height = 600,
  }) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 800,
          height: height,
          child: QudsWordEditor(controller: controller),
        ),
      ),
    );
    await tester.tap(find.byType(WordCanvas));
    await tester.pump();
  }

  Future<void> pressWith(
    WidgetTester tester,
    LogicalKeyboardKey modifier,
    LogicalKeyboardKey key,
  ) async {
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(modifier);
    await tester.pump();
  }

  testWidgets('the IME client is registered with the view id', (
    WidgetTester tester,
  ) async {
    final WordEditorController controller = WordEditorController();
    await pumpEditor(tester, controller);
    final MethodCall setClient = tester.testTextInput.log.lastWhere(
      (MethodCall call) => call.method == 'TextInput.setClient',
    );
    final List<Object?> args = setClient.arguments as List<Object?>;
    final Map<Object?, Object?> configuration =
        args[1]! as Map<Object?, Object?>;
    expect(configuration['viewId'], tester.view.viewId);
  });

  test('empty and whitespace-only paragraphs get a laid-out line', () {
    final WordEditorController controller = WordEditorController();
    List<LaidOutLine> lines() => <LaidOutLine>[
      for (final LaidOutPage page in controller.laidOut.pages) ...page.lines,
    ];
    expect(lines().where((LaidOutLine l) => l.paragraphIndex == 0), hasLength(1));

    controller.insertText('Hello');
    controller.insertParagraphBreak();
    expect(controller.caret.paragraphIndex, 1);
    expect(lines().where((LaidOutLine l) => l.paragraphIndex == 1), hasLength(1));

    controller.insertText('   ');
    expect(lines().where((LaidOutLine l) => l.paragraphIndex == 1), hasLength(1));
  });

  testWidgets('Enter past the bottom scrolls the caret into view', (
    WidgetTester tester,
  ) async {
    final WordEditorController controller = WordEditorController();
    await pumpEditor(tester, controller, height: 400);
    expect(controller.viewport.origin.dy, 0);
    for (int i = 0; i < 60; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    }
    await tester.pump();
    expect(controller.caret.paragraphIndex, 60);
    expect(controller.viewport.origin.dy, greaterThan(0));

    // Ctrl+Home goes back to the top of the document.
    await pressWith(
      tester,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.home,
    );
    expect(controller.caret.paragraphIndex, 0);
    expect(controller.viewport.origin.dy, 0);
  });

  test('Ctrl+Arrow jumps to word edges and crosses paragraphs', () {
    final WordEditorController controller = WordEditorController(
      document: WmlDocument.empty(text: 'Hello world, foo'),
    );
    controller.caret
      ..logicalIndex = 0
      ..collapseSelection();
    controller.moveCaretWord(forward: true);
    expect(controller.caret.logicalIndex, 5);
    controller.moveCaretWord(forward: true);
    expect(controller.caret.logicalIndex, 11);
    controller.moveCaretWord(forward: true);
    expect(controller.caret.logicalIndex, 16);
    controller.moveCaretWord(forward: false, extend: true);
    expect(controller.caret.logicalIndex, 13);
    expect(controller.caret.isCollapsed, isFalse);
    controller.moveCaretWord(forward: false);
    expect(controller.caret.logicalIndex, 6);
    expect(controller.caret.isCollapsed, isTrue);

    controller.insertParagraphBreak();
    controller.caret
      ..logicalIndex = 0
      ..collapseSelection();
    controller.moveCaretWord(forward: false);
    expect(controller.caret.paragraphIndex, 0);
    expect(controller.caret.logicalIndex, 6);
  });

  testWidgets('Ctrl+Right, Home, End and Shift extend from the keyboard', (
    WidgetTester tester,
  ) async {
    final WordEditorController controller = WordEditorController(
      document: WmlDocument.empty(text: 'Hello world'),
    );
    controller.caret
      ..logicalIndex = 0
      ..collapseSelection();
    await pumpEditor(tester, controller);
    controller.caret
      ..paragraphIndex = 0
      ..logicalIndex = 0
      ..collapseSelection();

    await pressWith(
      tester,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.arrowRight,
    );
    expect(controller.caret.logicalIndex, 5);

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(controller.caret.logicalIndex, 11);

    await pressWith(
      tester,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.home,
    );
    expect(controller.caret.logicalIndex, 0);
    expect(controller.caret.selectionAnchor, 11);
  });

  test('Home and End stay on the wrapped line', () {
    final WordEditorController controller = WordEditorController(
      document: WmlDocument.empty(text: List<String>.filled(60, 'word').join(' ')),
    );
    final List<LaidOutLine> lines = controller.laidOut.pages.first.lines;
    expect(lines.length, greaterThan(1));
    final ({int min, int max}) second = CaretEngine.logicalSpan(lines[1]);
    controller.caret
      ..logicalIndex = second.min + 2
      ..collapseSelection();
    controller.moveCaretLineEdge(end: false);
    expect(controller.caret.logicalIndex, second.min);
    controller.moveCaretLineEdge(end: true);
    expect(controller.caret.logicalIndex, second.max - 1);
    expect(
      controller.caret.isOnLine(lines[1], lastOfParagraph: false),
      isTrue,
    );
  });

  test('Ctrl+Backspace and Ctrl+Delete delete a word', () {
    final WordEditorController controller = WordEditorController(
      document: WmlDocument.empty(text: 'Hello big world'),
    );
    controller.caret
      ..logicalIndex = 15
      ..collapseSelection();
    controller.deleteWord(backward: true);
    expect(controller.document.paragraphs.first.text, 'Hello big ');
    controller.caret
      ..logicalIndex = 0
      ..collapseSelection();
    controller.deleteWord(backward: false);
    expect(controller.document.paragraphs.first.text, ' big ');
  });

  test('text selection is painted with the theme selection fill', () {
    expect(OfficeTheme.light.selectionFill.a, lessThan(0.5));
  });

  group('external picture paste', () {
    tearDown(() {
      OfficeClipboard.instance
        ..systemReader = null
        ..clear();
    });

    Uint8List pngHeader(int width, int height) {
      final ByteData data = ByteData(33);
      const List<int> signature = <int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      ];
      for (int i = 0; i < signature.length; i++) {
        data.setUint8(i, signature[i]);
      }
      data.setUint32(16, width);
      data.setUint32(20, height);
      return data.buffer.asUint8List();
    }

    test('fromImageBytes keeps the natural size in points', () {
      final OfficeClipboardPayload? payload =
          OfficeClipboardPayload.fromImageBytes(pngHeader(96, 48));
      expect(payload, isNotNull);
      expect(payload!.visual!.kind, OfficeVisualKind.picture);
      expect(payload.visual!.width, 72);
      expect(payload.visual!.height, 36);
      expect(
        OfficeClipboardPayload.fromImageBytes(Uint8List.fromList(<int>[1, 2])),
        isNull,
      );
    });

    testWidgets('the host reader pastes a picture capped to the text width', (
      WidgetTester tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async => null,
      );
      final WordEditorController controller = WordEditorController(
        document: WmlDocument.empty(text: 'Hi'),
      );
      OfficeClipboard.instance.systemReader = () async =>
          OfficeClipboardPayload.fromImageBytes(pngHeader(4000, 2000));
      await controller.pasteFromClipboard();
      final List<WmlVisual> visuals = controller.visuals;
      expect(visuals, hasLength(1));
      final double textWidth = controller.document.sections.first.contentWidth;
      expect(visuals.first.visual.width, closeTo(textWidth, 0.01));
      expect(visuals.first.visual.height, closeTo(textWidth / 2, 0.01));
    });

    testWidgets('a null host reader falls back to text', (
      WidgetTester tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async => call.method == 'Clipboard.getData'
            ? <String, Object?>{'text': 'pasted'}
            : null,
      );
      final WordEditorController controller = WordEditorController(
        document: WmlDocument.empty(text: ''),
      );
      OfficeClipboard.instance.systemReader = () async => null;
      await controller.pasteFromClipboard();
      expect(controller.document.paragraphs.first.text, 'pasted');
    });
  });
}

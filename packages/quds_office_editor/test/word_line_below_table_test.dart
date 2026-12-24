import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

/// A reopened document whose last block is a table, as other programs and
/// earlier editor versions save it.
WordEditorController _endingWithTable() {
  final source = WordEditorController(
    document: WmlDocument.empty(text: 'Alpha'),
  )..insertTable(rows: 2, columns: 2, fitPage: true, focusFirstCell: true);
  source.document.sections.first.blocks.removeLast();
  final controller = WordEditorController.fromBytes(source.saveBytes());
  source.dispose();
  expect(controller.document.sections.last.blocks.last, isA<WmlTable>());
  return controller;
}

Future<Rect> _show(WidgetTester tester, WordEditorController controller) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: QudsWordEditor(controller: controller, enableLiveProofing: false),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
  return tester.getRect(find.byType(QudsWordEditor));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a click below a final table adds a line to type in', (
    tester,
  ) async {
    final controller = _endingWithTable();
    final view = await _show(tester, controller);
    final below = Offset(view.center.dx - 150, view.bottom - 200);
    await tester.tapAt(below);
    await tester.pump(const Duration(milliseconds: 400));

    final blocks = controller.document.sections.last.blocks;
    expect(blocks, hasLength(3));
    expect(controller.isInTable, isFalse);
    controller.insertText('Below');
    expect((blocks.last as WmlParagraph).text, 'Below');

    // Another click reuses the line.
    await tester.tapAt(below);
    await tester.pump(const Duration(milliseconds: 400));
    expect(blocks, hasLength(3));

    controller.undo();
    controller.undo();
    expect(blocks.last, isA<WmlTable>());
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('a click inside a final table or while reading adds nothing', (
    tester,
  ) async {
    final controller = _endingWithTable();
    final view = await _show(tester, controller);
    final blocks = controller.document.sections.last.blocks;
    await tester.tapAt(Offset(view.center.dx - 150, view.top + 150));
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.isInTable, isTrue);
    expect(blocks, hasLength(2));

    controller.setMode(OfficeInteractionMode.selecting);
    await tester.pump();
    await tester.tapAt(Offset(view.center.dx - 150, view.bottom - 200));
    await tester.pump(const Duration(milliseconds: 400));
    expect(blocks, hasLength(2));
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  test('arrow down leaves a final table', () {
    final controller = _endingWithTable();
    addTearDown(controller.dispose);
    controller.caret
      ..paragraphIndex = 4
      ..logicalIndex = 0
      ..collapseSelection();
    expect(controller.isInTable, isTrue);

    controller.moveCaretLine(1);

    expect(controller.isInTable, isFalse);
    expect(controller.document.sections.last.blocks, hasLength(3));
  });

  test('a table inserted right before another keeps a line between them', () {
    final controller = _endingWithTable();
    addTearDown(controller.dispose);
    controller.caret
      ..paragraphIndex = 0
      ..logicalIndex = 5
      ..collapseSelection();

    controller.insertTable(rows: 1, columns: 1);

    final blocks = controller.document.sections.last.blocks;
    expect(blocks[1], isA<WmlTable>());
    expect(blocks[2], isA<WmlParagraph>());
    expect(blocks[3], isA<WmlTable>());
  });
}

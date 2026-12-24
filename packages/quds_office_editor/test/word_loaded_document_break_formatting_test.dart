import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

/// A document that went through DOCX, so its paragraph carries an authored
/// paragraph mark (`w:pPr/w:rPr`), like every file a host opens.
WordEditorController _loaded(String text) {
  final source = WordEditorController(document: WmlDocument.empty(text: text));
  source.document.paragraphs.single.properties.importedParagraphMark =
      WmlRunProps()
        ..asciiFont = 'Calibri'
        ..fontSizeHalfPoints = 22;
  final bytes = source.saveBytes();
  source.dispose();
  final controller = WordEditorController.fromBytes(bytes);
  addTearDown(controller.dispose);
  expect(
    controller.document.paragraphs.single.properties.importedParagraphMark,
    isNotNull,
  );
  return controller;
}

void _format(WmlRunProps props) {
  props
    ..bold = true
    ..italic = true
    ..underline = WmlUnderline.single
    ..strike = true
    ..fontSizeHalfPoints = 40
    ..color = 'FF0000'
    ..asciiFont = 'Georgia'
    ..csFont = 'Georgia';
}

void _expectFormat(WmlRunProps props) {
  expect(props.bold, isTrue);
  expect(props.italic, isTrue);
  expect(props.underline, WmlUnderline.single);
  expect(props.strike, isTrue);
  expect(props.fontSizeHalfPoints, 40);
  expect(props.color, 'FF0000');
  expect(props.asciiFont, 'Georgia');
}

void _caretAt(WordEditorController controller, int paragraph, int index) {
  controller.caret
    ..paragraphIndex = paragraph
    ..logicalIndex = index
    ..collapseSelection();
}

WmlRunProps _propsOf(WmlParagraph paragraph) => paragraph.inlines
    .whereType<WmlRun>()
    .lastWhere((run) => run.text.isNotEmpty)
    .properties;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Enter continues the format applied to a loaded paragraph', () {
    final controller = _loaded('Alpha');
    controller.selectAll();
    controller.applyRunFormat(_format);
    _caretAt(controller, 0, 5);

    controller.insertParagraphBreak();
    _expectFormat(controller.activeRunProps);
    controller.insertText('Beta');

    final last = controller.document.paragraphs.last;
    expect(last.text, 'Beta');
    _expectFormat(_propsOf(last));
    final reopened = WordDeserializer().readBytes(controller.saveBytes());
    _expectFormat(_propsOf(reopened.paragraphs.last));
  });

  test('several Enters keep the format and a later change wins', () {
    final controller = _loaded('Alpha');
    controller.selectAll();
    controller.applyRunFormat(_format);
    _caretAt(controller, 0, 5);
    controller.insertParagraphBreak();
    controller.insertParagraphBreak();
    controller.insertText('Beta');
    _expectFormat(_propsOf(controller.document.paragraphs.last));

    controller.caret
      ..selectionAnchorParagraph = 2
      ..selectionAnchor = 0;
    controller.applyRunFormat((props) => props.color = '0070C0');
    _caretAt(controller, 2, 4);
    controller.insertParagraphBreak();
    controller.insertText('Gamma');

    expect(_propsOf(controller.document.paragraphs.last).color, '0070C0');
  });

  test('a line break continues the applied format', () {
    final controller = _loaded('Alpha');
    controller.selectAll();
    controller.applyRunFormat(_format);
    _caretAt(controller, 0, 5);
    controller.insertText('\n');
    controller.insertText('Beta');
    _expectFormat(_propsOf(controller.document.paragraphs.last));
  });

  test('formatting an empty paragraph applies to the text typed in it', () {
    final controller = _loaded('Alpha');
    _caretAt(controller, 0, 5);
    controller.insertParagraphBreak();

    controller.applyRunFormat(_format);
    _expectFormat(controller.activeRunProps);
    controller.insertText('Beta');
    _expectFormat(_propsOf(controller.document.paragraphs.last));

    controller.undo();
    final reopened = WordEditorController.fromBytes(controller.saveBytes());
    addTearDown(reopened.dispose);
    _caretAt(reopened, 1, 0);
    _expectFormat(reopened.activeRunProps);
    controller.undo();
    expect(controller.activeRunProps.color, isNot('FF0000'));
    controller.redo();
    _expectFormat(controller.activeRunProps);
  });

  test('a selection formats the empty paragraphs it covers', () {
    final controller = _loaded('Alpha');
    _caretAt(controller, 0, 5);
    controller.insertParagraphBreak();
    controller.insertParagraphBreak();
    controller.insertText('Beta');
    controller.selectAll();
    controller.applyRunFormat(_format);

    _caretAt(controller, 1, 0);
    controller.insertText('Middle');

    _expectFormat(_propsOf(controller.document.paragraphs.elementAt(1)));
  });

  test('splitting in the middle keeps the authored mark on the tail', () {
    final controller = _loaded('Alpha');
    controller.caret
      ..paragraphIndex = 0
      ..logicalIndex = 2
      ..selectionAnchorParagraph = 0
      ..selectionAnchor = 0;
    controller.applyRunFormat(_format);
    _caretAt(controller, 0, 2);

    controller.insertParagraphBreak();

    final last = controller.document.paragraphs.last;
    expect(last.text, 'pha');
    expect(last.properties.importedParagraphMark?.fontSizeHalfPoints, 22);
    expect(_propsOf(last).color, isNot('FF0000'));
  });

  test('a table continues the text format and leaves a line below', () {
    final controller = _loaded('Alpha');
    controller.selectAll();
    controller.applyRunFormat(_format);
    _caretAt(controller, 0, 5);

    controller.insertTable(
      rows: 2,
      columns: 2,
      fitPage: true,
      focusFirstCell: true,
    );
    controller.insertText('Cell');

    final blocks = controller.document.sections.first.blocks;
    expect(blocks, hasLength(3));
    final cell = (blocks[1] as WmlTable).rows.first.cells.first;
    final paragraph = cell.blocks.single as WmlParagraph;
    expect(paragraph.text, 'Cell');
    _expectFormat(_propsOf(paragraph));
    expect((blocks[2] as WmlParagraph).text, isEmpty);

    final reopened = WordDeserializer().readBytes(controller.saveBytes());
    final table = reopened.sections.first.blocks.whereType<WmlTable>().single;
    expect(table.rows, hasLength(2));
    expect(reopened.sections.first.blocks.last, isA<WmlParagraph>());

    controller.undo();
    controller.undo();
    expect(controller.document.sections.first.blocks, hasLength(1));
  });

  test('a table before other text adds no extra line', () {
    final controller = _loaded('Alpha');
    _caretAt(controller, 0, 5);
    controller.insertParagraphBreak();
    controller.insertText('Beta');
    _caretAt(controller, 0, 5);

    controller.insertTable(rows: 1, columns: 1);

    expect(controller.document.sections.first.blocks, hasLength(3));
    expect(controller.isInTable, isTrue);
  });

  test('Enter after a hyperlink does not continue the link format', () {
    final controller = _loaded('Alpha');
    _caretAt(controller, 0, 5);
    controller.insertHyperlink(text: 'link', target: 'https://example.com');
    _caretAt(controller, 0, controller.document.paragraphs.first.text.length);

    controller.insertParagraphBreak();
    controller.insertText('Beta');

    final run = controller.document.paragraphs.last.inlines
        .whereType<WmlRun>()
        .lastWhere((run) => run.text.isNotEmpty);
    expect(run.hyperlink, isNull);
    expect(run.properties.underline, WmlUnderline.none);
  });
}

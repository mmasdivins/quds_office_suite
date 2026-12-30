import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

// ignore: avoid_relative_lib_imports
import '../../quds_office_engine/test/support/word_report_fixture.dart';

void main() {
  late ReportDesignerController c;
  final Uint8List docx = wordDocx(
    <String>[
      wordParagraph(
        'Terms of {{customer}}',
        paragraph: '<w:pStyle w:val="Heading1"/>',
      ),
      for (int i = 0; i < 20; i++) wordParagraph('Clause $i of the contract'),
    ].join(),
  );

  setUp(() => c = ReportDesignerController());
  tearDown(() => c.dispose());

  ReportWordElement add() {
    if (c.template.band(ReportBandKind.reportHeader) == null) {
      c.addBand(ReportBandKind.reportHeader);
    }
    return c.addElement(
          ReportDesignTool.word,
          ReportBandKind.reportHeader,
          const ReportRect(60, 0, 0, 0),
        )!
        as ReportWordElement;
  }

  Iterable<String> keys() => c.properties.map((ReportProperty p) => p.key);

  test('imports, replaces and removes a document, with undo', () async {
    final ReportWordElement e = add();
    expect(e.name, 'word1');
    c.select(e.id);
    expect(keys(), isNot(contains('document.import')));

    ({String name, Uint8List bytes})? file = (
      name: 'My terms.docx',
      bytes: docx,
    );
    c.documentPicker = () async => file;
    expect(keys(), contains('document.import'));
    expect(keys(), isNot(contains('document.replace')));
    c.setProperty('document.import', '');
    await pumpEventQueue();
    expect((c.primary! as ReportWordElement).source, 'My_terms');
    expect(c.documentNames, <String>['My_terms']);
    expect(
      keys(),
      containsAll(<String>['document.replace', 'document.remove']),
    );

    final Uint8List other = wordDocx(wordParagraph('Other'));
    file = (name: 'x.docx', bytes: other);
    c.setProperty('document.replace', '');
    await pumpEventQueue();
    expect(c.documents, <String, Uint8List>{'My_terms': other});
    c.undo();
    expect(c.documents['My_terms'], docx);

    file = (name: 'x.docx', bytes: Uint8List.fromList(<int>[1, 2, 3]));
    c.setProperty('document.import', '');
    await pumpEventQueue();
    expect(c.notice, contains('not a Word document'));
    expect(c.documents, hasLength(1));

    c.setProperty('document.remove', '');
    expect(c.documents, isEmpty);
    expect((c.primary! as ReportWordElement).source, isEmpty);
    c.undo();
    expect(c.documents, hasLength(1));
    expect((c.primary! as ReportWordElement).source, 'My_terms');
  });

  test('edits its properties', () {
    final ReportWordElement e = add();
    c
      ..select(e.id)
      ..setProperty('canGrow', 'false')
      ..setProperty('canShrink', 'true')
      ..setProperty('padding', '2mm')
      ..setProperty('borderWidth', '1')
      ..setProperty('background', '#FFEEDD');
    final ReportWordElement now = c.primary! as ReportWordElement;
    expect((now.canGrow, now.canShrink, now.borderWidth), (false, true, 1));
    expect(now.padding, closeTo(2 * 72 / 25.4, 0.1));
    expect(now.background, '#FFEEDD');
  });

  test('the preview and the saved report have the document', () {
    final ReportWordElement e = add();
    c
      ..select(e.id)
      ..addDocument('terms.docx', docx, assignToSelection: true);
    String printed() => c.previewLayout!.pages
        .expand((ReportPageLayout p) => p.primitives)
        .whereType<ReportTextPrimitive>()
        .map((ReportTextPrimitive p) => p.text)
        .join('|');
    expect(printed(), contains('Clause 19 of the contract'));
    final Uint8List saved = c.toPackage();
    c.loadXml('<QudsReport name="E"><Bands/></QudsReport>');
    expect(c.documents, isEmpty);
    c.loadPackage(saved);
    expect(c.documents['terms'], docx);
    expect(printed(), contains('Clause 19 of the contract'));
  });

  testWidgets('the canvas shows the document', (WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1400, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ReportWordElement e = add();
    c
      ..select(e.id)
      ..addDocument('terms.docx', docx, assignToSelection: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QudsReportDesigner(
            controller: c,
            onPickDocument: () async => (name: 'other.docx', bytes: docx),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1500)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(c.documentPicker, isNotNull);
  });
}

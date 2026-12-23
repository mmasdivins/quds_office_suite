import 'dart:io';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  late Directory directory;
  late String docx;
  late String xlsx;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('doc-find-');
    docx = '${directory.path}/report.docx';
    File(docx).writeAsBytesSync(sampleDocx());
    xlsx = '${directory.path}/book.xlsx';
    File(xlsx).writeAsBytesSync(sampleXlsx());
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test('find in a document, by formatting, and the formats in use', () async {
    final plain = (await docFind(docx, find: 'words')).result;
    expect(plain['count'], 2);
    final bold = (await docFind(
      docx,
      find: 'words',
      match: {'bold': true},
    )).result;
    expect(bold['count'], 2);
    final italic = (await docFind(
      docx,
      find: 'paragraph',
      match: {'italic': true},
    )).result;
    final match = (italic['matches']! as List).single as Map;
    expect(match['text'], 'paragraph');
    expect(match['context'], 'Closing paragraph.');
    final stylesOnly = (await docFind(docx, match: {'italic': true})).result;
    expect(
      (stylesOnly['matches']! as List).single,
      containsPair('text', 'Closing paragraph.'),
    );
    final formats = (await docFind(docx)).result['formats']! as List;
    expect(formats.any((f) => (f as Map)['italic'] == true), isTrue);
  });

  test('find in a workbook', () async {
    final result = (await docFind(xlsx, find: 'th', limit: 5)).result;
    expect(
      [for (final m in result['matches']! as List) (m as Map)['cell']],
      ['A2', 'A3'],
    );
  });

  test('bad patterns and limits', () async {
    await expectLater(
      docFind(docx, find: '(', regex: true),
      throwsA(
        isA<DocException>().having(
          (e) => e.code,
          'code',
          DocErrorCode.invalidArgument,
        ),
      ),
    );
    await expectLater(
      docFind(docx, find: 'x', limit: 0),
      throwsA(isA<DocException>()),
    );
  });

  test('diff of two documents', () async {
    final changed = '${directory.path}/changed.docx';
    await docApply(
      docx,
      output: changed,
      plan:
          '{"version":1,"name":"x","format":"docx","steps":[{"tool":'
          '"docx.findReplace","arguments":{"find":"Closing","replace":"Final"}}]}',
    );
    final same = (await docDiff(docx, docx)).result;
    expect(same['same'], isTrue);
    final diff = (await docDiff(docx, changed)).result;
    expect(diff['added'], 1);
    expect(diff['removed'], 1);
    expect(diff['diff'], contains('- *Closing paragraph.*'));
    expect(diff['diff'], contains('+ *Final paragraph.*'));
  });

  test('check reports placeholders, formula errors and fixes', () async {
    final template = '${directory.path}/template.docx';
    File(template).writeAsBytesSync(
      (DocxDocumentBuilder()
            ..heading('Offer for {{client}}')
            ..paragraph('Total: {{ amount }}'))
          .build(),
    );
    final result = (await docCheck(template)).result;
    expect(result['ok'], isFalse);
    final issue = (result['issues']! as List)
        .cast<Map<String, Object?>>()
        .firstWhere((i) => i['code'] == 'unfilled_placeholder');
    expect(issue['message'], contains('client'));
    expect(issue['fix'], containsPair('tool', 'docx.fillPlaceholders'));

    final book = '${directory.path}/errors.xlsx';
    await docApply(
      xlsx,
      output: book,
      plan:
          '{"version":1,"name":"x","format":"xlsx","steps":[{"tool":'
          '"xlsx.cellFormula","arguments":{"cell":"D2","formula":"B2/0"}}]}',
    );
    final sheet = (await docCheck(book)).result;
    expect(
      (sheet['issues']! as List).cast<Map<String, Object?>>().map(
        (i) => i['code'],
      ),
      contains('formula_error'),
    );
    expect((await docCheck(xlsx)).result['ok'], isTrue);
  });
}

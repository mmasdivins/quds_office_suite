import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

const _markdown = '''
# Project plan

An **important** start with *emphasis*, `code` and a [link](https://example.com/).[^1]

## Steps

1. Prepare
2. Build
   - check inputs
   - check outputs
3. Ship

- Loose point

| Task | Owner |
| --- | --- |
| Design | Ada |
| Review \\| sign-off | Grace |

> A quoted remark.

[^1]: Source: internal notes.
''';

void main() {
  late Directory directory;

  setUp(() => directory = Directory.systemTemp.createTempSync('doc-create-'));
  tearDown(() => directory.deleteSync(recursive: true));

  String out(String name) => '${directory.path}/$name';

  Future<DocException> failure(Future<Object?> future) async {
    try {
      await future;
    } on DocException catch (error) {
      return error;
    }
    fail('Expected a DocException');
  }

  test('markdown round trip', () async {
    final output = out('plan.docx');
    final result = (await docCreate(
      output: output,
      kind: DocCreateSource.markdown,
      source: _markdown,
    )).result;
    expect(result['output'], output);
    expect(result['kind'], 'docx');
    expect((result['counts']! as Map)['footnotes'], 1);
    final text = (await docExtract(output)).result['text']! as String;
    expect(text, contains('# Project plan'));
    expect(text, contains('## Steps'));
    expect(text, contains('**important**'));
    expect(text, contains('*emphasis*'));
    expect(text, contains('[link](https://example.com/)'));
    expect(text, contains('1. Prepare'));
    expect(text, contains('3. Ship'));
    expect(text, contains('    - check inputs'));
    expect(text, contains('- Loose point'));
    expect(text, contains('| Task | Owner |'));
    expect(text, contains(r'| Review \| sign-off | Grace |'));
    expect(text, contains('[^1]'));
    expect(text, contains('[^1]: Source: internal notes.'));
    expect(text, contains('*A quoted remark.*'));
  });

  test('markdown with a template keeps its styles', () async {
    final template = out('template.docx');
    File(template).writeAsBytesSync(sampleDocx());
    final output = out('styled.docx');
    await docCreate(
      output: output,
      kind: DocCreateSource.markdown,
      source: '# Fresh\n\nNew body.',
      template: template,
    );
    final text = (await docExtract(output)).result['text']! as String;
    expect(text, '# Fresh\n\nNew body.');
  });

  test('rows from CSV and JSON', () async {
    final csv = out('csv.xlsx');
    await docCreate(
      output: csv,
      kind: DocCreateSource.rows,
      source: 'Name,Amount,Zip\nAda,12.5,07743\n"Smith, J",3,10115\n',
    );
    final rows =
        ((await docExtract(
                      csv,
                      options: const ExtractOptions(format: 'json'),
                    )).result['sheets']!
                    as List)
                .single
            as Map;
    expect(rows['rows'], [
      ['Name', 'Amount', 'Zip'],
      ['Ada', '12.5', '07743'],
      ['Smith, J', '3', '10115'],
    ]);
    final json = out('json.xlsx');
    final result = (await docCreate(
      output: json,
      kind: DocCreateSource.rows,
      source: jsonEncode([
        {
          'sheet': 'Budget',
          'rows': [
            ['Item', 'Cost'],
            ['Paper', 4],
          ],
        },
        {
          'sheet': 'Notes',
          'rows': [
            ['ok', true],
          ],
        },
      ]),
    )).result;
    expect(result['counts'], {'sheets': 2, 'cells': 6});
    final text = (await docExtract(json)).result['text']! as String;
    expect(text, contains('## Budget'));
    expect(text, contains('| Paper | 4 |'));
    expect(text, contains('## Notes'));
  });

  test('outline to slides', () async {
    final output = out('deck.pptx');
    await docCreate(
      output: output,
      kind: DocCreateSource.outline,
      source: jsonEncode([
        {
          'title': 'Welcome',
          'bullets': ['One', 'Two'],
          'notes': 'Smile',
        },
        {'title': 'Close'},
      ]),
    );
    final slides =
        (await docExtract(output)).result['slides']! as List<Object?>;
    expect(slides, hasLength(2));
    expect((slides.first! as Map)['title'], 'Welcome');
    expect((slides.first! as Map)['text'], '• One\n• Two');
    expect((slides.first! as Map)['notes'], 'Smile');
  });

  test('bad sources and outputs', () async {
    expect(
      (await failure(
        docCreate(
          output: out('x.pptx'),
          kind: DocCreateSource.outline,
          source: '{}',
        ),
      )).code,
      DocErrorCode.usage,
    );
    expect(
      (await failure(
        docCreate(
          output: out('x.docx'),
          kind: DocCreateSource.rows,
          source: 'a,b',
        ),
      )).code,
      DocErrorCode.outputExtension,
    );
    File(out('exists.docx')).writeAsStringSync('keep');
    expect(
      (await failure(
        docCreate(
          output: out('exists.docx'),
          kind: DocCreateSource.markdown,
          source: '# x',
        ),
      )).code,
      DocErrorCode.outputExists,
    );
    expect(File(out('exists.docx')).readAsStringSync(), 'keep');
  });

  test('parseCsv handles quotes, CRLF and semicolons', () {
    expect(parseCsv('a,"b ""c""",d\r\n1,"x\ny",3'), [
      ['a', 'b "c"', 'd'],
      ['1', 'x\ny', '3'],
    ]);
    expect(parseCsv('a;b;c\n1;2;3\n'), [
      ['a', 'b', 'c'],
      ['1', '2', '3'],
    ]);
  });

  test('vba runs explicit source and writes a new file', () async {
    final input = out('book.xlsx');
    File(input).writeAsBytesSync(sampleXlsx());
    final output = out('book2.xlsx');
    final result = (await docVba(
      input,
      output: output,
      source:
          'Sub Main()\n  Worksheets(1).Range("A1").Value2 = "Area"\nEnd Sub\n',
    )).result;
    expect(result['language'], 'vba-excel');
    final text = (await docExtract(output)).result['text']! as String;
    expect(text, contains('| Area | Q1 | Q2 |'));
    final broken = await failure(
      docVba(input, output: out('book3.xlsx'), source: 'Sub Main(\n'),
    );
    expect(broken.code, DocErrorCode.operationInvalid);
    final dialect = await failure(
      docVba(input, output: out('book3.xlsx'), source: 'x', dialect: 'word'),
    );
    expect(dialect.code, DocErrorCode.usage);
  });
}

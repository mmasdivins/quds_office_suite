import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

/// A 1×1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// A document with headings, a list, tables, a picture, a link, a page break
/// and a footnote.
Uint8List _sample() {
  final builder = DocxDocumentBuilder()
    ..heading('Annual report')
    ..paragraph('Plain words then bold words.', bold: true)
    ..paragraph('Fish & chips <script>alert(1)</script>')
    ..heading('Details', level: 2)
    ..bulletList(['First point', 'Second point'])
    ..numberedList(['Step one', 'Step two'])
    ..table([
      ['Name', 'Value'],
      ['Alpha', '1'],
    ])
    ..hyperlink('Example site', 'https://example.com/')
    ..image(_png, name: 'dot.png')
    ..pageBreak()
    ..paragraph('After the break.', italic: true);
  final document = WordDeserializer().readBytes(builder.build());
  final paragraph = document.paragraphs.firstWhere(
    (p) => p.text.startsWith('Plain words'),
  );
  WordNotes.insert(document, paragraph, endnote: false, text: 'A footnote.');
  // A table with a cell spanning two columns and one spanning two rows.
  WmlTableCell cell(String text) => WmlTableCell(
    blocks: [
      WmlParagraph(inlines: [WmlRun(text: text)]),
    ],
  );
  final wide = cell('Wide')..gridSpan = 2;
  final tall = cell('Tall')..vMerge = WmlVMerge.restart;
  final below = cell('')..vMerge = WmlVMerge.cont;
  document.sections.last.blocks.addAll([
    WmlTable(
      grid: [100, 100],
      rows: [
        WmlTableRow(cells: [wide]),
        WmlTableRow(cells: [tall, cell('Right 1')]),
        WmlTableRow(cells: [below, cell('Right 2')]),
      ],
    ),
    WmlParagraph(inlines: [WmlRun(text: 'Closing.')]),
  ]);
  return WordSerializer().writeBytes(document);
}

void main() {
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('doc-html-'));
  tearDown(() => directory.deleteSync(recursive: true));

  test('converts a DOCX to one self-contained HTML page', () async {
    final input = '${directory.path}/report.docx';
    File(input).writeAsBytesSync(_sample());
    final output = '${directory.path}/report.html';
    final outcome = await docConvert(input, output: output);
    expect(outcome.result['to'], 'html');
    expect(outcome.result['limitations'], contains('pageLayout'));
    final html = File(output).readAsStringSync();
    expect(html, startsWith('<!DOCTYPE html>'));
    expect(html, contains('<meta charset="utf-8">'));
    expect(html, contains('<title>report</title>'));
    expect(html, matches(RegExp(r'<h1[^>]*>.*Annual report.*</h1>')));
    expect(html, matches(RegExp(r'<h2[^>]*>.*Details.*</h2>')));
    expect(html, contains('<strong>'));
    expect(html, contains('<em>'));
    // Text is escaped.
    expect(html, contains('Fish &amp; chips &lt;script&gt;'));
    expect(html, isNot(contains('<script>')));
    // Lists.
    expect(html, contains('<ul>'));
    expect(html, contains('<ol>'));
    expect(html, matches(RegExp(r'<li[^>]*>[^<]*First point')));
    expect(html, matches(RegExp(r'<li value="1"[^>]*>[^<]*Step one')));
    expect(html, matches(RegExp(r'<li value="2"[^>]*>[^<]*Step two')));
    // Tables, with merged cells.
    expect(html, contains('<table>'));
    expect(html, matches(RegExp(r'<td[^>]*><span[^>]*>Alpha</span></td>')));
    expect(
      html,
      matches(RegExp(r'<td colspan="2"><span[^>]*>Wide</span></td>')),
    );
    expect(
      html,
      matches(RegExp(r'<td rowspan="2"><span[^>]*>Tall</span></td>')),
    );
    expect(RegExp('<tr>').allMatches(html).length, greaterThanOrEqualTo(5));
    // Links, pictures and breaks.
    expect(html, contains('<a href="https://example.com/">'));
    expect(html, contains('src="data:image/png;base64,'));
    expect(html, contains('<hr class="page-break">'));
    // The footnote is listed at the end, linked both ways.
    expect(html, contains('<a href="#note-f'));
    expect(html, contains('<section class="notes footnotes">'));
    expect(html, matches(RegExp(r'<li id="note-f\d+" value="1">')));
    expect(html, contains('A footnote.'));
    expect(html, contains('class="note-back"'));
    expect(
      html.indexOf('After the break.'),
      lessThan(html.indexOf('notes footnotes')),
    );
  });

  test('converts ODT input and shows tracked changes', () async {
    final input = '${directory.path}/report.docx';
    File(input).writeAsBytesSync(_sample());
    final odt = '${directory.path}/report.odt';
    await docConvert(input, output: odt);
    final fromOdt = '${directory.path}/odt.html';
    await docConvert(odt, output: fromOdt);
    final html = File(fromOdt).readAsStringSync();
    expect(html, contains('Annual report'));
    expect(html, contains('<table>'));

    String write(String name, List<String> paragraphs) {
      final document = WmlDocument.empty(text: paragraphs.first);
      for (final text in paragraphs.skip(1)) {
        document.sections.first.blocks.add(
          WmlParagraph(inlines: [WmlRun(text: text)]),
        );
      }
      final path = '${directory.path}/$name';
      File(path).writeAsBytesSync(WordSerializer().writeBytes(document));
      return path;
    }

    final before = write('before.docx', ['Title', 'The quick brown fox.']);
    final after = write('after.docx', ['Title', 'The quick red fox.']);
    final redline = '${directory.path}/redline.docx';
    await docCompare(before, after, output: redline, author: 'Ada');
    final changes = '${directory.path}/redline.html';
    await docConvert(redline, output: changes);
    final marked = File(changes).readAsStringSync();
    expect(marked, contains('<del data-author="Ada"'));
    expect(marked, contains('<ins data-author="Ada"'));
    expect(marked, matches(RegExp(r'<del[^>]*>brown</del>')));
    expect(marked, matches(RegExp(r'<ins[^>]*>red</ins>')));
  });

  test('html is offered for Word inputs only', () {
    expect(docConversions[DocKind.docx], contains('html'));
    expect(docConversions[DocKind.odt], contains('html'));
    expect(docConversions[DocKind.rtf], contains('html'));
    expect(docConversions[DocKind.xlsx], isNot(contains('html')));
  });
}

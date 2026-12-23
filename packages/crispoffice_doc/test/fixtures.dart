import 'dart:io';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';

/// Real documents from the workspace's own test fixtures.
String repoFixture(String path) {
  var directory = Directory.current;
  while (!File('${directory.path}/packages/$path').existsSync()) {
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Fixture not found: $path');
    }
    directory = parent;
  }
  return '${directory.path}/packages/$path';
}

const legacyDocs =
    'legacy_doc_parser/test/fixtures/external/poi-20261114/poi/doc';

/// A DOCX with a heading, formatting, lists, a table and a link.
Uint8List sampleDocx({String? password}) {
  final builder = DocxDocumentBuilder()
    ..heading('Annual report')
    ..paragraph('Plain words then bold words.', bold: true)
    ..heading('Details', level: 2)
    ..bulletList(['First point', 'Second point'])
    ..numberedList(['Step one', 'Step two'])
    ..table([
      ['Name', 'Value'],
      ['Alpha', '1'],
      ['Beta | Gamma', '2'],
    ])
    ..hyperlink('Example site', 'https://example.com/')
    ..paragraph('Closing paragraph.', italic: true);
  return builder.build(password: password);
}

/// A workbook with two sheets.
Uint8List sampleXlsx() {
  final builder = XlsxWorkbookBuilder();
  builder.addSheet('Sales')
    ..addRow(['Region', 'Q1', 'Q2'])
    ..addRow(['North', 10, 12])
    ..addRow(['South', 7, 9]);
  builder.addSheet('Notes')
    ..addRow(['Remark'])
    ..addRow(['Checked']);
  return builder.build();
}

/// A deck with [count] slides titled "Slide N".
Uint8List sampleDeck(int count) {
  final builder = PptxDeckBuilder();
  for (var i = 1; i <= count; i++) {
    builder.addTitleBodySlide(
      title: 'Slide $i',
      bullets: ['Point $i'],
      notes: i == 2 ? 'Speak slowly' : null,
    );
  }
  return builder.build();
}

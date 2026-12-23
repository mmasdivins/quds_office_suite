import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:quds_office_engine/quds_word_rtf.dart'
    show readWordRtf, wordRtfInputLimit;

import 'contract.dart';
import 'kind.dart';
import 'word_render.dart';

/// Options for `extract`.
final class ExtractOptions {
  const ExtractOptions({
    this.format = 'markdown',
    this.maxChars,
    this.sheets,
    this.range,
    this.slides,
    this.includes = DocIncludes.standard,
  });

  /// `text`, `markdown` or `json`.
  final String format;
  final int? maxChars;

  /// Sheet names to keep, or null for all.
  final List<String>? sheets;

  /// An A1 range such as `A1:F50`, applied to each kept sheet.
  final String? range;

  /// One-based slide numbers to keep, or null for all.
  final Set<int>? slides;

  final DocIncludes includes;
}

/// Hard bound on rendered characters, whatever the caller asks for.
const docMaxExtractChars = 16 * 1024 * 1024;

/// Hard bound on cells read from one sheet.
const _maxSheetCells = 2000000;

/// A document read into the shapes that `info` and `extract` report.
final class DocContent {
  DocContent(this.detection);

  final DocDetection detection;
  WordRendering? word;
  final sheets = <({String name, List<List<String>> rows, bool truncated})>[];
  final slides = <({int index, String title, String text, String notes})>[];
  List<String>? pdfParagraphs;
  int? pages;
  final warnings = <DocWarning>[];
}

/// Reads [bytes] for `info` and `extract`.
Future<DocContent> readDocument(
  Uint8List bytes, {
  required String name,
  DocIncludes includes = DocIncludes.standard,
  String? range,
}) async {
  final detection = detectDocument(bytes, name: name);
  if (detection.encrypted) {
    throw const DocException(
      DocErrorCode.encrypted,
      'The document is protected with a password.',
    );
  }
  final content = DocContent(detection);
  final kind = detection.kind;
  if (kind.isText) {
    await _readText(content, bytes, includes);
  } else if (kind.isSheet) {
    _readSheets(content, bytes, range);
  } else if (kind.isSlides) {
    _readSlides(content, bytes);
  } else {
    final file = PdfFile.open(bytes);
    content
      ..pages = file.pageCount
      ..pdfParagraphs = PdfExtract.paragraphs(file);
  }
  return content;
}

Future<void> _readText(
  DocContent content,
  Uint8List bytes,
  DocIncludes includes,
) async {
  final detection = content.detection;
  switch (detection.kind) {
    case DocKind.docx || DocKind.docm || DocKind.dotx:
      content.word = renderWord(WordDeserializer().readBytes(bytes), includes);
    case DocKind.odt:
      try {
        content.word = renderWord(
          await OdtDocumentReader.readBytes(bytes),
          includes,
        );
      } on Object {
        // The structured ODT reader refuses content it cannot keep. Text
        // extraction still works.
        content.word = _paragraphRendering(
          OfficeTextExtractor.extract(bytes, name: 'file.odt').paragraphs,
        );
        content.warnings.add(
          const DocWarning(
            'structure_unavailable',
            'Only the text could be read; headings, lists and tables are '
                'flattened.',
          ),
        );
      }
    case DocKind.rtf:
      if (bytes.length > wordRtfInputLimit) {
        throw const DocException(
          DocErrorCode.tooLarge,
          'RTF input is limited to 2 MiB.',
        );
      }
      final blocks = readWordRtf(latin1.decode(bytes), preserveTables: true);
      content.word = renderWordBlocks(blocks);
    case DocKind.doc || DocKind.dot:
      if (detection.lenient) {
        content.word = _paragraphRendering(_lenientText(bytes));
        content.warnings.add(
          const DocWarning(
            'lenient_text',
            'This is an older Word, Write or WordPerfect file. Only readable '
                'text was recovered.',
          ),
        );
        return;
      }
      final converted = convertLegacyWordToStructuredDocx(bytes, recover: true);
      if (converted.recoveredTextOnly) {
        content.warnings.add(
          const DocWarning(
            'recovered_text_only',
            'The document structure is damaged. Only the main text was '
                'recovered.',
          ),
        );
      }
      content.word = renderWord(
        WordDeserializer().readBytes(converted.bytes),
        includes,
      );
    default:
      throw StateError('Not a text kind: ${detection.kind}');
  }
}

WordRendering _paragraphRendering(List<String> paragraphs) {
  final blocks = <WmlBlock>[
    for (final text in paragraphs) WmlParagraph(inlines: [WmlRun(text: text)]),
  ];
  return renderWordBlocks(blocks);
}

/// Printable runs from a pre-97 Word, Write or WordPerfect file. The formats
/// keep text in Windows-1252 between binary records.
List<String> _lenientText(Uint8List bytes) {
  final paragraphs = <String>[];
  final line = StringBuffer();
  var printable = 0;
  void flush() {
    final text = line.toString().trim();
    if (printable >= 3 && text.isNotEmpty) paragraphs.add(text);
    line.clear();
    printable = 0;
  }

  for (final byte in bytes) {
    if (byte == 0x0D || byte == 0x0A) {
      flush();
    } else if (byte == 0x09) {
      line.write(' ');
    } else if (byte >= 0x20 && byte != 0x7F) {
      line.writeCharCode(byte < 0x80 ? byte : _cp1252(byte));
      printable++;
    } else {
      // A binary record: keep words, drop short noise between records.
      if (printable < 3) {
        line.clear();
        printable = 0;
      } else {
        flush();
      }
    }
  }
  flush();
  return paragraphs;
}

int _cp1252(int byte) {
  const high = [
    0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
    0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
    0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
    0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
  ];
  return byte < 0xA0 ? high[byte - 0x80] : byte;
}

/// The workbook in [bytes], whichever spreadsheet format [detection] found.
SmlWorkbook readWorkbook(Uint8List bytes, DocDetection detection) =>
    switch (detection.kind) {
      DocKind.xls => LegacySheetReader.readBytes(bytes),
      DocKind.ods => OdsSheetReader.readBytes(bytes),
      _ => SheetDeserializer().readBytes(bytes),
    };

void _readSheets(DocContent content, Uint8List bytes, String? range) {
  final SmlWorkbook workbook = readWorkbook(bytes, content.detection);
  final SmlRange? window = range == null ? null : _range(range);
  for (final sheet in workbook.sheets) {
    var maxRow = -1;
    var maxCol = -1;
    for (final MapEntry(key: r, value: row) in sheet.rows.entries) {
      for (final MapEntry(key: c, value: cell) in row.cells.entries) {
        if (_display(workbook, cell).isEmpty) continue;
        if (r > maxRow) maxRow = r;
        if (c > maxCol) maxCol = c;
      }
    }
    final r0 = window?.start.row ?? 0;
    final c0 = window?.start.col ?? 0;
    var r1 = window == null
        ? maxRow
        : (window.end.row < maxRow ? window.end.row : maxRow);
    final c1 = window == null
        ? maxCol
        : (window.end.col < maxCol ? window.end.col : maxCol);
    var truncated = false;
    final width = c1 - c0 + 1;
    if (width > 0 && (r1 - r0 + 1) * width > _maxSheetCells) {
      r1 = r0 + _maxSheetCells ~/ width - 1;
      truncated = true;
    }
    final rows = <List<String>>[
      for (var r = r0; r <= r1; r++)
        [
          for (var c = c0; c <= c1; c++)
            switch (sheet.rows[r]?.cells[c]) {
              final SmlCell cell => _display(workbook, cell),
              null => '',
            },
        ],
    ];
    content.sheets.add((name: sheet.name, rows: rows, truncated: truncated));
  }
}

SmlRange _range(String a1) {
  try {
    return SmlRange.parse(a1.trim().toUpperCase());
  } on Object {
    throw DocException(
      DocErrorCode.invalidArgument,
      'The range "$a1" is not an A1 range such as A1:F50.',
    );
  }
}

String _display(SmlWorkbook workbook, SmlCell cell) {
  final value = cell.value;
  if (value == null) return '';
  try {
    return workbook.styles?.format(
          value,
          cell.styleIndex,
          uses1904Dates: workbook.uses1904Dates,
        ) ??
        value.toString();
  } on Object {
    return value.toString();
  }
}

void _readSlides(DocContent content, Uint8List bytes) {
  if (content.detection.kind == DocKind.odp) {
    _readOdp(content, bytes);
    return;
  }
  final extract = OfficeTextExtractor.extract(bytes, name: 'file.pptx');
  for (final (index, slide) in extract.slides.indexed) {
    final body = <String>[
      ...slide.body,
      for (final table in slide.tables) ...markdownTable(table),
    ];
    content.slides.add((
      index: index + 1,
      title: slide.title.trim(),
      text: body.join('\n').trim(),
      notes: slide.notes.trim(),
    ));
  }
}

const _draw = 'urn:oasis:names:tc:opendocument:xmlns:drawing:1.0';
const _presentation = 'urn:oasis:names:tc:opendocument:xmlns:presentation:1.0';
const _text = 'urn:oasis:names:tc:opendocument:xmlns:text:1.0';

void _readOdp(DocContent content, Uint8List bytes) {
  final zip = ZipReader.fromBytes(bytes);
  final xml = utf8.decode(zip.read('content.xml', maxBytes: 64 * 1024 * 1024));
  final reader = XmlPullReader(xml);
  var index = 0;
  while (reader.next()) {
    if (reader.eventType != XmlEventType.startElement ||
        reader.localName != 'page' ||
        reader.namespaceUri != _draw) {
      continue;
    }
    final page = XmlDocument.readElement(reader);
    index++;
    var title = '';
    final body = <String>[];
    final notes = <String>[];
    void collect(XmlElement element, {required bool inNotes, String? role}) {
      if (element.namespaceUri == _presentation &&
          element.localName == 'notes') {
        for (final child in element.childElements) {
          collect(child, inNotes: true);
        }
        return;
      }
      final frameRole =
          element.namespaceUri == _draw && element.localName == 'frame'
          ? element.getAttribute('class', namespaceUri: _presentation)
          : null;
      if (element.namespaceUri == _text &&
          (element.localName == 'p' || element.localName == 'h')) {
        final text = _odfText(element).trim();
        if (text.isEmpty) return;
        if (inNotes) {
          notes.add(text);
        } else if (role == 'title' && title.isEmpty) {
          title = text;
        } else {
          body.add(text);
        }
        return;
      }
      for (final child in element.childElements) {
        collect(child, inNotes: inNotes, role: frameRole ?? role);
      }
    }

    collect(page, inNotes: false);
    if (title.isEmpty && body.isNotEmpty) title = body.removeAt(0);
    content.slides.add((
      index: index,
      title: title,
      text: body.join('\n'),
      notes: notes.join('\n'),
    ));
  }
}

String _odfText(XmlElement element) {
  final buffer = StringBuffer();
  void walk(XmlNode node) {
    switch (node) {
      case XmlText():
        buffer.write(node.text);
      case XmlElement(namespaceUri: _text, localName: 's'):
        final count =
            int.tryParse(node.getAttribute('c', namespaceUri: _text) ?? '') ??
            1;
        buffer.write(' ' * count.clamp(1, 1000));
      case XmlElement(namespaceUri: _text, localName: 'tab'):
        buffer.write(' ');
      case XmlElement(namespaceUri: _text, localName: 'line-break'):
        buffer.write('\n');
      case XmlElement(namespaceUri: _text, localName: 'note'):
        break;
      case XmlElement():
        node.children.forEach(walk);
      default:
        break;
    }
  }

  walk(element);
  return buffer.toString();
}

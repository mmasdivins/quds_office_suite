import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';

import 'contract.dart';
import 'edit.dart';
import 'files.dart';
import 'kind.dart';
import 'limits.dart';

/// What `create` builds from.
enum DocCreateSource {
  /// Markdown → DOCX.
  markdown('docx'),

  /// CSV, or JSON `[{sheet, rows}]` → XLSX.
  rows('xlsx'),

  /// JSON `[{title, bullets, notes}]` → PPTX.
  outline('pptx');

  const DocCreateSource(this.extension);

  /// The output extension this source makes.
  final String extension;
}

/// The longest source text `create` accepts.
const docCreateSourceLimit = 8 * 1024 * 1024;

/// `create -o OUT`: a new document from [source] text.
Future<DocOutcome> docCreate({
  required String output,
  required DocCreateSource kind,
  required String source,
  String? template,
  bool force = false,
  DocLimits? limits,
}) async {
  final limit = limits ?? DocLimits.defaults();
  if (source.length > docCreateSourceLimit) {
    throw const DocException(
      DocErrorCode.tooLarge,
      'The source is limited to 8 MiB.',
    );
  }
  if (template != null && kind != DocCreateSource.markdown) {
    throw const DocException(
      DocErrorCode.usage,
      '--template applies to markdown (DOCX) only.',
    );
  }
  checkOutput(output, extensions: {kind.extension}, force: force);
  Uint8List? templateBytes;
  if (template != null) {
    templateBytes = readInputFile(template, maxBytes: limit.maxBytes);
    final detected = detectDocument(templateBytes, name: template);
    if (detected.kind != DocKind.docx && detected.kind != DocKind.dotx) {
      throw const DocException(
        DocErrorCode.unsupportedFormat,
        'The template must be a DOCX or DOTX file.',
      );
    }
  }
  final outcome = await runLimited(() {
    final bytes = switch (kind) {
      DocCreateSource.markdown => markdownToDocx(source, templateBytes),
      DocCreateSource.rows => rowsToXlsx(source),
      DocCreateSource.outline => outlineToPptx(source),
    };
    return DocOutcome({
      'kind': kind.extension,
      'revision': docRevision(bytes.$1),
      'counts': bytes.$2,
      '_bytes': bytes.$1,
    });
  }, timeout: limit.timeout);
  return writeResult(
    outcome,
    output,
    extensions: {kind.extension},
    force: force,
  );
}

// Markdown → DOCX ----------------------------------------------------------

final _heading = RegExp(r'^(#{1,6})\s+(.*?)\s*#*\s*$');
final _listItem = RegExp(r'^(\s*)([-*+]|\d{1,9}[.)])\s+(.*)$');
final _tableSeparator = RegExp(
  r'^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$',
);
final _footnoteDefinition = RegExp(r'^\[\^([^\]\s]+)\]:\s*(.*)$');
final _fence = RegExp(r'^\s*(```|~~~)');
final _rule = RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$');

/// A DOCX from markdown, with the styles of [template] when given.
(Uint8List, Map<String, int>) markdownToDocx(
  String markdown, [
  Uint8List? template,
]) {
  final document = template == null
      ? WmlDocument.empty()
      : WordDeserializer().readBytes(template);
  final section = document.sections.last;
  document.sections
    ..clear()
    ..add(section);
  section.blocks.clear();
  final builder = _DocxBuilder(document);
  builder.parse(markdown.replaceAll('\r\n', '\n').replaceAll('\r', '\n'));
  if (section.blocks.isEmpty) section.blocks.add(WmlParagraph());
  return (WordSerializer().writeBytes(document), builder.counts);
}

final class _DocxBuilder {
  _DocxBuilder(this.document);

  final WmlDocument document;
  final _footnotes = <String, int>{};
  final _definitions = <String, String>{};
  var _paragraphs = 0;
  var _tables = 0;
  var _headings = 0;

  List<WmlBlock> get _blocks => document.sections.last.blocks;

  Map<String, int> get counts => {
    'paragraphs': _paragraphs,
    'headings': _headings,
    'tables': _tables,
    'footnotes': _footnotes.length,
  };

  void parse(String markdown) {
    final lines = markdown.split('\n');
    // Footnote definitions may come anywhere; read them first.
    final body = <String>[];
    for (final line in lines) {
      final match = _footnoteDefinition.firstMatch(line);
      if (match != null) {
        _definitions[match[1]!] = match[2]!;
      } else {
        body.add(line);
      }
    }
    final paragraph = <String>[];
    void flush() {
      if (paragraph.isEmpty) return;
      _paragraph(paragraph.join(' ').trim());
      paragraph.clear();
    }

    final listIndents = <int>[];
    for (var i = 0; i < body.length; i++) {
      final line = body[i];
      if (line.trim().isEmpty) {
        flush();
        continue;
      }
      if (_fence.hasMatch(line)) {
        flush();
        final fence = _fence.firstMatch(line)![1]!;
        for (i++; i < body.length && !body[i].trim().startsWith(fence); i++) {
          _code(body[i]);
        }
        continue;
      }
      final heading = _heading.firstMatch(line);
      if (heading != null) {
        flush();
        listIndents.clear();
        _headingBlock(heading[1]!.length, heading[2]!);
        continue;
      }
      if (_rule.hasMatch(line) && paragraph.isEmpty) {
        flush();
        continue;
      }
      if (line.trimLeft().startsWith('|') &&
          i + 1 < body.length &&
          _tableSeparator.hasMatch(body[i + 1])) {
        flush();
        final rows = <String>[line];
        for (
          i += 2;
          i < body.length && body[i].trimLeft().startsWith('|');
          i++
        ) {
          rows.add(body[i]);
        }
        i--;
        _table(rows);
        continue;
      }
      final item = _listItem.firstMatch(line);
      if (item != null) {
        flush();
        final indent = item[1]!.replaceAll('\t', '    ').length;
        while (listIndents.isNotEmpty && indent < listIndents.last) {
          listIndents.removeLast();
        }
        if (listIndents.isEmpty || indent > listIndents.last) {
          listIndents.add(indent);
        }
        final marker = item[2]!;
        _listBlock(
          item[3]!,
          numbered: !const {'-', '*', '+'}.contains(marker),
          level: (listIndents.length - 1).clamp(0, 8),
        );
        continue;
      }
      if (line.startsWith('>')) {
        flush();
        _paragraph(line.replaceFirst(RegExp(r'^>\s?'), ''), quote: true);
        continue;
      }
      // A continuation line of a list item belongs to it.
      if (listIndents.isNotEmpty &&
          paragraph.isEmpty &&
          line.startsWith(' ') &&
          _blocks.isNotEmpty &&
          _blocks.last is WmlParagraph) {
        final last = _blocks.last as WmlParagraph;
        last.inlines
          ..add(WmlRun(text: ' '))
          ..addAll(_inlines(line.trim()));
        continue;
      }
      listIndents.clear();
      paragraph.add(line.trim());
    }
    flush();
    _notes();
  }

  void _paragraph(String text, {bool quote = false}) {
    final paragraph = WmlParagraph(inlines: _inlines(text));
    if (quote) {
      paragraph.properties.indent = WmlIndent(left: 36);
      for (final run in paragraph.inlines.whereType<WmlRun>()) {
        run.properties.italic = true;
      }
    }
    _blocks.add(paragraph);
    _paragraphs++;
  }

  void _code(String line) {
    final run = WmlRun(text: line);
    run.properties
      ..asciiFont = 'Courier New'
      ..csFont = 'Courier New';
    _blocks.add(WmlParagraph(inlines: [run]));
    _paragraphs++;
  }

  void _headingBlock(int level, String text) {
    final paragraph = WmlParagraph(inlines: _inlines(text));
    _blocks.add(paragraph);
    WordHeadingIo.apply(document, paragraph, level);
    _paragraphs++;
    _headings++;
  }

  void _listBlock(String text, {required bool numbered, required int level}) {
    final paragraph = WmlParagraph(inlines: _inlines(text));
    _blocks.add(paragraph);
    WordLists.applyLevel(
      paragraph,
      numbered: numbered,
      level: level,
      document: document,
    );
    _paragraphs++;
  }

  void _table(List<String> lines) {
    List<String> cells(String line) {
      var clean = line.trim();
      if (clean.startsWith('|')) clean = clean.substring(1);
      if (clean.endsWith('|') && !clean.endsWith(r'\|')) {
        clean = clean.substring(0, clean.length - 1);
      }
      final result = <String>[];
      final cell = StringBuffer();
      for (var i = 0; i < clean.length; i++) {
        if (clean[i] == r'\' && i + 1 < clean.length && clean[i + 1] == '|') {
          cell.write('|');
          i++;
        } else if (clean[i] == '|') {
          result.add(cell.toString().trim());
          cell.clear();
        } else {
          cell.write(clean[i]);
        }
      }
      result.add(cell.toString().trim());
      return result;
    }

    final rows = lines.map(cells).toList();
    final columns = rows.fold(1, (n, row) => row.length > n ? row.length : n);
    const width = 468.0; // 6.5 inches of text width
    const border = WmlCellBorder(style: 'single', width: 0.5, color: '000000');
    final table = WmlTable(
      grid: List.filled(columns, width / columns, growable: true),
      rows: [
        for (final (index, row) in rows.indexed)
          WmlTableRow(
            repeatHeader: index == 0,
            cells: [
              for (var column = 0; column < columns; column++)
                WmlTableCell(
                  width: width / columns,
                  borders: const {
                    WmlCellEdge.top: border,
                    WmlCellEdge.left: border,
                    WmlCellEdge.bottom: border,
                    WmlCellEdge.right: border,
                  },
                  blocks: [
                    WmlParagraph(
                      inlines: [
                        for (final inline in _inlines(
                          column < row.length ? row[column] : '',
                        ))
                          if (index == 0 && inline is WmlRun)
                            inline..properties.bold = true
                          else
                            inline,
                      ],
                    ),
                  ],
                ),
            ],
          ),
      ],
    );
    _blocks.add(table);
    _tables++;
  }

  void _notes() {
    final used = _footnotes.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    for (final MapEntry(key: label, value: id) in used) {
      document.footnotes.add(
        WmlNote(
          id: id,
          endnote: false,
          paragraphs: [
            WmlParagraph(inlines: _inlines(_definitions[label] ?? '')),
          ],
        ),
      );
    }
  }

  /// Runs for inline markdown: emphasis, code, links and footnote marks.
  List<WmlInline> _inlines(String text) {
    final runs = <WmlInline>[];
    var bold = false;
    var italic = false;
    final buffer = StringBuffer();
    void emit({WmlHyperlink? link, String? font}) {
      if (buffer.isEmpty) return;
      final run = WmlRun(text: buffer.toString(), hyperlink: link);
      run.properties
        ..bold = bold
        ..italic = italic;
      if (link != null) {
        run.properties
          ..color = '0563C1'
          ..underline = WmlUnderline.single;
      }
      if (font != null) {
        run.properties
          ..asciiFont = font
          ..csFont = font;
      }
      runs.add(run);
      buffer.clear();
    }

    var i = 0;
    while (i < text.length) {
      final rest = text.substring(i);
      if (rest.startsWith(r'\') && rest.length > 1) {
        buffer.write(rest[1]);
        i += 2;
        continue;
      }
      final note = RegExp(r'^\[\^([^\]\s]+)\]').firstMatch(rest);
      if (note != null && _definitions.containsKey(note[1])) {
        emit();
        final id = _footnotes.putIfAbsent(
          note[1]!,
          () => _footnotes.length + 1,
        );
        runs.add(WmlRun(noteRefId: id));
        i += note[0]!.length;
        continue;
      }
      final link = RegExp(
        r'^\[([^\]]*)\]\(([^)\s]+)(?:\s+"[^"]*")?\)',
      ).firstMatch(rest);
      if (link != null) {
        emit();
        final target = WmlHyperlink.fromTarget(link[2]!);
        for (final inline in _inlines(link[1]!)) {
          if (inline is WmlRun) {
            inline.hyperlink = target;
            if (target != null) {
              inline.properties
                ..color = '0563C1'
                ..underline = WmlUnderline.single;
            }
          }
          runs.add(inline);
        }
        i += link[0]!.length;
        continue;
      }
      final auto = RegExp(r'^<(https?://[^>\s]+)>').firstMatch(rest);
      if (auto != null) {
        emit();
        buffer.write(auto[1]);
        emit(link: WmlHyperlink(url: auto[1]));
        i += auto[0]!.length;
        continue;
      }
      if (rest.startsWith('`')) {
        final end = text.indexOf('`', i + 1);
        if (end > i) {
          emit();
          buffer.write(text.substring(i + 1, end));
          emit(font: 'Courier New');
          i = end + 1;
          continue;
        }
      }
      if (rest.startsWith('***') || rest.startsWith('___')) {
        emit();
        bold = !bold;
        italic = !italic;
        i += 3;
        continue;
      }
      if (rest.startsWith('**') || rest.startsWith('__')) {
        emit();
        bold = !bold;
        i += 2;
        continue;
      }
      final char = text[i];
      final before = i == 0 ? ' ' : text[i - 1];
      final after = i + 1 < text.length ? text[i + 1] : ' ';
      // `_` inside a word (snake_case) is not emphasis.
      if ((char == '*' || (char == '_' && !_word(before))) &&
          (italic ? before.trim().isNotEmpty : after.trim().isNotEmpty)) {
        emit();
        italic = !italic;
        i++;
        continue;
      }
      buffer.write(char);
      i++;
    }
    emit();
    return runs;
  }

  static bool _word(String char) => RegExp(r'[A-Za-z0-9]').hasMatch(char);
}

// Rows → XLSX ---------------------------------------------------------------

/// An XLSX from CSV, or from JSON `[{"sheet": "Name", "rows": [[...]]}]`.
(Uint8List, Map<String, int>) rowsToXlsx(String source) {
  final trimmed = source.trimLeft();
  final sheets = <({String name, List<List<Object?>> rows})>[];
  if (trimmed.startsWith('[')) {
    final Object? json;
    try {
      json = jsonDecode(trimmed);
    } on FormatException catch (error) {
      throw DocException(
        DocErrorCode.usage,
        'The rows are not JSON: ${error.message}',
      );
    }
    if (json is! List) {
      throw const DocException(DocErrorCode.usage, 'Expected [{sheet, rows}].');
    }
    for (final (index, item) in json.indexed) {
      if (item is! Map || item['rows'] is! List) {
        throw DocException(
          DocErrorCode.usage,
          'Sheet $index needs "rows": a list of rows.',
        );
      }
      final name = item['sheet'];
      sheets.add((
        name: name is String && name.trim().isNotEmpty
            ? name.trim()
            : 'Sheet${index + 1}',
        rows: [
          for (final row in item['rows'] as List)
            if (row is List)
              [
                for (final cell in row)
                  if (cell == null ||
                      cell is num ||
                      cell is bool ||
                      cell is String)
                    cell
                  else
                    jsonEncode(cell),
              ]
            else
              throw DocException(
                DocErrorCode.usage,
                'Every row of sheet $index must be a list.',
              ),
        ],
      ));
    }
  } else {
    sheets.add((
      name: 'Sheet1',
      rows: [
        for (final row in parseCsv(source))
          [for (final cell in row) _typed(cell)],
      ],
    ));
  }
  if (sheets.isEmpty) {
    throw const DocException(DocErrorCode.usage, 'There are no sheets.');
  }
  final names = <String>{};
  final builder = XlsxWorkbookBuilder();
  var cells = 0;
  for (final sheet in sheets) {
    final name = _sheetName(sheet.name);
    if (!names.add(name.toLowerCase())) {
      throw DocException(DocErrorCode.usage, 'The sheet name "$name" repeats.');
    }
    final target = builder.addSheet(name);
    for (final row in sheet.rows) {
      target.addRow(row);
      cells += row.length;
    }
  }
  return (builder.build(), {'sheets': sheets.length, 'cells': cells});
}

String _sheetName(String name) {
  final clean = name.replaceAll(RegExp(r'[\[\]:*?/\\]'), '_');
  return clean.length > 31 ? clean.substring(0, 31) : clean;
}

final _number = RegExp(r'^-?(?:\d+|\d*\.\d+)(?:[eE][-+]?\d+)?$');

Object? _typed(String value) {
  final clean = value.trim();
  if (clean.isEmpty) return null;
  // Keep leading zeros (postcodes, IDs) as text.
  if (_number.hasMatch(clean) &&
      !(clean.length > 1 && clean.startsWith('0') && !clean.startsWith('0.'))) {
    return num.tryParse(clean) ?? value;
  }
  if (clean == 'TRUE' || clean == 'FALSE') return clean == 'TRUE';
  return value;
}

/// RFC 4180 CSV; a `;` separator is detected when the first line has more
/// semicolons than commas.
List<List<String>> parseCsv(String source) {
  final text = source.startsWith('﻿') ? source.substring(1) : source;
  final firstLine = text.split('\n').first;
  final separator =
      ';'.allMatches(firstLine).length > ','.allMatches(firstLine).length
      ? ';'
      : ',';
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (quoted) {
      if (char == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(char);
      }
    } else if (char == '"' && cell.isEmpty) {
      quoted = true;
    } else if (char == separator) {
      row.add(cell.toString());
      cell.clear();
    } else if (char == '\n' || char == '\r') {
      if (char == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      rows.add(row);
      row = <String>[];
    } else {
      cell.write(char);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  return rows;
}

// Outline → PPTX ------------------------------------------------------------

/// A PPTX from JSON `[{"title": "...", "bullets": [...], "notes": "..."}]`.
(Uint8List, Map<String, int>) outlineToPptx(String source) {
  final Object? json;
  try {
    json = jsonDecode(source);
  } on FormatException catch (error) {
    throw DocException(
      DocErrorCode.usage,
      'The outline is not JSON: ${error.message}',
    );
  }
  if (json is! List || json.isEmpty) {
    throw const DocException(
      DocErrorCode.usage,
      'Expected a non-empty list of {title, bullets, notes}.',
    );
  }
  final builder = PptxDeckBuilder();
  for (final (index, slide) in json.indexed) {
    if (slide is! Map) {
      throw DocException(DocErrorCode.usage, 'Slide $index must be an object.');
    }
    final title = slide['title'];
    final bullets = slide['bullets'] ?? const <Object?>[];
    final notes = slide['notes'];
    if (title is! String ||
        bullets is! List ||
        bullets.any((b) => b is! String) ||
        (notes != null && notes is! String)) {
      throw DocException(
        DocErrorCode.usage,
        'Slide $index needs a "title" string, "bullets" strings and an optional '
        '"notes" string.',
      );
    }
    builder.addTitleBodySlide(
      title: title,
      bullets: bullets.cast<String>(),
      notes: notes as String?,
    );
  }
  return (builder.build(), {'slides': json.length});
}

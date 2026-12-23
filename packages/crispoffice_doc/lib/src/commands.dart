import 'dart:typed_data';

import 'contract.dart';
import 'files.dart';
import 'kind.dart';
import 'limits.dart';
import 'read.dart';
import 'word_render.dart';

/// `version`: the contract and build.
DocOutcome docVersion() => const DocOutcome({
  'contract': docContract,
  'version': docPackageVersion,
  'gitHash': docGitHash == '' ? null : docGitHash,
  'engineVersion': docEngineVersion,
});

/// `info IN`: what the file is and how much it holds.
Future<DocOutcome> docInfo(String path, {DocLimits? limits}) async {
  final limit = limits ?? DocLimits.defaults();
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  final name = path;
  return runLimited(() => _info(bytes, name), timeout: limit.timeout);
}

Future<DocOutcome> _info(Uint8List bytes, String name) async {
  final detection = detectDocument(bytes, name: name);
  final result = <String, Object?>{
    'kind': detection.kind.name,
    'detectedBy': detection.detectedBy,
    'bytes': bytes.length,
    'encrypted': detection.encrypted,
    'hasEmbeddedMacros': detection.hasEmbeddedMacros,
    'legacy': detection.kind.isLegacy,
  };
  if (detection.encrypted) {
    return DocOutcome(
      {...result, 'counts': _counts()},
      const [
        DocWarning(
          'encrypted',
          'The document is protected with a password; its content was not '
              'read.',
        ),
      ],
    );
  }
  final content = await readDocument(
    bytes,
    name: name,
    includes: const DocIncludes(notes: false, footnotes: false),
  );
  final word = content.word?.counts;
  return DocOutcome({
    ...result,
    'counts': _counts(
      paragraphs: word?['paragraphs'] ?? content.pdfParagraphs?.length ?? 0,
      tables: word?['tables'] ?? 0,
      sections: word?['sections'] ?? 0,
      sheets: content.sheets.length,
      slides: content.slides.length,
      pages: content.pages,
    ),
  }, content.warnings);
}

Map<String, Object?> _counts({
  int paragraphs = 0,
  int tables = 0,
  int sections = 0,
  int sheets = 0,
  int slides = 0,
  int? pages,
}) => {
  'paragraphs': paragraphs,
  'tables': tables,
  'sections': sections,
  'sheets': sheets,
  'slides': slides,
  'pages': ?pages,
};

/// `extract IN`: the content as markdown, plain text or JSON.
Future<DocOutcome> docExtract(
  String path, {
  ExtractOptions options = const ExtractOptions(),
  DocLimits? limits,
}) async {
  if (!const {'text', 'markdown', 'json'}.contains(options.format)) {
    throw DocException(
      DocErrorCode.usage,
      '--as must be text, markdown or json, not "${options.format}".',
    );
  }
  final maxChars = options.maxChars;
  if (maxChars != null && maxChars < 1) {
    throw const DocException(
      DocErrorCode.usage,
      '--max-chars must be positive.',
    );
  }
  final limit = limits ?? DocLimits.defaults();
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  final name = path;
  return runLimited(
    () => _extract(bytes, name, options),
    timeout: limit.timeout,
  );
}

Future<DocOutcome> _extract(
  Uint8List bytes,
  String name,
  ExtractOptions options,
) async {
  final content = await readDocument(
    bytes,
    name: name,
    includes: options.includes,
    range: options.range,
  );
  final kind = content.detection.kind;
  final budget = _Budget(
    options.maxChars == null || options.maxChars! > docMaxExtractChars
        ? docMaxExtractChars
        : options.maxChars!,
  );
  final format = options.format;
  final result = <String, Object?>{'kind': kind.name};
  String text;
  if (content.word case final word?) {
    text = switch (format) {
      'markdown' => word.markdown,
      _ => word.text,
    };
    if (format == 'json') result['blocks'] = budget.list(word.blocks);
  } else if (kind.isSheet) {
    final sheets = _pickSheets(content, options.sheets);
    final parts = <String>[];
    final json = <Map<String, Object?>>[];
    for (final sheet in sheets) {
      final rows = budget.rows(sheet.rows);
      final truncated = sheet.truncated || rows.length < sheet.rows.length;
      json.add({'name': sheet.name, 'rows': rows, 'truncated': truncated});
      if (format == 'markdown') {
        parts.add(
          ['## ${sheet.name}', '', ..._markdownRows(sheet.rows)].join('\n'),
        );
      } else {
        parts.add(
          [sheet.name, ...sheet.rows.map((r) => r.join('\t'))].join('\n'),
        );
      }
    }
    text = parts.join('\n\n');
    result['sheets'] = json;
  } else if (kind.isSlides) {
    final slides = _pickSlides(content, options.slides);
    final notes = options.includes.notes;
    final parts = <String>[];
    final json = <Map<String, Object?>>[];
    for (final slide in slides) {
      final item = {
        'index': slide.index,
        'title': slide.title,
        'text': slide.text,
        'notes': notes ? slide.notes : '',
      };
      if (!budget.take(slide.title.length + slide.text.length)) break;
      json.add(item);
      final lines = <String>[];
      if (format == 'markdown') {
        lines.add(
          slide.title.isEmpty
              ? '## Slide ${slide.index}'
              : '## Slide ${slide.index}: ${slide.title}',
        );
        if (slide.text.isNotEmpty) lines.addAll(['', slide.text]);
        if (notes && slide.notes.isNotEmpty) {
          lines.addAll(['', ...slide.notes.split('\n').map((l) => '> $l')]);
        }
      } else {
        lines.add(
          'Slide ${slide.index}${slide.title.isEmpty ? '' : ': ${slide.title}'}',
        );
        if (slide.text.isNotEmpty) lines.add(slide.text);
        if (notes && slide.notes.isNotEmpty) lines.add('Notes: ${slide.notes}');
      }
      parts.add(lines.join('\n'));
    }
    text = parts.join('\n\n');
    result['slides'] = json;
  } else {
    final paragraphs = content.pdfParagraphs ?? const <String>[];
    text = paragraphs
        .where((p) => p.trim().isNotEmpty)
        .join(format == 'markdown' ? '\n\n' : '\n');
    result['pages'] = content.pages;
  }
  final (clipped, truncated) = _clip(text, budget.limit);
  result['text'] = clipped;
  result['truncated'] = truncated || budget.exhausted;
  return DocOutcome(result, content.warnings);
}

List<String> _markdownRows(List<List<String>> rows) {
  if (rows.isEmpty) return const ['*(empty)*'];
  final escaped = [
    for (final row in rows)
      [for (final cell in row) cell.replaceAll('|', r'\|')],
  ];
  return markdownTable(escaped);
}

List<({String name, List<List<String>> rows, bool truncated})> _pickSheets(
  DocContent content,
  List<String>? wanted,
) {
  if (wanted == null || wanted.isEmpty) return content.sheets;
  final picked = <({String name, List<List<String>> rows, bool truncated})>[];
  for (final name in wanted) {
    final match = content.sheets.where(
      (sheet) => sheet.name.toLowerCase() == name.trim().toLowerCase(),
    );
    if (match.isEmpty) {
      throw DocException(
        DocErrorCode.invalidArgument,
        'There is no sheet "$name".',
        detail: {
          'sheets': [for (final sheet in content.sheets) sheet.name],
        },
      );
    }
    picked.add(match.first);
  }
  return picked;
}

List<({int index, String title, String text, String notes})> _pickSlides(
  DocContent content,
  Set<int>? wanted,
) {
  if (wanted == null) return content.slides;
  final count = content.slides.length;
  final outside = wanted.where((n) => n < 1 || n > count).toList()..sort();
  if (outside.isNotEmpty) {
    throw DocException(
      DocErrorCode.invalidArgument,
      'The presentation has $count slides; ${outside.join(', ')} '
      '${outside.length == 1 ? 'is' : 'are'} out of range.',
      detail: {'slides': count},
    );
  }
  return [
    for (final slide in content.slides)
      if (wanted.contains(slide.index)) slide,
  ];
}

/// Cuts [text] to [limit] characters, at a line break when one is near.
(String, bool) _clip(String text, int limit) {
  if (text.length <= limit) return (text, false);
  var end = limit;
  final newline = text.lastIndexOf('\n', limit);
  if (newline > limit * 0.8) end = newline;
  // Never split a surrogate pair.
  final unit = text.codeUnitAt(end - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) end--;
  return (text.substring(0, end).trimRight(), true);
}

/// Shared character budget for the structured parts of a result.
final class _Budget {
  _Budget(this.limit) : _left = limit;
  final int limit;
  int _left;
  bool exhausted = false;

  bool take(int characters) {
    if (characters > _left) {
      exhausted = true;
      return false;
    }
    _left -= characters;
    return true;
  }

  List<List<String>> rows(List<List<String>> rows) {
    final kept = <List<String>>[];
    for (final row in rows) {
      if (!take(row.fold<int>(row.length, (sum, cell) => sum + cell.length))) {
        break;
      }
      kept.add(row);
    }
    return kept;
  }

  List<Map<String, Object?>> list(List<Map<String, Object?>> items) {
    final kept = <Map<String, Object?>>[];
    for (final item in items) {
      if (!take(_size(item))) break;
      kept.add(item);
    }
    return kept;
  }

  static int _size(Object? value) => switch (value) {
    String() => value.length,
    Map() => value.values.fold<int>(1, (sum, v) => sum + _size(v)),
    List() => value.fold<int>(1, (sum, v) => sum + _size(v)),
    _ => 1,
  };
}

import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_automation.dart';
import 'package:quds_office_engine/quds_office_engine.dart';

import 'commands.dart';
import 'contract.dart';
import 'files.dart';
import 'kind.dart';
import 'limits.dart';
import 'read.dart';
import 'structure_diff.dart';

/// The most matches `find` returns.
const docMaxFindMatches = 10000;

/// `find IN`: text matches, optionally restricted by formatting, with the
/// selectors that `replaceText` and `runFormat` accept. Without [find] it lists
/// the run formats in use, so an agent can pick one to search by.
Future<DocOutcome> docFind(
  String path, {
  String? find,
  bool regex = false,
  bool matchCase = false,
  bool wholeWord = false,
  String scope = 'body',
  Map<String, Object?> match = const {},
  int limit = 200,
  DocLimits? limits,
}) async {
  final limit_ = limits ?? DocLimits.defaults();
  if (limit < 1 || limit > docMaxFindMatches) {
    throw const DocException(
      DocErrorCode.usage,
      'limit must be 1–$docMaxFindMatches.',
    );
  }
  final bytes = readInputFile(path, maxBytes: limit_.maxBytes);
  return runLimited(() async {
    final detection = detectDocument(bytes, name: path);
    if (detection.encrypted) {
      throw const DocException(
        DocErrorCode.encrypted,
        'The document is encrypted.',
      );
    }
    if (detection.kind.isSheet) {
      return _findInSheet(
        bytes,
        detection,
        find,
        regex,
        matchCase,
        wholeWord,
        limit,
      );
    }
    final document = await wordDocumentOf(bytes, detection);
    if (find == null && match.isEmpty) {
      return DocOutcome({
        'kind': detection.kind.name,
        'formats': _formatsInUse(document),
      });
    }
    final WordFindQuery query;
    try {
      query = WordFindQuery(
        find: find ?? '',
        regex: regex,
        matchCase: matchCase,
        wholeWord: wholeWord,
        scope: WordFindScope.values.byName(scope),
        match: match,
      );
    } on ArgumentError catch (error) {
      throw DocException(DocErrorCode.invalidArgument, '${error.message}');
    }
    final matches = WordFind.find(document, query, limit: limit + 1);
    return DocOutcome({
      'kind': detection.kind.name,
      'count': matches.length > limit ? limit : matches.length,
      'truncated': matches.length > limit,
      'matches': [for (final m in matches.take(limit)) m.toJson()],
    });
  }, timeout: limit_.timeout);
}

Future<WmlDocument> wordDocumentOf(
  Uint8List bytes,
  DocDetection detection,
) async {
  switch (detection.kind) {
    case DocKind.docx || DocKind.docm || DocKind.dotx:
      return WordDeserializer().readBytes(bytes);
    case DocKind.odt:
      return OdtDocumentReader.readBytes(bytes);
    case DocKind.doc || DocKind.dot when !detection.lenient:
      return WordDeserializer().readBytes(
        convertLegacyWordToStructuredDocx(bytes, recover: true).bytes,
      );
    default:
      throw DocException(
        DocErrorCode.unsupportedFormat,
        'find works on Word, ODT and spreadsheet files, not '
        '${detection.kind.name}. Convert it first.',
      );
  }
}

List<Map<String, Object?>> _formatsInUse(WmlDocument document) {
  final counts = <String, ({Map<String, Object?> format, int chars})>{};
  for (final (_, paragraphs) in WordFind.stories(document, WordFindScope.all)) {
    for (final paragraph in paragraphs) {
      final style = WordStyles.ofParagraph(paragraph, document: document);
      for (final run in paragraph.inlines.whereType<WmlRun>()) {
        if (run.text.trim().isEmpty || run.isAtomic) continue;
        final p = run.properties;
        final format = <String, Object?>{
          'paragraphStyle': style.id,
          if (p.styleId != null) 'style': p.styleId,
          if (p.bold) 'bold': true,
          if (p.italic) 'italic': true,
          if (p.underline != WmlUnderline.none) 'underline': true,
          if (p.strike) 'strike': true,
          if (p.asciiFont.isNotEmpty) 'font': p.asciiFont,
          'size': p.fontSizeHalfPoints / 2,
          if (p.color.isNotEmpty && p.color != 'auto') 'color': p.color,
          if (p.highlight != null) 'highlight': p.highlight,
        };
        final key = format.toString();
        final previous = counts[key];
        counts[key] = (
          format: format,
          chars: (previous?.chars ?? 0) + run.text.length,
        );
      }
    }
  }
  final sorted = counts.values.toList()
    ..sort((a, b) => b.chars.compareTo(a.chars));
  return [
    for (final entry in sorted.take(200))
      {...entry.format, 'chars': entry.chars},
  ];
}

DocOutcome _findInSheet(
  Uint8List bytes,
  DocDetection detection,
  String? find,
  bool regex,
  bool matchCase,
  bool wholeWord,
  int limit,
) {
  if (find == null || find.isEmpty) {
    throw const DocException(
      DocErrorCode.usage,
      'Give the text to find in a spreadsheet.',
    );
  }
  final RegExp pattern;
  try {
    final source = regex ? find : RegExp.escape(find);
    pattern = RegExp(
      wholeWord ? '^(?:$source)\$' : source,
      caseSensitive: matchCase,
      unicode: true,
    );
  } on FormatException catch (error) {
    throw DocException(
      DocErrorCode.invalidArgument,
      'Invalid regular expression: ${error.message}',
    );
  }
  final workbook = readWorkbook(bytes, detection);
  final matches = <Map<String, Object?>>[];
  var truncated = false;
  outer:
  for (final sheet in workbook.sheets) {
    final cells = sheet.allCells.toList()
      ..sort(
        (a, b) => a.ref.row == b.ref.row
            ? a.ref.col.compareTo(b.ref.col)
            : a.ref.row.compareTo(b.ref.row),
      );
    for (final cell in cells) {
      final value = cell.value?.toString() ?? '';
      final formula = cell.formula;
      if (pattern.hasMatch(value) ||
          (formula != null && pattern.hasMatch(formula))) {
        if (matches.length == limit) {
          truncated = true;
          break outer;
        }
        matches.add({
          'sheet': sheet.name,
          'cell': cell.ref.a1,
          'value': cell.value,
          if (formula != null) 'formula': '=$formula',
        });
      }
    }
  }
  return DocOutcome({
    'kind': detection.kind.name,
    'count': matches.length,
    'truncated': truncated,
    'matches': matches,
  });
}

/// `diff A B`: a line diff of the two documents' extracted markdown.
Future<DocOutcome> docDiff(
  String before,
  String after, {
  int context = 2,
  bool structure = true,
  DocLimits? limits,
}) async {
  final a =
      (await docExtract(before, limits: limits)).result['text']! as String;
  final b = (await docExtract(after, limits: limits)).result['text']! as String;
  final left = a.split('\n');
  final right = b.split('\n');
  if (left.length * right.length > 25000000) {
    throw const DocException(
      DocErrorCode.tooLarge,
      'The documents are too long to compare line by line.',
    );
  }
  final edits = _lineDiff(left, right);
  var added = 0;
  var removed = 0;
  final buffer = StringBuffer();
  for (var i = 0; i < edits.length; i++) {
    final (kind, line) = edits[i];
    if (kind == '+') added++;
    if (kind == '-') removed++;
    final near = [
      for (
        var j = (i - context).clamp(0, edits.length);
        j < (i + context + 1).clamp(0, edits.length);
        j++
      )
        edits[j].$1,
    ].any((k) => k != ' ');
    if (kind != ' ' || near) buffer.writeln('$kind $line');
  }
  final changes = structure
      ? await docStructureDiff(before, after, limits: limits)
      : null;
  return DocOutcome(
    {
      'same': added + removed == 0 && (changes == null || changes.isEmpty),
      'added': added,
      'removed': removed,
      'diff': buffer.toString(),
      'structure': ?changes,
    },
    [
      if (changes != null && changes.length >= docDiffMaxChanges)
        const DocWarning(
          'truncated',
          'Only the first $docDiffMaxChanges structural changes are listed.',
        ),
    ],
  );
}

List<(String, String)> _lineDiff(List<String> a, List<String> b) {
  // Longest common subsequence, trimmed of the common prefix and suffix.
  var start = 0;
  while (start < a.length && start < b.length && a[start] == b[start]) {
    start++;
  }
  var endA = a.length;
  var endB = b.length;
  while (endA > start && endB > start && a[endA - 1] == b[endB - 1]) {
    endA--;
    endB--;
  }
  final n = endA - start;
  final m = endB - start;
  final table = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      table[i][j] = a[start + i] == b[start + j]
          ? table[i + 1][j + 1] + 1
          : (table[i + 1][j] > table[i][j + 1]
                ? table[i + 1][j]
                : table[i][j + 1]);
    }
  }
  final result = <(String, String)>[
    for (var i = 0; i < start; i++) (' ', a[i]),
  ];
  var i = 0;
  var j = 0;
  while (i < n && j < m) {
    if (a[start + i] == b[start + j]) {
      result.add((' ', a[start + i]));
      i++;
      j++;
    } else if (table[i + 1][j] >= table[i][j + 1]) {
      result.add(('-', a[start + i++]));
    } else {
      result.add(('+', b[start + j++]));
    }
  }
  while (i < n) {
    result.add(('-', a[start + i++]));
  }
  while (j < m) {
    result.add(('+', b[start + j++]));
  }
  for (var k = endA; k < a.length; k++) {
    result.add((' ', a[k]));
  }
  return result;
}

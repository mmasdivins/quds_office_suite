import 'dart:convert';

import 'contract.dart';
import 'edit.dart' show docInspect;
import 'limits.dart';

/// Most structural changes one diff lists.
const docDiffMaxChanges = 200;

/// Structural differences between two documents beyond their text: heading
/// outline, styles in use, tables, pictures, notes, comments, sections,
/// content controls, sheets, merges, names, charts, slides and so on, as
/// `inspect` describes them. Each change has a `path` into the inspect
/// result and the `before` and `after` values. Null when either file cannot
/// be inspected (legacy formats).
Future<List<Map<String, Object?>>?> docStructureDiff(
  String before,
  String after, {
  DocLimits? limits,
}) async {
  final Map<String, Object?> a;
  final Map<String, Object?> b;
  try {
    a = _outline(await _document(before, limits));
    b = _outline(await _document(after, limits));
  } on DocException catch (error) {
    if (error.code == DocErrorCode.unsupportedFormat) return null;
    rethrow;
  }
  final changes = <Map<String, Object?>>[];
  _compare(a, b, r'$', changes);
  return changes;
}

Future<Map<String, Object?>> _document(String path, DocLimits? limits) async {
  final result = (await docInspect(
    path,
    maxItems: 1000,
    limits: limits,
  )).result;
  return (result['document']! as Map).cast<String, Object?>();
}

/// The inspect result with paragraph text left to the text diff: per
/// paragraph only what structure it carries, plus style counts and the
/// heading outline.
Map<String, Object?> _outline(Map<String, Object?> document) {
  final paragraphs = document['paragraphs'];
  if (paragraphs is! List) return document;
  final styles = <String, int>{};
  final headings = <String>[];
  for (final paragraph in paragraphs.whereType<Map<Object?, Object?>>()) {
    final style = '${paragraph['style'] ?? 'Normal'}';
    styles[style] = (styles[style] ?? 0) + 1;
    final level = paragraph['heading'];
    if (level is int && level > 0) {
      headings.add('${'#' * level} ${paragraph['text']}');
    }
  }
  return {
    ...document,
    'paragraphs': paragraphs.length,
    'paragraphStyles': Map.fromEntries(
      styles.entries.toList()..sort((x, y) => x.key.compareTo(y.key)),
    ),
    'headings': headings,
  };
}

void _compare(
  Object? a,
  Object? b,
  String path,
  List<Map<String, Object?>> changes,
) {
  if (changes.length >= docDiffMaxChanges) return;
  if (a is Map && b is Map) {
    for (final key in {...a.keys, ...b.keys}) {
      if (key == 'revision' || key == 'anchor') continue;
      _compare(a[key], b[key], '$path.$key', changes);
    }
    return;
  }
  if (a is List && b is List && a.length == b.length) {
    for (var i = 0; i < a.length; i++) {
      _compare(a[i], b[i], '$path[$i]', changes);
    }
    return;
  }
  if (jsonEncode(a) == jsonEncode(b)) return;
  changes.add({'path': path, 'before': _short(a), 'after': _short(b)});
}

Object? _short(Object? value) {
  if (value is List) {
    return value.length > 20 || jsonEncode(value).length > 400
        ? '${value.length} items'
        : value;
  }
  if (value is Map) {
    final text = jsonEncode(value);
    return text.length > 400 ? '${text.substring(0, 400)}…' : value;
  }
  if (value is String && value.length > 200) {
    return '${value.substring(0, 200)}…';
  }
  return value;
}

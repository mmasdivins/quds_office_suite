import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';

import 'contract.dart';

/// A plan, and the checks a steering task makes after it ran.
typedef DocPlan = ({String json, List<DocAssertion> assertions});

/// One `assert` of an ExcelLLMAddin steering task.
typedef DocAssertion = ({String? sheet, String cell, Object? equals});

/// [plan] as engine macro JSON. ExcelLLMAddin steering tasks
/// (`{"ops": [{"op": "set_value", …}]}`, the files `excel-steer` and its
/// `run_steering` tool use) are translated; any other JSON is left as is.
DocPlan normalizePlan(String plan) {
  final Object? json;
  try {
    json = jsonDecode(plan);
  } on FormatException {
    return (json: plan, assertions: const []);
  }
  if (json is! Map || json['ops'] is! List || json.containsKey('steps')) {
    return (json: plan, assertions: const []);
  }
  return _steering(json);
}

DocPlan _steering(Map<Object?, Object?> task) {
  final ops = task['ops']! as List;
  if (ops.isEmpty || ops.length > 500) {
    throw const DocException(
      DocErrorCode.operationInvalid,
      'A steering task needs 1–500 ops.',
    );
  }
  final steps = <Map<String, Object?>>[];
  final assertions = <DocAssertion>[];
  for (final (index, entry) in ops.indexed) {
    if (entry is! Map) {
      throw DocException(
        DocErrorCode.operationInvalid,
        'Steering op $index must be an object.',
        step: index,
      );
    }
    Never bad(String message) => throw DocException(
      DocErrorCode.operationInvalid,
      'Steering op $index (${entry['op']}): $message',
      step: index,
    );
    String text(String key) {
      final value = entry[key];
      if (value is! String || value.trim().isEmpty) bad('"$key" is required');
      return value.trim();
    }

    final sheet =
        entry['sheet'] is String && (entry['sheet'] as String).trim().isNotEmpty
        ? (entry['sheet'] as String).trim()
        : null;
    void step(String tool, Map<String, Object?> arguments) => steps.add({
      'tool': 'xlsx.$tool',
      'arguments': {'sheet': ?sheet, ...arguments},
    });
    String? color(String key) {
      final value = entry[key];
      if (value == null) return null;
      if (value is! String) bad('"$key" must be a colour');
      final hex = value.trim().replaceFirst('#', '');
      if (!RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(hex)) {
        bad('"$key" must be a #RRGGBB colour');
      }
      return hex.toUpperCase();
    }

    switch (entry['op']) {
      case 'set_value':
        final value = entry['value'];
        if (value != null &&
            value is! String &&
            value is! num &&
            value is! bool) {
          bad('"value" must be a scalar');
        }
        step('rangeValues', {
          'cell': text('ref'),
          'values': [
            [value],
          ],
        });
      case 'set_formula':
        step('rangeFormula', {
          'range': text('range'),
          'formula': text('formula'),
        });
      case 'format':
        final align = entry['align'];
        if (align != null &&
            !const ['left', 'center', 'right', 'general'].contains(align)) {
          bad('unsupported alignment');
        }
        step('rangeFormat', {
          'range': text('range'),
          if (entry['bold'] is bool) 'bold': entry['bold'],
          if (entry['italic'] is bool) 'italic': entry['italic'],
          if (entry['font_size'] is num) 'size': entry['font_size'],
          'color': ?color('font_color'),
          'fill': ?color('fill'),
          if (entry['number_format'] is String)
            'numberFormat': entry['number_format'],
          'alignment': ?align,
        });
      case 'merge':
        step('mergeCells', {
          'range': text('range'),
          'center': entry['center'] != false,
        });
      case 'unmerge':
        step('unmergeCells', {'range': text('range')});
      case 'column_width':
        final width = entry['width'];
        if (width is! num || width <= 0) bad('"width" must be positive');
        final column = text('col').toUpperCase();
        if (!RegExp(r'^[A-Z]{1,3}$').hasMatch(column)) {
          bad('"col" is not a column');
        }
        final unit = entry['unit'] ?? 'chars';
        step('columnWidth', {
          'column': SmlCellRef.parse('${column}1').col,
          ...switch (unit) {
            'points' => {'width': width * 96 / 72, 'unit': 'px'},
            'px' => {'width': width, 'unit': 'px'},
            _ => {'width': width, 'unit': 'chars'},
          },
        });
      case 'row_height':
        final height = entry['height'];
        final row = entry['row'];
        if (height is! num || height <= 0) bad('"height" must be positive');
        if (row is! int || row < 1) bad('"row" must be a 1-based row number');
        step('rowHeight', {
          'row': row - 1,
          'height': height,
          'unit': entry['unit'] == 'px' ? 'px' : 'pt',
        });
      case 'add_sheet':
        steps.add({
          'tool': 'xlsx.sheetAdd',
          'arguments': {'name': text('name')},
        });
      case 'rename_sheet':
        steps.add({
          'tool': 'xlsx.renameSheet',
          'arguments': {'sheet': text('from'), 'name': text('to')},
        });
      case 'recalculate':
        // Plans recalculate when they are saved.
        break;
      case 'assert':
        assertions.add((
          sheet: sheet,
          cell: text('ref'),
          equals: entry['equals'],
        ));
      default:
        bad('unknown op');
    }
  }
  if (steps.isEmpty) {
    throw const DocException(
      DocErrorCode.operationInvalid,
      'The steering task changes nothing.',
    );
  }
  final name = task['name'];
  return (
    json: jsonEncode({
      'version': 1,
      'name': name is String && name.trim().isNotEmpty
          ? name.trim()
          : 'steering',
      'format': 'xlsx',
      'steps': steps,
    }),
    assertions: assertions,
  );
}

/// Checks [assertions] against the saved workbook [bytes]; throws
/// `operation_invalid` listing every mismatch.
void checkAssertions(Uint8List bytes, List<DocAssertion> assertions) {
  if (assertions.isEmpty) return;
  final workbook = SheetDeserializer().readBytes(bytes);
  final failed = <Map<String, Object?>>[];
  for (final assertion in assertions) {
    final sheet = assertion.sheet == null
        ? workbook.sheets.first
        : workbook.sheets
              .where(
                (s) => s.name.toLowerCase() == assertion.sheet!.toLowerCase(),
              )
              .firstOrNull;
    final actual = sheet?.cell(SmlCellRef.parse(assertion.cell)).value;
    if (_text(actual) != _text(assertion.equals)) {
      failed.add({
        'sheet': ?assertion.sheet,
        'cell': assertion.cell,
        'expected': assertion.equals,
        'actual': actual,
      });
    }
  }
  if (failed.isNotEmpty) {
    throw DocException(
      DocErrorCode.operationInvalid,
      '${failed.length} of ${assertions.length} assertions failed; nothing '
      'was written.',
      detail: {'assertions': failed},
    );
  }
}

String _text(Object? value) => switch (value) {
  null => '',
  double() when value == value.truncateToDouble() && value.isFinite =>
    value.toInt().toString(),
  _ => value.toString(),
};

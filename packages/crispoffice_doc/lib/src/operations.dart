import 'dart:convert';

import 'package:quds_office_engine/quds_office_automation.dart';

import 'contract.dart';
import 'operation_schemas.dart';
import 'operation_schemas_review.dart';

Map<String, Object?>? _schemas;

/// The JSON Schemas of every operation, by format and operation name.
Map<String, Object?> get _allSchemas => _schemas ??= () {
  final all = jsonDecode(operationSchemaJson) as Map<String, Object?>;
  (all['pptx']! as Map<String, Object?>).addAll(_slideStructureSchemas);
  final docx = all['docx']! as Map<String, Object?>
    ..addAll(reviewOperationSchemas);
  // AI-origin metadata has its own schema and is recorded outside revision markup.
  for (final MapEntry(:key, value: entry) in docx.entries.toList()) {
    if (key == 'recordAiOrigin') continue;
    final operation = entry! as Map<String, Object?>;
    final params = operation['params']! as Map<String, Object?>;
    final properties = Map<String, Object?>.of(
      params['properties']! as Map<String, Object?>,
    );
    properties['track'] = {
      'type': 'boolean',
      'description':
          'true: record this step as a tracked change; false: make it '
          'directly. Default: the document\'s Track Changes setting. Text, '
          'run and paragraph formatting, paragraph insert/delete and '
          'find/replace can be tracked.',
    };
    final paragraph = properties['paragraph'];
    if (paragraph is Map && paragraph['type'] == 'integer') {
      // A body paragraph may also be named by its anchor from inspect.
      properties['paragraph'] = {
        ...paragraph,
        'type': ['integer', 'string'],
        'description':
            '${paragraph['description'] ?? 'Paragraph index.'} Or a body '
            'paragraph\'s anchor from inspect (p:…), which stays valid while '
            'other paragraphs change.',
      };
    }
    properties.putIfAbsent(
      'author',
      () => {
        'type': 'string',
        'description': 'Author of the tracked change (default CrispOffice).',
      },
    );
    docx[key] = {
      ...operation,
      'params': {...params, 'properties': properties},
    };
  }
  return all;
}();

const _slideIndex = {'type': 'integer', 'minimum': 0};
const _plainText = {'type': 'string'};
const _slideStructureSchemas = {
  'slideAdd': {
    'description':
        'Insert a blank slide after a zero-based index. Use -1 at the front. Defaults to appending.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': <String>[],
      'properties': {
        'after': {'type': 'integer', 'minimum': -1},
        'notes': _plainText,
      },
    },
  },
  'slideDuplicate': {
    'description': 'Duplicate a slide immediately after the source slide.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': <String>[],
      'properties': {'slide': _slideIndex},
    },
  },
  'slideDelete': {
    'description': 'Delete a slide. The deck must keep at least one slide.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': <String>[],
      'properties': {'slide': _slideIndex},
    },
  },
};

/// The schema entry `{description, params}` of [operation] in [format].
///
/// An operation the table does not describe yet still gets its parameter
/// names from the engine, so a newer engine never hides an operation.
Map<String, Object?> operationSchema(
  OfficeMacroFormat format,
  String operation,
) {
  final known = (_allSchemas[format.name] as Map<String, Object?>?)?[operation];
  if (known is Map<String, Object?>) return known;
  final fields = OfficeOperationCatalog.fields(format)[operation] ?? const [];
  return {
    'description': 'Apply $operation (no detailed schema yet).',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'properties': {for (final field in fields) field: <String, Object?>{}},
      'required': const <String>[],
    },
  };
}

/// `operations`: the edit operations of one format, or of all, with a JSON
/// Schema for the arguments of each.
DocOutcome docOperations({String? format, bool namesOnly = false}) {
  final formats = format == null
      ? OfficeMacroFormat.values
      : [
          OfficeMacroFormat.values.firstWhere(
            (value) => value.name == format,
            orElse: () => throw DocException(
              DocErrorCode.usage,
              '--format must be docx, xlsx or pptx, not "$format".',
            ),
          ),
        ];
  return DocOutcome({
    for (final value in formats)
      value.name: namesOnly
          ? (OfficeOperationCatalog.fields(value).keys.toList()..sort())
          : {
              for (final operation in OfficeOperationCatalog.fields(
                value,
              ).keys.toList()..sort())
                operation: operationSchema(value, operation),
            },
  });
}

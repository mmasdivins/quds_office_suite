import 'package:quds_office_engine/quds_office_automation.dart';

import 'contract.dart';

/// Source envelope for compiling within a client-supplied document family.
Map<String, Object?> docMacroCompileSchema({OfficeMacroFormat? format}) => {
  'type': 'object',
  'additionalProperties': false,
  'properties': {'source': docMacroSourceSchema(format: format)},
  'required': ['source'],
};

Map<String, Object?> docMacroSourceSchema({OfficeMacroFormat? format}) => {
  'type': 'object',
  'additionalProperties': false,
  'properties': {
    'language': {'type': 'string', 'enum': OfficeMacroLanguages().ids.toList()},
    'format': {
      'type': 'string',
      'enum': [
        if (format != null)
          format.name
        else
          for (final family in OfficeMacroFormat.values) family.name,
      ],
    },
    'source': {
      'type': 'string',
      'description': 'Inline native JSON plan or explicit VBA module source.',
    },
    'moduleName': {'type': 'string', 'default': 'Module1'},
    'entryPoint': {'type': 'string', 'default': 'Main'},
  },
  'required': ['language', 'format', 'source'],
};

/// Compile-tool envelope shared with the single-document MCP bridge.
DocOutcome docCompileMacroTool(Map<String, Object?> arguments) {
  final source = arguments['source'];
  if (arguments.length != 1 || source is! Map<String, Object?>) {
    throw const DocException(
      DocErrorCode.invalidArgument,
      'Pass one source object with language, format and source text.',
    );
  }
  return docCompileMacro(source);
}

/// Compiles caller-supplied source into a native plan without opening a file.
DocOutcome docCompileMacro(Map<String, Object?> source) {
  try {
    final input = OfficeMacroSource.fromJson(source);
    final plan = OfficeMacroLanguages().compile(input);
    return DocOutcome({
      'language': input.language,
      'macro': plan.toJson(),
      'steps': plan.steps.length,
    });
  } on OfficeVbaCompileException catch (error) {
    throw DocException(
      DocErrorCode.operationInvalid,
      error.message,
      detail: {'engineCode': error.code, 'line': error.line},
    );
  } on OfficeMacroException catch (error) {
    throw DocException(
      error.code == 'limit_exceeded'
          ? DocErrorCode.tooLarge
          : DocErrorCode.operationInvalid,
      error.message,
      detail: {'engineCode': error.code},
    );
  }
}

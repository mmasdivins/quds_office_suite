import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:quds_office_engine/quds_office_automation.dart';
import 'package:quds_office_engine/quds_office_engine.dart';

import 'contract.dart';
import 'files.dart';
import 'find.dart' show wordDocumentOf;
import 'kind.dart';
import 'limits.dart';
import 'steering.dart';

/// The default number of items `inspect` keeps in each list.
const docInspectItems = 500;

/// Longest string `inspect` returns; longer ones are cut.
const _maxInspectString = 2000;

/// The content hash `inspect` reports and `apply --expect-revision` checks.
String docRevision(Uint8List bytes) => 'sha256:${sha256.convert(bytes)}';

/// The edit format for [kind], or a failure that says how to get one.
OfficeMacroFormat editFormat(DocDetection detection) {
  if (detection.encrypted) {
    throw const DocException(
      DocErrorCode.encrypted,
      'The document is protected with a password.',
    );
  }
  return switch (detection.kind) {
    DocKind.docx || DocKind.docm || DocKind.dotx => OfficeMacroFormat.docx,
    DocKind.xlsx || DocKind.xlsm => OfficeMacroFormat.xlsx,
    DocKind.pptx || DocKind.pptm => OfficeMacroFormat.pptx,
    final kind => throw DocException(
      DocErrorCode.unsupportedFormat,
      'Only DOCX, ODT, XLSX and PPTX files can be inspected and edited; '
      'this is ${kind.name}. Convert it first.',
      detail: {'kind': kind.name},
    ),
  };
}

/// What a plan edits: DOCX, XLSX and PPTX as they are; ODT through the Word
/// model as a DOCX, written back to ODT by [finishEdit].
typedef Editable = ({Uint8List bytes, OfficeMacroFormat format, bool odt});

/// The bytes and format a plan runs on for [detection].
Future<Editable> editableOf(Uint8List bytes, DocDetection detection) async {
  if (detection.kind == DocKind.odt && !detection.encrypted) {
    final document = await wordDocumentOf(bytes, detection);
    return (
      bytes: WordSerializer().writeBytes(document),
      format: OfficeMacroFormat.docx,
      odt: true,
    );
  }
  return (bytes: bytes, format: editFormat(detection), odt: false);
}

/// The edited [bytes] in the input's own format. Zotero citations in an ODT
/// stay editable reference marks.
Uint8List finishEdit(Uint8List bytes, Editable editable) {
  if (!editable.odt) return bytes;
  final document = WordDeserializer().readBytes(bytes);
  return WordZotero.fields(document).isEmpty
      ? OdtDocumentWriter.writeBytes(document)
      : OdtDocumentWriter.writeEditableZoteroBytes(document);
}

const _odtWarning = DocWarning(
  'converted',
  'The ODT was edited through the Word model and written back as ODT; '
      'features only LibreOffice knows may have changed.',
);

/// `inspect IN`: the structure that operations refer to by index.
Future<DocOutcome> docInspect(
  String path, {
  int maxItems = docInspectItems,
  DocLimits? limits,
}) async {
  if (maxItems < 1) {
    throw const DocException(
      DocErrorCode.usage,
      '--max-items must be positive.',
    );
  }
  final limit = limits ?? DocLimits.defaults();
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  return runLimited(() async {
    final detection = detectDocument(bytes, name: path);
    final editable = await editableOf(bytes, detection);
    final format = editable.format;
    final session = _session(editable.bytes, format, limit);
    final truncated = <bool>[false];
    final document = _bound(_inspect(session), maxItems, truncated);
    return DocOutcome({
      'kind': detection.kind.name,
      'format': format.name,
      'revision': docRevision(bytes),
      'document': document,
      'truncated': truncated.first,
    });
  }, timeout: limit.timeout);
}

Map<String, Object?> _inspect(OfficeMacroSession session) {
  try {
    return session.inspect();
  } on OfficeMacroException catch (error) {
    throw _planError(error, session.policy.maxSteps);
  }
}

OfficeMacroSession _session(
  Uint8List bytes,
  OfficeMacroFormat format,
  DocLimits limits,
) => OfficeMacroSession(bytes, format: format, policy: limits.policy);

Object? _bound(Object? value, int maxItems, List<bool> truncated) {
  switch (value) {
    case String() when value.length > _maxInspectString:
      truncated.first = true;
      return '${value.substring(0, _maxInspectString)}…';
    case List():
      if (value.length > maxItems) truncated.first = true;
      return [
        for (final item in value.take(maxItems))
          _bound(item, maxItems, truncated),
      ];
    case Map():
      return {
        for (final entry in value.entries)
          '${entry.key}': _bound(entry.value, maxItems, truncated),
      };
    default:
      return value;
  }
}

OfficeMacro _parsePlan(String plan) {
  try {
    return OfficeMacro.parse(plan);
  } on OfficeMacroException catch (error) {
    throw DocException(
      error.code == 'limit_exceeded'
          ? DocErrorCode.tooLarge
          : DocErrorCode.operationInvalid,
      'The plan is not valid: ${error.message}',
      detail: {'engineCode': error.code},
    );
  } on FormatException catch (error) {
    throw DocException(
      DocErrorCode.operationInvalid,
      'The plan is not valid JSON: ${error.message}',
    );
  }
}

void _checkPlan(OfficeMacro macro, OfficeMacroFormat format, DocLimits limits) {
  if (macro.format != format) {
    throw DocException(
      DocErrorCode.operationInvalid,
      'The plan is for ${macro.format.name}, but the document is '
      '${format.name}.',
      detail: {'planFormat': macro.format.name, 'documentFormat': format.name},
    );
  }
  if (macro.steps.length > limits.maxSteps) {
    throw DocException(
      DocErrorCode.tooManySteps,
      'The plan has ${macro.steps.length} steps; the limit is '
      '${limits.maxSteps}.',
      detail: {'steps': macro.steps.length, 'limit': limits.maxSteps},
    );
  }
}

DocException _planError(OfficeMacroException error, int maxSteps) {
  final detail = <String, Object?>{
    'engineCode': error.code,
    'tool': ?error.tool,
  };
  final code = switch (error.code) {
    'deadline_exceeded' || 'cancelled' => DocErrorCode.timeout,
    'limit_exceeded' => DocErrorCode.tooLarge,
    'document_error' when !error.message.startsWith('Unsupported operation') =>
      DocErrorCode.corrupt,
    _ => DocErrorCode.operationInvalid,
  };
  final step = error.stepIndex;
  return DocException(
    code,
    step == null
        ? error.message
        : 'Step $step (${error.tool}): ${error.message}',
    step: step,
    detail: detail,
  );
}

/// `validate IN --plan`: runs [plan] on a copy and reports whether it works.
/// Nothing is written.
Future<DocOutcome> docValidate(
  String path, {
  required String plan,
  Map<String, Object?> parameters = const {},
  DocLimits? limits,
}) async {
  final limit = limits ?? DocLimits.defaults();
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  return runLimited(() async {
    final detection = detectDocument(bytes, name: path);
    final editable = await editableOf(bytes, detection);
    final format = editable.format;
    final normalized = normalizePlan(plan);
    final macro = _parsePlan(normalized.json);
    _checkPlan(macro, format, limit);
    final session = _session(editable.bytes, format, limit);
    try {
      final result = await session.validate(macro, parameters: parameters);
      return DocOutcome({
        'valid': true,
        'steps': result.completedSteps,
        'tools': result.tools,
        'warnings': const <Object?>[],
      });
    } on OfficeMacroException catch (error) {
      throw _planError(error, limit.maxSteps);
    }
  }, timeout: limit.timeout);
}

/// `apply IN -o OUT --plan`: runs [plan] and writes the result to [output].
/// The input never changes. If a step fails, nothing is written.
Future<DocOutcome> docApply(
  String path, {
  required String output,
  required String plan,
  Map<String, Object?> parameters = const {},
  String? expectRevision,
  bool force = false,
  DocLimits? limits,
}) async {
  final limit = limits ?? DocLimits.defaults();
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  final kind = detectDocument(bytes, name: path).kind;
  checkOutput(output, input: path, extensions: {kind.name}, force: force);
  final outcome = await runLimited(() async {
    final detection = detectDocument(bytes, name: path);
    final editable = await editableOf(bytes, detection);
    final format = editable.format;
    final before = _checkedRevision(bytes, expectRevision);
    final normalized = normalizePlan(plan);
    final macro = _parsePlan(normalized.json);
    _checkPlan(macro, format, limit);
    final session = _session(editable.bytes, format, limit);
    try {
      final result = await session.run(macro, parameters: parameters);
      checkAssertions(session.bytes, normalized.assertions);
      final edited = finishEdit(session.bytes, editable);
      return DocOutcome(
        {
          'kind': detection.kind.name,
          'steps': result.completedSteps,
          if (normalized.assertions.isNotEmpty)
            'assertions': normalized.assertions.length,
          'revisionBefore': before,
          'revisionAfter': docRevision(edited),
          'receipt': result.toJson(),
          '_bytes': edited,
        },
        [if (editable.odt) _odtWarning],
      );
    } on OfficeMacroException catch (error) {
      throw _planError(error, limit.maxSteps);
    }
  }, timeout: limit.timeout);
  return writeResult(
    outcome,
    output,
    input: path,
    extensions: {kind.name},
    force: force,
  );
}

/// Writes the `_bytes` of [outcome] to [output] and returns the outcome with
/// `output` in place of the bytes.
DocOutcome writeResult(
  DocOutcome outcome,
  String output, {
  String? input,
  required Set<String> extensions,
  required bool force,
}) {
  final result = Map<String, Object?>.of(outcome.result);
  final bytes = result.remove('_bytes')! as Uint8List;
  // The output may have appeared while the command ran.
  checkOutput(output, input: input, extensions: extensions, force: force);
  writeOutputFile(output, bytes, force: force);
  return DocOutcome({'output': output, ...result}, outcome.warnings);
}

/// `vba IN -o OUT --source`: compiles VBA [source] with the dialect for the
/// document (or [dialect]) and runs it as a plan. Only the source given here
/// runs; macros stored in documents never do.
Future<DocOutcome> docVba(
  String path, {
  required String output,
  required String source,
  String? dialect,
  String entry = 'Main',
  String? expectRevision,
  bool force = false,
  DocLimits? limits,
}) async {
  final limit = limits ?? DocLimits.defaults();
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  final kind = detectDocument(bytes, name: path).kind;
  checkOutput(output, input: path, extensions: {kind.name}, force: force);
  final outcome = await runLimited(() async {
    final before = _checkedRevision(bytes, expectRevision);
    final detection = detectDocument(bytes, name: path);
    final format = editFormat(detection);
    final expected = switch (format) {
      OfficeMacroFormat.xlsx => 'excel',
      OfficeMacroFormat.docx => 'word',
      OfficeMacroFormat.pptx => 'powerpoint',
    };
    if (dialect != null && dialect != expected) {
      throw DocException(
        DocErrorCode.usage,
        'The $dialect dialect does not fit a ${format.name} document; use '
        '$expected.',
      );
    }
    final OfficeMacro macro;
    try {
      macro = OfficeMacroLanguages().compile(
        OfficeMacroSource(
          language: 'vba-$expected',
          source: source,
          format: format,
          entryPoint: entry,
        ),
      );
    } on OfficeVbaCompileException catch (error) {
      throw DocException(
        DocErrorCode.operationInvalid,
        'The VBA does not compile: ${error.message}',
        detail: {'engineCode': error.code, 'line': error.line},
      );
    } on OfficeMacroException catch (error) {
      throw _planError(error, limit.maxSteps);
    } on ArgumentError catch (error) {
      throw DocException(DocErrorCode.usage, '${error.message}');
    }
    _checkPlan(macro, format, limit);
    final session = _session(bytes, format, limit);
    try {
      final result = await session.run(macro);
      final edited = session.bytes;
      return DocOutcome({
        'kind': detection.kind.name,
        'language': 'vba-$expected',
        'steps': result.completedSteps,
        'revisionBefore': before,
        'revisionAfter': docRevision(edited),
        'receipt': result.toJson(),
        '_bytes': edited,
      });
    } on OfficeMacroException catch (error) {
      throw _planError(error, limit.maxSteps);
    }
  }, timeout: limit.timeout);
  return writeResult(
    outcome,
    output,
    input: path,
    extensions: {kind.name},
    force: force,
  );
}

String _checkedRevision(Uint8List bytes, String? expected) {
  final actual = docRevision(bytes);
  if (expected != null && expected != actual) {
    throw DocException(
      DocErrorCode.revisionMismatch,
      'The document changed since it was inspected.',
      detail: {'expected': expected, 'actual': actual},
    );
  }
  return actual;
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_automation.dart';
import 'package:quds_office_engine/quds_office_engine.dart';

import 'contract.dart';
import 'create.dart' show parseCsv;
import 'edit.dart';
import 'files.dart';
import 'kind.dart';
import 'limits.dart';

/// Most records one mail merge reads.
const docMergeMaxRecords = 5000;

/// `merge TEMPLATE --data DATA (-o OUT | --out-dir DIR)`: fills {{name}}
/// placeholders, «name» tokens and MERGEFIELD fields of a Word template once
/// per record. DATA is a JSON array of objects, a CSV file with a header row
/// or an XLSX workbook (first sheet, header row). With [output] all records
/// go into one document, a page each; with [outputDirectory] every record
/// becomes its own file, named after the [nameField] value or numbered.
Future<DocOutcome> docMerge(
  String template, {
  required String data,
  String? output,
  String? outputDirectory,
  String? nameField,
  bool allowMissing = false,
  bool force = false,
  DocLimits? limits,
}) async {
  final limit = limits ?? DocLimits.defaults();
  if ((output == null) == (outputDirectory == null)) {
    throw const DocException(
      DocErrorCode.usage,
      'Give either one output file or an output folder.',
    );
  }
  final bytes = readInputFile(template, maxBytes: limit.maxBytes);
  final kind = detectDocument(bytes, name: template).kind;
  final records = _records(data, limit);
  if (output != null) {
    checkOutput(output, input: template, extensions: {kind.name}, force: force);
  } else if (!Directory(outputDirectory!).existsSync()) {
    throw DocException(
      DocErrorCode.outputFailed,
      'The folder $outputDirectory does not exist.',
    );
  }
  final editable = await editableOf(
    bytes,
    detectDocument(bytes, name: template),
  );
  if (editable.format != OfficeMacroFormat.docx) {
    throw const DocException(
      DocErrorCode.unsupportedFormat,
      'Mail merge fills Word templates (DOCX or ODT).',
    );
  }
  Future<Uint8List> fill(List<Map<String, Object?>> rows) async {
    final document = OfficeOperationDocument.open(
      editable.bytes,
      editable.format,
    );
    try {
      document.apply('docx.mailMerge', {
        'records': rows,
        'allowMissing': allowMissing,
        'track': false,
      });
    } on Object catch (error) {
      throw DocException(
        DocErrorCode.operationInvalid,
        'The merge failed: $error',
      );
    }
    return finishEdit(await document.save(), editable);
  }

  if (output != null) {
    final outcome = await runLimited(() async {
      return DocOutcome({
        'records': records.length,
        '_bytes': await fill(records),
      });
    }, timeout: limit.timeout);
    return writeResult(
      outcome,
      output,
      input: template,
      extensions: {kind.name},
      force: force,
    );
  }
  final names = <String>{};
  final written = <String>[];
  final directory = Directory(outputDirectory!).absolute.path;
  return runLimited(() async {
    for (final (i, record) in records.indexed) {
      final base = _fileName(
        nameField == null ? null : record[nameField],
        i,
        records.length,
      );
      var name = base;
      for (var n = 2; !names.add(name.toLowerCase()); n++) {
        name = '$base-$n';
      }
      final path = '$directory${Platform.pathSeparator}$name.${kind.name}';
      checkOutput(path, input: template, extensions: {kind.name}, force: force);
      writeOutputFile(path, await fill([record]), force: force);
      written.add(path);
    }
    return DocOutcome({'records': records.length, 'outputs': written});
  }, timeout: limit.timeout * 4);
}

List<Map<String, Object?>> _records(String path, DocLimits limit) {
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  final extension = fileExtension(path);
  List<Map<String, Object?>> rows;
  try {
    if (extension == 'json') {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! List || decoded.any((r) => r is! Map)) {
        throw const FormatException('expected an array of objects');
      }
      rows = [for (final r in decoded) Map<String, Object?>.from(r as Map)];
    } else {
      final List<List<String>> table;
      if (extension == 'csv' || extension == 'tsv' || extension == 'txt') {
        table = parseCsv(utf8.decode(bytes, allowMalformed: true));
      } else if (detectDocument(bytes, name: path).kind == DocKind.xlsx) {
        table = XlsxGridReader.readSheet(bytes);
      } else {
        throw const FormatException('use a .json, .csv or .xlsx file');
      }
      if (table.isEmpty) throw const FormatException('no header row');
      final header = [for (final h in table.first) h.trim()];
      rows = [
        for (final row in table.skip(1))
          if (row.any((cell) => cell.trim().isNotEmpty))
            {
              for (final (i, key) in header.indexed)
                if (key.isNotEmpty) key: i < row.length ? row[i] : '',
            },
      ];
    }
  } on FormatException catch (error) {
    throw DocException(
      DocErrorCode.invalidArgument,
      'The merge data cannot be read: ${error.message}',
    );
  }
  if (rows.isEmpty || rows.length > docMergeMaxRecords) {
    throw const DocException(
      DocErrorCode.invalidArgument,
      'The merge data must have 1–$docMergeMaxRecords records.',
    );
  }
  return rows;
}

String _fileName(Object? value, int index, int count) {
  final safe = '${value ?? ''}'
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '')
      .trim();
  final reserved = RegExp(
    r'^(con|prn|aux|nul|com\d|lpt\d)$',
    caseSensitive: false,
  ).hasMatch(safe);
  if (safe.isNotEmpty && safe.length <= 120 && !reserved) return safe;
  return 'merge-${'${index + 1}'.padLeft('$count'.length, '0')}';
}

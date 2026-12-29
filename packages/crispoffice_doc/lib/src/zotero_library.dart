import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';

import 'contract.dart';
import 'files.dart';
import 'limits.dart';

/// Validate a local CrispZotLib archive and optionally write a selection.
/// The original file and the Zotero profile are never modified.
Future<DocOutcome> docZoteroLibrary(
  String input, {
  String? collection,
  List<String> keys = const [],
  String? output,
  bool csl = false,
  bool verify = false,
  String? compare,
  DocLimits? limits,
}) async {
  if ((verify || compare != null) &&
      ((verify && compare != null) ||
          csl ||
          output != null ||
          collection != null ||
          keys.isNotEmpty)) {
    throw const DocException(
      DocErrorCode.usage,
      'Use --verify or --compare alone.',
    );
  }
  final bounds = limits ?? DocLimits.defaults();
  if (output != null) {
    try {
      checkOutput(output, input: input, extensions: {csl ? 'json' : 'zip'});
    } on DocException catch (error) {
      if (error.code != DocErrorCode.outputExists) rethrow;
      throw const DocException(
        DocErrorCode.outputExists,
        'Choose a new file for the exported library or references.',
      );
    }
  }
  final result = await runLimited(() {
    final library = PortableZoteroLibrary.open(
      readInputFile(input, maxBytes: bounds.maxBytes),
    );
    if (verify) return DocOutcome(library.verificationReport());
    if (compare != null) {
      final other = PortableZoteroLibrary.open(
        readInputFile(compare, maxBytes: bounds.maxBytes),
      );
      return DocOutcome(library.compare(other));
    }
    final selected = collection == null && keys.isEmpty
        ? library
        : library.select(
            collection: collection?.trim().toUpperCase(),
            keys: keys.map((key) => key.trim().toUpperCase()),
          );
    final doc = selected.manifest;
    final references = csl ? selected.citations() : null;
    return DocOutcome({
      'format': doc['format'],
      'collections': doc['collections'],
      'items': [
        for (final row
            in (doc['records'] as List<dynamic>).cast<Map<String, dynamic>>())
          {
            'key': row['key'],
            'title': row['title'],
            'collections': row['collections'],
          },
      ],
      for (final name in ['attachments', 'notes', 'annotations', 'unresolved'])
        name: (doc[name] as List<dynamic>).length,
      if (references != null && output == null) 'itemsCsl': references,
      if (output != null)
        '_bytes': references == null
            ? selected.toBytes()
            : utf8.encode(jsonEncode(references)),
    });
  }, timeout: bounds.timeout);
  if (output == null) return result;
  final summary = {...result.result};
  final bytes = summary.remove('_bytes')! as Uint8List;
  writeOutputFile(output, bytes, force: false);
  return DocOutcome({...summary, 'output': output});
}

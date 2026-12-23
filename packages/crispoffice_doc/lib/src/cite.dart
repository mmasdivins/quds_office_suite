import 'dart:convert';

import 'package:quds_office_engine/quds_office_automation.dart';

import 'contract.dart';
import 'edit.dart';
import 'files.dart';
import 'kind.dart';
import 'limits.dart';
import 'zotero.dart';

/// `cite IN -o OUT --item KEY…`: looks up Zotero items, inserts them as a
/// native Zotero citation at [paragraph] / [offset], and with [bibliography]
/// writes the bibliography of every item the document cites (updating the
/// first bibliography, or adding one at the end).
Future<DocOutcome> docCite(
  String path, {
  required String output,
  required ZoteroSource source,
  required List<String> keys,
  required int paragraph,
  int? offset,
  String style = 'apa',
  String locale = 'en-US',
  String? locator,
  bool bibliography = false,
  bool force = false,
  DocLimits? limits,
}) async {
  final limit = limits ?? DocLimits.defaults();
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  final editable = await editableOf(bytes, detectDocument(bytes, name: path));
  if (editable.format != OfficeMacroFormat.docx) {
    throw const DocException(
      DocErrorCode.unsupportedFormat,
      'Zotero citations go into Word documents (DOCX or ODT).',
    );
  }
  final lookup = (await docZoteroLookup(
    source,
    keys,
    style: style,
    locale: locale,
    locator: locator,
  )).result;
  final citation = lookup['citation']! as Map<String, Object?>;
  final steps = <Map<String, Object?>>[
    {
      'tool': 'docx.citationInsert',
      'arguments': {
        'paragraph': paragraph,
        'offset': ?offset,
        'items': citation['items'],
        'text': citation['text'],
        'style': style,
        'locale': locale,
      },
    },
  ];
  if (bibliography) {
    final inspected = OfficeOperationCatalog.inspect(
      OfficeOperationCatalog.open(editable.bytes, editable.format),
    );
    final cited = <String>{
      for (final c in inspected['citations']! as List<Object?>)
        for (final item in (c! as Map)['items']! as List<Object?>)
          for (final uri in ((item! as Map)['uris'] as List<Object?>? ?? []))
            if (RegExp(r'/items/([A-Z0-9]{8})$').firstMatch('$uri')
                case final m?)
              m.group(1)!,
    };
    final all = {...cited, ...keys.map((k) => k.trim().toUpperCase())};
    final text = all.length == keys.length
        ? lookup['bibliography']! as String
        : (await docZoteroLookup(
                source,
                all.toList(),
                style: style,
                locale: locale,
              )).result['bibliography']!
              as String;
    final existing = inspected['bibliographies']! as List<Object?>;
    final sections = inspected['sections'] as List<Object?>?;
    steps.add(
      existing.isNotEmpty
          ? {
              'tool': 'docx.bibliographyUpdate',
              'arguments': {'bibliography': 0, 'text': text},
            }
          : {
              'tool': 'docx.bibliographyInsert',
              'arguments': {
                'section': (sections?.length ?? 1) - 1,
                'text': text,
              },
            },
    );
  }
  final outcome = await docApply(
    path,
    output: output,
    plan: jsonEncode({
      'version': 1,
      'name': 'cite',
      'format': 'docx',
      'steps': steps,
    }),
    force: force,
    limits: limit,
  );
  return DocOutcome({
    ...outcome.result,
    'citation': citation['text'],
    if (bibliography) 'bibliography': true,
  }, outcome.warnings);
}

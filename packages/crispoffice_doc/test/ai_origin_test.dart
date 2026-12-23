import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

OfficeAiOrigin _origin(String text) => OfficeAiOrigin.create(
  text: text,
  providerId: 'nebius',
  endpointOrigin: 'https://inference.example.test',
  requestedModel: 'requested-model',
  task: 'draft',
  recordedAtUtc: DateTime.utc(2026, 12, 16, 12),
);

WmlDocument _document() {
  final document = WmlDocument(
    sections: [
      WmlSection(
        blocks: [
          for (final text in ['Human intro', 'Generated text', 'Human ending'])
            WmlParagraph(inlines: [WmlRun(text: text)]),
        ],
      ),
    ],
  );
  final body = document.aiOriginBodyText;
  final start = body.indexOf('Generated text');
  document.aiOrigin = OfficeAiOriginData.fromManifest(
    OfficeAiOriginManifest.create(
      bodyText: body,
      entries: [
        OfficeAiOriginEntry.create(
          origin: _origin('Generated text'),
          bodyText: body,
          start: start,
          end: start + 'Generated text'.length,
        ),
      ],
    ),
  );
  return document;
}

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('doc-ai-origin-'));
  tearDown(() => root.deleteSync(recursive: true));

  test(
    'DOCX and ODT share verification and disclose only requested records',
    () async {
      final document = _document();
      for (final extension in ['docx', 'odt']) {
        final path = '${root.path}/mixed.$extension';
        File(path).writeAsBytesSync(
          extension == 'docx'
              ? WordSerializer().writeBytes(document)
              : OdtDocumentWriter.writeBytes(document),
        );
        final outcome = await docAiOrigin(path);
        expect(outcome.result['kind'], extension);
        expect(outcome.result['status'], 'matching');
        expect(outcome.result['authenticated'], isFalse);
        expect(outcome.result['assertion'], 'self-declared');
        expect(outcome.result['coverage'], 'body-paragraph-text');
        expect(outcome.result, isNot(contains('records')));
        final detailed = await docAiOrigin(path, includeRecords: true);
        expect(
          detailed.result['records'],
          document.aiOrigin!.manifest!.toJson(),
        );
        expect(jsonEncode(detailed.result), isNot(contains('Human intro')));
        expect(jsonEncode(detailed.result), isNot(contains('Generated text')));
      }
    },
  );

  test(
    'unrelated body edits conservatively unbind a retained declaration',
    () async {
      final document = _document();
      document.paragraphs.first.inlines.add(WmlRun(text: ' revised'));
      final path = '${root.path}/changed.docx';
      File(path).writeAsBytesSync(WordSerializer().writeBytes(document));
      final result = (await docAiOrigin(path)).result;
      expect(result['status'], 'changedOrUnbound');
      expect(result['matchingEntries'], 0);
      expect(result['authenticated'], isFalse);
    },
  );

  test('absent and malformed records never claim human authorship', () async {
    final document = WmlDocument.empty(text: 'Unmarked');
    final path = '${root.path}/unmarked.docx';
    File(path).writeAsBytesSync(WordSerializer().writeBytes(document));
    var result = (await docAiOrigin(path)).result;
    expect(result['status'], 'absent');
    expect(result['text'], contains('does not establish human authorship'));
    document.aiOrigin = OfficeAiOriginData.parse('{"broken":');
    File(path).writeAsBytesSync(WordSerializer().writeBytes(document));
    result = (await docAiOrigin(path, includeRecords: true)).result;
    expect(result['status'], 'malformed');
    expect(result, isNot(contains('records')));
    expect(jsonEncode(result), isNot(contains('broken')));
  });

  test(
    'portable JSON is checked locally and changed text is distinguished',
    () async {
      const text = 'Generated text';
      final bundle = OfficeAiOriginBundle.create(
        text: text,
        origin: _origin(text),
      );
      final file = File('${root.path}/response.crispoffice-ai.json')
        ..writeAsStringSync(bundle.toJsonString());
      var result = (await docAiOrigin(file.path, includeRecords: true)).result;
      expect(result['status'], 'matching');
      expect(result['records'], bundle.origin.toJson());
      expect(result['coverage'], 'portable-text');
      final changed = bundle.toJson()..['text'] = 'Changed text';
      file.writeAsStringSync(jsonEncode(changed));
      result = (await docAiOrigin(file.path, includeRecords: true)).result;
      expect(result['status'], 'changedOrUnbound');
      expect(result['authenticated'], isFalse);
      file.writeAsBytesSync([0xff, 0xfe]);
      expect((await docAiOrigin(file.path)).result['status'], 'malformed');
    },
  );

  test('unsupported paths are reported without inferring an origin', () async {
    for (final extension in ['txt', 'pdf']) {
      final file = File('${root.path}/unsupported.$extension')
        ..writeAsStringSync(extension == 'pdf' ? '%PDF-1.7\n' : 'Plain text');
      final result = (await docAiOrigin(file.path)).result;
      expect(result['status'], 'unsupported');
      expect(result['authenticated'], isFalse);
      expect(result['text'], contains('No authorship conclusion'));
    }
  });

  test(
    'MCP exposes the same result read-only and keeps workspace boundaries',
    () async {
      final path = '${root.path}/mixed.docx';
      File(path).writeAsBytesSync(WordSerializer().writeBytes(_document()));
      final server = DocMcpServer(root: root.path);
      final tool = (server.listTools()['tools']! as List<Object?>)
          .cast<Map<String, Object?>>()
          .firstWhere((tool) => tool['name'] == 'office_ai_origin');
      expect(tool['annotations'], containsPair('readOnlyHint', true));
      expect(tool['annotations'], containsPair('openWorldHint', false));
      final response = await server.callTool('office_ai_origin', {
        'path': 'mixed.docx',
        'includeRecords': true,
      });
      expect(response['isError'], isFalse);
      expect(
        response['structuredContent'],
        (await docAiOrigin(path, includeRecords: true)).result,
      );
      final denied = await server.callTool('office_ai_origin', {
        'path': '../outside.docx',
      });
      expect(denied['isError'], isTrue);
      expect(
        (denied['structuredContent']! as Map)['error'],
        containsPair('code', 'path_outside_root'),
      );
    },
  );

  test('origin inspection enforces the shared file limit', () async {
    final path = '${root.path}/response.json';
    File(path).writeAsStringSync('x' * 33);
    await expectLater(
      docAiOrigin(path, limits: DocLimits.lowered(maxBytes: 32)),
      throwsA(
        isA<DocException>().having(
          (error) => error.code,
          'code',
          DocErrorCode.tooLarge,
        ),
      ),
    );
  });
}

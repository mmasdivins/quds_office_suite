import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:quds_office_engine/quds_office_automation.dart';
import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

/// A stand-in for the Zotero local API with two items.
Future<HttpServer> _fakeZotero(List<Uri> requests) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  const items = {
    'ABCD2345': ('Smith', 2020, 'A first book'),
    'WXYZ6789': ('Jones', 2019, 'Another paper'),
  };
  server.listen((request) {
    requests.add(request.uri);
    final keys = request.uri.queryParameters['itemKey']!.split(',');
    final response = request.response;
    if (request.uri.queryParameters['format'] == 'bib') {
      response.write('<div class="csl-bib-body">');
      for (final key in keys) {
        final (author, year, title) = items[key]!;
        response.write(
          '<div class="csl-entry">$author, A. ($year). <i>$title</i>.</div>',
        );
      }
      response.write('</div>');
    } else {
      response.write(
        jsonEncode([
          for (final key in keys)
            if (items[key] case final item?)
              {
                'key': key,
                'library': {'type': 'user', 'id': 0},
                'citation': '<span>(${item.$1}, ${item.$2})</span>',
                'csljson': {
                  'id': 'http://zotero.org/users/local/AbCd1234/items/$key',
                  'type': 'book',
                  'title': item.$3,
                  'author': [
                    {'family': item.$1, 'given': 'A.'},
                  ],
                  'issued': {
                    'date-parts': [
                      [item.$2],
                    ],
                  },
                },
              },
        ]),
      );
    }
    response.close();
  });
  return server;
}

void main() {
  late Directory directory;
  late HttpServer server;
  final requests = <Uri>[];
  setUp(() async {
    directory = Directory.systemTemp.createTempSync('doc-zotero-');
    server = await _fakeZotero(requests);
  });
  tearDown(() async {
    await server.close(force: true);
    directory.deleteSync(recursive: true);
  });

  test('lookup renders citations and the bibliography', () async {
    final source = ZoteroSource.parse('local:${server.port}');
    final result = (await docZoteroLookup(source, [
      'abcd2345',
      'WXYZ6789',
    ], style: 'chicago-author-date')).result;
    final citation = result['citation']! as Map;
    expect(citation['text'], '(Smith, 2020; Jones, 2019)');
    expect(
      (citation['items']! as List).first,
      containsPair('uris', [
        'http://zotero.org/users/local/AbCd1234/items/ABCD2345',
      ]),
    );
    expect(
      result['bibliography'],
      'Smith, A. (2020). A first book.\nJones, A. (2019). Another paper.',
    );
    expect(requests.first.queryParameters['style'], 'chicago-author-date');

    final one = (await docZoteroLookup(source, [
      'ABCD2345',
    ], locator: 'p. 4')).result;
    expect((one['citation']! as Map)['text'], '(Smith, 2020, p. 4)');

    await expectLater(
      () => docZoteroLookup(source, ['NOTAKEY!']),
      throwsA(isA<DocException>()),
    );
    await expectLater(
      () => docZoteroLookup(source, ['ZZZZ9999']),
      throwsA(
        isA<DocException>().having(
          (e) => e.code,
          'code',
          DocErrorCode.notFound,
        ),
      ),
    );
    await server.close(force: true);
    await expectLater(
      () => docZoteroLookup(source, ['ABCD2345']),
      throwsA(
        isA<DocException>().having(
          (e) => e.code,
          'code',
          DocErrorCode.unavailable,
        ),
      ),
    );
  });

  test('cite inserts a citation and the bibliography', () async {
    final path = '${directory.path}/paper.docx';
    File(path).writeAsBytesSync(
      WordSerializer().writeBytes(
        WmlDocument.empty(text: 'Prior work exists.'),
      ),
    );
    final source = ZoteroSource.parse('local:${server.port}');
    final first = '${directory.path}/first.docx';
    await docCite(
      path,
      output: first,
      source: source,
      keys: ['ABCD2345'],
      paragraph: 0,
      offset: 17,
      bibliography: true,
    );
    final second = '${directory.path}/second.docx';
    await docCite(
      first,
      output: second,
      source: source,
      keys: ['WXYZ6789'],
      paragraph: 0,
      bibliography: true,
    );
    final inspected = OfficeOperationCatalog.inspect(
      OfficeOperationCatalog.open(
        File(second).readAsBytesSync(),
        OfficeMacroFormat.docx,
      ),
    );
    expect(inspected['citations'], hasLength(2));
    expect(inspected['bibliographies'], hasLength(1));
    final texts = [
      for (final p
          in WordDeserializer()
              .readBytes(File(second).readAsBytesSync())
              .paragraphs)
        p.text,
    ].join('\n');
    expect(texts, startsWith('Prior work exists'));
    expect(texts, contains('(Smith, 2020)'));
    expect(texts, contains('(Jones, 2019)'));
    expect(
      texts.indexOf('(Smith, 2020)'),
      lessThan(texts.indexOf('(Jones, 2019)')),
    );
    expect(texts, contains('Jones, A. (2019)'));
    expect(texts, contains('Smith, A. (2020)'));
  });

  test('cite works on ODT and the citation stays a Zotero field', () async {
    final path = '${directory.path}/paper.odt';
    File(path).writeAsBytesSync(
      OdtDocumentWriter.writeBytes(WmlDocument.empty(text: 'See this.')),
    );
    final out = '${directory.path}/cited.odt';
    final result = await docCite(
      path,
      output: out,
      source: ZoteroSource.parse('local:${server.port}'),
      keys: ['ABCD2345'],
      paragraph: 0,
      offset: 8,
      bibliography: true,
    );
    expect(result.warnings.map((w) => w.code), contains('converted'));
    final reread = await OdtDocumentReader.readBytes(
      File(out).readAsBytesSync(),
    );
    expect(
      WordZotero.fields(reread).map((f) => f.kind),
      containsAll([ZoteroFieldKind.citation, ZoteroFieldKind.bibliography]),
    );
    final inspected = (await docInspect(out)).result['document']! as Map;
    expect(inspected['citations'], hasLength(1));
  });
}

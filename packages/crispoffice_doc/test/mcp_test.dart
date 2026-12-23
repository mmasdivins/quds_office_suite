import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  late Directory root;
  late Directory outside;

  setUp(() {
    root = Directory.systemTemp.createTempSync('doc-mcp-root-');
    outside = Directory.systemTemp.createTempSync('doc-mcp-out-');
    File('${root.path}/report.docx').writeAsBytesSync(sampleDocx());
    File('${root.path}/book.xlsx').writeAsBytesSync(sampleXlsx());
    File('${outside.path}/secret.docx').writeAsBytesSync(sampleDocx());
  });
  tearDown(() {
    root.deleteSync(recursive: true);
    outside.deleteSync(recursive: true);
  });

  Future<Map<String, Object?>> call(
    DocMcpServer server,
    String name,
    Map<String, Object?> arguments,
  ) => server.callTool(name, arguments);

  Map<String, Object?> error(Map<String, Object?> response) {
    expect(response['isError'], isTrue);
    return (response['structuredContent']! as Map)['error']!
        as Map<String, Object?>;
  }

  test(
    'read-only by default: write tools are not listed or callable',
    () async {
      final server = DocMcpServer(root: root.path);
      final names = [
        for (final tool in server.listTools()['tools']! as List<Object?>)
          (tool! as Map)['name'],
      ];
      expect(
        names,
        containsAll([
          'office_info',
          'office_version',
          'office_pdf_page',
          'office_extract',
          'office_inspect',
          'office_operations',
          'office_validate',
        ]),
      );
      expect(names, isNot(contains('office_apply')));
      expect(names, isNot(contains('office_convert')));
      expect(names, isNot(contains('office_cite')));
      final denied = await call(server, 'office_convert', {
        'path': 'report.docx',
        'output': 'report.pdf',
      });
      expect(error(denied)['code'], 'permission_denied');
      expect(File('${root.path}/report.pdf').existsSync(), isFalse);

      final writing = DocMcpServer(root: root.path, write: true);
      final all = [
        for (final tool in writing.listTools()['tools']! as List<Object?>)
          tool! as Map,
      ];
      final apply = all.firstWhere((t) => t['name'] == 'office_apply');
      expect(apply['annotations'], containsPair('readOnlyHint', false));
      expect(apply['annotations'], containsPair('destructiveHint', false));
    },
  );

  test('compile-only tool works without any document access', () async {
    final server = DocMcpServer(root: root.path);
    final result = await call(server, 'office_macro_compile', {
      'source': {
        'language': 'vba-excel',
        'format': 'xlsx',
        'source':
            'Sub Main()\n'
            'ThisWorkbook.Worksheets("Summary").Range("A1").Value2 = "Amount"\n'
            'End Sub\n',
      },
    });
    expect(result['isError'], isFalse);
    final compiled = result['structuredContent']! as Map;
    expect(compiled['steps'], 1);
    final plan = compiled['macro']! as Map;
    expect(plan['format'], 'xlsx');
    final step = (plan['steps']! as List).single as Map;
    expect(step['tool'], 'xlsx.cellValue');
    expect((step['arguments']! as Map)['value'], 'Amount');
    expect(root.listSync(), hasLength(2));
  });

  test('MCP overwrite is a separate host permission', () async {
    final args = {
      'output': 'book.xlsx',
      'rows': 'Replacement\n',
      'force': true,
    };
    final existing = File('${root.path}/book.xlsx');
    final before = existing.readAsBytesSync();
    final createOnly = DocMcpServer(root: root.path, write: true);
    final denied = await call(createOnly, 'office_create', args);
    expect(error(denied)['code'], 'permission_denied');
    expect(existing.readAsBytesSync(), before);
    final tool = (createOnly.listTools()['tools']! as List<Object?>)
        .cast<Map<String, Object?>>()
        .firstWhere((entry) => entry['name'] == 'office_create');
    expect(
      (tool['inputSchema'] as Map)['properties'],
      isNot(contains('force')),
    );
    final overwrite = DocMcpServer(
      root: root.path,
      write: true,
      allowOverwrite: true,
    );
    final saved = await call(overwrite, 'office_create', args);
    expect(saved['isError'], isFalse);
    expect(existing.readAsBytesSync(), isNot(before));
  });

  test('split workspace runs VBA in the output directory only', () async {
    Directory('${root.path}/inputs').createSync();
    Directory('${root.path}/outputs').createSync();
    final input = File('${root.path}/inputs/book.xlsx');
    input.writeAsBytesSync(sampleXlsx());
    final original = input.readAsBytesSync();
    final server = DocMcpServer(
      root: root.path,
      splitWorkspace: true,
      write: true,
    );
    final names = [
      for (final tool in server.listTools()['tools']! as List<Object?>)
        (tool! as Map)['name'],
    ];
    expect(names, isNot(contains('office_zotero')));
    expect(names, isNot(contains('office_cite')));
    final args = {
      'path': 'inputs/book.xlsx',
      'source': 'Sub Main()\nWorksheets(1).Range("A1").Value2 = 42\nEnd Sub',
    };
    final denied = await call(server, 'office_vba', {
      ...args,
      'output': 'inputs/modified.xlsx',
    });
    expect(error(denied)['code'], 'path_outside_root');
    final stale = await call(server, 'office_vba', {
      ...args,
      'output': 'outputs/modified.xlsx',
      'expectRevision': 'stale',
    });
    expect(error(stale)['code'], 'revision_mismatch');
    final applied = await call(server, 'office_vba', {
      ...args,
      'output': 'outputs/modified.xlsx',
    });
    expect(applied['isError'], isFalse);
    expect(input.readAsBytesSync(), original);
    final read = await call(server, 'office_info', {
      'path': 'outputs/modified.xlsx',
    });
    expect(read['isError'], isFalse);
    final unmounted = await call(server, 'office_info', {'path': 'book.xlsx'});
    expect(error(unmounted)['code'], 'path_outside_root');
  });

  test('Zotero network tools require an explicit host grant', () {
    final server = DocMcpServer(
      root: root.path,
      allowNetwork: true,
      write: true,
    );
    final names = [
      for (final tool in server.listTools()['tools']! as List<Object?>)
        (tool! as Map)['name'],
    ];
    expect(names, containsAll(['office_zotero', 'office_cite']));
  });

  test(
    'PDF page extraction returns matching CLI core and MCP results',
    () async {
      final path = '${root.path}/report.pdf';
      await docConvert('${root.path}/report.docx', output: path);
      final core = await docPdfPage(path, page: 1, maxChars: 10);
      final server = DocMcpServer(root: root.path);
      final reply = await call(server, 'office_pdf_page', {
        'path': 'report.pdf',
        'page': 1,
        'maxChars': 10,
      });
      expect(reply['structuredContent'], core.result);
      expect(core.result['page'], 1);
      expect(core.result['truncated'], isTrue);
      expect((core.result['text']! as String).length, lessThanOrEqualTo(10));
      final missing = await call(server, 'office_pdf_page', {
        'path': 'report.pdf',
        'page': 999,
      });
      expect(error(missing)['code'], 'invalid_argument');
    },
  );

  test('paths outside the root are refused', () async {
    final server = DocMcpServer(root: root.path, write: true);
    for (final path in [
      '../${outside.uri.pathSegments.where((s) => s.isNotEmpty).last}/secret.docx',
      '${outside.path}/secret.docx',
      'sub/../../secret.docx',
      r'C:\Windows\win.ini',
      '/etc/passwd',
    ]) {
      final response = await call(server, 'office_info', {'path': path});
      expect(error(response)['code'], 'path_outside_root', reason: path);
    }
    final output = await call(server, 'office_convert', {
      'path': 'report.docx',
      'output': '../escape.pdf',
    });
    expect(error(output)['code'], 'path_outside_root');
  });

  test('a symbolic link out of the root is refused', () async {
    final link = Link('${root.path}/linked.docx');
    try {
      link.createSync('${outside.path}/secret.docx');
    } on FileSystemException {
      markTestSkipped('This system does not allow symbolic links here.');
      return;
    }
    final server = DocMcpServer(root: root.path);
    final response = await call(server, 'office_info', {'path': 'linked.docx'});
    expect(error(response)['code'], 'path_outside_root');
  });

  test('structuredContent equals the command result', () async {
    final server = DocMcpServer(root: root.path, write: true);
    final report = '${root.path}/report.docx';
    final book = '${root.path}/book.xlsx';
    Future<void> same(
      String tool,
      Map<String, Object?> arguments,
      Future<DocOutcome> direct,
    ) async {
      final response = await call(server, tool, arguments);
      expect(response['isError'], isFalse, reason: jsonEncode(response));
      expect(
        jsonEncode(response['structuredContent']),
        jsonEncode((await direct).result),
        reason: tool,
      );
    }

    await same('office_info', {'path': 'report.docx'}, docInfo(report));
    await same('office_extract', {'path': 'report.docx'}, docExtract(report));
    await same(
      'office_extract',
      {
        'path': 'book.xlsx',
        'as': 'json',
        'sheets': ['Sales'],
        'range': 'A1:B2',
      },
      docExtract(
        book,
        options: const ExtractOptions(
          format: 'json',
          sheets: ['Sales'],
          range: 'A1:B2',
        ),
      ),
    );
    await same('office_inspect', {'path': 'book.xlsx'}, docInspect(book));
    await same('office_operations', {
      'format': 'xlsx',
    }, Future.value(docOperations(format: 'xlsx')));
    final plan = {
      'version': 1,
      'name': 'rename',
      'format': 'docx',
      'steps': [
        {
          'tool': 'docx.replaceText',
          'arguments': {'paragraph': 0, 'text': 'New title'},
        },
      ],
    };
    await same('office_validate', {
      'path': 'report.docx',
      'plan': plan,
    }, docValidate(report, plan: jsonEncode(plan)));
    final applied = await call(server, 'office_apply', {
      'path': 'report.docx',
      'output': 'edited.docx',
      'plan': plan,
    });
    final result = applied['structuredContent']! as Map;
    expect(result['output'], 'edited.docx');
    expect(File('${root.path}/edited.docx').existsSync(), isTrue);
  });

  test('errors carry the same error object', () async {
    final server = DocMcpServer(root: root.path);
    final response = await call(server, 'office_info', {
      'path': 'missing.docx',
    });
    expect(error(response)['code'], 'not_found');
    final bad = await call(server, 'office_extract', {
      'path': 'report.docx',
      'as': 7,
    });
    expect(error(bad)['code'], 'usage');
  });

  test('stdio: initialize, list and call', () async {
    final server = DocMcpServer(root: root.path);
    final input = StreamController<List<int>>();
    final directory = Directory.systemTemp.createTempSync('doc-mcp-io-');
    final file = File('${directory.path}/out.jsonl');
    final sink = file.openWrite();
    final done = serveDocMcp(server, input: input.stream, output: sink);
    void send(Map<String, Object?> message) =>
        input.add(utf8.encode('${jsonEncode(message)}\n'));
    send({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': {
        'protocolVersion': '2025-11-25',
        'capabilities': <String, Object?>{},
        'clientInfo': {'name': 'test', 'version': '1'},
      },
    });
    send({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
    send({'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'});
    send({
      'jsonrpc': '2.0',
      'id': 3,
      'method': 'tools/call',
      'params': {
        'name': 'office_extract',
        'arguments': {'path': 'report.docx', 'as': 'text'},
      },
    });
    input.add(utf8.encode('not json\n'));
    await input.close();
    await done;
    await sink.close();
    final responses = [
      for (final line in file.readAsLinesSync()) jsonDecode(line) as Map,
    ];
    directory.deleteSync(recursive: true);
    expect(responses, hasLength(4));
    expect((responses[0]['result'] as Map)['protocolVersion'], '2025-11-25');
    expect(((responses[1]['result'] as Map)['tools'] as List), isNotEmpty);
    final called = responses[2]['result'] as Map;
    expect(called['isError'], isFalse);
    expect(
      (called['structuredContent'] as Map)['text'],
      contains('Annual report'),
    );
    expect((responses[3]['error'] as Map)['code'], -32700);
  });
}

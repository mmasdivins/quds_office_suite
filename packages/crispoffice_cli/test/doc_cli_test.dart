import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_cli/crispoffice_cli.dart';
import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

void main() {
  late Directory directory;
  late StringBuffer out;
  late StringBuffer errors;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('doc-cli-');
    out = StringBuffer();
    errors = StringBuffer();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Future<int> run(List<String> arguments) =>
      runCrispOffice(arguments, output: out, errors: errors);

  /// The single JSON object on stdout.
  Map<String, Object?> envelope() {
    final lines = out.toString().trim().split('\n');
    expect(lines, hasLength(1), reason: 'stdout carries exactly one object');
    return jsonDecode(lines.single) as Map<String, Object?>;
  }

  String docx() {
    final path = '${directory.path}/memo.docx';
    File(path).writeAsBytesSync(
      (DocxDocumentBuilder()
            ..heading('Memo')
            ..paragraph('Body text.'))
          .build(),
    );
    return path;
  }

  test(
    'Zotero library inspection, offline CSL and create-only subset',
    () async {
      final path = '${directory.path}/source.zip';
      final output = '${directory.path}/subset.zip';
      final writer = ZipWriter()
        ..addFile(
          'manifest.json',
          utf8.encode(
            jsonEncode({
              'format': 'CrispZotLib/1',
              'collections': <Object>[],
              'records': [
                {
                  'key': 'BBBBBBBB',
                  'itemType': 'book',
                  'title': 'Sources',
                  'collections': <String>[],
                },
              ],
              'attachments': <Object>[],
              'unresolved': <Object>[],
              'sha256': <String, String>{},
            }),
          ),
          store: true,
        );
      File(path).writeAsBytesSync(writer.close());
      final args = ['doc', 'zotero-library', path, '--item', 'bbbbbbbb'];
      expect(await run([...args, '--csl']), 0, reason: errors.toString());
      expect(jsonDecode(out.toString()), [
        {'id': 'crispzot-BBBBBBBB', 'title': 'Sources', 'type': 'book'},
      ]);
      out.clear();
      expect(await run(['--json', ...args, '--output', output]), 0);
      expect(envelope()['ok'], isTrue);
      expect(
        PortableZoteroLibrary.open(
          File(output).readAsBytesSync(),
        ).citations().single['title'],
        'Sources',
      );
      expect(await run([...args, '--output', output]), 73);
    },
  );

  test('version', () async {
    expect(await run(['--json', 'doc', 'version']), 0);
    final json = envelope();
    expect(json['ok'], isTrue);
    expect(json['contract'], 'crispoffice-doc/1');
    expect(json['command'], 'version');
    expect((json['result']! as Map)['contract'], 'crispoffice-doc/1');
  });

  test('info and extract as JSON', () async {
    final path = docx();
    expect(await run(['--json', 'doc', 'info', path]), 0);
    expect((envelope()['result']! as Map)['kind'], 'docx');
    out.clear();
    expect(await run(['--json', 'doc', 'extract', path, '--as', 'text']), 0);
    final json = envelope();
    expect(json['command'], 'extract');
    expect((json['result']! as Map)['text'], 'Memo\nBody text.');
    expect(json['warnings'], isEmpty);
  });

  test('extract for people prints the markdown', () async {
    expect(await run(['doc', 'extract', docx()]), 0);
    expect(out.toString(), '# Memo\n\nBody text.\n');
  });

  test('pdf-page returns one bounded, page-addressed result', () async {
    final pdf = '${directory.path}/memo.pdf';
    expect(await run(['--json', 'doc', 'convert', docx(), '-o', pdf]), 0);
    out.clear();
    expect(await run(['--json', 'doc', 'pdf-page', pdf, '--page', '1']), 0);
    final result = envelope()['result']! as Map;
    expect(result['page'], 1);
    expect(result['text'], contains('Body text.'));
    out.clear();
    expect(await run(['--json', 'doc', 'pdf-page', pdf, '--page', '2']), 64);
    expect((envelope()['error']! as Map)['code'], 'invalid_argument');
  });

  test(
    'compile-macro prints a plan without an input or output document',
    () async {
      final source = File('${directory.path}/plan.json')
        ..writeAsStringSync(
          '{"version":1,"name":"Example","format":"docx","steps":[]}',
        );
      expect(
        await run([
          '--json',
          'doc',
          'compile-macro',
          '--format',
          'docx',
          '--source',
          source.path,
        ]),
        0,
      );
      final result = envelope()['result']! as Map;
      expect((result['macro']! as Map)['name'], 'Example');
      expect(directory.listSync(), hasLength(1));
    },
  );

  test('validate and apply bind caller-provided macro parameters', () async {
    final path = docx();
    final plan = File('${directory.path}/plan.json')
      ..writeAsStringSync(
        jsonEncode({
          'version': 1,
          'name': 'Parameterized',
          'format': 'docx',
          'parameters': {
            'text': {'type': 'string'},
          },
          'steps': [
            {
              'tool': 'docx.replaceText',
              'arguments': {
                'paragraph': 1,
                'text': {r'$parameter': 'text'},
              },
            },
          ],
        }),
      );
    final bindings = File('${directory.path}/bindings.json')
      ..writeAsStringSync('{"text":"Bound in the CLI"}');
    final options = ['--plan', plan.path, '--parameters', bindings.path];
    expect(await run(['--json', 'doc', 'validate', path, ...options]), 0);
    out.clear();
    final output = '${directory.path}/changed.docx';
    expect(
      await run(['--json', 'doc', 'apply', path, '-o', output, ...options]),
      0,
    );
    out.clear();
    expect(await run(['doc', 'extract', output]), 0);
    expect(out.toString(), contains('Bound in the CLI'));
  });

  test(
    'origin command distinguishes an absent record without authorship claims',
    () async {
      final path = docx();
      expect(await run(['--json', 'doc', 'origin', path]), 0);
      final json = envelope();
      expect(json['command'], 'origin');
      final result = json['result']! as Map;
      expect(result['status'], 'absent');
      expect(result['authenticated'], isFalse);
      expect(result['text'], contains('does not establish human authorship'));
      out.clear();
      expect(await run(['doc', 'origin', path]), 0);
      expect(out.toString(), contains('AI-origin status: absent'));
    },
  );

  test(
    'origin command verifies a portable bundle with optional records',
    () async {
      const text = 'A model response';
      final origin = OfficeAiOrigin.create(
        text: text,
        providerId: 'custom',
        endpointOrigin: 'https://model.example.test',
        requestedModel: 'test-model',
        task: 'draft',
        recordedAtUtc: DateTime.utc(2026, 12, 16),
      );
      final file = File('${directory.path}/response.json')
        ..writeAsStringSync(
          OfficeAiOriginBundle.create(
            text: text,
            origin: origin,
          ).toJsonString(),
        );
      expect(await run(['--json', 'doc', 'origin', file.path, '--records']), 0);
      final result = envelope()['result']! as Map;
      expect(result['status'], 'matching');
      expect(result['records'], origin.toJson());
      expect(result['authenticated'], isFalse);
      expect(jsonEncode(result), isNot(contains(text)));
    },
  );

  test('a failure is one JSON object with the contract exit code', () async {
    expect(
      await run(['--json', 'doc', 'info', '${directory.path}/no.docx']),
      66,
    );
    final json = envelope();
    expect(json['ok'], isFalse);
    expect(json['command'], 'info');
    expect((json['error']! as Map)['code'], 'not_found');
  });

  test('an unsupported file exits 65', () async {
    final path = '${directory.path}/notes.txt';
    File(path).writeAsStringSync('plain');
    expect(await run(['--json', 'doc', 'extract', path]), 65);
    expect((envelope()['error']! as Map)['code'], 'unsupported_format');
    out.clear();
    expect(await run(['doc', 'extract', path]), 65);
    expect(out.toString(), isEmpty);
    expect(errors.toString(), contains('not a supported'));
  });

  test('usage errors are envelopes too', () async {
    expect(await run(['--json', 'doc', 'extract', docx(), '--as', 'html']), 64);
    final json = envelope();
    expect(json['ok'], isFalse);
    expect(json['command'], 'extract');
    expect((json['error']! as Map)['code'], 'usage');
    out.clear();
    expect(await run(['--json', 'doc', 'info']), 64);
    expect((envelope()['error']! as Map)['code'], 'usage');
    out.clear();
    expect(
      await run(['--json', 'doc', 'extract', docx(), '--slides', 'x']),
      64,
    );
    expect((envelope()['error']! as Map)['code'], 'usage');
  });

  test('limits can only be lowered', () async {
    final path = docx();
    expect(await run(['--json', 'doc', 'info', path, '--max-bytes', '10']), 75);
    expect((envelope()['error']! as Map)['code'], 'too_large');
    out.clear();
    expect(
      await run(['--json', 'doc', 'info', path, '--max-bytes', '999999999999']),
      64,
    );
  });

  test('apply reads the plan from stdin and writes a new file', () async {
    final path = docx();
    final output = '${directory.path}/out.docx';
    final plan = jsonEncode({
      'version': 1,
      'name': 'retitle',
      'format': 'docx',
      'steps': [
        {
          'tool': 'docx.replaceText',
          'arguments': {'paragraph': 0, 'text': 'Notice'},
        },
      ],
    });
    final code = await runCrispOffice(
      ['--json', 'doc', 'apply', path, '-o', output, '--plan', '-'],
      output: out,
      errors: errors,
      readStdin: () async => plan,
    );
    expect(code, 0, reason: out.toString());
    final result = envelope()['result']! as Map;
    expect(result['output'], output);
    expect(result['steps'], 1);
    out.clear();
    expect(await run(['doc', 'extract', output, '--as', 'text']), 0);
    expect(out.toString(), 'Notice\nBody text.\n');
  });

  test('create from markdown on stdin, and operations', () async {
    final output = '${directory.path}/new.docx';
    final code = await runCrispOffice(
      ['--json', 'doc', 'create', '-o', output, '--from-markdown', '-'],
      output: out,
      errors: errors,
      readStdin: () async => '# Hello\n\n- one\n- two\n',
    );
    expect(code, 0, reason: out.toString());
    out.clear();
    expect(await run(['doc', 'extract', output]), 0);
    expect(out.toString(), '# Hello\n\n- one\n- two\n');
    out.clear();
    expect(await run(['--json', 'doc', 'operations', '--names-only']), 0);
    final names = envelope()['result']! as Map;
    expect(names['xlsx'], contains('cellValue'));
    out.clear();
    expect(
      await run([
        '--json',
        'doc',
        'create',
        '-o',
        output,
        '--from-rows',
        'x.csv',
        '--from-outline',
        'y.json',
      ]),
      64,
    );
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

String plan(String format, List<Map<String, Object?>> steps) => jsonEncode({
  'version': 1,
  'name': 'test',
  'format': format,
  'steps': steps,
});

void main() {
  late Directory directory;

  setUp(() => directory = Directory.systemTemp.createTempSync('doc-edit-'));
  tearDown(() => directory.deleteSync(recursive: true));

  String write(String name, List<int> bytes) {
    final file = File('${directory.path}/$name')..writeAsBytesSync(bytes);
    return file.path;
  }

  String digest(String path) =>
      sha256.convert(File(path).readAsBytesSync()).toString();

  Future<DocException> failure(Future<Object?> future) async {
    try {
      await future;
    } on DocException catch (error) {
      return error;
    }
    fail('Expected a DocException');
  }

  final rename = plan('docx', [
    {
      'tool': 'docx.replaceText',
      'arguments': {'paragraph': 0, 'text': 'Quarterly report'},
    },
  ]);

  group('inspect', () {
    test('returns the revision and a bounded structure', () async {
      final path = write('report.docx', sampleDocx());
      final result = (await docInspect(path)).result;
      expect(result['kind'], 'docx');
      expect(result['format'], 'docx');
      expect(result['revision'], 'sha256:${digest(path)}');
      expect(result['document'], isA<Map<String, Object?>>());
      expect(result['truncated'], isFalse);
      final small = (await docInspect(path, maxItems: 1)).result;
      expect(small['truncated'], isTrue);
    });

    test('legacy files must be converted first', () async {
      final path = repoFixture('$legacyDocs/footnote.doc');
      final error = await failure(docInspect(path));
      expect(error.code, DocErrorCode.unsupportedFormat);
      expect(error.message, contains('Convert it first'));
    });
  });

  group('validate', () {
    test('a good plan is valid and nothing is written', () async {
      final path = write('report.docx', sampleDocx());
      final before = digest(path);
      final result = (await docValidate(path, plan: rename)).result;
      expect(result['valid'], isTrue);
      expect(result['steps'], 1);
      expect(digest(path), before);
      expect(directory.listSync(), hasLength(1));
    });

    test('a bad step names its index', () async {
      final path = write('report.docx', sampleDocx());
      final bad = plan('docx', [
        {
          'tool': 'docx.replaceText',
          'arguments': {'paragraph': 0, 'text': 'ok'},
        },
        {
          'tool': 'docx.replaceText',
          'arguments': {'paragraph': 9999, 'text': 'x'},
        },
      ]);
      final error = await failure(docValidate(path, plan: bad));
      expect(error.code, DocErrorCode.operationInvalid);
      expect(error.exitCode, 67);
      expect(error.step, 1);
    });

    test(
      'wrong format, unknown tool, broken JSON and too many steps',
      () async {
        final path = write('report.docx', sampleDocx());
        final sheet = plan('xlsx', []);
        expect(
          (await failure(docValidate(path, plan: sheet))).code,
          DocErrorCode.operationInvalid,
        );
        final unknown = plan('docx', [
          {'tool': 'docx.explode', 'arguments': <String, Object?>{}},
        ]);
        expect(
          (await failure(docValidate(path, plan: unknown))).code,
          DocErrorCode.operationInvalid,
        );
        expect(
          (await failure(docValidate(path, plan: '{not json'))).code,
          DocErrorCode.operationInvalid,
        );
        final many = plan('docx', [
          for (var i = 0; i < 3; i++)
            {
              'tool': 'docx.replaceText',
              'arguments': {'paragraph': 0, 'text': 'x'},
            },
        ]);
        final error = await failure(
          docValidate(path, plan: many, limits: DocLimits.lowered(maxSteps: 2)),
        );
        expect(error.code, DocErrorCode.tooManySteps);
        expect(error.exitCode, 75);
      },
    );
  });

  group('apply', () {
    test('writes a new file and leaves the input alone', () async {
      final path = write('report.docx', sampleDocx());
      final before = digest(path);
      final revision = (await docInspect(path)).result['revision'];
      final output = '${directory.path}/out.docx';
      final result = (await docApply(
        path,
        output: output,
        plan: rename,
        expectRevision: revision! as String,
      )).result;
      expect(result['output'], output);
      expect(result['steps'], 1);
      expect(result['revisionBefore'], revision);
      expect(result['revisionAfter'], 'sha256:${digest(output)}');
      expect(digest(path), before);
      final text = (await docExtract(output)).result['text']! as String;
      expect(text, startsWith('# Quarterly report'));
      // No temporary files are left behind.
      expect(directory.listSync().map((e) => e.uri.pathSegments.last).toSet(), {
        'report.docx',
        'out.docx',
      });
    });

    test('a sheet edit shows up in inspect', () async {
      final path = write('book.xlsx', sampleXlsx());
      final output = '${directory.path}/book2.xlsx';
      await docApply(
        path,
        output: output,
        plan: plan('xlsx', [
          {
            'tool': 'xlsx.cellValue',
            'arguments': {'sheet': 0, 'cell': 'A1', 'value': 'Area'},
          },
        ]),
      );
      final text = (await docExtract(output)).result['text']! as String;
      expect(text, contains('| Area | Q1 | Q2 |'));
      expect(jsonEncode((await docInspect(output)).result), contains('Area'));
    });

    test(
      'refuses a stale revision, an existing output and the input',
      () async {
        final path = write('report.docx', sampleDocx());
        final output = '${directory.path}/out.docx';
        final stale = await failure(
          docApply(
            path,
            output: output,
            plan: rename,
            expectRevision: 'sha256:0',
          ),
        );
        expect(stale.code, DocErrorCode.revisionMismatch);
        expect(stale.exitCode, 67);
        expect(File(output).existsSync(), isFalse);

        File(output).writeAsStringSync('keep me');
        final exists = await failure(
          docApply(path, output: output, plan: rename),
        );
        expect(exists.code, DocErrorCode.outputExists);
        expect(exists.exitCode, 73);
        expect(File(output).readAsStringSync(), 'keep me');
        await docApply(path, output: output, plan: rename, force: true);
        expect(File(output).lengthSync(), greaterThan(100));

        final same = await failure(docApply(path, output: path, plan: rename));
        expect(same.code, DocErrorCode.outputIsInput);
        final extension = await failure(
          docApply(path, output: '${directory.path}/x.pdf', plan: rename),
        );
        expect(extension.code, DocErrorCode.outputExtension);
      },
    );

    test('a failing step writes nothing', () async {
      final path = write('report.docx', sampleDocx());
      final output = '${directory.path}/out.docx';
      final bad = plan('docx', [
        {
          'tool': 'docx.replaceText',
          'arguments': {'paragraph': 0, 'text': 'changed'},
        },
        {
          'tool': 'docx.replaceText',
          'arguments': {'paragraph': 9999, 'text': 'x'},
        },
      ]);
      final error = await failure(docApply(path, output: output, plan: bad));
      expect(error.step, 1);
      expect(File(output).existsSync(), isFalse);
    });
  });

  group('convert', () {
    test('doc to docx', () async {
      final path = repoFixture('$legacyDocs/lists-margins.doc');
      final output = '${directory.path}/lists.docx';
      final result = (await docConvert(path, output: output)).result;
      expect(result['from'], 'doc');
      expect(result['to'], 'docx');
      expect(result['limitations'], isA<List<Object?>>());
      expect((await docInfo(output)).result['kind'], 'docx');
      final before = (await docExtract(
        path,
        options: const ExtractOptions(format: 'text'),
      )).result['text'];
      final after = (await docExtract(
        output,
        options: const ExtractOptions(format: 'text'),
      )).result['text'];
      expect(after, before);
    });

    test('rtf to docx and docx to odt', () async {
      final rtf = write(
        'note.rtf',
        latin1.encode(r'{\rtf1\ansi Hello {\b bold} world\par}'),
      );
      final docx = '${directory.path}/note.docx';
      await docConvert(rtf, output: docx);
      final text = (await docExtract(
        docx,
        options: const ExtractOptions(format: 'text'),
      )).result['text'];
      expect(text, contains('Hello bold world'));
      final odt = '${directory.path}/note.odt';
      await docConvert(docx, output: odt);
      expect((await docInfo(odt)).result['kind'], 'odt');
    });

    test('docx to pdf', () async {
      final path = write('report.docx', sampleDocx());
      final output = '${directory.path}/report.pdf';
      final outcome = await docConvert(path, output: output);
      expect(outcome.result['to'], 'pdf');
      final info = (await docInfo(output)).result;
      expect(info['kind'], 'pdf');
      expect((info['counts']! as Map)['pages'], greaterThanOrEqualTo(1));
      final text = (await docExtract(output)).result['text']! as String;
      expect(text, contains('Annual report'));
    });

    test('xlsx to csv', () async {
      final path = write('book.xlsx', sampleXlsx());
      final output = '${directory.path}/book.csv';
      final result = (await docConvert(path, output: output)).result;
      expect(result['limitations'], ['firstSheetOnly']);
      expect(
        File(output).readAsStringSync(),
        'Region,Q1,Q2\r\nNorth,10,12\r\nSouth,7,9\r\n',
      );
      expect(
        csvOf([
          ['a,b', 'say "hi"', ' x'],
        ]),
        '"a,b","say ""hi"""," x"\r\n',
      );
    });

    test('unsupported pairs are refused', () async {
      final path = write('book.xlsx', sampleXlsx());
      final error = await failure(
        docConvert(path, output: '${directory.path}/book.docx'),
      );
      expect(error.code, DocErrorCode.unsupportedConversion);
      expect((error.detail!['supported']! as List), contains('csv'));
    });
  });
}

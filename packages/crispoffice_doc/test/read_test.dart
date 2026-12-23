import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  late Directory directory;

  setUp(() => directory = Directory.systemTemp.createTempSync('doc-read-'));
  tearDown(() => directory.deleteSync(recursive: true));

  String write(String name, List<int> bytes) {
    final file = File('${directory.path}/$name')..writeAsBytesSync(bytes);
    return file.path;
  }

  Future<DocException> failure(Future<Object?> future) async {
    try {
      await future;
    } on DocException catch (error) {
      return error;
    }
    fail('Expected a DocException');
  }

  String digest(String path) =>
      sha256.convert(File(path).readAsBytesSync()).toString();

  test('version reports the contract', () {
    final result = docVersion().result;
    expect(result['contract'], 'crispoffice-doc/1');
    expect(result['engineVersion'], isNotEmpty);
    expect(result.containsKey('gitHash'), isTrue);
  });

  test('error codes map to the documented exit codes', () {
    expect(DocErrorCode.usage.exitCode, 64);
    expect(DocErrorCode.unsupportedFormat.exitCode, 65);
    expect(DocErrorCode.corrupt.exitCode, 65);
    expect(DocErrorCode.encrypted.exitCode, 65);
    expect(DocErrorCode.notFound.exitCode, 66);
    expect(DocErrorCode.operationInvalid.exitCode, 67);
    expect(DocErrorCode.revisionMismatch.exitCode, 67);
    expect(DocErrorCode.outputExists.exitCode, 73);
    expect(DocErrorCode.tooLarge.exitCode, 75);
    expect(DocErrorCode.timeout.exitCode, 75);
    expect(DocErrorCode.internal.exitCode, 70);
    expect(DocErrorCode.unsupportedFormat.code, 'unsupported_format');
    expect(
      DocErrorCode.parse('revision_mismatch'),
      DocErrorCode.revisionMismatch,
    );
  });

  group('docx', () {
    test('info counts the structure', () async {
      final path = write('report.docx', sampleDocx());
      final result = (await docInfo(path)).result;
      expect(result['kind'], 'docx');
      expect(result['detectedBy'], 'content');
      expect(result['encrypted'], isFalse);
      expect(result['hasEmbeddedMacros'], isFalse);
      expect(result['legacy'], isFalse);
      final counts = result['counts']! as Map<String, Object?>;
      expect(counts['tables'], 1);
      expect(counts['sections'], 1);
      expect(counts['paragraphs'] as int, greaterThanOrEqualTo(8));
      expect(counts.containsKey('pages'), isFalse);
    });

    test(
      'markdown keeps headings, emphasis, lists, tables and links',
      () async {
        final path = write('report.docx', sampleDocx());
        final before = digest(path);
        final result = (await docExtract(path)).result;
        final text = result['text']! as String;
        expect(text, contains('# Annual report'));
        expect(text, contains('## Details'));
        expect(text, contains('**Plain words then bold words.**'));
        expect(text, contains('- First point'));
        expect(text, contains('1. Step one'));
        expect(text, contains('2. Step two'));
        expect(text, contains('| Name | Value |'));
        expect(text, contains(r'| Beta \| Gamma | 2 |'));
        expect(text, contains('[Example site](https://example.com/)'));
        expect(text, contains('*Closing paragraph.*'));
        expect(result['truncated'], isFalse);
        expect(digest(path), before, reason: 'the input is never changed');
      },
    );

    test('text and json forms', () async {
      final path = write('report.docx', sampleDocx());
      final text =
          (await docExtract(
                path,
                options: const ExtractOptions(format: 'text'),
              )).result['text']!
              as String;
      expect(text, isNot(contains('**')));
      expect(text, contains('Name\tValue'));
      final json = (await docExtract(
        path,
        options: const ExtractOptions(format: 'json'),
      )).result;
      final blocks = json['blocks']! as List<Object?>;
      expect(blocks.first, {
        'type': 'heading',
        'level': 1,
        'text': 'Annual report',
      });
      expect(
        blocks.whereType<Map<String, Object?>>().where(
          (b) => b['type'] == 'table',
        ),
        hasLength(1),
      );
    });

    test('max-chars truncates and says so', () async {
      final path = write('report.docx', sampleDocx());
      final result = (await docExtract(
        path,
        options: const ExtractOptions(maxChars: 20),
      )).result;
      expect((result['text']! as String).length, lessThanOrEqualTo(20));
      expect(result['truncated'], isTrue);
    });

    test('detection uses content, not the extension', () async {
      final path = write('really-a-word-file.pdf', sampleDocx());
      final result = (await docInfo(path)).result;
      expect(result['kind'], 'docx');
      expect(result['detectedBy'], 'content');
    });

    test('an encrypted file is reported, not read', () async {
      final path = write('secret.docx', sampleDocx(password: 'pw'));
      final info = await docInfo(path);
      expect(info.result['encrypted'], isTrue);
      expect(info.result['kind'], 'docx');
      expect(info.warnings.single.code, 'encrypted');
      final error = await failure(docExtract(path));
      expect(error.code, DocErrorCode.encrypted);
      expect(error.exitCode, 65);
    });
  });

  group('sheets', () {
    test('markdown and json per sheet', () async {
      final path = write('book.xlsx', sampleXlsx());
      final info = (await docInfo(path)).result;
      expect(info['kind'], 'xlsx');
      expect((info['counts']! as Map)['sheets'], 2);
      final result = (await docExtract(path)).result;
      final text = result['text']! as String;
      expect(text, contains('## Sales'));
      expect(text, contains('| Region | Q1 | Q2 |'));
      expect(text, contains('| North | 10 | 12 |'));
      expect(text, contains('## Notes'));
      final sheets = result['sheets']! as List<Object?>;
      expect((sheets.first! as Map)['rows'], [
        ['Region', 'Q1', 'Q2'],
        ['North', '10', '12'],
        ['South', '7', '9'],
      ]);
    });

    test('sheets and range select a window', () async {
      final path = write('book.xlsx', sampleXlsx());
      final result = (await docExtract(
        path,
        options: const ExtractOptions(
          format: 'json',
          sheets: ['sales'],
          range: 'B2:C3',
        ),
      )).result;
      final sheets = result['sheets']! as List<Object?>;
      expect(sheets, hasLength(1));
      expect((sheets.single! as Map)['rows'], [
        ['10', '12'],
        ['7', '9'],
      ]);
    });

    test('an unknown sheet lists the real ones', () async {
      final path = write('book.xlsx', sampleXlsx());
      final error = await failure(
        docExtract(path, options: const ExtractOptions(sheets: ['Costs'])),
      );
      expect(error.code, DocErrorCode.invalidArgument);
      expect(error.detail, {
        'sheets': ['Sales', 'Notes'],
      });
    });

    test('xls and ods are read', () async {
      for (final name in ['legacy-sheet.xls', 'legacy-sheet.ods']) {
        final path = repoFixture(
          'quds_office_engine/test/fixtures/fidelity/$name',
        );
        final info = (await docInfo(path)).result;
        expect(info['kind'], name.split('.').last);
        expect((info['counts']! as Map)['sheets'] as int, greaterThan(0));
        final text = (await docExtract(path)).result['text']! as String;
        expect(text, contains('## '));
      }
    });
  });

  group('slides', () {
    test('follow the presentation order, with notes', () async {
      final path = write('deck.pptx', sampleDeck(11));
      final result = (await docExtract(path)).result;
      final slides = (result['slides']! as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(
        [for (final s in slides) s['title']],
        [for (var i = 1; i <= 11; i++) 'Slide $i'],
      );
      expect(slides[1]['notes'], 'Speak slowly');
      final text = result['text']! as String;
      expect(text, contains('## Slide 2: Slide 2'));
      expect(text, contains('> Speak slowly'));
      expect(text.indexOf('Slide 10'), greaterThan(text.indexOf('Slide 9')));
    });

    test('a slide selection and no notes', () async {
      final path = write('deck.pptx', sampleDeck(4));
      final result = (await docExtract(
        path,
        options: ExtractOptions(
          slides: {2, 3},
          includes: DocIncludes.parse(['comments'], (_) {}),
        ),
      )).result;
      final slides = (result['slides']! as List<Object?>)
          .cast<Map<String, Object?>>();
      expect([for (final s in slides) s['index']], [2, 3]);
      expect(slides.first['notes'], '');
      final error = await failure(
        docExtract(path, options: const ExtractOptions(slides: {9})),
      );
      expect(error.code, DocErrorCode.invalidArgument);
    });
  });

  group('legacy', () {
    test('a .doc is converted and read', () async {
      final path = repoFixture('$legacyDocs/lists-margins.doc');
      final info = (await docInfo(path)).result;
      expect(info['kind'], 'doc');
      expect(info['legacy'], isTrue);
      final result = (await docExtract(path)).result;
      expect((result['text']! as String).trim(), isNotEmpty);
    });

    test('a .doc named .docx is still a doc', () async {
      final bytes = File(
        repoFixture('$legacyDocs/footnote.doc'),
      ).readAsBytesSync();
      final path = write('renamed.docx', bytes);
      final info = (await docInfo(path)).result;
      expect(info['kind'], 'doc');
      expect(info['detectedBy'], 'content');
    });

    test('RTF is read with its tables', () async {
      final path = write(
        'note.rtf',
        latin1.encode(
          r'{\rtf1\ansi Hello {\b bold} world\par Second line\par}',
        ),
      );
      final info = (await docInfo(path)).result;
      expect(info['kind'], 'rtf');
      final text =
          (await docExtract(
                path,
                options: const ExtractOptions(format: 'text'),
              )).result['text']!
              as String;
      expect(text, contains('Hello bold world'));
      expect(text, contains('Second line'));
    });

    test('WordPerfect named .doc gets a lenient reading', () async {
      final bytes = <int>[
        0xFF, 0x57, 0x50, 0x43, 0x10, 0x00, 0x00, 0x00, 1, 10, 0, 0, //
        ...latin1.encode('Hello from WordPerfect'),
        0x0D,
        0x02, 0x03,
        ...latin1.encode('Zweite Zeile mit \xe4'),
        0x0D,
      ];
      final path = write('old.doc', bytes);
      final outcome = await docExtract(
        path,
        options: const ExtractOptions(format: 'text'),
      );
      expect(outcome.warnings.single.code, 'lenient_text');
      expect(outcome.result['kind'], 'doc');
      expect(outcome.result['text'], contains('Hello from WordPerfect'));
      expect(outcome.result['text'], contains('Zweite Zeile mit ä'));
    });
  });

  group('pdf', () {
    test('an encrypted PDF is reported as encrypted', () async {
      final path = repoFixture(
        'quds_office_engine/test/fixtures/pdf_security/r4.pdf',
      );
      final info = await failure(
        docExtract(path),
      ).then<Object?>((e) => e, onError: (Object e) => e);
      expect(info, isA<DocException>());
      expect(
        (info! as DocException).code,
        anyOf(DocErrorCode.encrypted, DocErrorCode.corrupt),
      );
    });
  });

  group('hostile input', () {
    test('missing file', () async {
      final error = await failure(docInfo('${directory.path}/missing.docx'));
      expect(error.code, DocErrorCode.notFound);
      expect(error.exitCode, 66);
    });

    test('empty file and plain text', () async {
      expect(
        (await failure(docInfo(write('empty.docx', [])))).code,
        DocErrorCode.unsupportedFormat,
      );
      expect(
        (await failure(
          docInfo(write('notes.txt', utf8.encode('just text'))),
        )).code,
        DocErrorCode.unsupportedFormat,
      );
    });

    test('truncated ZIP', () async {
      final bytes = sampleDocx();
      final path = write(
        'cut.docx',
        Uint8List.sublistView(bytes, 0, bytes.length ~/ 2),
      );
      final error = await failure(docExtract(path));
      expect(
        error.code,
        anyOf(DocErrorCode.corrupt, DocErrorCode.unsupportedFormat),
      );
      expect(error.exitCode, 65);
    });

    test('a damaged compound directory', () async {
      final bytes = File(
        repoFixture('$legacyDocs/footnote.doc'),
      ).readAsBytesSync();
      final damaged = Uint8List.fromList(bytes);
      for (var i = 512; i < 1024 && i < damaged.length; i++) {
        damaged[i] = 0xFF;
      }
      final path = write('damaged.doc', damaged);
      try {
        final outcome = await docExtract(path);
        expect(outcome.result['kind'], 'doc');
      } on DocException catch (error) {
        expect(error.exitCode, anyOf(65, 75));
      }
    });

    test('random bytes named .docx', () async {
      final bytes = Uint8List.fromList([
        0x50,
        0x4B,
        0x03,
        0x04,
        for (var i = 0; i < 4000; i++) (i * 7919) & 0xFF,
      ]);
      final error = await failure(docExtract(write('noise.docx', bytes)));
      expect(error.exitCode, 65);
    });

    test('size and time limits', () async {
      final path = write('report.docx', sampleDocx());
      final large = await failure(
        docInfo(path, limits: DocLimits.lowered(maxBytes: 100)),
      );
      expect(large.code, DocErrorCode.tooLarge);
      expect(large.exitCode, 75);
      final slow = await failure(
        docExtract(path, limits: DocLimits.lowered(timeoutMs: 1)),
      );
      expect(slow.code, DocErrorCode.timeout);
      expect(
        () => DocLimits.lowered(maxBytes: 1 << 40),
        throwsA(isA<DocException>()),
      );
    });
  });
}

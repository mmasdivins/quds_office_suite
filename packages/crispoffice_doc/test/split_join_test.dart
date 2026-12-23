import 'dart:convert';
import 'dart:io';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

/// A 1×1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// Builds a DOCX, adds a footnote to the paragraph starting with [noteOn]
/// and lets [edit] change the model before it is saved.
String _docx(
  Directory directory,
  String name,
  void Function(DocxDocumentBuilder) build, {
  String? noteOn,
  String noteText = 'A note.',
  void Function(WmlDocument)? edit,
}) {
  final builder = DocxDocumentBuilder();
  build(builder);
  final document = WordDeserializer().readBytes(builder.build());
  if (noteOn != null) {
    WordNotes.insert(
      document,
      document.paragraphs.firstWhere((p) => p.text.startsWith(noteOn)),
      endnote: false,
      text: noteText,
    );
  }
  edit?.call(document);
  final path = '${directory.path}/$name';
  File(path).writeAsBytesSync(WordSerializer().writeBytes(document));
  return path;
}

WmlDocument _open(String path) =>
    WordDeserializer().readBytes(File(path).readAsBytesSync());

List<String> _texts(WmlDocument document) => [
  for (final paragraph in document.paragraphs)
    if (paragraph.text.trim().isNotEmpty) paragraph.text,
];

String _label(WmlDocument document, String text) =>
    document.paragraphs
        .firstWhere((p) => p.text == text)
        .properties
        .listLabel ??
    '';

void main() {
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('doc-split-'));
  tearDown(() => directory.deleteSync(recursive: true));

  group('split', () {
    late String input;
    setUp(() {
      input = _docx(
        directory,
        'book.docx',
        (b) => b
          ..heading('Introduction')
          ..paragraph('Why this book exists.')
          ..numberedList(['First step', 'Second step'])
          ..heading('Methods and tools')
          ..paragraph('Measured with care.')
          ..table([
            ['Tool', 'Use'],
            ['Ruler', 'Length'],
          ])
          ..image(_png, name: 'dot.png')
          ..heading('Details', level: 2)
          ..paragraph('A detail.')
          ..heading('Results')
          ..paragraph('It worked.'),
        noteOn: 'Measured',
        noteText: 'Calibrated daily.',
      );
    });

    test('by heading 1 writes one full document per chapter', () async {
      final out = Directory('${directory.path}/parts')..createSync();
      final outcome = await docSplit(input, outputDirectory: out.path);
      final result = outcome.result;
      expect(result['parts'], 3);
      final outputs = (result['outputs']! as List).cast<String>();
      expect(outputs.map((path) => path.split(RegExp(r'[/\\]')).last), [
        'book-01-introduction.docx',
        'book-02-methods-and-tools.docx',
        'book-03-results.docx',
      ]);
      final first = _open(outputs[0]);
      expect(_texts(first), [
        'Introduction',
        'Why this book exists.',
        'First step',
        'Second step',
      ]);
      expect(_label(first, 'Second step'), isNotEmpty);
      expect(first.footnotes, isEmpty);

      final second = _open(outputs[1]);
      expect(_texts(second).first, 'Methods and tools');
      expect(_texts(second), contains('A detail.'));
      expect(_texts(second), isNot(contains('It worked.')));
      expect(second.footnotes, hasLength(1));
      expect(second.footnotes.single.text, contains('Calibrated daily.'));
      expect(second.visuals, isNotEmpty);
      expect(
        second.sections.expand((s) => s.blocks).whereType<WmlTable>(),
        hasLength(1),
      );
      expect(
        second.paragraphs
            .firstWhere((p) => p.text == 'Details')
            .properties
            .styleId,
        'Heading2',
      );

      final third = _open(outputs[2]);
      expect(_texts(third), ['Results', 'It worked.']);
      expect(third.visuals, isEmpty);

      // Existing files are kept unless forced.
      await expectLater(
        docSplit(input, outputDirectory: out.path),
        throwsA(
          isA<DocException>().having(
            (e) => e.code,
            'code',
            DocErrorCode.outputExists,
          ),
        ),
      );
      await docSplit(input, outputDirectory: out.path, force: true);
    });

    test('by heading 2, page break and section', () async {
      final out = Directory('${directory.path}/h2')..createSync();
      final h2 = await docSplit(
        input,
        outputDirectory: out.path,
        by: 'heading2',
        namePattern: 'part-{n}',
      );
      final names = (h2.result['outputs']! as List).cast<String>().map(
        (path) => path.split(RegExp(r'[/\\]')).last,
      );
      expect(names, [
        'part-01.docx',
        'part-02.docx',
        'part-03.docx',
        'part-04.docx',
      ]);

      final paged = _docx(
        directory,
        'paged.docx',
        (b) => b
          ..paragraph('Page one.')
          ..pageBreak()
          ..paragraph('Page two.')
          ..paragraph('Still two.'),
      );
      final pages = Directory('${directory.path}/pages')..createSync();
      final byPage = await docSplit(
        paged,
        outputDirectory: pages.path,
        by: 'pagebreak',
      );
      final pageFiles = (byPage.result['outputs']! as List).cast<String>();
      expect(pageFiles, hasLength(2));
      expect(_texts(_open(pageFiles[0])), ['Page one.']);
      expect(_texts(_open(pageFiles[1])), ['Page two.', 'Still two.']);

      final sectioned = _docx(
        directory,
        'sections.docx',
        (b) => b..paragraph('Portrait text.'),
        edit: (document) => document.sections.add(
          WmlSection(
            blocks: [
              WmlParagraph(inlines: [WmlRun(text: 'Second section text.')]),
            ],
          ),
        ),
      );
      final sections = Directory('${directory.path}/sections')..createSync();
      final bySection = await docSplit(
        sectioned,
        outputDirectory: sections.path,
        by: 'section',
      );
      final sectionFiles = (bySection.result['outputs']! as List)
          .cast<String>();
      expect(sectionFiles, hasLength(2));
      expect(_texts(_open(sectionFiles[1])), ['Second section text.']);
      expect(_open(sectionFiles[1]).sections, hasLength(1));
    });

    test('rejects unknown modes and missing folders', () async {
      await expectLater(
        docSplit(input, outputDirectory: directory.path, by: 'chapter'),
        throwsA(isA<DocException>()),
      );
      await expectLater(
        docSplit(input, outputDirectory: '${directory.path}/missing'),
        throwsA(isA<DocException>()),
      );
    });
  });

  group('join', () {
    late String first;
    late String second;
    setUp(() {
      first = _docx(
        directory,
        'first.docx',
        (b) => b
          ..heading('First document')
          ..paragraph('Opening words.')
          ..numberedList(['A one', 'A two']),
        noteOn: 'Opening',
        noteText: 'Note from A.',
        edit: (document) => document.styles.add(
          const WmlStyle(
            id: 'Heading1',
            name: 'Heading 1',
            nameAr: 'Heading 1',
            headingLevel: 1,
            bold: true,
            color: 'AA0000',
          ),
        ),
      );
      second = _docx(
        directory,
        'second.docx',
        (b) => b
          ..heading('Second document')
          ..paragraph('Body of B.', comments: ['Check this.'])
          ..numberedList(['B one', 'B two', 'B three'])
          ..image(_png, name: 'dot.png')
          ..paragraph('Fancy line.'),
        noteOn: 'Body of B',
        noteText: 'Note from B.',
        edit: (document) {
          const fancy = WmlStyle(
            id: 'Fancy',
            name: 'Fancy',
            nameAr: 'Fancy',
            bold: true,
            color: 'AA0000',
          );
          document.styles.add(fancy);
          document.paragraphs
                  .firstWhere((p) => p.text == 'Fancy line.')
                  .properties
                  .styleId =
              'Fancy';
          // B colours its headings differently from A.
          document.styles.add(
            const WmlStyle(
              id: 'Heading1',
              name: 'Heading 1',
              nameAr: 'Heading 1',
              headingLevel: 1,
              bold: true,
              fontSizePoints: 30,
              color: '00AA00',
            ),
          );
        },
      );
    });

    test(
      'appends B in a new section keeping lists, notes and styles',
      () async {
        final before = _open(second);
        final labels = [
          for (final text in ['B one', 'B two', 'B three'])
            _label(before, text),
        ];
        expect(labels.toSet(), hasLength(3));

        final output = '${directory.path}/joined.docx';
        final outcome = await docJoin([first, second], output: output);
        expect(outcome.result['inputs'], 2);
        expect(outcome.result['sections'], 2);
        expect(outcome.warnings.map((w) => w.code), contains('style_conflict'));

        final joined = _open(output);
        expect(_texts(joined), [
          'First document',
          'Opening words.1',
          'A one',
          'A two',
          'Second document',
          'Body of B.2',
          'B one',
          'B two',
          'B three',
          '\uFFFC', // Object replacement character for the inline picture.
          'Fancy line.',
        ]);
        expect(joined.sections, hasLength(2));
        // B's list keeps its own count instead of continuing A's.
        expect([
          for (final text in ['B one', 'B two', 'B three'])
            _label(joined, text),
        ], labels);
        expect(_label(joined, 'A one'), labels.first);
        final aList = joined.paragraphs
            .firstWhere((p) => p.text == 'A one')
            .properties
            .numId;
        final bList = joined.paragraphs
            .firstWhere((p) => p.text == 'B one')
            .properties
            .numId;
        expect(aList, isNot(bList));
        // A footnote from each document, each referenced once.
        expect(joined.footnotes.map((n) => n.text.trim()), [
          'Note from A.',
          'Note from B.',
        ]);
        final references = [
          for (final paragraph in joined.paragraphs)
            for (final inline in paragraph.inlines)
              if (inline is WmlRun && inline.noteRefId != null)
                inline.noteRefId,
        ];
        expect(references.toSet(), hasLength(2));
        expect(
          references.toSet(),
          joined.footnotes.map((note) => note.id).toSet(),
        );
        // Styles: B's own style arrives; A's heading style wins.
        expect(joined.styles.map((s) => s.id), contains('Fancy'));
        expect(
          joined.paragraphs
              .firstWhere((p) => p.text == 'Fancy line.')
              .properties
              .styleId,
          'Fancy',
        );
        expect(
          joined.styles.firstWhere((s) => s.id == 'Heading1').color,
          isNot('00AA00'),
        );
        expect(joined.comments, hasLength(1));
        expect(joined.comments.single.text, 'Check this.');
        expect(joined.visuals, isNotEmpty);
      },
    );

    test('joins after a page break into one section', () async {
      final output = '${directory.path}/paged.docx';
      final outcome = await docJoin(
        [first, second, first],
        output: output,
        pageBreak: true,
      );
      expect(outcome.result['inputs'], 3);
      final joined = _open(output);
      expect(joined.sections, hasLength(1));
      expect(
        joined.paragraphs
            .firstWhere((p) => p.text == 'Second document')
            .properties
            .pageBreakBefore,
        isTrue,
      );
      expect(joined.footnotes, hasLength(3));
      expect(joined.footnotes.map((note) => note.id).toSet(), hasLength(3));
      expect(
        _texts(joined).where((text) => text == 'First document'),
        hasLength(2),
      );
    });

    test('needs two inputs and a Word output', () async {
      await expectLater(
        docJoin([first], output: '${directory.path}/x.docx'),
        throwsA(isA<DocException>()),
      );
      await expectLater(
        docJoin([first, second], output: '${directory.path}/x.pdf'),
        throwsA(isA<DocException>()),
      );
    });
  });
}

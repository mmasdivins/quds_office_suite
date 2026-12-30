import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

import 'support/word_report_fixture.dart';

final ReportFontRegistry _fonts = () {
  Uint8List face(String n) =>
      File('../quds_office_editor/fonts/$n.ttf').readAsBytesSync();
  final ReportFontRegistry r = ReportFontRegistry();
  for (final String k in <String>['Sans', 'Serif']) {
    r.registerBytes(
      'Liberation $k',
      face('Liberation$k-Regular'),
      bold: face('Liberation$k-Bold'),
    );
  }
  return r;
}();

String _xml(String element, {String script = ''}) =>
    '''
<QudsReport name="R">
  $script
  <Bands>
    <ReportHeader height="60mm">
      <Element type="Text" name="before" x="15mm" y="0mm" width="60mm" height="6mm">Before</Element>
      $element
      <Element type="Text" name="after" x="15mm" y="45mm" width="60mm" height="6mm">After</Element>
    </ReportHeader>
  </Bands>
</QudsReport>''';

const String _terms =
    '<Element type="WordDocument" name="terms" x="15mm" y="10mm" '
    'width="120mm" height="30mm" src="terms"/>';

QudsReportEngine _engine(
  Uint8List? docx, {
  String element = _terms,
  String script = '',
}) => QudsReportEngine.fromXml(
  _xml(element, script: script),
  fonts: _fonts,
  documents: <String, Uint8List>{'terms': ?docx},
);

Iterable<ReportTextPrimitive> _texts(ReportDocumentLayout l) => l.pages
    .expand((ReportPageLayout p) => p.primitives)
    .whereType<ReportTextPrimitive>();

ReportTextPrimitive _text(ReportDocumentLayout l, String text) =>
    _texts(l).firstWhere((ReportTextPrimitive p) => p.text.trim() == text);

void main() {
  test('prints the document with its own formatting', () {
    final ReportDocumentLayout l = _engine(
      wordDocx(
        <String>[
          wordParagraph(
            'Title',
            paragraph: '<w:pStyle w:val="Heading1"/><w:jc w:val="center"/>',
          ),
          wordParagraph(
            'Times',
            run:
                '<w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman"/>'
                '<w:sz w:val="28"/>',
          ),
          wordParagraph(
            'Point',
            paragraph:
                '<w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr>',
          ),
          wordPicture(60, 40),
          wordTable(<List<String>>[
            <String>[wordParagraph('A1'), wordParagraph('B1')],
          ]),
        ].join(),
      ),
    ).layout(<String, Object?>{});

    expect(l.warnings, isEmpty);
    final ReportTextPrimitive title = _text(l, 'Title');
    expect(title.font.bold, isTrue);
    expect(title.font.size, 16);
    expect(title.color.hex, '1F4E79');
    expect(title.elementId, isNotNull);
    // Centered in the 120 mm of the element, which starts at 15 mm.
    expect(
      title.bounds.left + title.bounds.width / 2,
      closeTo((15 + 60) * 72 / 25.4, 1),
    );
    expect(_text(l, 'Times').font.family, 'Liberation Serif');
    expect(_text(l, 'Times').font.size, 14);
    expect(_text(l, '1.').bounds.left, lessThan(_text(l, 'Point').bounds.left));
    final ReportImagePrimitive picture = l.pages.single.primitives
        .whereType<ReportImagePrimitive>()
        .single;
    expect(picture.bounds.width, closeTo(60, 0.1));
    expect(picture.bounds.height, closeTo(40, 0.1));
    expect(
      l.pages.single.primitives.whereType<ReportLinePrimitive>(),
      isNotEmpty,
      reason: 'borders of the table',
    );
    // Its page header is that of another page.
    expect(
      _texts(l).any((ReportTextPrimitive p) => p.text.contains('Header')),
      isFalse,
    );
  });

  test('grows over the pages it needs without cutting a line', () {
    final Uint8List docx = wordDocx(
      <String>[
        for (int i = 0; i < 40; i++) wordParagraph('Paragraph $i'),
        wordTable(<List<String>>[
          for (int i = 0; i < 40; i++)
            <String>[wordParagraph('Left $i'), wordParagraph('Right $i')],
        ]),
      ].join(),
    );
    final ReportDocumentLayout l = _engine(docx).layout(<String, Object?>{});
    expect(l.pages.length, greaterThan(2));
    final double bottom = l.pageHeight - l.template.margins.bottom;
    for (final ReportPageLayout page in l.pages) {
      final List<ReportTextPrimitive> left = page.primitives
          .whereType<ReportTextPrimitive>()
          .where((ReportTextPrimitive p) => !p.text.startsWith('Right'))
          .toList();
      for (final ReportTextPrimitive p in left) {
        expect(p.bounds.bottom, lessThanOrEqualTo(bottom + 0.1));
      }
      for (int i = 1; i < left.length; i++) {
        expect(
          left[i].bounds.top,
          greaterThanOrEqualTo(left[i - 1].bounds.bottom - 0.1),
          reason: '${left[i - 1].text} / ${left[i].text}',
        );
      }
      for (final ReportLinePrimitive p
          in page.primitives.whereType<ReportLinePrimitive>()) {
        expect(p.y2, lessThanOrEqualTo(bottom + 0.1));
      }
    }
    for (int i = 0; i < 40; i++) {
      expect(_text(l, 'Paragraph $i'), isNotNull);
      expect(_text(l, 'Right $i'), isNotNull);
    }
    // What follows it in the band moves down.
    final ReportTextPrimitive after = l.pages.last.primitives
        .whereType<ReportTextPrimitive>()
        .last;
    expect(after.text, 'After');
  });

  test('evaluates the expressions of a stored document only', () {
    final Uint8List docx = wordDocx(
      '<w:p><w:r><w:t>Dear {{cus</w:t></w:r><w:r><w:rPr><w:b/></w:rPr>'
      '<w:t>tomer}}, page {{System.PageNumber}}</w:t></w:r></w:p>',
    );
    final ReportDocumentLayout own = _engine(
      docx,
    ).layout(<String, Object?>{'customer': 'Ann'});
    expect(
      _texts(own).map((ReportTextPrimitive p) => p.text).join(),
      contains('Dear Ann, page 1'),
    );

    for (final Object value in <Object>[docx, base64.encode(docx)]) {
      final ReportDocumentLayout data = _engine(
        null,
        element: _terms.replaceFirst('src="terms"', 'src="{{doc}}"'),
      ).layout(<String, Object?>{'customer': 'Ann', 'doc': value});
      expect(data.warnings, isEmpty);
      expect(
        _texts(data).map((ReportTextPrimitive p) => p.text).join(),
        contains('{{customer}}'),
      );
    }
  });

  test('says what it cannot print', () {
    expect(
      _engine(null).layout(<String, Object?>{}).warnings.single,
      contains('"terms" not found'),
    );
    expect(
      _engine(
        Uint8List.fromList(<int>[0x50, 0x4B, 3, 4, 1, 2]),
      ).layout(<String, Object?>{}).warnings.single,
      contains('not a Word document'),
    );
    final ReportDocumentLayout cut = _engine(
      wordDocx(
        <String>[for (int i = 0; i < 40; i++) wordParagraph('P$i')].join(),
      ),
      element: _terms.replaceFirst('/>', ' canGrow="false"/>'),
    ).layout(<String, Object?>{});
    expect(cut.pages, hasLength(1));
    expect(cut.warnings.single, contains('does not fit'));
  });

  test('shrinks only when asked', () {
    double box(String extra) =>
        _engine(
              wordDocx(wordParagraph('Short')),
              element: _terms.replaceFirst('/>', ' borderWidth="1pt"$extra/>'),
            )
            .layout(<String, Object?>{})
            .pages
            .single
            .primitives
            .whereType<ReportRectPrimitive>()
            .single
            .bounds
            .height;
    expect(box(''), closeTo(30 * 72 / 25.4, 0.1));
    expect(box(' canShrink="true"'), lessThan(30));
  });

  test('a script chooses the document', () {
    final ReportDocumentLayout l =
        (_engine(
          wordDocx(wordParagraph('First')),
          element: _terms.replaceFirst(
            '/>',
            ' beforePrint="terms.source = &quot;other&quot;"/>',
          ),
        )..documents['other'] = wordDocx(wordParagraph('Second'))).layout(
          <String, Object?>{},
        );
    expect(l.warnings, isEmpty);
    expect(_text(l, 'Second'), isNotNull);
  });

  test('setDocument stores the document under the name of the element', () {
    final QudsReportEngine e = _engine(
      null,
      element: _terms.replaceFirst('src="terms"', 'src="x"'),
    )..setDocument('terms', wordDocx(wordParagraph('Set')));
    expect(_text(e.layout(<String, Object?>{}), 'Set'), isNotNull);
  });

  test('the package keeps the document and its settings', () {
    final Uint8List docx = wordDocx(wordParagraph('Kept'));
    final Uint8List bytes = _engine(
      docx,
      element: _terms.replaceFirst(
        '/>',
        ' canGrow="false" canShrink="true" padding="4pt" '
            'borderWidth="1pt" borderColor="#FF0000" background="#EEEEEE"/>',
      ),
    ).toPackage();
    expect(ReportPackage.decode(bytes).documents['terms'], docx);
    final QudsReportEngine back = QudsReportEngine.fromPackage(
      bytes,
      fonts: _fonts,
    );
    final ReportWordElement e = back.elementAs<ReportWordElement>('terms');
    expect(
      (e.source, e.canGrow, e.canShrink, e.padding, e.borderWidth),
      ('terms', false, true, 4, 1),
    );
    expect((e.borderColor, e.background), ('#FF0000', '#EEEEEE'));
    expect(back.diagnostics, isEmpty);
    expect(_text(back.layout(<String, Object?>{}), 'Kept'), isNotNull);

    expect(
      () => ReportPackage(
        xml: _xml(_terms),
        documents: <String, Uint8List>{'terms': redPng},
      ).encode(),
      throwsA(isA<ReportPackageException>()),
    );
  });

  test('a report inherits the documents of its base', () {
    Uint8List base(String text) => ReportPackage(
      xml: _xml(_terms),
      documents: <String, Uint8List>{'terms': wordDocx(wordParagraph(text))},
    ).encode();
    final Uint8List derived = ReportInheritance.derive(
      ReportPackage.decode(base('Old')),
      report: 'base',
    ).encode();
    final QudsReportEngine e = QudsReportEngine.fromPackage(
      derived,
      fonts: _fonts,
      baseResolver: (_) => base('New'),
    );
    expect(_text(e.layout(<String, Object?>{}), 'New'), isNotNull);
  });

  test('exports to PDF, Word and Excel with the text', () async {
    final QudsReportEngine e = _engine(
      wordDocx(
        <String>[
          wordParagraph('Clause'),
          wordTable(<List<String>>[
            <String>[wordParagraph('Cell A'), wordParagraph('Cell B')],
          ]),
          wordParagraph('Ending'),
        ].join(),
      ),
    );
    final Uint8List pdf = await e.export(ReportExportFormat.pdf);
    expect(latin1.decode(pdf.sublist(0, 5)), '%PDF-');

    final String word = utf8.decode(
      ZipReader.fromBytes(
        await e.export(ReportExportFormat.docx),
      ).read('word/document.xml'),
    );
    final List<int> order = <int>[
      for (final String s in <String>[
        'Before', 'Clause', 'Cell A', 'Cell B', 'Ending', 'After', //
      ])
        word.indexOf(s),
    ];
    expect(order, isNot(contains(-1)));
    expect(order, orderedEquals(List<int>.of(order)..sort()));

    final ZipReader sheet = ZipReader.fromBytes(
      await e.export(ReportExportFormat.xlsx),
    );
    final String text = <String>[
      for (final ZipEntry f in sheet.entries)
        if (f.fileName.endsWith('.xml'))
          utf8.decode(sheet.read(f.fileName), allowMalformed: true),
    ].join();
    for (final String s in <String>['Clause', 'Cell A', 'Ending']) {
      expect(text, contains(s));
    }
  });
}

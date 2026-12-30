import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart' show OpcPackage;
import 'package:quds_office_engine/quds_reports.dart';
import 'package:test/test.dart';

String text(String content, {String attrs = ''}) =>
    '<Text x="0" y="0" width="40mm" height="5mm" $attrs>$content</Text>';

String design(
  String bands, {
  String attrs = 'pageWidth="100mm" pageHeight="150mm"',
  String extra = '',
}) =>
    '<QudsReport name="main" $attrs>'
    '<Settings><Margins top="0" bottom="0" left="0" right="0"/></Settings>$extra<Bands>$bands</Bands></QudsReport>';

const String detail =
    '<Detail dataSet="rows" height="5mm"><Text x="0" y="0" width="40mm" height="5mm">{{item.n}}</Text></Detail>';

final String footer =
    '<PageFooter height="5mm">${text('{{System.PageNumber}}/{{System.TotalPages}}')}</PageFooter>';

const Map<String, Object?> data = <String, Object?>{
  'title': 'T',
  'rows': <Map<String, Object?>>[
    <String, Object?>{'n': 1},
    <String, Object?>{'n': 2},
  ],
};

String pagesOf(Iterable<String> names) =>
    '<Pages>${names.map((String n) => '<Page template="$n"/>').join()}</Pages>';

QudsReportEngine engine(
  String bands,
  Map<String, String> pages, {
  String extra = '',
  String attrs = 'pageWidth="100mm" pageHeight="150mm"',
}) {
  final QudsReportEngine e = QudsReportEngine.fromXml(
    design(bands, attrs: attrs, extra: '$extra${pagesOf(pages.keys)}'),
  );
  e.template.subreports.addAll(pages);
  return e;
}

List<List<String>> texts(ReportDocumentLayout out) => <List<String>>[
  for (final ReportPageLayout p in out.pages)
    p.primitives
        .whereType<ReportTextPrimitive>()
        .map((ReportTextPrimitive t) => t.text)
        .toList(),
];

Iterable<String> warnings(ReportDocumentLayout layout) =>
    layout.warnings.where((String w) => !w.startsWith('No font'));

void main() {
  test('each design page has its own size and bands, and the same data', () {
    final ReportDocumentLayout out = engine('$detail$footer', <String, String>{
      'labels': design(
        '<Detail dataSet="rows" height="5mm" newPageBefore="true">${text('L{{item.n}} {{title}}')}</Detail>',
        attrs: 'pageWidth="100mm" pageHeight="30mm" orientation="Landscape"',
      ),
      'last': design(
        '<Detail height="5mm">${text('{{SUM(rows.n)}}')}</Detail>$footer',
      ),
    }).layout(data);
    expect(warnings(out), isEmpty);
    expect(texts(out), <List<String>>[
      <String>['1', '2', '1/4'],
      <String>['L1 T'],
      <String>['L2 T'],
      <String>['3', '4/4'],
    ]);
    int mm(double points) => (points * 25.4 / 72).round();
    expect(
      out.pages.map(
        (ReportPageLayout p) =>
            (p.pageNumber, mm(out.widthOf(p)), mm(out.heightOf(p))),
      ),
      <Object>[(1, 100, 150), (2, 100, 30), (3, 100, 30), (4, 100, 150)],
    );
    expect(out.parts, hasLength(3));
  });

  test('page numbers can start again', () {
    final ReportDocumentLayout out = engine(footer, <String, String>{
      'b': design(
        '<Detail dataSet="rows" height="5mm" newPageBefore="true">${text('x')}</Detail>$footer',
        attrs: 'pageWidth="100mm" pageHeight="150mm" resetPageNumbers="true"',
      ),
      'c': design(footer),
    }).layout(data);
    expect(texts(out).map((List<String> p) => p.last), <String>[
      '1/1',
      '1/3',
      '2/3',
      '3/3',
    ]);
  });

  test('a script chooses the pages, also the first one', () {
    final QudsReportEngine e = engine(
      '<Detail height="5mm">${text('one')}</Detail>',
      <String, String>{
        'b': design(
          '<Detail height="5mm">${text('two {{twice(2)}} {{Variables.v}}')}</Detail>',
          attrs: 'pageWidth="60mm" pageHeight="90mm" visibleWhen="mode = 2"',
        ),
        'c': design(
          '<Detail height="5mm">${text('three')}</Detail>',
          attrs: 'pageWidth="60mm" pageHeight="90mm" visibleWhen="mode = 3"',
        ),
      },
      attrs: 'pageWidth="100mm" pageHeight="150mm" visibleWhen="mode = 1"',
      extra:
          '<Variables><Var name="v" value="a"/></Variables>'
          '<Script>var mode = data.mode; function twice(x) { return x * 2 }</Script>',
    );
    List<String> of(int mode) =>
        texts(e.layout(<String, Object?>{'mode': mode})).single;
    expect(of(1), <String>['one']);
    expect(of(2), <String>['two 4 a']);
    expect(of(3), <String>['three']);
    expect(e.validate(), isEmpty);
    final ReportDocumentLayout none = e.layout(<String, Object?>{'mode': 9});
    expect(warnings(none), <String>['No page of the report prints']);
    expect(none.pages, hasLength(1));
    expect(e.exportToPdfSync(<String, Object?>{'mode': 9}), isNotEmpty);
  });

  test('variables of the scripts go on from page to page', () {
    final QudsReportEngine e = engine(
      detail.replaceFirst(
        'height',
        'beforePrint="sum = sum + item.n; Variables.k = sum" height',
      ),
      <String, String>{
        'b': design(
          '<Detail height="5mm" beforePrint="sum = sum + 10">${text('{{sum}} {{Variables.k}}')}</Detail>',
        ),
        'c': design('<Detail height="5mm">${text('{{sum}}')}</Detail>'),
      },
      extra:
          '<Variables><Var name="k" value="0"/></Variables><Script>var sum = 0</Script>',
    );
    expect(texts(e.layout(data)), <List<String>>[
      <String>['1', '2'],
      <String>['13 3'],
      <String>['13'],
    ]);
  });

  test('a page has the colors and font of the report', () {
    final QudsReportEngine e = QudsReportEngine.fromXml(
      '<QudsReport defaultFont="Noto"><Settings><Colors primary="#FF0000"/></Settings>'
      '${pagesOf(<String>['b'])}<Bands/></QudsReport>',
    );
    e.template.subreports['b'] = design(
      '<Detail height="5mm">${text('x', attrs: 'color="primary"')}</Detail>',
    );
    final ReportDocumentLayout out = e.layout(data);
    final ReportTextPrimitive t = out.pages.last.primitives
        .whereType<ReportTextPrimitive>()
        .single;
    expect(t.color.hex, 'FF0000');
    expect(t.font.family, 'Noto');
  });

  test('a missing page and its mistakes are told', () {
    final QudsReportEngine e = engine(detail, <String, String>{
      'b': design('<Detail height="5mm">${text('{{nothing(1)}}')}</Detail>'),
    });
    e.template.pages.add('gone');
    expect(
      e.validate().map((ReportDiagnostic d) => (d.path, d.isError)),
      <Object>[('Pages/b', true), ('Pages/gone', true)],
    );
    expect(
      warnings(e.layout(data)),
      contains('Page "gone" is missing or has errors'),
    );
  });

  test('are kept in the file, copied and inherited', () {
    final QudsReportEngine e = engine(detail, <String, String>{
      'b': design(detail),
      'c': design(footer),
    });
    e.template
      ..visibleWhen = 'n = 1'
      ..resetPageNumbers = true;
    final QudsReportEngine again = QudsReportEngine.fromPackage(e.toPackage());
    for (final ReportTemplate t in <ReportTemplate>[
      again.template,
      e.template.copy(),
    ]) {
      expect(t.pages, <String>['b', 'c']);
      expect(t.visibleWhen, 'n = 1');
      expect(t.resetPageNumbers, isTrue);
    }

    final ReportPackage derived = ReportInheritance.derive(
      ReportPackage.decode(e.toPackage()),
      report: 'base',
    );
    e.template.pages
      ..insert(0, 'z')
      ..remove('c');
    e.template.subreports
      ..['z'] = design(detail)
      ..remove('c');
    List<String> resolved(ReportPackage p) => QudsReportEngine.fromPackage(
      p.encode(),
      baseResolver: (_) => e.toPackage(),
    ).template.pages;
    expect(resolved(derived), <String>['z', 'b']);

    final ReportTemplate mine = QudsReportXmlParser()
        .parse(derived.xml)
        .template;
    mine.pages.add('own');
    expect(
      resolved(
        ReportPackage(
          xml: const QudsReportXmlWriter().write(mine),
          subreports: <String, String>{
            ...derived.subreports,
            'own': design(detail),
          },
          base: derived.base,
        ),
      ),
      <String>['b', 'own', 'z'],
    );
  });

  test('PDF, Word and Excel have the size of each page', () {
    final QudsReportEngine e = engine('$detail$footer', <String, String>{
      'main': design(
        '$detail$footer',
        attrs:
            'pageWidth="200mm" pageHeight="100mm" orientation="Landscape" resetPageNumbers="true"',
      ),
    });
    final String pdf = latin1.decode(e.exportToPdfSync(data));
    expect(
      RegExp(
        r'/MediaBox ?\[[^\]]*\]',
      ).allMatches(pdf).map((Match m) => m[0]).toSet(),
      hasLength(2),
    );
    String part(Uint8List file, String name) =>
        utf8.decode(OpcPackage.openBytes(file).getPart('/$name')!.bytesView);
    final Uint8List docx = e.exportToWordSync(data);
    final String word = part(docx, 'word/document.xml');
    expect('<w:sectPr>'.allMatches(word), hasLength(2));
    expect(word, contains('w:orient="landscape"'));
    expect(word, contains('<w:pgNumType w:start="1"/>'));
    expect(part(docx, 'word/footer3.xml'), contains('SECTIONPAGES'));
    final String book = part(e.exportToExcelSync(data), 'xl/workbook.xml');
    expect(book, contains('name="main"'));
    expect(book, contains('name="main 2"'));
  });

  test('sample data has the fields of every page', () {
    final Map<String, Object?> sample = ReportMockData.infer(
      engine(detail, <String, String>{
        'b': design(
          '<Detail dataSet="others" height="5mm">${text('{{item.code}} {{buyer}}')}</Detail>',
        ),
      }).template,
    );
    expect(sample.keys, containsAll(<String>['rows', 'others', 'buyer']));
  });
}

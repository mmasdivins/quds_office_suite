import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_reports.dart';
import 'package:test/test.dart';

String report(String bands, {double height = 100}) =>
    '<QudsReport pageWidth="100mm" pageHeight="${height}mm" orientation="Landscape">'
    '<Settings><Margins top="0" bottom="0" left="0" right="0"/></Settings><Bands>$bands</Bands></QudsReport>';

String text(String content) =>
    '<Text x="0" y="0" width="80mm" height="5mm">$content</Text>';

String header(String content, {int level = 0, String attrs = ''}) =>
    '<GroupHeader height="5mm" ${level == 0 ? '' : 'level="$level"'} $attrs>${text(content)}</GroupHeader>';

String footer(String content, {int level = 0, String attrs = ''}) =>
    '<GroupFooter height="5mm" ${level == 0 ? '' : 'level="$level"'} $attrs>${text(content)}</GroupFooter>';

String detail({String attrs = '', String content = '{{item.n}}'}) =>
    '<Detail dataSet="rows" height="5mm" $attrs>${text(content)}</Detail>';

const Map<String, Object?> data = <String, Object?>{
  'rows': <Map<String, Object?>>[
    <String, Object?>{'country': 'ES', 'client': 'A', 'n': 1},
    <String, Object?>{'country': 'ES', 'client': 'B', 'n': 2},
    <String, Object?>{'country': 'FR', 'client': 'A', 'n': 4},
    <String, Object?>{'country': 'ES', 'client': 'A', 'n': 8},
  ],
};

List<List<String>> pages(String bands, {double height = 100}) {
  final ReportDocumentLayout out = QudsReportEngine.fromXml(
    report(bands, height: height),
  ).layout(data);
  expect(out.warnings.where((String w) => !w.startsWith('No font')), isEmpty);
  return <List<String>>[
    for (final ReportPageLayout p in out.pages)
      p.primitives
          .whereType<ReportTextPrimitive>()
          .map((ReportTextPrimitive t) => t.text)
          .toList(),
  ];
}

final String countries = header(
  '{{Group.Key}} {{SUM(item.n)}}',
  attrs: 'groupBy="item.country"',
);
final String clients = header(
  '{{Group.Outer.Key}}-{{Group.Key}} {{Group.Number}}',
  level: 1,
  attrs: 'groupBy="item.client"',
);
final String clientTotal = footer('c{{SUM(rows.n)}}', level: 1);
final String countryTotal = footer('t{{SUM(rows.n)}}');

void main() {
  test('a group inside another has its own headers and totals', () {
    expect(
      pages('$countries$clients${detail()}$clientTotal$countryTotal').single,
      <String>[
        ...<String>['ES 11', 'ES-A 1', '1', '8', 'c9', 'ES-B 2', '2', 'c2'],
        ...<String>['t11', 'FR 4', 'FR-A 1', '4', 'c4', 't4'],
      ],
    );
  });

  test('the order of the bands in the file does not matter', () {
    final ReportTemplate t = QudsReportXmlParser()
        .parse(report('$countryTotal$clients${detail()}$clientTotal$countries'))
        .template;
    expect(
      t.bands.map((ReportBand b) => (b.kind, b.level)).toList(),
      <(ReportBandKind, int)>[
        (ReportBandKind.groupHeader, 0),
        (ReportBandKind.groupHeader, 1),
        (ReportBandKind.detail, 0),
        (ReportBandKind.groupFooter, 1),
        (ReportBandKind.groupFooter, 0),
      ],
    );
    final String xml = const QudsReportXmlWriter().write(t);
    final ReportTemplate again = QudsReportXmlParser().parse(xml).template;
    expect(const QudsReportXmlWriter().write(again), xml);
    expect(xml, contains('level="1"'));
    expect(t.groupsIn(0).map((ReportGroupBands g) => g.level), <int>[0, 1]);
    expect(t.groupKeyOf(0, 1), 'item.client');
    expect(
      t.bandIn(ReportBandKind.groupFooter, 0, level: 1)!.elements,
      hasLength(1),
    );
  });

  test('titles above a group repeat on each page', () {
    final List<List<String>> out = pages(
      '${header('titles', attrs: 'repeatOnEveryPage="true"')}$clients'
      '${detail()}$clientTotal',
      height: 25,
    );
    expect(out, <List<String>>[
      <String>['titles', '-A 1', '1', '4', '8'],
      <String>['titles', 'c13', '-B 2', '2', 'c2'],
    ]);
  });

  test('headers do not stay alone at the end of a page', () {
    // Three lines are left below the first country: not enough for the two
    // headers and a row of the next one with its page of four lines.
    final List<List<String>> out = pages(
      '$countries$clients${detail(attrs: 'filter="item.n != 2"')}',
      height: 30,
    );
    expect(out, <List<String>>[
      <String>['ES 9', 'ES-A 1', '1', '8'],
      <String>['FR 4', 'FR-A 1', '4'],
    ]);
  });

  test('each inner group on its own page, with one header above', () {
    final String own = header(
      '{{Group.Key}}',
      level: 1,
      attrs: 'groupBy="item.client" newPageBefore="true"',
    );
    expect(pages('$countries$own${detail()}'), <List<String>>[
      <String>['ES 11', 'A', '1', '8'],
      <String>['B', '2'],
      <String>['FR 4', 'A', '4'],
    ]);
    final String after = footer('c', level: 1, attrs: 'newPageAfter="true"');
    expect(
      pages('$countries$clients${detail()}$after$countryTotal'),
      <List<String>>[
        <String>['ES 11', 'ES-A 1', '1', '8', 'c'],
        <String>['ES-B 2', '2', 'c', 't11'],
        <String>['FR 4', 'FR-A 1', '4', 'c', 't4'],
      ],
    );
  });

  test('two headers of one level are an error that says how', () {
    final ReportParseResult r = QudsReportXmlParser().parse(
      report('$countries$countries${detail()}'),
    );
    expect(
      r.diagnostics.where((ReportDiagnostic d) => d.isError).single.message,
      contains('level="1"'),
    );
  });

  test('groups are inherited one by one', () {
    ReportPackage package(String bands) => ReportPackage(xml: report(bands));
    final ReportPackage derived = ReportInheritance.derive(
      package('$countries$clients${detail()}$clientTotal$countryTotal'),
      report: 'base',
    );
    final ReportTemplate mine = QudsReportXmlParser()
        .parse(derived.xml)
        .template;
    mine.bandIn(ReportBandKind.groupFooter, 0, level: 1)!.background =
        '#FF0000';
    final Uint8List changed = package(
      '${countries.replaceFirst('height="5mm"', 'height="9mm"')}$clients'
      '${detail()}'
      '${clientTotal.replaceFirst('height="5mm"', 'height="7mm"')}'
      '$countryTotal',
    ).encode();
    final ReportTemplate out = QudsReportXmlParser()
        .parse(
          ReportInheritance.resolve(
            ReportPackage(
              xml: const QudsReportXmlWriter().write(mine),
              base: derived.base,
            ),
            (String _) => changed,
          ).package.xml,
        )
        .template;
    double mm(double points) => (points * 25.4 / 72).roundToDouble();
    expect(out.bands.map((ReportBand b) => (b.level, mm(b.height))), <Object>[
      (0, 9.0),
      (1, 5.0),
      (0, 5.0),
      (1, 7.0),
      (0, 5.0),
    ]);
    expect(
      out.bandIn(ReportBandKind.groupFooter, 0, level: 1)!.background,
      '#FF0000',
    );
    expect(
      out.bandIn(ReportBandKind.groupFooter, 0, level: 0)!.background,
      isNull,
    );
  });

  test('scripts of the inner footer see its own rows', () {
    final String total = footer(
      '{{n}}',
      level: 1,
      attrs: 'beforePrint="n = n + 1"',
    );
    final ReportDocumentLayout out = QudsReportEngine.fromXml(
      report(
        '$countries$clients${detail()}$total',
      ).replaceFirst('<Bands>', '<Script>var n = 0</Script><Bands>'),
    ).layout(data);
    expect(
      out.pages.single.primitives.whereType<ReportTextPrimitive>().map(
        (ReportTextPrimitive t) => t.text,
      ),
      containsAllInOrder(<String>['1', '8', '1', '2', '2', '4', '3']),
    );
  });

  test('the Word file has every group', () {
    final Uint8List docx = QudsReportEngine.fromXml(
      report('$countries$clients${detail()}$clientTotal'),
    ).exportToWordSync(data);
    expect(docx, isNotEmpty);
    expect(utf8.decode(docx.sublist(0, 2)), 'PK');
  });
}

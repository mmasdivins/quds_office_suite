import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:quds_office_engine/quds_reports.dart';
import 'package:test/test.dart';

/// A page of 100 × 100 mm without margins: the zone goes from 20 to 40 mm.
String report(
  String bands, {
  String script = '',
  String root = '',
  String margins = 'top="0" bottom="0" left="0" right="0"',
}) =>
    '<QudsReport pageWidth="100mm" pageHeight="100mm" $root>'
    '<Settings><Margins $margins/></Settings>'
    '${script.isEmpty ? '' : '<Script><![CDATA[$script]]></Script>'}'
    '<Bands>$bands</Bands></QudsReport>';

String text(String content, double x, {double width = 20, String attrs = ''}) =>
    '<Text x="${x}mm" y="0" width="${width}mm" height="5mm" $attrs>$content</Text>';

const String zone =
    'crossDataSet="Data.months" crossLeft="20mm" crossWidth="20mm"';

String detail(String content, {String attrs = zone, String set = 'rows'}) =>
    '<Detail dataSet="$set" height="5mm" $attrs>$content</Detail>';

String titles(String content, {String attrs = 'repeatOnEveryPage="true"'}) =>
    '<GroupHeader height="5mm" $attrs>$content</GroupHeader>';

Map<String, Object?> data(int months, {int rows = 2}) => <String, Object?>{
  'months': <Map<String, Object?>>[
    for (int m = 1; m <= months; m++)
      <String, Object?>{'name': 'M$m', 'field': 'm$m', 'n': m},
  ],
  'rows': <Map<String, Object?>>[
    for (int r = 1; r <= rows; r++)
      <String, Object?>{
        'name': 'R$r',
        for (int m = 1; m <= months; m++) 'm$m': r * 100 + m,
      },
  ],
};

ReportDocumentLayout layout(String xml, Map<String, Object?> data) {
  final ReportDocumentLayout out = QudsReportEngine.fromXml(xml).layout(data);
  expect(out.warnings.where((String w) => !w.startsWith('No font')), isEmpty);
  return out;
}

/// The texts of each page with their left edge in mm.
List<List<String>> pages(ReportDocumentLayout out) => <List<String>>[
  for (final ReportPageLayout p in out.pages)
    <String>[
      for (final ReportTextPrimitive t
          in p.primitives.whereType<ReportTextPrimitive>())
        '${t.text}@${(t.bounds.left / 72 * 25.4).round()}',
    ],
];

void main() {
  final String cells =
      '${text('{{item.name}}', 0)}${text('{{item[Column.field]}}', 20)}';

  test('the zone prints once for each row of the list of columns', () {
    expect(
      pages(
        layout(
          report(
            titles('${text('Name', 0)}${text('{{Column.name}}', 20)}') +
                detail(cells),
          ),
          data(3),
        ),
      ).single,
      <String>[
        ...<String>['Name@0', 'M1@20', 'M2@40', 'M3@60'],
        ...<String>['R1@0', '101@20', '102@40', '103@60'],
        ...<String>['R2@0', '201@20', '202@40', '203@60'],
      ],
    );
  });

  test('what is after the zone goes to the right of the last column', () {
    final String bands = detail('$cells${text('T', 40)}');
    expect(pages(layout(report(bands), data(3, rows: 1))).single, <String>[
      'R1@0',
      '101@20',
      '102@40',
      '103@60',
      'T@80',
    ]);
    expect(pages(layout(report(bands), data(1, rows: 1))).single, <String>[
      'R1@0',
      '101@20',
      'T@40',
    ]);
    expect(pages(layout(report(bands), data(0, rows: 1))).single, <String>[
      'R1@0',
      'T@20',
    ]);
  });

  test('columns that do not fit go to more pages, after all the rows', () {
    final String bands =
        titles('${text('Name', 0)}${text('{{Column.name}}', 20)}') +
        detail('$cells${text('T', 40)}');
    expect(pages(layout(report(bands), data(6, rows: 1))), <List<String>>[
      <String>[
        ...<String>['Name@0', 'M1@20', 'M2@40', 'M3@60', 'M4@80'],
        ...<String>['R1@0', '101@20', '102@40', '103@60', '104@80'],
      ],
      <String>[
        ...<String>['Name@0', 'M5@20', 'M6@40'],
        ...<String>['R1@0', '105@20', '106@40', 'T@60'],
      ],
    ]);
  });

  test('the total does not print alone on a page', () {
    final List<List<String>> out = pages(
      layout(report(detail('$cells${text('T', 40)}')), data(4, rows: 1)),
    );
    expect(out.first, <String>['R1@0', '101@20', '102@40', '103@60']);
    expect(out.last, <String>['R1@0', '104@20', 'T@40']);
  });

  test('the part on the left can print on the first pages only', () {
    final List<List<String>> out = pages(
      layout(
        report(detail(cells, attrs: '$zone crossRepeat="false"')),
        data(6, rows: 1),
      ),
    );
    expect(out.first, <String>['R1@0', '101@20', '102@40', '103@60', '104@80']);
    expect(out.last, <String>['105@0', '106@20']);
  });

  test('rows go down before the columns go across', () {
    final ReportDocumentLayout out = layout(
      report(titles(text('{{Column.name}}', 20)) + detail(cells)),
      data(5, rows: 25),
    );
    expect(out.pages.length, 4);
    expect(pages(out).map((List<String> p) => p.first), <String>[
      'M1@20',
      'M1@20',
      'M5@20',
      'M5@20',
    ]);
  });

  test('one column for each value, with the total of each cell', () {
    const Map<String, Object?> sales = <String, Object?>{
      'sales': <Map<String, Object?>>[
        <String, Object?>{'p': 'A', 'month': 2, 'n': 5},
        <String, Object?>{'p': 'A', 'month': 1, 'n': 3},
        <String, Object?>{'p': 'B', 'month': 2, 'n': 7},
        <String, Object?>{'p': 'A', 'month': 2, 'n': 1},
      ],
    };
    expect(
      pages(
        layout(
          report(
            titles(text('{{Column.month}}', 20), attrs: '') +
                '<GroupHeader level="1" height="0" groupBy="item.p"/>'
                    '<GroupFooter level="1" height="5mm">'
                    '${text('{{Group.Key}}', 0)}'
                    '${text('{{SUM(IF(item.month = Column.month, item.n, 0))}}', 20)}'
                    '${text('{{SUM(item.n)}}', 40)}</GroupFooter>' +
                detail(
                  '',
                  set: 'sales',
                  attrs:
                      'crossDataSet="Data.sales" crossBy="item.month" '
                      'crossSortBy="item.month" crossLeft="20mm" crossWidth="20mm"',
                ).replaceFirst('height="5mm"', 'height="0"'),
          ),
          sales,
        ),
      ).single,
      <String>[
        ...<String>['1@20', '2@40'],
        ...<String>['A@0', '3@20', '6@40', '9@60'],
        ...<String>['B@0', '0@20', '7@40', '7@60'],
      ],
    );
  });

  test('what covers the zone is as wide as the columns', () {
    ReportRect line(int months, {double width = 60}) => layout(
      report(
        detail(
          '$cells<Rectangle x="0" y="0" width="${width}mm" height="5mm" fill="#EEEEEE"/>',
        ),
      ),
      data(months, rows: 1),
    ).pages.first.primitives.whereType<ReportRectPrimitive>().single.bounds;
    double mm(double v) => v / 72 * 25.4;
    expect(mm(line(1).width), closeTo(60, 0.1));
    expect(mm(line(3).width), closeTo(100, 0.1));
    // Already up to the margin.
    expect(mm(line(3, width: 100).width), closeTo(100, 0.1));
  });

  test('conditions and System see the column', () {
    expect(
      pages(
        layout(
          report(
            detail(
              text(
                '{{System.ColumnNumber}}/{{System.ColumnCount}}',
                20,
                attrs: 'visibleWhen="Column.n &lt;&gt; 2"',
              ),
            ),
          ),
          data(3, rows: 1),
        ),
      ).single,
      <String>['1/3@20', '3/3@60'],
    );
  });

  test('scripts run for each column and see the elements next to them', () {
    final String two =
        '<Text name="cell" x="20mm" y="0" width="10mm" height="5mm">'
        '{{item[Column.field]}}</Text>'
        '<Text name="mark" x="30mm" y="0" width="10mm" height="5mm" '
        "beforePrint=\"this.text = cell.text + '/' + Column.name; "
        'total = total + Column.n;">x</Text>';
    final String xml = report(
      detail(two) +
          '<ReportSummary height="5mm">${text('{{total}}', 0)}</ReportSummary>',
      script: 'var total = 0;',
    );
    expect(pages(layout(xml, data(2, rows: 1))).single, <String>[
      ...<String>['101@20', '102@40', '101/M1@30', '102/M2@50'],
      '3@0',
    ]);
  });

  test('a script counts each column once when they need more pages', () {
    final String xml = report(
      '<Detail dataSet="rows" height="5mm" $zone '
      'beforePrint="seen = seen + 1;">$cells</Detail>'
      '<ReportSummary height="5mm">${text('{{seen}}', 0)}</ReportSummary>',
      script: 'var seen = 0;',
    );
    final List<List<String>> out = pages(layout(xml, data(6)));
    expect(out.length, 2);
    expect(out.last.last, '2@0');
  });

  test('a child band has the columns of its host', () {
    expect(
      pages(
        layout(
          report(
            '${detail(cells)}<Child height="5mm">'
            '${text('{{Column.name}}', 20)}</Child>',
          ),
          data(2, rows: 1),
        ),
      ).single,
      <String>['R1@0', '101@20', '102@40', 'M1@20', 'M2@40'],
    );
  });

  test('a list inside another has the columns of the outer one', () {
    final Map<String, Object?> nested = <String, Object?>{
      'months': data(2)['months'],
      'rows': <Map<String, Object?>>[
        <String, Object?>{
          'name': 'R1',
          'lines': <Map<String, Object?>>[
            <String, Object?>{'m1': 1, 'm2': 2},
          ],
        },
      ],
    };
    expect(
      pages(
        layout(
          report(
            '<Section>${detail(text('{{item.name}}', 0))}</Section>'
            '<Section><Detail level="1" dataSet="item.lines" height="5mm">'
            '${text('{{item[Column.field]}}', 20)}</Detail></Section>',
          ),
          nested,
        ),
      ).single,
      <String>['R1@0', '1@20', '2@40'],
    );
  });

  test('the value of a cell can come from a list inside the row', () {
    expect(
      pages(
        layout(
          report(
            detail(text('{{item.values[System.ColumnNumber - 1].v}}', 20)),
          ),
          <String, Object?>{
            'months': data(2)['months'],
            'rows': <Map<String, Object?>>[
              <String, Object?>{
                'values': <Map<String, Object?>>[
                  <String, Object?>{'v': 7},
                  <String, Object?>{'v': 8},
                ],
              },
            ],
          },
        ),
      ).single,
      <String>['7@20', '8@40'],
    );
  });

  for (final String root in <String>['', 'direction="rtl"']) {
    test('Excel has a cell for each value $root', () {
      String part(int months) {
        final Archive zip = ZipDecoder().decodeBytes(
          QudsReportEngine.fromXml(
            report(
              detail(cells)
                  .replaceAll('crossWidth="20mm"', 'crossWidth="8mm"')
                  .replaceAll('width="20.0mm"', 'width="8mm"'),
              root: root,
            ),
          ).exportToExcelSync(data(months, rows: 1)),
        );
        return utf8.decode(
          zip.findFile('xl/worksheets/sheet1.xml')!.content as List<int>,
        );
      }

      // The name and nine columns, each value in its own cell.
      final String sheet = part(9);
      final List<String> values = RegExp(
        r'<c r="([A-Z]+)1"[^>]*><v>(\d+)</v>',
      ).allMatches(sheet).map((RegExpMatch m) => '${m[1]}=${m[2]}').toList();
      expect(values.where((String v) => v.contains('=10')), <String>[
        for (int m = 1; m <= 9; m++) '${'ABCDEFGHIJ'[m]}=10$m',
      ]);
    });
  }

  test('in a subreport, columns that do not fit print below', () {
    final QudsReportEngine engine = QudsReportEngine.fromXml(
      report(
        '<ReportHeader height="10mm"><Subreport report="inner" x="0" y="0" '
        'width="100mm" height="10mm"/></ReportHeader>',
      ),
    );
    engine.template.subreports['inner'] = report(detail(cells));
    expect(pages(engine.layout(data(5, rows: 1))).single, <String>[
      ...<String>['R1@0', '101@20', '102@40', '103@60', '104@80'],
      ...<String>['R1@0', '105@20'],
    ]);
  });

  test('a text of the column wider than the zone still repeats', () {
    final String wide = text('{{item[Column.field]}}', 20, width: 30);
    expect(
      pages(layout(report(detail(wide)), data(2, rows: 1))).single,
      <String>['101@20', '102@40'],
    );
  });

  test('from right to left the columns go to the left', () {
    expect(
      pages(
        layout(
          report(detail(cells), root: 'direction="rtl"'),
          data(2, rows: 1),
        ),
      ).single.map((String s) => s.split('@').last),
      <String>['80', '60', '40'],
    );
  });

  test('a column called column in the data still works', () {
    expect(
      pages(
        layout(
          report(detail(text('{{column}}', 0), attrs: '')),
          const <String, Object?>{
            'rows': <Map<String, Object?>>[
              <String, Object?>{'column': 'x'},
            ],
          },
        ),
      ).single,
      <String>['x@0'],
    );
  });

  test('the attributes are read, written, and checked', () {
    final String xml = report(
      detail(
        cells,
        attrs:
            '$zone crossBy="item.name" crossSortBy="item.n desc" '
            'crossRepeat="false"',
      ),
    );
    final ReportParseResult first = QudsReportXmlParser().parse(xml);
    expect(first.diagnostics, isEmpty);
    final ReportBand b = QudsReportXmlParser()
        .parse(const QudsReportXmlWriter().write(first.template))
        .template
        .detail!;
    expect(b.crossDataSet, 'Data.months');
    expect(b.crossBy, 'item.name');
    expect(b.crossSortBy, 'item.n desc');
    expect(b.crossRepeat, isFalse);
    expect(b.crossWidth, closeTo(56.7, 0.05));
    expect(b.copy().crossLeft, b.crossLeft);

    List<String> problems(String attrs, [String content = '']) =>
        QudsReportXmlParser()
            .parse(report(detail(content, attrs: attrs)))
            .diagnostics
            .map((ReportDiagnostic d) => d.message)
            .toList();
    expect(problems('crossDataSet="Data.months"').single, contains('width'));
    expect(
      problems(
        zone,
        '<Table x="0" y="0" width="50mm" height="5mm"><Columns>'
        '<Column width="50mm">A</Column></Columns><Row><Cell>x</Cell></Row></Table>',
      ).single,
      contains('table'),
    );
    expect(
      problems(zone.replaceFirst('Width="20mm"', 'Width="90mm"')).single,
      contains('do not fit'.replaceFirst('do', 'does')),
    );
  });

  test('test data and suggestions know the columns', () {
    final ReportTemplate t = QudsReportXmlParser()
        .parse(report(detail(cells + text('{{Column.title}}', 20))))
        .template;
    final Map<String, Object?> mock = ReportMockData.infer(t);
    expect((mock['months']! as List<Object?>).first, contains('title'));
    expect(
      ((mock['rows']! as List<Object?>).first! as Map<Object?, Object?>).keys,
      isNot(contains('title')),
    );
    final ReportCompleter all = ReportCompleter(
      template: t,
      data: data(2),
      band: t.detail,
    );
    expect(
      all
          .complete('{{Column.', 9)!
          .items
          .map((ReportCompletionItem i) => i.label),
      containsAll(<String>['name', 'field']),
    );
  });
}

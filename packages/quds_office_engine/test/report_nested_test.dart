import 'dart:typed_data';

import 'package:quds_office_engine/quds_reports.dart';
import 'package:test/test.dart';

String report(String bands, {String extra = ''}) =>
    '<QudsReport pageWidth="100mm" pageHeight="100mm" margin="10mm">$extra'
    '<Bands>$bands</Bands></QudsReport>';

String text(String value, {double y = 0}) =>
    '<Text x="0" y="${y}mm" width="60mm" height="5mm">$value</Text>';

List<List<String>> pages(ReportDocumentLayout layout) => <List<String>>[
  for (final ReportPageLayout p in layout.pages)
    <String>[
      for (final ReportPrimitive x in p.primitives)
        if (x is ReportTextPrimitive) x.text,
    ],
];

Iterable<String> warnings(ReportDocumentLayout layout) =>
    layout.warnings.where((String w) => !w.startsWith('No font'));

ReportDocumentLayout print(
  String xml,
  Map<String, Object?> data, {
  Map<String, String> subreports = const <String, String>{},
}) {
  final QudsReportEngine engine = QudsReportEngine.fromXml(xml);
  engine.template.subreports.addAll(subreports);
  return engine.layout(data);
}

const Map<String, Object?> orders = <String, Object?>{
  'orders': <Object?>[
    <String, Object?>{
      'id': 1,
      'lines': <Object?>[
        <String, Object?>{
          'ref': 'A',
          'qty': 2,
          'lots': <Object?>[
            <String, Object?>{'lot': 'L1'},
            <String, Object?>{'lot': 'L2'},
          ],
        },
        <String, Object?>{'ref': 'B', 'qty': 3, 'lots': <Object?>[]},
      ],
    },
    <String, Object?>{'id': 2, 'lines': <Object?>[]},
    <String, Object?>{
      'id': 3,
      'lines': <Object?>[
        <String, Object?>{'ref': 'C', 'qty': 4},
      ],
    },
  ],
};

final String threeLevels = report('''
<Section dataSet="orders"><Detail height="5mm">${text('Order {{item.id}}')}</Detail></Section>
<Section dataSet="item.lines">
<GroupHeader height="5mm">${text('Head {{Parent.id}}')}</GroupHeader>
<Detail level="1" height="5mm">${text('{{Parent.id}}-{{item.ref}}')}</Detail>
<GroupFooter height="5mm">${text('Sum {{SUM(item.qty)}}/{{SUM(item.lines.qty)}}')}</GroupFooter>
</Section>
<Section dataSet="item.lots"><Detail level="2" height="5mm">${text('{{Parent.Parent.id}}-{{Parent.ref}}-{{item.lot}}')}</Detail></Section>
''');

void main() {
  test('a list prints inside each row of another, down to any level', () {
    final ReportDocumentLayout out = print(threeLevels, orders);
    expect(warnings(out), isEmpty);
    expect(pages(out).expand((List<String> p) => p), <String>[
      'Order 1', 'Head 1', '1-A', '1-A-L1', '1-A-L2', '1-B', 'Sum 5/5', //
      'Order 2', //
      'Order 3', 'Head 3', '3-C', 'Sum 4/4',
    ]);
  });

  test('flat tables are joined with a filter', () {
    final ReportDocumentLayout out = print(
      report('''
<Section dataSet="docs"><Detail height="5mm">${text('{{item.id}}')}</Detail></Section>
<Section dataSet="lines"><Detail level="1" filter="item.doc = Parent.id" sortBy="item.n" height="5mm">${text('{{Parent.id}}:{{item.n}} of {{System.RowCount}}')}</Detail></Section>
<Section dataSet="docs"><Detail height="5mm">${text('again {{item.id}}')}</Detail></Section>
'''),
      <String, Object?>{
        'docs': <Object?>[
          <String, Object?>{'id': 'x'},
          <String, Object?>{'id': 'y'},
        ],
        'lines': <Object?>[
          <String, Object?>{'doc': 'y', 'n': 2},
          <String, Object?>{'doc': 'x', 'n': 1},
          <String, Object?>{'doc': 'y', 'n': 1},
        ],
      },
    );
    expect(pages(out).single, <String>[
      'x', 'x:1 of 1', 'y', 'y:1 of 2', 'y:2 of 2', 'again x', 'again y', //
    ]);
  });

  test('headers of every level repeat on the next pages', () {
    final ReportDocumentLayout out = print(
      report('''
<Section dataSet="docs">
<GroupHeader height="5mm" repeatOnEveryPage="true">${text('Docs')}</GroupHeader>
<Detail height="5mm">${text('{{item.id}}')}</Detail></Section>
<Section dataSet="item.lines">
<GroupHeader height="5mm" repeatOnEveryPage="true">${text('Lines of {{Parent.id}}')}</GroupHeader>
<Detail level="1" height="5mm">${text('{{item.n}}')}</Detail></Section>
<PageFooter height="5mm">${text('{{SUM(docs.id)}}')}</PageFooter>
'''),
      <String, Object?>{
        'docs': <Object?>[
          <String, Object?>{
            'id': 7,
            'lines': <Object?>[
              for (int i = 0; i < 20; i++) <String, Object?>{'n': i},
            ],
          },
        ],
      },
    );
    final List<List<String>> p = pages(out);
    expect(p, hasLength(3));
    expect(p.first.take(3), <String>['Docs', '7', 'Lines of 7']);
    expect(p[1].take(3), <String>['Docs', 'Lines of 7', '8']);
    expect(p.last.take(2), <String>['Docs', 'Lines of 7']);
    // The footer adds up the outer rows of its page.
    expect(p.first.last, '7');
  });

  test('a table inside a list prints once per row of the outer one', () {
    final ReportDocumentLayout out = print(
      report('''
<Section dataSet="orders"><Detail height="5mm">${text('{{item.id}}')}</Detail></Section>
<Section dataSet="item.lines"><Detail level="1" height="10mm">
<Table x="0" y="0" width="60mm" height="10mm"><Columns><Column header="Ref" width="60mm"/></Columns><Row><Cell field="item.ref"/></Row></Table>
</Detail></Section>'''),
      orders,
    );
    expect(pages(out).single, <String>[
      '1', 'Ref', 'A', 'B', '2', '3', 'Ref', 'C', //
    ]);
  });

  test('a list under a table is reported', () {
    final String xml = report('''
<Section dataSet="orders"><Detail height="10mm">
<Table x="0" y="0" width="60mm" height="10mm"><Columns><Column header="Id" width="60mm"/></Columns><Row><Cell field="item.id"/></Row></Table>
</Detail></Section>
<Section dataSet="item.lines"><Detail level="1" height="5mm">${text('x')}</Detail></Section>''');
    expect(warnings(print(xml, orders)).single, contains('rows of a table'));
    expect(
      QudsReportEngine.fromXml(xml).validate().map(
        (ReportDiagnostic d) => d.message,
      ),
      contains(contains('has a table')),
    );
  });

  test('a join gives the rows that the filter gives, of any type', () {
    List<String> run(String filter) => pages(
      print(
        report('''
<Section dataSet="docs"><Detail height="1mm">${text('{{item.k}}')}</Detail></Section>
<Section dataSet="lines"><Detail level="1" filter="$filter" height="1mm">${text('{{Parent.k}}:{{item.n}}')}</Detail></Section>'''),
        <String, Object?>{
          'docs': <Object?>[
            for (final Object? k in <Object?>[1, '1', '01', 2.0, null, 'a'])
              <String, Object?>{'k': k},
          ],
          'lines': <Object?>[
            for (int i = 0; i < 40; i++)
              <String, Object?>{
                'n': i,
                'k': <Object?>[1, '1', '01', 1.0, null, 'a', 'A', 2][i % 8],
              },
          ],
        },
      ),
    ).expand((List<String> p) => p).toList();
    final List<String> joined = run('Parent.k = item.k and item.n &gt; 7');
    expect(joined, contains('a:13'));
    expect(joined, run('not (item.k != Parent.k) and item.n &gt; 7'));
  });

  test('totals in a row are those of its own list', () {
    final ReportDocumentLayout out = print(
      report('''
<Section dataSet="orders"><Detail height="5mm">${text('{{item.id}}: {{COUNT(item.lines)}} {{SUM(item.lines.qty)}} {{COUNT(item.lines.lots.lot)}}')}</Detail>
<GroupFooter height="5mm">${text('{{SUM(item.lines.qty)}} {{SUM(item.id)}}')}</GroupFooter></Section>'''),
      <String, Object?>{
        'orders': <Object?>[
          ...orders['orders']! as List<Object?>,
          <String, Object?>{'id': 4, 'lines': null},
        ],
      },
    );
    expect(pages(out).single, <String>[
      '1: 2 5 2', '2: 0 0 0', '3: 1 4 0', '4: 0 0 0', '9 10', //
    ]);
  });

  test('a row goes to the next page with the start of its list', () {
    final String xml = report('''
<Section dataSet="orders"><Detail height="5mm">${text('{{item.id}}')}</Detail></Section>
<Section dataSet="item.lines"><GroupHeader height="5mm">${text('Head')}</GroupHeader>
<Detail level="1" height="5mm">${text('{{item.n}}')}</Detail></Section>''');
    Map<String, Object?> data(int before) => <String, Object?>{
      'orders': <Object?>[
        for (int i = 0; i < before; i++) <String, Object?>{'id': 'x'},
        <String, Object?>{
          'id': 'last',
          'lines': <Object?>[
            <String, Object?>{'n': 1},
          ],
        },
      ],
    };
    final int full = pages(print(xml, data(40))).first.length;
    expect(pages(print(xml, data(full - 3))), hasLength(1));
    final List<List<String>> two = pages(print(xml, data(full - 2)));
    expect(two.last, <String>['last', 'Head', '1']);
  });

  test('a band does not keep the space of a document that is not there', () {
    ReportDocumentLayout out(String shrink) => print(
      report(
        '<Detail dataSet="orders" height="12mm">${text('{{item.id}}')}'
        '<WordDocument x="0" y="5mm" width="60mm" height="7mm" canShrink="$shrink" src="{{item.notes}}"/></Detail>',
      ),
      orders,
    );
    double second(String shrink) => out(shrink).pages.first.primitives
        .whereType<ReportTextPrimitive>()
        .elementAt(1)
        .bounds
        .top;
    expect(second('false') - second('true'), closeTo(7 * 72 / 25.4, 0.1));
    expect(warnings(out('true')), isEmpty);
  });

  test('levels survive the XML, and only whole numbers are taken', () {
    final ReportTemplate t = QudsReportXmlParser()
        .parse(threeLevels)
        .templateOrThrow;
    final ReportParseResult back = QudsReportXmlParser().parse(
      const QudsReportXmlWriter().write(t),
    );
    expect(back.diagnostics, isEmpty);
    expect(
      <int>[for (final ReportSection s in back.template.sections) s.detail!.level],
      <int>[0, 1, 2],
    );
    expect(t.childSections(null), <int>[0]);
    expect(t.parentSection(2), 1);
    expect(
      t.rowPath(t.bandIn(ReportBandKind.detail, 2)!),
      'orders.lines.lots',
    );
    expect(
      QudsReportXmlParser()
          .parse(threeLevels.replaceFirst('level="1"', 'level="x"'))
          .hasErrors,
      isTrue,
    );
  });

  test('sample data and suggestions know the lists inside rows', () {
    final ReportTemplate t = QudsReportXmlParser()
        .parse(threeLevels)
        .templateOrThrow;
    final Map<String, Object?> mock = ReportMockData.infer(t, rows: 2);
    final Map<String, Object?> order =
        (mock['orders']! as List<Object?>).first! as Map<String, Object?>;
    expect(order['id'], isNotNull);
    final Map<String, Object?> line =
        (order['lines']! as List<Object?>).first! as Map<String, Object?>;
    expect(line.keys, containsAll(<String>['ref', 'qty', 'lots']));
    expect(
      ((line['lots']! as List<Object?>).first! as Map<String, Object?>).keys,
      <String>['lot'],
    );
    expect(mock.keys, <String>['orders']);
    expect(warnings(QudsReportEngine(t).layout(mock)), isEmpty);

    List<String> at(String code) => ReportCompleter(
      template: t,
      band: t.bandIn(ReportBandKind.detail, 2),
      data: orders,
    ).complete(code, code.length, expression: true, force: true)!.items.map(
      (ReportCompletionItem i) => i.insert,
    ).toList();
    expect(at('item.'), contains('lot'));
    expect(at('Parent.'), containsAll(<String>['ref', 'qty', 'Parent']));
    expect(at('Parent.Parent.'), containsAll(<String>['id', 'lines']));
    expect(at('Par'), contains('Parent'));
  });

  test('scripts read Parent, and cannot change it', () {
    final String xml = report('''
<Section dataSet="orders"><Detail height="5mm">${text('{{item.id}}')}</Detail></Section>
<Section dataSet="item.lines"><Detail level="1" height="5mm"><Text name="a" x="0" y="0" width="60mm" height="5mm" beforePrint="this.text = Parent.id + '/' + item.ref">-</Text></Detail></Section>''');
    final ReportDocumentLayout out = print(xml, orders);
    expect(warnings(out), isEmpty);
    expect(pages(out).single, contains('3/C'));
    expect(QudsReportEngine.fromXml(xml).validate(), isEmpty);
  });

  test('many flat lines are matched to their rows in reasonable time', () {
    final Stopwatch watch = Stopwatch()..start();
    print(
      report('''
<Section dataSet="docs"><Detail height="5mm">${text('{{item.id}}')}</Detail></Section>
<Section dataSet="lines"><Detail level="1" filter="item.doc = Parent.id" height="5mm">${text('{{item.n}}')}</Detail></Section>'''),
      <String, Object?>{
        'docs': <Object?>[
          for (int i = 0; i < 500; i++) <String, Object?>{'id': i},
        ],
        'lines': <Object?>[
          for (int i = 0; i < 5000; i++)
            <String, Object?>{'doc': i % 500, 'n': i},
        ],
      },
    );
    printOnFailure('${watch.elapsedMilliseconds} ms');
    expect(watch.elapsedMilliseconds, lessThan(3000));
  });

  group('subreports', () {
    final String child = report(
      '<PageHeader height="5mm">${text('Child')}</PageHeader>'
      '<Detail dataSet="items" height="5mm">${text('{{item.n}} {{Parent.id}} {{Variables.who}}')}</Detail>'
      '<PageFooter height="5mm">${text('End {{System.PageNumber}}/{{System.TotalPages}}')}</PageFooter>',
    );
    String host(String attributes) => report(
      '<Detail dataSet="docs" height="10mm"$attributes>${text('{{item.id}}')}'
      '<Subreport x="0" y="5mm" width="60mm" height="5mm" template="c" dataSet="item.lines"/>'
      '</Detail><ReportSummary height="5mm">${text('Last')}</ReportSummary>',
      extra: '<Variables><Var name="who" value="me"/></Variables>',
    );
    Map<String, Object?> docs(List<int> counts) => <String, Object?>{
      'docs': <Object?>[
        for (int d = 0; d < counts.length; d++)
          <String, Object?>{
            'id': 'd$d',
            'lines': <Object?>[
              for (int i = 0; i < counts[d]; i++) <String, Object?>{'n': i},
            ],
          },
      ],
    };

    test('take only the height they need, one after another', () {
      final ReportDocumentLayout out = print(
        host(''),
        docs(<int>[2, 1]),
        subreports: <String, String>{'c': child},
      );
      expect(warnings(out), isEmpty);
      expect(pages(out), <List<String>>[
        <String>[
          'd0', 'Child', '0 d0 me', '1 d0 me', 'End 1/1', //
          'd1', 'Child', '0 d1 me', 'End 1/1', 'Last',
        ],
      ]);
    });

    test('go on over the next pages, cut between bands', () {
      final ReportDocumentLayout out = print(
        host(''),
        docs(<int>[2, 40]),
        subreports: <String, String>{'c': child},
      );
      expect(warnings(out), isEmpty);
      final List<List<String>> p = pages(out);
      expect(p, hasLength(5));
      // The second starts under the first instead of on a new page.
      expect(p.first, contains('0 d1 me'));
      expect(
        p
            .expand((List<String> l) => l)
            .where((String s) => s.endsWith(' d1 me')),
        <String>[for (int i = 0; i < 40; i++) '$i d1 me'],
      );
      expect(p.last.last, 'Last');
      for (final ReportPageLayout page in out.pages) {
        expect(page.primitives, isNotEmpty);
        for (final ReportPrimitive x in page.primitives) {
          expect(x.bounds.bottom, lessThan(out.pageHeight));
        }
      }
    });

    test('of a band kept together start on a new page', () {
      final ReportDocumentLayout out = print(
        host(' keepTogether="true"'),
        docs(<int>[8, 8]),
        subreports: <String, String>{'c': child},
      );
      expect(pages(out), hasLength(2));
      expect(pages(out).last.first, 'd1');
    });

    test('inside themselves are reported', () {
      final String a = report(
        '<Detail height="5mm"><Subreport x="0" y="0" width="60mm" height="5mm" template="b"/></Detail>',
      );
      final ReportDocumentLayout out = print(
        a,
        const <String, Object?>{},
        subreports: <String, String>{
          'b': a.replaceAll('"b"', '"c"'),
          'c': a,
        },
      );
      expect(warnings(out).single, contains('refers to itself'));
    });

    test('reach Word, and give sample data to the preview', () {
      final QudsReportEngine engine = QudsReportEngine.fromXml(host(''));
      engine.template.subreports['c'] = child;
      final Map<String, Object?> mock = ReportMockData.infer(
        engine.template,
        rows: 1,
      );
      final Object? lines =
          ((mock['docs']! as List<Object?>).first!
              as Map<String, Object?>)['lines'];
      expect((lines! as List<Object?>).first, containsPair('n', isNotNull));
      final Uint8List docx = engine.exportToWordSync(docs(<int>[1]));
      expect(docx, isNotEmpty);
      expect(
        engine.layout(docs(<int>[1])).flow.whereType<ReportFlowBand>().any(
          (ReportFlowBand b) => b.items.any(
            (ReportFlowItem i) => i is ReportFlowText && i.text == '0 d0 me',
          ),
        ),
        isTrue,
      );
    });
  });
}

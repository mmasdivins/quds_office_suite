import 'package:quds_office_engine/pdf_widgets.dart' show Code39Encoder;
import 'package:quds_office_engine/quds_reports.dart';
import 'package:test/test.dart';

const double mm = 72 / 25.4;

String report(String bands) =>
    '<QudsReport pageWidth="100mm" pageHeight="100mm">'
    '<Settings><Margins top="0" bottom="0" left="0" right="0"/></Settings><Bands>$bands</Bands></QudsReport>';

ReportDocumentLayout print(String bands, [Map<String, Object?>? data]) =>
    QudsReportEngine.fromXml(report(bands)).layout(data ?? const {});

List<ReportRectPrimitive> rects(ReportDocumentLayout out, [int page = 0]) =>
    out.pages[page].primitives.whereType<ReportRectPrimitive>().toList();

List<String> texts(ReportDocumentLayout out) => <String>[
  for (final ReportPageLayout p in out.pages)
    for (final ReportTextPrimitive t
        in p.primitives.whereType<ReportTextPrimitive>())
      t.text,
];

Iterable<String> warnings(ReportDocumentLayout layout) =>
    layout.warnings.where((String w) => !w.startsWith('No font'));

String box(String name, double x, String extra, String text, {double y = 0}) =>
    '<Text name="$name" x="${x}mm" y="${y}mm" width="20mm" height="5mm" borderWidth="1pt" $extra>$text</Text>';

void main() {
  final String long = List<String>.filled(30, 'word').join(' ');

  group('stretch', () {
    test('boxes are as tall as the tallest one of their band', () {
      final List<ReportRectPrimitive> r = rects(
        print(
          '<Detail height="6mm">${box('a', 0, '', long)}'
          '${box('b', 20, 'stretch="true" verticalAlignment="bottom"', 'x')}${box('c', 40, '', 'x')}'
          '<Line x1="70mm" y1="0" x2="70mm" y2="5mm" stretch="true"/></Detail>',
        ),
      );
      expect(r[0].bounds.height, greaterThan(10 * mm));
      expect(r[1].bounds.height, closeTo(r[0].bounds.height, 0.01));
      expect(r[2].bounds.height, closeTo(5 * mm, 0.01));
    });

    test('text keeps its vertical align, and vertical lines grow', () {
      final ReportDocumentLayout out = print(
        '<Detail height="6mm">${box('a', 0, '', long)}'
        '${box('b', 20, 'stretch="true" verticalAlignment="bottom"', 'x')}'
        '<Line x1="70mm" y1="0" x2="70mm" y2="5mm" stretch="true"/>'
        '<Line x1="0" y1="1mm" x2="70mm" y2="1mm" stretch="true"/></Detail>',
      );
      final double h = rects(out).first.bounds.height;
      final ReportTextPrimitive t = out.pages.first.primitives
          .whereType<ReportTextPrimitive>()
          .last;
      expect(t.firstLineTop, greaterThan(h / 2));
      final List<ReportLinePrimitive> l = out.pages.first.primitives
          .whereType<ReportLinePrimitive>()
          .toList();
      expect(l[0].y2, closeTo(h, 0.01));
      expect(l[1].y2, closeTo(1 * mm, 0.01));
    });

    test('what is below an element stays below it', () {
      final List<ReportRectPrimitive> r = rects(
        print(
          '<Detail height="12mm">${box('a', 0, '', long)}'
          '${box('b', 20, 'stretch="true"', 'x')}${box('c', 20, 'stretch="true"', 'x', y: 6)}</Detail>',
        ),
      );
      expect(r[1].bounds.bottom, lessThanOrEqualTo(r[2].bounds.top));
      expect(r[1].bounds.bottom, closeTo(r[0].bounds.bottom, 0.01));
      expect(r[2].bounds.height, closeTo(5 * mm, 0.01));
    });

    test('scripts and expressions run once', () {
      final ReportDocumentLayout out = QudsReportEngine.fromXml(
        '<QudsReport pageWidth="100mm" pageHeight="100mm">'
        '<Settings><Margins top="0" bottom="0" left="0" right="0"/></Settings><Script>var n = 0; function next() { n = n + 1; return n; }</Script><Bands>'
        '<Detail height="6mm">${box('a', 0, '', long)}${box('b', 20, 'stretch="true"', '{{next()}}')}'
        '${box('c', 40, '', '{{next()}}')}</Detail></Bands></QudsReport>',
      ).layout(const <String, Object?>{});
      expect(warnings(out), isEmpty);
      expect(texts(out).skip(1), <String>['1', '2']);
    });

    test('a stretched box goes on over the pages', () {
      final String huge = List<String>.filled(900, 'word').join(' ');
      final ReportDocumentLayout out = print(
        '<Detail height="6mm">${box('a', 0, '', huge)}${box('b', 20, 'stretch="true" borderSides="left"', 'x')}</Detail>',
      );
      expect(out.pages.length, greaterThan(2));
      for (int i = 0; i < out.pages.length; i++) {
        final List<ReportRectPrimitive> r = rects(out, i);
        expect(r, hasLength(2));
        expect(r[1].bounds.height, closeTo(r[0].bounds.height, 1.1));
      }
    });
  });

  group('border on some sides', () {
    test('prints a line for each side', () {
      final List<ReportRectPrimitive> r = rects(
        print(
          '<Detail height="6mm">${box('a', 10, 'borderSides="bottom left" borderColor="#FF0000"', 'x')}</Detail>',
        ),
      );
      expect(r, hasLength(2));
      expect(r.every((ReportRectPrimitive p) => p.stroke == null), isTrue);
      final ReportRect bottom = r[0].bounds.height < 2 ? r[0].bounds : r[1].bounds;
      final ReportRect left = r[0].bounds.height < 2 ? r[1].bounds : r[0].bounds;
      expect(bottom.top, closeTo(5 * mm - 0.5, 0.01));
      expect(bottom.width, closeTo(20 * mm + 1, 0.01));
      expect(left.left, closeTo(10 * mm - 0.5, 0.01));
      expect(left.width, closeTo(1, 0.01));
    });

    test('keeps the background, and none has no lines', () {
      final List<ReportRectPrimitive> r = rects(
        print(
          '<Detail height="6mm">${box('a', 0, 'borderSides="none" background="#EEEEEE"', 'x')}</Detail>',
        ),
      );
      expect(r.single.stroke, isNull);
      expect(r.single.fill, isNotNull);
    });

    test('texts with runs have their background and border', () {
      final List<ReportRectPrimitive> r = rects(
        print(
          '<Detail height="6mm"><Text x="0" y="0" width="20mm" height="5mm" background="#EEEEEE" borderWidth="1pt" borderSides="top"><Run bold="true">x</Run></Text></Detail>',
        ),
      );
      expect(r, hasLength(2));
    });
  });

  group('hide zeros', () {
    const Map<String, Object?> data = <String, Object?>{
      'rows': <Object?>[
        <String, Object?>{'n': 0, 'm': 5},
        <String, Object?>{'n': 2.5, 'm': 0},
      ],
    };

    test('in texts, also with a format or with other text', () {
      final ReportDocumentLayout out = print(
        '<Detail dataSet="rows" height="6mm">'
        '${box('a', 0, 'hideZeros="true"', '{{item.n | n2}}')}'
        '${box('b', 20, 'hideZeros="true" format="n2"', '{{item.n}}')}'
        '${box('c', 40, 'hideZeros="true"', 'n={{item.n}} m={{item.m}}')}'
        '${box('d', 60, '', '{{item.n}}')}</Detail>',
        data,
      );
      expect(texts(out), <String>[
        'n= m=5', '0', //
        '2.50', '2.50', 'n=2.5 m=', '2.5',
      ]);
    });

    test('in the cells of a table, but not in its totals', () {
      final ReportDocumentLayout out = print(
        '<Detail dataSet="rows" height="10mm"><Table x="0" y="0" width="60mm" showHeader="false"><Columns><Column/><Column/></Columns>'
        '<RowTemplate><Cell field="item.n" hideZeros="true"/><Cell field="item.m"/></RowTemplate>'
        '</Table></Detail>',
        data,
      );
      expect(texts(out), <String>['5', '2.5', '0']);
    });
  });

  group('code 39', () {
    /// Reads the widths of the bars back.
    String decode(List<bool> modules) {
      final List<int> runs = <int>[];
      final int first = modules.indexOf(true);
      final int last = modules.lastIndexOf(true);
      var size = 0;
      for (int i = first; i <= last; i++) {
        size++;
        if (i == last || modules[i + 1] != modules[i]) {
          runs.add(size);
          size = 0;
        }
      }
      // From the specification: the bars of 1 to 0 by two out of five, the
      // wide space tells the group.
      const Map<String, String> table = <String, String>{
        'nwnnwnwnn': '*', 'wnnwnnnnw': '1', 'nnnwwnwnn': '0', //
        'wnnnnwnnw': 'A', 'nwnnnnwnw': '-', 'wwwnnnnnn': 'W',
        'nnnnwnwwn': 'T', 'nwnwnwnnn': r'$', 'nnnwnwnwn': '%',
        'wnnnwnnwn': 'O',
      };
      final StringBuffer out = StringBuffer();
      for (int i = 0; i < runs.length; i += 10) {
        out.write(
          table[runs.sublist(i, i + 9).map((int w) => w > 2 ? 'w' : 'n').join()] ??
              '?',
        );
      }
      return out.toString();
    }

    test('encodes between its start and stop characters', () {
      expect(decode(const Code39Encoder().encode('A10-WTO')), '*A10-WTO*');
      expect(decode(const Code39Encoder().encode(r'$%')), r'*$%*');
    });

    test('each character has three wide elements, all different', () {
      final Set<String> seen = <String>{};
      for (final String c in r'0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-. $/+%'.split('')) {
        final List<bool> m = const Code39Encoder().encode(c);
        expect(m, hasLength(40 + 3 * (6 * 2 + 3 * 5) + 2 * 2));
        seen.add(m.map((bool b) => b ? 1 : 0).join());
      }
      expect(seen, hasLength(43));
    });

    test('prints with the text that a reader gives', () {
      final ReportDocumentLayout out = print(
        '<Detail height="16mm"><Barcode x="0" y="0" width="60mm" height="12mm" symbology="code39" value="ref-1"/></Detail>',
      );
      expect(texts(out), <String>['REF-1']);
      expect(warnings(out), isEmpty);
      expect(
        out.pages.first.primitives.whereType<ReportBarcodePrimitive>(),
        hasLength(1),
      );
    });

    test('warns about characters that it does not have', () {
      final ReportDocumentLayout out = print(
        '<Detail height="16mm"><Barcode x="0" y="0" width="60mm" height="12mm" symbology="code39" value="ñ*"/></Detail>',
      );
      expect(warnings(out).single, contains('Code 39 allows'));
    });
  });

  test('number patterns can have optional decimals', () {
    const ReportFormatter f = ReportFormatter(
      defaults: ReportFormatDefaults(decimalSeparator: ',', groupSeparator: '.'),
    );
    String format(num value, String pattern) =>
        f.format(ReportNumber(value), pattern);
    expect(format(939.46, '#,##0.00##'), '939,46');
    expect(format(1939.4, '#,##0.00##'), '1.939,40');
    expect(format(0.12345, '#,##0.00##'), '0,1235');
    expect(format(-5, '#,##0.00##'), '-5,00');
    expect(format(5, '#,##0.##'), '5');
    expect(format(5.5, '#,##0.##'), '5,5');
    expect(format(100, '#,##0'), '100');
    expect(format(1234.5, '#,##0.00'), '1.234,50');
    expect(format(7, '000.0#'), '007,0');
  });

  test('FORMAT takes the number of decimals from the data', () {
    final ReportDocumentLayout out = print(
      '<Detail height="6mm" dataSet="Data.lines">'
      '<Text x="0" y="0" width="90mm" height="5mm">{{FORMAT(item.amount, Data.currency[0].decimals)}}</Text></Detail>',
      <String, Object?>{
        'currency': <Map<String, Object?>>[
          <String, Object?>{'decimals': 2.0},
        ],
        'lines': <Map<String, Object?>>[
          <String, Object?>{'amount': 2574.3},
          <String, Object?>{'amount': 10000},
          <String, Object?>{'amount': -0.5},
        ],
      },
    );
    expect(texts(out), <String>['2,574.30', '10,000.00', '-0.50']);
    final ReportDocumentLayout whole = print(
      '<Detail height="6mm"><Text x="0" y="0" width="90mm" height="5mm">{{FORMAT(2574.3, 0)}}</Text></Detail>',
    );
    expect(texts(whole), <String>['2,574']);
  });

  test('the runs of a text keep the spaces between them', () {
    const String bands =
        '<Detail height="6mm"><Text x="0" y="0" width="90mm" height="5mm">'
        '<Run bold="true">Company, S.L.</Run><Run> - Street, 85</Run>'
        '<Run>\n  end\n</Run></Text></Detail>';
    final QudsReportEngine engine = QudsReportEngine.fromXml(report(bands));
    List<String> runs(ReportTemplate t) => <String>[
      for (final ReportTextRun r
          in (t.detail!.elements.single as ReportTextElement).runs)
        r.text,
    ];
    expect(runs(engine.template), <String>[
      'Company, S.L.',
      ' - Street, 85',
      'end',
    ]);
    expect(
      runs(QudsReportXmlParser().parse(engine.toXml()).templateOrThrow),
      runs(engine.template),
    );
  });

  test('the new properties are saved, and only when they are set', () {
    final ReportTemplate t = QudsReportXmlParser()
        .parse(
          report(
            '<Detail height="20mm">${box('a', 0, 'stretch="true" hideZeros="true" borderSides="top, right"', 'x')}'
            '${box('b', 20, '', 'x')}'
            '<Rectangle x="50mm" y="0" width="5mm" height="5mm" stretch="true"/>'
            '<Barcode x="60mm" y="0" width="30mm" height="9mm" symbology="code39" value="A"/>'
            '<WordDocument x="0" y="9mm" width="9mm" height="5mm" src="w" stretch="true" borderWidth="1pt" borderSides="none"/>'
            '<Image x="10mm" y="9mm" width="9mm" height="5mm" src="i" borderWidth="1pt" borderSides="left"/></Detail>',
          ),
        )
        .templateOrThrow;
    final String xml = QudsReportXmlWriter().write(t);
    expect('stretch="true"'.allMatches(xml), hasLength(3));
    expect('hideZeros'.allMatches(xml), hasLength(1));
    expect(
      RegExp('borderSides="([^"]*)"').allMatches(xml).map((Match m) => m[1]),
      <String>['top right', 'none', 'left'],
    );
    final ReportParseResult again = QudsReportXmlParser().parse(xml);
    expect(QudsReportXmlWriter().write(again.templateOrThrow), xml);
    expect(QudsReportXmlWriter().write(t.copy()), xml);
  });
}

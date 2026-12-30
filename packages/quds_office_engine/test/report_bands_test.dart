import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

const double mm = 72 / 25.4;

String report(String bands, {String attributes = ''}) =>
    '<QudsReport pageWidth="100mm" pageHeight="100mm" $attributes>'
    '<Settings><Margins top="0" bottom="0" left="0" right="0"/></Settings><Bands>$bands</Bands></QudsReport>';

ReportDocumentLayout print(
  String bands, [
  Map<String, Object?>? data,
  String attributes = '',
]) => QudsReportEngine.fromXml(
  report(bands, attributes: attributes),
).layout(data ?? const {});

/// Every text with its place: `page:text@x,y` in whole millimeters.
List<String> places(ReportDocumentLayout out) => <String>[
  for (final ReportPageLayout p in out.pages)
    for (final ReportTextPrimitive t
        in p.primitives.whereType<ReportTextPrimitive>())
      '${p.pageNumber}:${t.text}@${(t.bounds.left / mm).round()},${(t.bounds.top / mm).round()}',
];

List<String> texts(ReportDocumentLayout out) => <String>[
  for (final ReportPageLayout p in out.pages)
    for (final ReportTextPrimitive t
        in p.primitives.whereType<ReportTextPrimitive>())
      t.text,
];

Iterable<String> warnings(ReportDocumentLayout layout) =>
    layout.warnings.where((String w) => !w.startsWith('No font'));

String text(String content, {double x = 0, double y = 0, String extra = ''}) =>
    '<Text x="${x}mm" y="${y}mm" width="20mm" height="5mm" $extra>$content</Text>';

Map<String, Object?> items(int n) => <String, Object?>{
  'items': <Object?>[
    for (int i = 1; i <= n; i++) <String, Object?>{'n': i, 'note': i.isEven},
  ],
};

void main() {
  group('columns', () {
    String detail(String attributes, {String more = ''}) =>
        '<Detail dataSet="items" height="10mm" $attributes>${text('{{item.n}}', extra: 'canGrow="true"')}$more</Detail>';

    test('rows print side by side, then the next line', () {
      final ReportDocumentLayout out = print(
        detail('columns="3" columnWidth="30mm" columnGap="5mm"'),
        items(5),
      );
      expect(places(out), <String>[
        '1:1@0,0', '1:2@35,0', '1:3@70,0', '1:4@0,10', '1:5@35,10', //
      ]);
      expect(warnings(out), isEmpty);
    });

    test('without a width they share the page', () {
      expect(places(print(detail('columns="4"'), items(2))), <String>[
        '1:1@0,0', '1:2@25,0', //
      ]);
    });

    test('down fills the page first', () {
      final List<String> p = places(
        print(detail('columns="2" columnOrder="down"'), items(23)),
      );
      expect(p[9], '1:10@0,90');
      expect(p[10], '1:11@50,0');
      expect(p[19], '1:20@50,90');
      expect(p[20], '2:21@0,0');
      expect(p[22], '2:23@0,20');
    });

    test('down starts below what is on the page, and leaves room for it', () {
      final List<String> p = places(
        print(
          '<ReportHeader height="70mm">${text('H')}</ReportHeader>'
          '${detail('columns="2" columnOrder="down"')}'
          '<ReportSummary height="10mm">${text('S')}</ReportSummary>',
          items(5),
        ),
      );
      expect(p, <String>[
        '1:H@0,0', '1:1@0,70', '1:2@0,80', '1:3@0,90', '1:4@50,70', //
        '1:5@50,80', '2:S@0,0',
      ]);
    });

    test('a line is as tall as its tallest row and does not split', () {
      final Map<String, Object?> data = <String, Object?>{
        'items': <Object?>[
          <String, Object?>{'n': 'a'},
          <String, Object?>{
            'n': List<String>.filled(20, 'word').join(' '),
          },
          <String, Object?>{'n': 'c'},
        ],
      };
      final ReportDocumentLayout out = print(detail('columns="2"'), data);
      final ReportTextPrimitive c = out.pages.first.primitives
          .whereType<ReportTextPrimitive>()
          .last;
      expect(c.text, 'c');
      expect(c.bounds.top, greaterThan(20 * mm));
      expect(c.bounds.left, closeTo(0, 0.01));
    });

    test('the page footer adds up the rows of its page', () {
      final List<String> t = texts(
        print(
          '${detail('columns="2"')}<PageFooter height="10mm">${text('{{Sum(item.n)}}')}</PageFooter>',
          items(20),
        ),
      );
      expect(t[18], '171');
      expect(t.last, '39');
    });

    test('the background and mirrored reports follow the column', () {
      final ReportDocumentLayout out = print(
        detail('columns="2" columnWidth="40mm" columnGap="5mm" background="#FF0000"'),
        items(2),
        'direction="rtl"',
      );
      final List<int> lefts = <int>[
        for (final ReportRectPrimitive r
            in out.pages.first.primitives.whereType<ReportRectPrimitive>())
          (r.bounds.left / mm).round(),
      ];
      expect(lefts, <int>[60, 15]);
    });

    test('are left out with a table, with lists inside, and without data', () {
      for (final String bands in <String>[
        '<Section><Detail dataSet="items" height="5mm" columns="2">${text('{{item.n}}')}</Detail></Section>'
            '<Section><Detail level="1" dataSet="item.lines" height="5mm">${text('{{item.a}}')}</Detail></Section>',
        '<Detail height="5mm" columns="2">${text('x')}</Detail>',
      ]) {
        final ReportParseResult r = QudsReportXmlParser().parse(report(bands));
        expect(
          r.diagnostics.map((ReportDiagnostic d) => d.path),
          contains('Bands/Detail@columns'),
        );
      }
    });

    test('are written and read again', () {
      final String xml = const QudsReportXmlWriter().write(
        QudsReportXmlParser()
            .parse(
              report(
                detail(
                  'columns="3" columnWidth="30mm" columnGap="5mm" columnOrder="down"',
                ),
              ),
            )
            .template,
      );
      final ReportBand b = QudsReportXmlParser().parse(xml).template.detail!;
      expect(b.columns, 3);
      expect(b.columnWidth, closeTo(30 * mm, 0.1));
      expect(b.columnGap, closeTo(5 * mm, 0.1));
      expect(b.columnOrder, ReportColumnOrder.down);
    });

    test('inside a subreport, down gives columns of the same length', () {
      final QudsReportEngine engine = QudsReportEngine.fromXml(
        report(
          '<ReportHeader height="20mm"><Subreport x="0" y="0" width="100mm" height="20mm" report="s"/></ReportHeader>',
        ),
      )..template.subreports['s'] = report(
        detail('columns="2" columnOrder="down"'),
      );
      expect(places(engine.layout(items(5))), <String>[
        '1:1@0,0', '1:2@0,10', '1:3@0,20', '1:4@50,0', '1:5@50,10', //
      ]);
    });
  });

  group('child bands', () {
    test('print below their host with its data', () {
      expect(
        places(
          print(
            '<Detail dataSet="items" height="10mm">${text('{{item.n}}')}</Detail>'
            '<Child height="5mm" visibleWhen="item.note">${text('note {{item.n}}')}</Child>'
            '<Child height="5mm">${text('end {{item.n}}')}</Child>',
            items(2),
          ),
        ),
        <String>[
          '1:1@0,0', '1:end 1@0,10', //
          '1:2@0,15', '1:note 2@0,25', '1:end 2@0,30',
        ],
      );
    });

    test('can follow every band', () {
      final ReportDocumentLayout out = print(
        '<ReportHeader height="5mm">${text('RH')}</ReportHeader><Child height="5mm">${text('rh')}</Child>'
        '<PageHeader height="5mm">${text('PH')}</PageHeader><Child height="5mm">${text('ph')}</Child>'
        '<Section><GroupHeader height="5mm" groupBy="item.note" repeatOnEveryPage="true">${text('GH')}</GroupHeader><Child height="5mm">${text('gh')}</Child>'
        '<Detail dataSet="items" height="30mm">${text('{{item.n}}')}</Detail>'
        '<GroupFooter height="5mm">${text('GF')}</GroupFooter><Child height="5mm">${text('gf')}</Child></Section>'
        '<PageFooter height="5mm">${text('PF')}</PageFooter><Child height="5mm">${text('pf {{System.PageNumber}}')}</Child>'
        '<ReportSummary height="5mm">${text('RS')}</ReportSummary><Child height="5mm">${text('rs')}</Child>',
        items(4),
      );
      final List<String> p = places(out);
      expect(p.take(9), <String>[
        '1:RH@0,0', '1:rh@0,5', '1:PH@0,10', '1:ph@0,15', '1:GH@0,20', //
        '1:gh@0,25', '1:1@0,30', '1:3@0,60', '1:PF@0,90',
      ]);
      expect(p, contains('1:pf 1@0,95'));
      expect(p, contains('2:pf 2@0,95'));
      expect(p, containsAll(<String>['2:PH@0,0', '2:ph@0,5']));
      expect(p.where((String s) => s.contains(':rs@')), hasLength(1));
      expect(p.where((String s) => s.contains(':gf@')), hasLength(2));
      expect(warnings(out), isEmpty);
    });

    test('repeat with the group header', () {
      final List<String> p = places(
        print(
          '<GroupHeader height="5mm" groupBy="1" repeatOnEveryPage="true">${text('GH')}</GroupHeader><Child height="5mm">${text('gh')}</Child>'
          '<Detail dataSet="items" height="50mm">${text('{{item.n}}')}</Detail>',
          items(2),
        ),
      );
      expect(p, <String>[
        '1:GH@0,0', '1:gh@0,5', '1:1@0,10', //
        '2:GH@0,0', '2:gh@0,5', '2:2@0,10',
      ]);
    });

    test('print without the host only when it says so', () {
      String bands(String extra) =>
          '<Detail dataSet="items" height="10mm" beforePrint="this.visible = item.note" $extra>${text('{{item.n}}')}</Detail>'
          '<Child height="5mm">${text('c{{item.n}}')}</Child>';
      expect(places(print(bands(''), items(2))), <String>[
        '1:2@0,0', '1:c2@0,10', //
      ]);
      expect(
        places(print(bands('printChildWhenHidden="true"'), items(2))),
        <String>['1:c1@0,0', '1:2@0,5', '1:c2@0,15'],
      );
      expect(
        places(
          print(
            '<PageHeader height="5mm" visibleWhen="false" printChildWhenHidden="true">${text('h')}</PageHeader>'
            '<Child height="5mm">${text('c')}</Child>',
          ),
        ),
        <String>['1:c@0,0'],
      );
    });

    test('go to the next page alone, or with a host that keeps together', () {
      String bands(String extra) =>
          '<Detail dataSet="items" height="40mm" $extra>${text('{{item.n}}')}</Detail>'
          '<Child height="20mm">${text('c{{item.n}}')}</Child>';
      expect(places(print(bands(''), items(2))), <String>[
        '1:1@0,0', '1:c1@0,40', '1:2@0,60', '2:c2@0,0', //
      ]);
      expect(places(print(bands('keepTogether="true"'), items(2))), <String>[
        '1:1@0,0', '1:c1@0,40', '2:2@0,0', '2:c2@0,40', //
      ]);
    });

    test('come after the table of their host', () {
      expect(
        texts(
          print(
            '<Detail dataSet="items" height="10mm"><Table x="0" y="0" width="50mm" height="10mm">'
            '<Columns><Column header="N" width="50mm">{{item.n}}</Column></Columns></Table></Detail>'
            '<Child height="5mm">${text('after {{Count(items)}}')}</Child>',
            items(2),
          ),
        ).last,
        'after 2',
      );
    });

    test('are printed in each column', () {
      expect(
        places(
          print(
            '<Detail dataSet="items" height="10mm" columns="2">${text('{{item.n}}')}</Detail>'
            '<Child height="5mm">${text('c{{item.n}}')}</Child>',
            items(3),
          ),
        ),
        <String>[
          '1:1@0,0', '1:c1@0,10', '1:2@50,0', '1:c2@50,10', '1:3@0,15', //
          '1:c3@0,25',
        ],
      );
    });

    test('run their scripts', () {
      final QudsReportEngine engine = QudsReportEngine.fromXml(
        report(
          '<Detail dataSet="items" height="10mm">${text('{{item.n}}')}</Detail>'
          '<Child height="5mm" beforePrint="this.visible = item.n &gt; 1" afterPrint="total = total + item.n">${text('c{{item.n}}')}</Child>'
          '<ReportSummary height="5mm">${text('{{total}}')}</ReportSummary>',
        ).replaceFirst('<Bands>', '<Script>var total = 0</Script><Bands>'),
      );
      final ReportDocumentLayout out = engine.layout(items(3));
      expect(warnings(out), isEmpty);
      expect(texts(out), <String>['1', '2', 'c2', '3', 'c3', '5']);
    });

    test('stay with their host when written, sorted and copied', () {
      final ReportTemplate t = QudsReportXmlParser()
          .parse(
            report(
              '<Section><Detail dataSet="a" height="5mm"/><Child height="1mm"/><Child height="2mm"/></Section>'
              '<Section><Detail dataSet="b" height="5mm"/><Child height="3mm"/></Section>'
              '<PageHeader height="5mm"/><Child height="4mm"/>',
            ),
          )
          .template;
      final String xml = const QudsReportXmlWriter().write(t);
      final ReportTemplate again = QudsReportXmlParser().parse(xml).template;
      for (final ReportTemplate r in <ReportTemplate>[t, again, t.copy()]) {
        List<int> of(ReportBandKind k, [int s = 0]) => <int>[
          for (final ReportBand b in r.childrenOf(r.bandIn(k, s)!))
            (b.height / mm).round(),
        ];
        expect(of(ReportBandKind.detail), <int>[1, 2]);
        expect(of(ReportBandKind.detail, 1), <int>[3]);
        expect(of(ReportBandKind.pageHeader), <int>[4]);
        expect(
          r.rowPath(r.childrenOf(r.bandIn(ReportBandKind.detail, 1)!).single),
          'b',
        );
      }
      expect(
        QudsReportXmlParser()
            .parse(report('<Child height="5mm"/>'))
            .diagnostics
            .where(
              (ReportDiagnostic d) =>
                  d.severity == ReportDiagnosticSeverity.error,
            ),
        hasLength(1),
      );
    });

    test('are inherited by their host', () {
      ReportPackage base(String child) => ReportPackage(
        xml: report(
          '<PageHeader height="5mm"/>$child'
          '<Detail dataSet="items" height="5mm"/><Child height="7mm">${text('d', extra: 'name="d"')}</Child>',
        ),
      );
      final Uint8List first = base('').encode();
      final ReportPackage own = ReportInheritance.derive(
        ReportPackage.decode(first),
        report: 'base',
        name: 'Own',
      );
      final ReportTemplate t = QudsReportXmlParser().parse(own.xml).template;
      final ReportBand child = t.childrenOf(t.detail!).single..height = 9 * mm;
      t.bands.insert(
        t.bands.indexOf(child) + 1,
        ReportBand(kind: ReportBandKind.child, height: 3 * mm),
      );
      t.sortBands();
      final Uint8List saved = ReportPackage(
        xml: const QudsReportXmlWriter().write(t),
        base: own.base,
      ).encode();
      // The base gets a child band above, which moves the number of ours.
      final Uint8List second = base(
        '<Child height="2mm">${text('h', extra: 'name="h"')}</Child>',
      ).encode();
      final ReportTemplate r = QudsReportEngine.fromPackage(
        saved,
        baseResolver: (String _) => second,
      ).template;
      List<int> of(ReportBandKind k) => <int>[
        for (final ReportBand b in r.childrenOf(r.band(k)!))
          (b.height / mm).round(),
      ];
      expect(of(ReportBandKind.pageHeader), <int>[2]);
      expect(of(ReportBandKind.detail), <int>[9, 3]);
      expect(r.hostOf(r.elementNamed('d')!.$1).kind, ReportBandKind.detail);
    });

    test('of the page header are in the Word export', () {
      final Uint8List docx = QudsReportEngine.fromXml(
        report(
          '<PageHeader height="5mm">${text('one')}</PageHeader><Child height="5mm">${text('two')}</Child>'
          '<Detail height="5mm">${text('x')}</Detail>',
        ),
      ).exportToWordSync(const {});
      final String header = utf8.decode(
        OpcPackage.openBytes(docx).getPart('/word/header1.xml')!.bytesView,
      );
      expect(header, allOf(contains('one'), contains('two')));
    });
  });

  group('at the bottom of the page', () {
    const String detail = '<Detail dataSet="items" height="10mm">';
    String summary({String extra = 'printAtBottom="true"'}) =>
        '<ReportSummary height="30mm" $extra>${text('S')}</ReportSummary>';
    final String footer =
        '<PageFooter height="10mm">${text('F{{System.PageNumber}} {{COUNT(item.n)}}')}</PageFooter>';

    test('the summary goes above the page footer', () {
      expect(
        places(
          print(
            '$detail${text('{{item.n}}')}</Detail>$footer${summary()}',
            items(2),
          ),
        ),
        <String>['1:1@0,0', '1:2@0,10', '1:S@0,60', '1:F1 2@0,90'],
      );
    });

    test('or of the next page when it does not fit, whole', () {
      final List<String> p = places(
        print(
          '$detail${text('{{item.n}}')}</Detail>$footer${summary()}',
          items(7),
        ),
      );
      expect(p[6], '1:7@0,60');
      expect(p, containsAll(<String>['1:F1 7@0,90', '2:S@0,60', '2:F2 0@0,90']));
      // Exactly enough room stays on the page.
      expect(
        places(
          print(
            '$detail${text('{{item.n}}')}</Detail>$footer${summary()}',
            items(6),
          ),
        ),
        contains('1:S@0,60'),
      );
    });

    String notes(int rows, {String when = 'true'}) =>
        '<Section>$detail${text('{{item.n}}')}</Detail></Section>'
        '<Section><Detail height="20mm" printAtBottom="true">${text('N')}</Detail><Child height="5mm">${text('c')}</Child></Section>'
        '<Section><Detail height="5mm" visibleWhen="$when">${text('X')}</Detail></Section>'
        '${summary()}';

    test('bands that follow each other go together, with their children', () {
      expect(places(print(notes(1, when: 'false'), items(2))), <String>[
        '1:1@0,0', '1:2@0,10', '1:N@0,45', '1:c@0,65', '1:S@0,70', //
      ]);
      expect(
        places(print(notes(1, when: 'false'), items(5))).skip(5),
        <String>['2:N@0,45', '2:c@0,65', '2:S@0,70'],
      );
      expect(places(print(notes(1), items(2))).skip(2), <String>[
        '1:N@0,75', '1:c@0,95', '2:X@0,0', '2:S@0,70', //
      ]);
    });

    test('each group has its totals at the bottom of its last page', () {
      expect(
        places(
          print(
            '<GroupHeader height="10mm" groupBy="item.note">${text('H')}</GroupHeader>'
            '$detail${text('{{item.n}}')}</Detail>'
            '<GroupFooter height="10mm" printAtBottom="true" newPageAfter="true">${text('T{{SUM(item.n)}}')}</GroupFooter>',
            items(3),
          ),
        ),
        <String>[
          '1:H@0,0', '1:1@0,10', '1:3@0,20', '1:T4@0,90', //
          '2:H@0,0', '2:2@0,10', '2:T2@0,90',
        ],
      );
    });

    test('rows count for the footer of the page they are on', () {
      final List<String> p = places(
        print(
          '<ReportHeader height="70mm">${text('R')}</ReportHeader>'
          '<Detail dataSet="items" height="10mm" printAtBottom="true">${text('{{item.n}}')}</Detail>$footer',
          items(3),
        ),
      );
      expect(p, <String>[
        '1:R@0,0', '1:F1 0@0,90', //
        '2:1@0,60', '2:2@0,70', '2:3@0,80', '2:F2 3@0,90',
      ]);
    });

    test('what is taller than a page prints from where it is', () {
      final ReportDocumentLayout out = print(
        '<Detail dataSet="items" height="10mm" printAtBottom="true">${text('{{item.n}}')}</Detail>',
        items(12),
      );
      expect(texts(out), <String>[for (int i = 1; i <= 12; i++) '$i']);
      expect(out.pages, hasLength(2));
    });

    test('is not used in subreports, and is reported where it cannot be', () {
      final QudsReportEngine engine = QudsReportEngine.fromXml(
        report(
          '<Detail height="20mm"><Subreport x="0" y="0" width="100mm" height="20mm" report="s"/></Detail>',
        ),
      )..template.subreports['s'] = report(
        '<Detail height="10mm">${text('a')}</Detail>${summary()}',
      );
      expect(places(engine.layout(const <String, Object?>{})), <String>[
        '1:a@0,0', '1:S@0,10', //
      ]);
      final ReportParseResult r = QudsReportXmlParser().parse(
        report(
          '<PageHeader height="5mm" printAtBottom="true"/><Detail dataSet="items" height="5mm" columns="2" printAtBottom="true"/>',
        ),
      );
      expect(
        r.diagnostics.where(
          (ReportDiagnostic d) => d.path.endsWith('@printAtBottom'),
        ),
        hasLength(2),
      );
      expect(
        const QudsReportXmlWriter().write(
          QudsReportXmlParser().parse(report(summary())).template,
        ),
        contains('printAtBottom="true"'),
      );
    });
  });

  group('RTF', () {
    const String rtf =
        r"{\rtf1\ansi\ansicpg1252\deff0{\fonttbl{\f0\fnil\fcharset0 Arial;}{\f1\fnil\fcharset2 Symbol;}}"
        r"{\colortbl ;\red255\green0\blue0;}\viewkind4\uc1\pard\qc\lang1027\b\f0\fs28 Condici\'f3\cf1\b0\fs16  vermella\cf0\par"
        '\r\n'
        r"\pard{\pntext\f1\'B7\tab}{\*\pn\pnlvlblt\pnf1\pnindent0{\pntxtb\'B7}}\fi-200\li200 Un punt \endash  10 \'80\par}";
    String note(String source, {String type = 'WordDocument'}) =>
        '<Element type="$type" x="0" y="0" width="100mm" height="5mm" canGrow="true" src="$source"/>';

    ReportDocumentLayout of(Object? value) => print(
      '<Detail dataSet="items" height="5mm">${note('{{item.t}}')}</Detail>',
      <String, Object?>{
        'items': <Object?>[
          <String, Object?>{'t': value},
        ],
      },
    );

    void check(ReportDocumentLayout out) {
      expect(warnings(out), isEmpty);
      final List<ReportTextPrimitive> t = out.pages.first.primitives
          .whereType<ReportTextPrimitive>()
          .toList();
      final String all = t.map((ReportTextPrimitive p) => p.text).join('|');
      expect(all, contains('Condició'));
      expect(all, contains('•'));
      expect(all.replaceAll('|', ''), contains('Un punt – 10 €'));
      expect(t.first.bounds.left, greaterThan(20 * mm));
    }

    test('in a field prints with its format, as text, bytes or Base64', () {
      final Uint8List bytes = ReportWordContent.rtfBytes(rtf);
      check(of(rtf));
      check(of(bytes));
      check(of(base64Encode(bytes)));
      check(of('$rtf\x00\r\n'));
    });

    test('has no space between paragraphs that it does not ask for', () {
      double height(String s) => ReportWordContent.layout(
        ReportWordContent.rtfBytes('{\\rtf1 $s}'),
        width: 300,
        shaper: ReportTextShaper(ReportFontRegistry()),
      ).height;
      final double one = height(r'\fs20 a\par');
      expect(height(r'\fs20 a\par b\par'), closeTo(one * 2, 0.5));
      expect(height(r'\fs20\sa200 a\par b\par'), closeTo(one * 2 + 10, 0.5));
      expect(height(r'\fs20\sl480\slmult1 a\par'), closeTo(one * 2, 0.5));
    });

    test('letters outside the code page are kept', () {
      final ReportDocumentLayout out = of(r'{\rtf1 Ω 10 ✓ x}');
      expect(texts(out).join(), contains('Ω 10 ✓ x'));
    });

    test('an empty one prints nothing, and a broken one is reported', () {
      expect(warnings(of(r'{\rtf1\ansi\par}')), isEmpty);
      expect(warnings(of(r'{\rtf1\ansi abc')), hasLength(1));
    });

    test('embedded in the report merges its fields and is saved', () {
      final ReportPackage p = ReportPackage(
        xml: report('<Detail height="5mm">${note('terms')}</Detail>'),
        documents: <String, Uint8List>{
          'terms': ReportWordContent.rtfBytes(
            r'{\rtf1 Hola \{\{Data.nom\}\}\par}',
          ),
        },
      );
      final QudsReportEngine engine = QudsReportEngine.fromPackage(p.encode());
      final ReportDocumentLayout out = engine.layout(<String, Object?>{
        'nom': 'Anna',
      });
      expect(texts(out).join(), contains('Hola Anna'));
    });
  });
}

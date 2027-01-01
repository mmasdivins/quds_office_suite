import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/pdf_widgets.dart' show Gs1128Encoder;
import 'package:quds_office_engine/quds_reports.dart';
import 'package:test/test.dart';

const double mm = 72 / 25.4;

String report(String bands, {String attrs = '', String extra = ''}) =>
    '<QudsReport pageWidth="100mm" pageHeight="100mm" $attrs>'
    '<Settings><Margins top="0" bottom="0" left="0" right="0"/></Settings>$extra<Bands>$bands</Bands></QudsReport>';

ReportDocumentLayout print(
  String bands, [
  Map<String, Object?>? data,
  String attrs = '',
  String extra = '',
]) => QudsReportEngine.fromXml(
  report(bands, attrs: attrs, extra: extra),
).layout(data ?? const {});

List<ReportTextPrimitive> pieces(ReportDocumentLayout out, [int? page]) =>
    <ReportTextPrimitive>[
      for (int i = 0; i < out.pages.length; i++)
        if (page == null || page == i)
          ...out.pages[i].primitives.whereType<ReportTextPrimitive>(),
    ];

List<String> texts(ReportDocumentLayout out, [int? page]) =>
    pieces(out, page).map((ReportTextPrimitive t) => t.text).toList();

Iterable<String> warnings(ReportDocumentLayout layout) =>
    layout.warnings.where((String w) => !w.startsWith('No font'));

String text(String content, {String attrs = '', double width = 80}) =>
    '<Text name="t" x="0" y="0" width="${width}mm" height="5mm" $attrs>$content</Text>';

String esc(String s) => s.replaceAll('<', '&lt;').replaceAll('>', '&gt;');

void main() {
  group('tags', () {
    test('format what is between them, also in the data', () {
      final List<ReportTextPrimitive> p = pieces(
        print(
          '<Detail height="6mm">${text(esc('<b>Ref.:</b> {{ref}} <U>x</u><i>y</i>'), attrs: 'markup="true"')}</Detail>',
          <String, Object?>{'ref': 'A <strong>1</strong>'},
        ),
      );
      expect(p.map((ReportTextPrimitive t) => t.text), <String>[
        'Ref.:',
        ' A ',
        '1',
        'x',
        'y',
      ]);
      expect(p.map((ReportTextPrimitive t) => t.font.bold), <bool>[
        true,
        false,
        true,
        false,
        false,
      ]);
      expect(p[3].underline, isTrue);
      expect(p[4].font.italic, isTrue);
      for (int i = 1; i < p.length; i++) {
        expect(p[i].bounds.left, greaterThan(p[i - 1].bounds.left));
      }
    });

    test('are text without the property, and other signs always are', () {
      expect(
        texts(print('<Detail height="6mm">${text(esc('<b>a</b>'))}</Detail>')),
        <String>['<b>a</b>'],
      );
      expect(reportMarkup('1 < 2 and <c>'), isNull);
      expect(reportMarkup('</b>a<b>b')!.last.bold, isTrue);
    });

    test('lines break as those of one text', () {
      final String words = List<String>.filled(12, 'word').join(' ');
      final String marked = List<String>.filled(
        6,
        '<b>word</b> word',
      ).join(' ');
      double rows(String s, String attrs) {
        final Set<double> tops = <double>{};
        for (final ReportTextPrimitive t in pieces(
          print(
            '<Detail height="6mm">${text(esc(s), attrs: attrs, width: 30)}</Detail>',
          ),
        )) {
          for (int i = 0; i < t.shaped.lines.length; i++) {
            tops.add(
              ((t.firstLineTop + i * t.shaped.lineHeight) * 100).round() / 100,
            );
          }
        }
        return tops.length.toDouble();
      }

      expect(
        rows(marked, 'markup="true"'),
        inInclusiveRange(rows(words, ''), rows(words, '') + 1),
      );
      expect(rows('a<br>b\nc', 'markup="true"'), 3);
    });

    test('a word can have two formats, and a long one is cut', () {
      final List<ReportTextPrimitive> one = pieces(
        print(
          '<Detail height="6mm">${text(esc('aaaaaaaa <b>bbb</b>ccc'), attrs: 'markup="true"', width: 20)}</Detail>',
        ),
      );
      final ReportTextPrimitive b = one.firstWhere((t) => t.text == 'bbb');
      final ReportTextPrimitive c = one.firstWhere((t) => t.text == 'ccc');
      expect(c.bounds.top, b.bounds.top);
      expect(c.bounds.left, closeTo(b.bounds.right, 0.01));

      final List<ReportTextPrimitive> cut = pieces(
        print(
          '<Detail height="6mm">${text(esc('<b>${'W' * 40}</b>'), attrs: 'markup="true"', width: 20)}</Detail>',
        ),
      );
      expect(cut.map((t) => t.text).join(), 'W' * 40);
      expect(cut.length, greaterThan(3));
      for (final ReportTextPrimitive t in cut) {
        expect(t.bounds.right, lessThanOrEqualTo(20 * mm + 0.01));
      }
    });

    test('keep the alignment of the box', () {
      ReportTextPrimitive first(String attrs) => pieces(
        print(
          '<Detail height="20mm"><Text x="0" y="0" width="80mm" height="20mm" markup="true" $attrs>&lt;b&gt;ab&lt;/b&gt;</Text></Detail>',
        ),
      ).single;
      expect(first('align="right"').bounds.right, closeTo(80 * mm, 0.01));
      final ReportRect center = first(
        'align="center" verticalAlign="middle"',
      ).bounds;
      expect(center.left + center.width / 2, closeTo(40 * mm, 0.01));
      expect(center.top + center.height / 2, closeTo(10 * mm, 0.01));
      expect(
        first('verticalAlign="bottom"').bounds.bottom,
        closeTo(20 * mm, 0.01),
      );

      final List<ReportTextPrimitive> justified = pieces(
        print(
          '<Detail height="6mm">${text(esc('<b>one</b> two three four five six seven'), attrs: 'markup="true" align="justify"', width: 30)}</Detail>',
        ),
      );
      final double top = justified.first.bounds.top;
      expect(
        justified.where((t) => t.bounds.top == top).last.bounds.right,
        closeTo(30 * mm, 0.01),
      );
    });

    test('a page break does not cut a line', () {
      final ReportDocumentLayout out = print(
        '<Detail height="6mm">${text(esc(List<String>.filled(60, '<b>a</b>b').join('\n')), attrs: 'markup="true"')}</Detail>',
      );
      expect(out.pages.length, greaterThan(1));
      expect(pieces(out).length, 120);
      for (final ReportTextPrimitive t in pieces(out)) {
        expect(t.bounds.bottom, lessThanOrEqualTo(100 * mm + 0.1));
      }
    });

    test('a turned text leaves them out, and files have the text', () async {
      final String bands =
          '<Detail height="6mm">${text(esc('<b>Bold</b> plain'), attrs: 'markup="true"')}'
          '<Text x="90mm" y="0" width="5mm" height="5mm" rotation="90" markup="true">&lt;b&gt;up&lt;/b&gt;</Text></Detail>';
      final ReportDocumentLayout out = print(bands);
      expect(texts(out), contains('up'));
      final ReportFlowText flow = out.flow
          .whereType<ReportFlowBand>()
          .expand((ReportFlowBand b) => b.items)
          .whereType<ReportFlowText>()
          .first;
      expect(flow.text, 'Bold plain');
      expect(flow.spans.first.font.bold, isTrue);
      final QudsReportEngine engine = QudsReportEngine.fromXml(report(bands));
      for (final ReportExportFormat f in ReportExportFormat.values) {
        expect(await engine.export(f), isNotEmpty);
      }
    });
  });

  group('copies', () {
    const Map<String, Object?> data = <String, Object?>{
      'items': <Map<String, Object?>>[
        <String, Object?>{'n': 'a', 'q': 2},
        <String, Object?>{'n': 'b', 'q': 0},
        <String, Object?>{'n': 'c', 'q': null},
        <String, Object?>{'n': 'd', 'q': 3.7},
      ],
    };

    test('each row prints as many times as it says', () {
      final ReportDocumentLayout out = print(
        '<Detail dataSet="items" copies="item.q" height="6mm">${text('{{item.n}} {{System.CopyNumber}}/{{System.CopyCount}}')}</Detail>'
        '<PageFooter height="6mm">${text('{{SUM(items.q)}}')}</PageFooter>',
        data,
      );
      expect(texts(out), <String>[
        'a 1/2',
        'a 2/2',
        'd 1/3',
        'd 2/3',
        'd 3/3',
        '5.7',
      ]);
      expect(warnings(out), isEmpty);
    });

    test('a band without data prints alone, and in columns', () {
      final ReportDocumentLayout out = print(
        '<Detail copies="n" height="30mm" columns="2">${text('{{System.CopyNumber}}', width: 40)}</Detail>',
        <String, Object?>{'n': 7},
      );
      expect(texts(out), <String>['1', '2', '3', '4', '5', '6', '7']);
      expect(out.pages, hasLength(2));
      expect(pieces(out)[1].bounds.left, closeTo(50 * mm, 0.01));
      expect(
        texts(print('<Detail copies="n" height="30mm">${text('x')}</Detail>')),
        isEmpty,
      );
    });

    test('a page for each, without an empty one at the end', () {
      final ReportDocumentLayout out = print(
        '<Detail dataSet="items" copies="item.q" height="6mm" newPageAfter="true">${text('{{item.n}}')}</Detail>',
        <String, Object?>{
          'items': <Map<String, Object?>>[
            <String, Object?>{'n': 'a', 'q': 2},
            <String, Object?>{'n': 'b', 'q': 0},
          ],
        },
      );
      expect(out.pages, hasLength(2));
    });

    test('the lists inside print each time and know which one it is', () {
      final ReportDocumentLayout out = print(
        '<Detail dataSet="orders" copies="item.q" height="6mm">${text('{{item.n}}')}</Detail>'
        '<Section><Detail level="1" dataSet="item.lines" height="6mm">${text('{{item.x}}{{System.CopyNumber}}')}</Detail></Section>',
        <String, Object?>{
          'orders': <Map<String, Object?>>[
            <String, Object?>{
              'n': 'o',
              'q': 2,
              'lines': <Map<String, Object?>>[
                <String, Object?>{'x': 'l'},
              ],
            },
          ],
        },
      );
      expect(texts(out), <String>['o', 'l1', 'o', 'l2']);
    });

    test('a script can give the number, and there is a limit', () {
      final ReportDocumentLayout out = print(
        '<Detail copies="many()" height="6mm">${text('x')}</Detail>',
        null,
        '',
        '<Script>function many() { return 3; }</Script>',
      );
      expect(texts(out), hasLength(3));
      final ReportDocumentLayout big = print(
        '<Detail copies="1000000" height="50mm">${text('x')}</Detail>',
      );
      expect(texts(big), hasLength(10000));
      expect(warnings(big).single, contains('10000'));
    });
  });

  group('hideRepeated', () {
    Map<String, Object?> rows(int n) => <String, Object?>{
      'items': <Map<String, Object?>>[
        for (int i = 0; i < n; i++)
          <String, Object?>{'o': 'O${i ~/ 20}', 'g': i < 3 ? 'x' : 'y'},
      ],
    };
    test('prints a value once, and again on the next page', () {
      final ReportDocumentLayout out = print(
        '<Detail dataSet="items" height="6mm">${text('{{item.o}}', attrs: 'hideRepeated="true"')}</Detail>',
        rows(24),
      );
      expect(out.pages, hasLength(2));
      expect(texts(out, 0), <String>['O0']);
      expect(texts(out, 1), <String>['O0', 'O1']);
    });

    test('starts again in each group, and scripts do not count twice', () {
      final ReportDocumentLayout out = print(
        '<GroupHeader height="6mm" groupBy="item.g">${text('{{item.g}}')}</GroupHeader>'
            '<Detail dataSet="items" height="6mm" beforePrint="n = n + 1">'
            '<Text name="t" x="0" y="0" width="30mm" height="5mm" hideRepeated="true" beforePrint="m = m + 1">{{item.o}}</Text>'
            '<Text x="50mm" y="0" width="30mm" height="5mm">{{n}}-{{m}}</Text></Detail>',
        rows(20),
        '',
        '<Script>var n = 0; var m = 0;</Script>',
      );
      expect(out.pages, hasLength(2));
      expect(
        texts(out).where((String s) => s == 'O0'),
        hasLength(3),
        reason: 'two groups and one more page',
      );
      expect(texts(out).last, '20-20');
    });
  });

  test('endless paper is one page as tall as what it prints', () async {
    const String attrs = 'endless="true"';
    final String bands =
        '<PageHeader height="10mm">${text('head')}</PageHeader>'
        '<Detail dataSet="items" height="6mm" newPageAfter="true">${text('{{item.n}}')}</Detail>'
        '<ReportSummary height="8mm" printAtBottom="true">${text('total')}</ReportSummary>'
        '<PageFooter height="5mm">${text('{{System.PageNumber}}/{{System.TotalPages}}')}</PageFooter>';
    final Map<String, Object?> data = <String, Object?>{
      'items': <Map<String, Object?>>[
        for (int i = 0; i < 50; i++) <String, Object?>{'n': i},
      ],
    };
    final ReportDocumentLayout out = print(bands, data, attrs);
    expect(out.pages, hasLength(1));
    expect(out.pageHeight, closeTo((10 + 300 + 8 + 5) * mm, 0.1));
    expect(texts(out).last, '1/1');
    expect(warnings(out), isEmpty);
    final Uint8List pdf = await QudsReportEngine.fromXml(
      report(bands, attrs: attrs),
    ).export(ReportExportFormat.pdf, data: data);
    expect(latin1.decode(pdf), contains('MediaBox'));
    expect(
      warnings(print('<Detail copies="100" height="60mm"/>', null, attrs)),
      hasLength(1),
    );
  });

  group('GS1-128', () {
    test('the fields, their marks and the check digit', () {
      expect(Gs1128Encoder.content('(10)AB(17)261231'), '10AB\x1D17261231');
      expect(Gs1128Encoder.content('(17)261231(10)AB'), '1726123110AB');
      expect(
        Gs1128Encoder.normalize('(01)0841234567890'),
        '(01)08412345678905',
      );
      expect(Gs1128Encoder.content('0108412345678905'), '0108412345678905');
      for (final String bad in <String>[
        '(01)123',
        '(10)',
        '(10)A x(',
        '(17)26AB31',
      ]) {
        expect(
          () => Gs1128Encoder.content(bad),
          throwsArgumentError,
          reason: bad,
        );
      }
    });

    test('the symbols', () {
      expect(Gs1128Encoder.values('(10)AB'), <int>[104, 102, 17, 16, 33, 34]);
      // Two digits in each symbol.
      expect(Gs1128Encoder.values('(01)08412345678905'), <int>[
        105, 102, 1, 8, 41, 23, 45, 67, 89, 5, //
      ]);
      expect(Gs1128Encoder.values('(17)261231(10)A7'), <int>[
        105, 102, 17, 26, 12, 31, 10, 100, 33, 23, //
      ]);
      expect(Gs1128Encoder.values('(91)A(37)12'), <int>[
        104, 102, 25, 17, 33, 102, 99, 37, 12, //
      ]);
      // Quiet zones, eleven modules for each symbol and thirteen to stop.
      expect(
        const Gs1128Encoder().encode('(01)08412345678905').length,
        20 + 11 * 11 + 13,
      );
    });

    test('prints with its text, or warns', () {
      String code(String data) =>
          '<Detail height="20mm"><Barcode x="0" y="0" width="80mm" height="15mm" symbology="gs1-128" value="$data"/></Detail>';
      final ReportDocumentLayout out = print(code('(00)38412345678901234'));
      expect(texts(out).single, matches(r'^\(00\)\d{18}$'));
      expect(
        out.pages.single.primitives.whereType<ReportBarcodePrimitive>(),
        hasLength(1),
      );
      expect(warnings(print(code('(01)12'))).single, contains('14 digits'));
    });
  });

  test('double lines', () {
    final List<ReportPrimitive> p = print(
      '<Detail height="40mm"><Line x1="0" y1="5mm" x2="50mm" y2="5mm" strokeWidth="1pt" lineStyle="double"/>'
      '<Rectangle x="0" y="10mm" width="50mm" height="20mm" strokeWidth="1pt" lineStyle="double"/></Detail>',
    ).pages.single.primitives;
    final List<ReportLinePrimitive> l = p
        .whereType<ReportLinePrimitive>()
        .toList();
    expect(l, hasLength(2));
    expect(l[1].y1 - l[0].y1, closeTo(2, 0.001));
    expect(l[0].x1, l[1].x1);
    expect(l[0].lineStyle, ReportLineStyle.solid);
    final List<ReportRectPrimitive> r = p
        .whereType<ReportRectPrimitive>()
        .toList();
    expect(r, hasLength(2));
    expect(r[1].bounds.left - r[0].bounds.left, closeTo(2, 0.001));
  });

  test('pictures from a path', () {
    final Uint8List png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );
    final String xml = report(
      '<Detail dataSet="items" height="10mm"><Image x="0" y="0" width="8mm" height="8mm" src="{{item.path}}"/></Detail>',
    );
    final Map<String, Object?> data = <String, Object?>{
      'items': <Map<String, Object?>>[
        <String, Object?>{'path': r'C:\drawings\1.png'},
        <String, Object?>{'path': r'C:\drawings\1.png'},
        <String, Object?>{'path': 'none.png'},
        <String, Object?>{'path': 'bad.png'},
      ],
    };
    final List<String> asked = <String>[];
    final ReportDocumentLayout out = QudsReportEngine.fromXml(
      xml,
      imageLoader: (String path) {
        asked.add(path);
        if (path == 'bad.png') {
          throw StateError('no');
        }
        return path.startsWith('C:') ? png : null;
      },
    ).layout(data);
    expect(
      out.pages.single.primitives.whereType<ReportImagePrimitive>(),
      hasLength(2),
    );
    expect(asked, <String>[r'C:\drawings\1.png', 'none.png', 'bad.png']);
    expect(warnings(out), isNotEmpty);
    expect(
      QudsReportEngine.fromXml(xml).layout(data).pages.single.primitives,
      isEmpty,
    );
  });

  test('all of it is kept in the XML and in copies', () {
    final String xml = report(
      '<Detail copies="n" height="30mm" columns="2">'
      '<Text x="0" y="0" width="20mm" height="5mm" markup="true" hideRepeated="true">a</Text>'
      '<Line x1="0" y1="9mm" x2="20mm" y2="9mm" lineStyle="double"/>'
      '<Barcode x="0" y="10mm" width="40mm" height="9mm" symbology="GS1128" value="(10)A"/></Detail>',
      attrs: 'endless="true"',
    );
    final ReportParseResult first = QudsReportXmlParser().parse(xml);
    expect(first.diagnostics, isEmpty);
    final ReportTemplate t = QudsReportXmlParser()
        .parse(QudsReportEngine(first.templateOrThrow.copy()).toXml())
        .templateOrThrow;
    expect(t.endless, isTrue);
    expect(t.detail!.copies, 'n');
    final ReportTextElement e = t.detail!.elements.first as ReportTextElement;
    expect(e.markup && e.hideRepeated, isTrue);
    expect(
      (t.detail!.elements[1] as ReportShapeElement).lineStyle,
      ReportLineStyle.double,
    );
    expect(
      (t.detail!.elements[2] as ReportBarcodeElement).symbology,
      ReportBarcodeType.gs1128,
    );
  });

  test('a band script knows the free height of the page', () {
    final out = print(
      '<PageHeader height="10mm"/>'
      '<Detail height="20mm" beforePrint="this.x = 1;">${text('{{System.CursorY}}/{{System.RemainingHeight}}/{{System.PageHeight}}')}</Detail>'
      '<ReportSummary height="5mm" beforePrint="band.height = System.RemainingHeight;">'
      '<Shape kind="Line" x1="0" y1="0" x2="0" y2="5mm"/></ReportSummary>'
      '<PageFooter height="15mm"/>',
      const {},
      'unit="mm"',
    );
    expect(out.pages, hasLength(1));
    expect(texts(out).first, startsWith('10/75/100'));
  });

  test('the script of a band that starts a page runs on that page', () {
    final out = print(
      '<Section dataSet="rows">'
      '<GroupHeader level="1" height="5mm" groupBy="item.g" newPageBefore="true" '
      'beforePrint="total = 0; groups = groups + 1;"/>'
      '<Detail dataSet="rows" height="5mm" beforePrint="total = total + item.v;"/>'
      '</Section>'
      '<PageFooter height="15mm">${text('{{total}}/{{groups}}')}</PageFooter>',
      const {
        'rows': [
          {'g': 'a', 'v': 1},
          {'g': 'a', 'v': 2},
          {'g': 'b', 'v': 4},
          {'g': 'c', 'v': 8},
        ],
      },
      '',
      '<Script>var total = 0; var groups = 0;</Script>',
    );
    expect(out.pages, hasLength(3));
    expect(texts(out), <String>['3/1', '4/2', '8/3']);
  });
}

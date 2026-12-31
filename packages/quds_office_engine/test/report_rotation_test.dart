import 'dart:convert';

import 'package:quds_office_engine/quds_reports.dart';
import 'package:test/test.dart';

const double mm = 72 / 25.4;

String report(String bands, {String formats = ''}) =>
    '<QudsReport pageWidth="100mm" pageHeight="100mm">'
    '<Settings><Margins top="0" bottom="0" left="0" right="0"/>$formats</Settings><Bands>$bands</Bands></QudsReport>';

QudsReportEngine engine(String bands) =>
    QudsReportEngine.fromXml(report(bands));

List<T> all<T>(ReportDocumentLayout out, [int page = 0]) =>
    out.pages[page].primitives.whereType<T>().toList();

void main() {
  const String long = 'one two three four five six seven eight nine ten';

  group('rotation', () {
    test('a quarter turn wraps at the height and keeps the box', () {
      final ReportTextPrimitive t = all<ReportTextPrimitive>(
        engine(
          '<Detail height="60mm"><Text x="5mm" y="0" width="10mm" height="60mm" rotation="90" fontSize="8">$long</Text></Detail>',
        ).layout(const {}),
      ).single;
      expect(t.rotation, 90);
      expect(t.bounds.width, closeTo(10 * mm, 0.01));
      expect(t.bounds.height, closeTo(60 * mm, 0.01));
      expect(t.contentRect.width, closeTo(60 * mm, 0.01));
      expect(t.contentRect.height, closeTo(10 * mm, 0.01));
      expect(t.shaped.lines.length, lessThan(4));
    });

    test('where a point goes', () {
      const ReportRect box = ReportRect(0, 0, 10, 40);
      final ReportRect start = ReportRect(
        box.straight(90).left,
        box.straight(90).top,
        2,
        1,
      );
      // Upwards: the text starts at the bottom left corner.
      expect('${box.turn(start, 90)}', '${const ReportRect(0, 38, 1, 2)}');
      // Downwards: at the top right one.
      expect('${box.turn(start, 270)}', '${const ReportRect(9, 0, 1, 2)}');
      expect(
        '${box.turn(const ReportRect(0, 0, 2, 1), 180)}',
        '${const ReportRect(8, 39, 2, 1)}',
      );
    });

    test('stretch gives the text more room', () {
      final ReportDocumentLayout out = engine(
        '<Detail height="10mm"><Text x="0" y="0" width="10mm" height="10mm" rotation="90" stretch="true" fontSize="8">$long</Text>'
        '<Text x="20mm" y="0" width="10mm" height="5mm">$long $long</Text></Detail>',
      ).layout(const {});
      final List<ReportTextPrimitive> t = all<ReportTextPrimitive>(out);
      expect(t[0].bounds.height, closeTo(t[1].bounds.height, 0.01));
      expect(t[0].contentRect.width, closeTo(t[0].bounds.height, 0.01));
    });

    test('codes stay in their box, bars and text turned', () {
      for (final int degrees in <int>[0, 90, 180, 270]) {
        final bool quarter = degrees % 180 != 0;
        final ReportDocumentLayout out = engine(
          '<Detail height="60mm"><Barcode x="10mm" y="5mm" width="${quarter ? 12 : 50}mm" height="${quarter ? 50 : 12}mm" rotation="$degrees" value="ABC123"/></Detail>',
        ).layout(const {});
        final ReportBarcodePrimitive b = all<ReportBarcodePrimitive>(
          out,
        ).single;
        final ReportTextPrimitive label = all<ReportTextPrimitive>(out).single;
        for (final ReportRect r in b.darkRects) {
          expect(r.left, greaterThan(b.bounds.left - 0.01));
          expect(r.right, lessThan(b.bounds.right + 0.01));
          expect(r.top, greaterThan(b.bounds.top - 0.01));
          expect(r.bottom, lessThan(b.bounds.bottom + 0.01));
          expect(r.width > r.height, quarter);
        }
        // Below the bars of the straight code: to their right when it reads
        // upwards.
        switch (degrees) {
          case 0:
            expect(label.bounds.top, closeTo(b.bounds.bottom, 0.01));
          case 90:
            expect(label.bounds.left, closeTo(b.bounds.right, 0.01));
          case 180:
            expect(label.bounds.bottom, closeTo(b.bounds.top, 0.01));
          case 270:
            expect(label.bounds.right, closeTo(b.bounds.left, 0.01));
        }
      }
    });

    test('a page break moves it whole', () {
      final ReportDocumentLayout out = engine(
        '<Detail height="70mm"><Text x="0" y="0" width="20mm" height="5mm">first</Text></Detail>'
        '<Section><Detail height="80mm"><Text x="20mm" y="0" width="20mm" height="5mm">x</Text>'
        '<Text x="0" y="10mm" width="10mm" height="50mm" rotation="90" fontSize="8">$long</Text></Detail></Section>',
      ).layout(const {});
      expect(
        <int>[
          for (final ReportPageLayout p in out.pages)
            p.primitives
                .whereType<ReportTextPrimitive>()
                .where((ReportTextPrimitive t) => t.rotation == 90)
                .length,
        ].fold(0, (int a, int b) => a + b),
        1,
      );
    });

    test('is saved, and other angles are rounded', () {
      final ReportParseResult r = QudsReportXmlParser().parse(
        report(
          '<Detail height="60mm"><Text x="0" y="0" width="5mm" height="20mm" rotation="80">a</Text>'
          '<Barcode x="10mm" y="0" width="5mm" height="20mm" rotation="-90" value="1"/></Detail>',
        ),
      );
      expect('${r.diagnostics}', contains('using 90'));
      final String xml = const QudsReportXmlWriter().write(r.templateOrThrow);
      expect(xml, contains('rotation="90"'));
      expect(xml, contains('rotation="270"'));
      expect(xml, QudsReportXmlWriter().write(r.templateOrThrow.copy()));
    });

    test('PDF turns the page around the text; Word leaves it out', () {
      final QudsReportEngine e = engine(
        '<Detail height="60mm"><Text x="0" y="0" width="10mm" height="60mm" rotation="90">margin</Text>'
        '<Text x="20mm" y="0" width="30mm" height="6mm">body</Text></Detail>',
      );
      expect(latin1.decode(e.exportToPdfSync(const {})), startsWith('%PDF'));
      expect(e.exportToWordSync(const {}), isNotEmpty);
      expect(e.exportToExcelSync(const {}), isNotEmpty);
    });

    test('scripts can turn a text', () {
      final ReportTextPrimitive t = all<ReportTextPrimitive>(
        engine(
          '<Detail height="60mm"><Text x="0" y="0" width="10mm" height="60mm" beforePrint="this.rotation = 270;">a</Text></Detail>',
        ).layout(const {}),
      ).single;
      expect(t.rotation, 270);
    });
  });

  group('overhang', () {
    test('goes past its band without moving anything', () {
      ReportDocumentLayout out(String extra) => engine(
        '<PageHeader height="10mm"><Text x="0" y="5mm" width="5mm" height="60mm" rotation="90" $extra>registered</Text></PageHeader>'
        '<Detail height="6mm"><Text x="20mm" y="0" width="30mm" height="5mm">body</Text></Detail>'
        '<ReportSummary height="6mm"><Text x="20mm" y="0" width="30mm" height="5mm">end</Text></ReportSummary>',
      ).layout(const {});
      double top(ReportDocumentLayout d, String text) =>
          all<ReportTextPrimitive>(d)
              .singleWhere((ReportTextPrimitive t) => t.text == text)
              .bounds
              .top /
          mm;
      expect(top(out(''), 'body'), closeTo(65, 0.1));
      final ReportDocumentLayout free = out('overhang="true"');
      expect(top(free, 'body'), closeTo(10, 0.1));
      expect(top(free, 'end'), closeTo(16, 0.1));
      expect(top(free, 'registered'), closeTo(5, 0.1));
      expect(free.pages, hasLength(1));
      expect(
        free.warnings.where((String w) => !w.startsWith('No font')),
        isEmpty,
      );
    });

    test('works for lines and pictures', () {
      ReportDocumentLayout out(String extra) => engine(
        '<PageHeader height="10mm"><Line x1="0" y1="0" x2="0" y2="80mm" $extra/><Image x="5mm" y="0" width="5mm" height="60mm" src="{{Data.logo}}" $extra/></PageHeader>'
        '<Detail height="6mm"><Text x="20mm" y="0" width="30mm" height="5mm">body</Text></Detail>',
      ).layout(const {});
      double top(ReportDocumentLayout d) =>
          all<ReportTextPrimitive>(d)
              .singleWhere((ReportTextPrimitive t) => t.text == 'body')
              .bounds
              .top /
          mm;
      expect(top(out('')), closeTo(80, 0.1));
      expect(top(out('overhang="true"')), closeTo(10, 0.1));
      final ReportTemplate t = QudsReportXmlParser()
          .parse(
            report(
              '<Detail height="6mm"><Line x1="0" y1="0" x2="0" y2="80mm" overhang="true"/><Image x="5mm" y="0" width="5mm" height="60mm" src="a" overhang="true"/></Detail>',
            ),
          )
          .templateOrThrow;
      expect(
        'overhang="true"'.allMatches(const QudsReportXmlWriter().write(t)),
        hasLength(2),
      );
      expect(
        t.bands.single.elements.map((ReportElement e) => e.clone().overhang),
        <bool>[true, true],
      );
    });

    test('is saved', () {
      final ReportParseResult r = QudsReportXmlParser().parse(
        report(
          '<Detail height="6mm"><Text x="0" y="0" width="5mm" height="20mm" overhang="true">a</Text></Detail>',
        ),
      );
      expect(r.diagnostics, isEmpty);
      expect(r.templateOrThrow.bands.single.designHeight, closeTo(6 * mm, 0.1));
      expect(
        const QudsReportXmlWriter().write(r.templateOrThrow),
        contains('overhang="true"'),
      );
    });
  });

  group('dates', () {
    String show(DateTime d, String spec, {String language = 'en'}) =>
        ReportFormatter(
          defaults: ReportFormatDefaults(language: language),
        ).format(ReportDate(d), spec);

    test('months and days in Catalan', () {
      const String long = "date:EEEE, d 'de' MMMM 'de' yyyy";
      expect(
        show(DateTime(2026, 3, 3), long, language: 'ca'),
        'dimarts, 3 de març de 2026',
      );
      for (final (int, String) m in <(int, String)>[
        (4, "d'abril"),
        (8, "d'agost"),
        (10, "d'octubre"),
        (1, 'de gener'),
      ]) {
        expect(
          show(DateTime(2026, m.$1), "date:d 'de' MMMM", language: 'ca'),
          '1 ${m.$2}',
        );
      }
      expect(
        show(DateTime(2026, 4), 'date:MMMM yyyy', language: 'ca'),
        'abril 2026',
      );
      expect(show(DateTime(2026, 9, 5), 'date:EEE d MMM', language: 'ca'),
          'ds. 5 set.');
    });

    test('a format can have its own language', () {
      final DateTime d = DateTime(2026, 4, 1);
      expect(show(d, "dateCa:d 'de' MMMM"), "1 d'abril");
      expect(show(d, "dateEs:d 'de' MMMM", language: 'ca'), '1 de abril');
      expect(show(d, 'dateEn:d MMMM', language: 'ca'), '1 April');
      expect(show(d, 'date:d MMM yyyy'), '1 Apr 2026');
      expect(show(d, 'dateAr:MMMM'), 'أبريل');
    });

    test('ISO weeks, also around New Year', () {
      for (final (DateTime, int, int) w in <(DateTime, int, int)>[
        (DateTime(2026, 1, 1), 1, 2026),
        (DateTime(2026, 12, 31), 53, 2026),
        (DateTime(2027, 1, 1), 53, 2026),
        (DateTime(2027, 1, 4), 1, 2027),
        (DateTime(2024, 12, 30), 1, 2025),
        (DateTime(2026, 3, 30, 23, 59), 14, 2026),
      ]) {
        final ({int week, int year}) r = ReportFormatter.weekOf(w.$1);
        expect((r.week, r.year), (w.$2, w.$3), reason: '${w.$1}');
      }
      expect(show(DateTime(2027, 1, 4), 'date:ww'), '01');
      final List<ReportTextPrimitive> t = all<ReportTextPrimitive>(
        engine(
          '<Detail height="6mm"><Text x="0" y="0" width="50mm" height="5mm">{{WEEK(Data.d)}}/{{WEEKYEAR(Data.d)}}</Text></Detail>',
        ).layout(<String, Object?>{'d': DateTime(2027, 1, 1)}),
      );
      expect(t.single.text, '53/2026');
    });

    test('the report keeps its language', () {
      final ReportParseResult r = QudsReportXmlParser().parse(
        report('<Detail height="6mm"/>', formats: '<Formats language="ca"/>'),
      );
      expect(r.templateOrThrow.formats.language, 'ca');
      expect(
        const QudsReportXmlWriter().write(r.templateOrThrow),
        contains('language="ca"'),
      );
      expect(
        '${QudsReportXmlParser().parse(report('<Detail height="6mm"/>', formats: '<Formats language="xx"/>')).diagnostics}',
        contains('Unknown language'),
      );
    });
  });
}

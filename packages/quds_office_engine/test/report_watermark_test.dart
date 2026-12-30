import 'package:quds_office_engine/quds_reports.dart';
import 'package:test/test.dart';

String report(String mark, {String root = '', int height = 20}) =>
    '<QudsReport name="r" pageSize="A4" $root>'
    '<Settings>$mark</Settings>'
    '<Bands><Detail dataSet="Data.rows" height="${height}mm">'
    '<Text name="a" x="0" y="0" width="50mm" height="5mm">{{item.n}}</Text>'
    '</Detail></Bands></QudsReport>';

ReportDocumentLayout layout(String xml, {int rows = 1, bool copy = false}) =>
    QudsReportEngine.fromXml(xml).layout(<String, Object?>{
      'copy': copy,
      'rows': <Map<String, Object?>>[
        for (int i = 0; i < rows; i++) <String, Object?>{'n': 'row $i'},
      ],
    });

List<ReportTextPrimitive> marks(ReportDocumentLayout out) =>
    <ReportTextPrimitive>[
      for (final ReportPageLayout p in out.pages)
        for (final ReportTextPrimitive t
            in p.primitives.whereType<ReportTextPrimitive>())
          if (t.elementId == null) t,
    ];

void main() {
  test('it is the first thing of each page, from corner to corner', () {
    final ReportDocumentLayout out = layout(
      report('<Watermark text="COPY"/>', height: 100),
      rows: 5,
    );
    expect(out.pages.length, greaterThan(1));
    for (final ReportPageLayout p in out.pages) {
      final ReportTextPrimitive t = p.primitives.first as ReportTextPrimitive;
      expect(t.text, 'COPY');
      expect(t.rotation, 55);
      expect(t.color.argb, 0xFFD0D0D0);
      expect(t.shaped.lines, hasLength(1));
      // It fills most of the page and stays in it.
      final double w = t.shaped.maxLineWidth;
      expect(w, inInclusiveRange(400, 900));
    }
    expect(const ReportPdfWriter().write(out), isNotEmpty);
  });

  test('a condition tells when it prints', () {
    final String xml = report(
      '<Watermark text="COPY" visibleWhen="Data.copy"/>',
    );
    expect(marks(layout(xml)), isEmpty);
    expect(marks(layout(xml, copy: true)), hasLength(1));
  });

  test('its text and condition know the page', () {
    final ReportDocumentLayout out = layout(
      report(
        '<Watermark text="{{System.PageNumber}}/{{System.TotalPages}}" '
        'visibleWhen="System.PageNumber &gt; 1"/>',
        height: 200,
      ),
      rows: 3,
    );
    expect(
      <String>[for (final ReportTextPrimitive t in marks(out)) t.text],
      <String>['2/3', '3/3'],
    );
  });

  test('size, angle, color and weight can be set, and are saved', () {
    const String mark =
        '<Watermark text="A &amp; B" color="#FF0000" fontSize="60" '
        'angle="0" bold="false" visibleWhen="true"/>';
    final ReportTextPrimitive t = marks(layout(report(mark))).single;
    expect(t.font.size, 60);
    expect(t.font.bold, isFalse);
    expect(t.rotation, 0);
    expect(t.color.argb, 0xFFFF0000);

    final ReportTemplate read = QudsReportXmlParser()
        .parse(report(mark))
        .template;
    final String xml = const QudsReportXmlWriter().write(read.copy());
    final ReportWatermark w = QudsReportXmlParser()
        .parse(xml)
        .template
        .watermark!;
    expect(w.text, 'A & B');
    expect(w.color, '#FF0000');
    expect(w.fontSize, 60);
    expect(w.angle, 0);
    expect(w.bold, isFalse);
    expect(w.visibleWhen, 'true');
  });

  test('a report that inherits gets it, changes it or leaves it out', () {
    ReportPackage base(String mark) => ReportPackage(xml: report(mark));
    ReportWatermark? of(void Function(ReportTemplate) change) {
      final QudsReportEngine child = QudsReportEngine.fromPackage(
        ReportInheritance.derive(
          base('<Watermark text="COPY"/>'),
          report: 'base',
        ).encode(),
      );
      change(child.template);
      final ReportResolution r = ReportInheritance.resolve(
        ReportPackage.decode(child.toPackage()),
        (_) => base('<Watermark text="COPIA" color="#FF0000"/>').encode(),
      );
      expect(r.diagnostics, isEmpty);
      return QudsReportXmlParser().parse(r.package.xml).template.watermark;
    }

    expect(of((_) {})!.text, 'COPIA');
    final ReportWatermark own = of(
      (ReportTemplate t) => t.watermark!.text = 'X',
    )!;
    expect(own.text, 'X');
    expect(own.color, '#FF0000');
    expect(of((ReportTemplate t) => t.watermark = null)?.text ?? '', isEmpty);
  });

  test('wrong expressions are found', () {
    final ReportParseResult r = QudsReportXmlParser().parse(
      report('<Watermark text="{{1 +}}" fontSize="0"/>'),
    );
    expect(
      r.diagnostics.where((ReportDiagnostic d) => d.isError),
      hasLength(2),
    );
  });
}

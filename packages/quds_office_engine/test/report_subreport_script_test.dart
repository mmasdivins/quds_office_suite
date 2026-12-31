import 'package:quds_office_engine/quds_reports.dart';
import 'package:test/test.dart';

String report(String bands, {String script = ''}) =>
    '<QudsReport pageWidth="100mm" pageHeight="100mm">'
    '<Settings><Margins top="0" bottom="0" left="0" right="0"/></Settings>'
    '${script.isEmpty ? '' : '<Script><![CDATA[$script]]></Script>'}'
    '<Bands>$bands</Bands></QudsReport>';

String text(String content, {String before = ''}) =>
    '<Text x="0" y="0" width="50mm" height="5mm"'
    '${before.isEmpty ? '' : ' beforePrint="$before"'}>$content</Text>';

const String host =
    '<ReportHeader height="10mm"><Subreport report="inner" x="0" y="0" '
    'width="100mm" height="10mm"/></ReportHeader>';

List<String> texts(String main, String inner, {List<String>? warnings}) {
  final QudsReportEngine e = QudsReportEngine.fromXml(main);
  e.template.subreports['inner'] = inner;
  final ReportDocumentLayout out = e.layout(const <String, Object?>{
    'rows': <Map<String, Object?>>[
      <String, Object?>{'n': 1},
      <String, Object?>{'n': 2},
      <String, Object?>{'n': 3},
    ],
  });
  final Iterable<String> found = out.warnings.where(
    (String w) => !w.startsWith('No font'),
  );
  warnings == null ? expect(found, isEmpty) : warnings.addAll(found);
  return <String>[
    for (final ReportPageLayout p in out.pages)
      for (final ReportTextPrimitive t
          in p.primitives.whereType<ReportTextPrimitive>())
        t.text,
  ];
}

void main() {
  const String script =
      'var seen = 0;\nfunction twice(n) { return n * 2; }';
  final String summary =
      '<ReportSummary height="5mm">${text('seen {{seen}}')}</ReportSummary>';

  test('a subreport uses the variables and functions of the report', () {
    expect(
      texts(
        report('$host$summary', script: script),
        report(
          '<Detail dataSet="rows" height="5mm" beforePrint="seen = seen + 1;">'
          '${text('{{item.n}}', before: "this.text = seen + '-' + twice(item.n);")}'
          '</Detail>',
        ),
      ),
      <String>['1-2', '2-4', '3-6', 'seen 3'],
    );
  });

  test('a subreport with its own script keeps its variables apart', () {
    expect(
      texts(
        report('$host$summary', script: script),
        report(
          '<Detail dataSet="rows" height="5mm" beforePrint="seen = seen + 1;">'
          '${text('{{seen}}')}</Detail>',
          script: 'var seen = 10;',
        ),
      ),
      <String>['11', '12', '13', 'seen 0'],
    );
  });

  test('the texts of a subreport see the variables too', () {
    expect(
      texts(
        report(host, script: "var title = 'T';"),
        report('<ReportHeader height="5mm">${text('{{title}}')}</ReportHeader>'),
      ),
      <String>['T'],
    );
  });
}

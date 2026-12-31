import 'package:quds_office_engine/quds_reports.dart';
import 'package:test/test.dart';

const _xml = '''
<QudsReport name="R" pageSize="A4">
  <Settings><Dialog title="What to print"/></Settings>
  <Variables>
    <Var name="state" value="P" prompt="true" options="P=Pending;Done" section="Filters" half="true"/>
    <Var name="family" value="" prompt="true" optionsFrom="lines.family" half="true"/>
    <Var name="codes" type="list" value="" prompt="true" optionsFrom="lines.code" optionsBy="family"/>
  </Variables>
  <Bands><Detail height="10mm"/></Bands>
</QudsReport>''';

void main() {
  test('tabs and control characters have no glyph and no width', () {
    final ReportTextShaper shaper = ReportTextShaper(ReportFontRegistry());
    const ReportFontSpec font = ReportFontSpec(family: 'Helvetica', size: 10);
    ReportShapedText shape(String text, {double width = 500}) =>
        shaper.shape(text, font, maxWidth: width, rtl: false);
    final ReportTextLine line = shape('•\t0 a 500 m2:\t±\x01 30%').lines.single;
    expect(line.text, '•0 a 500 m2:± 30%');
    expect(line.width, closeTo(shape('•0 a 500 m2:± 30%').lines.single.width, 0.001));
    expect(
      line.broken.glyphs.map((g) => g.codePoint),
      everyElement(allOf(greaterThanOrEqualTo(0x20), isNot(0x200B))),
    );
    expect(shape('one\ntwo').lines, hasLength(2));
    // The line can break at a tab.
    expect(shape('aaaaaa\tbbbbbb', width: 40).lines.first.text, 'aaaaaa');
  });

  test('the dialog is saved with the report', () {
    ReportTemplate read(String xml) =>
        QudsReportXmlParser().parse(xml).templateOrThrow;
    final ReportTemplate t = read(
      const QudsReportXmlWriter().write(read(_xml).copy()),
    );
    expect(QudsReportXmlParser().parse(_xml).diagnostics, isEmpty);
    expect(t.dialogTitle, 'What to print');
    expect(t.variables[0].optionItems, <({String value, String label})>[
      (value: 'P', label: 'Pending'),
      (value: 'Done', label: 'Done'),
    ]);
    expect((t.variables[0].section, t.variables[0].half), ('Filters', true));
    expect((t.variables[2].optionsFrom, t.variables[2].optionsBy), (
      'lines.code',
      'family',
    ));
  });

  test('the answers to choose from come from the data', () {
    final List<ReportVariable> variables = QudsReportXmlParser()
        .parse(_xml)
        .templateOrThrow
        .variables;
    final Map<String, Object?> data = <String, Object?>{
      'name': 'x',
      'lines': <Map<String, Object?>>[
        <String, Object?>{'code': 'B', 'family': 'Paint', 'price': 1},
        <String, Object?>{'code': 'A', 'family': 'Wood', 'price': 2},
        <String, Object?>{'code': 'B', 'family': 'Paint', 'price': 3},
        <String, Object?>{'code': null, 'family': '', 'price': 3},
      ],
    };
    List<String> options(int i, [String family = '']) => <String>[
      for (final ({String value, String label}) o
          in ReportParameters.optionsOf(
            variables[i],
            variables: variables,
            data: data,
            answers: <String, Object?>{'family': family},
          ))
        o.value,
    ];
    expect(options(1), <String>['Paint', 'Wood']);
    expect(options(2), <String>['A', 'B']);
    expect(options(2, 'Paint'), <String>['B']);
    expect(ReportParameters.sources(data), <String>[
      'lines.code',
      'lines.family',
      'lines.price',
    ]);
  });

  test('a report inherits the dialog of its base', () {
    final ReportPackage base = ReportPackage(xml: _xml);
    final ReportPackage child = ReportInheritance.derive(base, report: 'b');
    final ReportPackage now = ReportPackage(
      xml: _xml
          .replaceFirst('What to print', 'New title')
          .replaceFirst('Done', 'Closed'),
    );
    final ReportTemplate t = QudsReportXmlParser()
        .parse(ReportInheritance.resolve(child, (_) => now.encode()).package.xml)
        .templateOrThrow;
    expect(t.dialogTitle, 'New title');
    expect(t.variables.first.options, 'P=Pending;Closed');
  });
}

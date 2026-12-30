import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_engine/quds_reports.dart';

const String cell =
    '<Text name="cell" x="60mm" y="0" width="20mm" height="5mm">'
    '{{item.a}}</Text>';

ReportDesignerController open(String bands) => ReportDesignerController(
  template: QudsReportXmlParser()
      .parse('<QudsReport><Bands>$bands</Bands></QudsReport>')
      .template,
  sampleData: const <String, Object?>{
    'rows': <Map<String, Object?>>[
      <String, Object?>{'a': 1},
    ],
    'months': <Map<String, Object?>>[
      <String, Object?>{'name': 'January', 'field': 'a'},
    ],
  },
);

const String detail =
    '<Detail dataSet="Data.rows" height="10mm">$cell</Detail>';

String? value(ReportDesignerController c, String key) {
  for (final ReportProperty p in c.properties) {
    if (p.key == key) {
      return p.value;
    }
  }
  return null;
}

void main() {
  test('the selection repeats for each row of a table', () {
    final ReportDesignerController c = open(
      '<GroupHeader height="10mm"/>$detail',
    );
    expect(c.canRepeatAcross, isFalse);
    c.select(c.template.detail!.elements.single.id);
    expect(c.canRepeatAcross, isTrue);
    expect(c.columnTables, containsAll(<String>['rows', 'months']));
    expect(c.repeatAcross('months'), isTrue);
    final ReportBand band = c.template.detail!;
    expect(identical(c.currentBand, band), isTrue);
    expect(band.crossDataSet, 'Data.months');
    expect(band.crossLeft, closeTo(60 * 72 / 25.4, 0.1));
    expect(band.crossWidth, closeTo(20 * 72 / 25.4, 0.1));
    expect(value(c, 'crossDataSet'), 'Data.months');

    // A field of the columns goes in as one.
    final ReportElement title = c.insertItem(
      const ReportDragColumn('months', 'name'),
      band: ReportBandKind.groupHeader,
      left: 170,
      top: 0,
    )!;
    expect((title as ReportTextElement).text, '{{Column.name}}');

    c
      ..undo()
      ..undo();
    expect(c.template.detail!.crossDataSet, isNull);
  });

  test('the inspector changes the zone', () {
    final ReportDesignerController c = open(detail);
    c.selectBand(ReportBandKind.detail);
    expect(value(c, 'crossWidth'), isNull);
    c.setProperty('crossDataSet', 'Data.months');
    expect(c.template.usesCross(c.template.detail!), isTrue);
    c
      ..setProperty('crossLeft', '60mm')
      ..setProperty('crossWidth', '20mm')
      ..setProperty('crossBy', 'item.name')
      ..setProperty('crossSortBy', 'item.name desc')
      ..setProperty('crossRepeat', 'false');
    final ReportBand band = c.template.detail!;
    expect(band.crossWidth, closeTo(20 * 72 / 25.4, 0.1));
    expect(band.crossBy, 'item.name');
    expect(band.crossSortBy, 'item.name desc');
    expect(band.sortBy, isNull);
    expect(band.crossRepeat, isFalse);
    c.setProperty('crossWidth', '0');
    expect(band.crossWidth, closeTo(20 * 72 / 25.4, 0.1));
    c.setProperty('crossDataSet', '');
    expect(value(c, 'crossWidth'), isNull);
  });

  test('a table does not repeat across', () {
    final ReportDesignerController c = open(
      '<Detail dataSet="Data.rows" height="10mm">'
      '<Table x="0" y="0" width="50mm" height="10mm"><Columns>'
      '<Column width="50mm">A</Column></Columns><Row><Cell>x</Cell></Row>'
      '</Table></Detail>',
    );
    c.select(c.template.detail!.elements.single.id);
    expect(c.repeatAcross('months'), isFalse);
    expect(c.template.detail!.crossDataSet, isNull);
  });
}

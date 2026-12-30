import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_engine/quds_reports.dart';

String? value(ReportDesignerController c, String key) {
  for (final ReportProperty p in c.properties) {
    if (p.key == key) {
      return p.value;
    }
  }
  return null;
}

ReportDesignerController open() => ReportDesignerController(
  template: QudsReportXmlParser()
      .parse(
        '<QudsReport><Bands><Detail height="20mm">'
        '<Barcode name="c" x="0" y="0" width="20mm" height="15mm" data="1"/>'
        '</Detail></Bands></QudsReport>',
      )
      .template,
);

void main() {
  test('the page has a watermark', () {
    final ReportDesignerController c = open()..select(null);
    expect(value(c, 'watermark'), '');
    expect(value(c, 'watermark.color'), isNull);
    c.setProperty('watermark', 'COPY');
    expect(value(c, 'watermark.angle'), '');
    c
      ..setProperty('watermark.angle', '30')
      ..setProperty('watermark.fontSize', '80')
      ..setProperty('watermark.color', '#FF0000')
      ..setProperty('watermark.bold', 'false')
      ..setProperty('watermark.visibleWhen', 'Data.copy');
    expect(
      c.toXml(),
      contains(
        '<Watermark text="COPY" color="#FF0000" fontSize="80" angle="30" '
        'bold="false" visibleWhen="Data.copy"/>',
      ),
    );
    c.setProperty('watermark.fontSize', '-1');
    expect(value(c, 'watermark.fontSize'), '80');
    c.setProperty('watermark.fontSize', '');
    expect(value(c, 'watermark.fontSize'), '');
    c.setProperty('watermark', '');
    expect(c.toXml(), isNot(contains('Watermark')));
    c.undo();
    expect(value(c, 'watermark'), 'COPY');
  });

  testWidgets('the canvas paints it, and Data Matrix codes', (
    WidgetTester tester,
  ) async {
    final ReportDesignerController c = open();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QudsReportDesigner(controller: c, loadBundledFonts: false),
        ),
      ),
    );
    // The fonts that load tell so a little later.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    c.setProperty('watermark', 'COPY {{Data.a}}');
    c.select(c.template.detail!.elements.single.id);
    for (final String s in <String>['dataMatrix', 'gs1DataMatrix']) {
      c
        ..setProperty('symbology', s)
        ..setProperty('data', '{{Data.a}}');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(c.toXml(), contains(s));
    }
  });
}

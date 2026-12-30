import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_editor/src/editor_reports/report_element_painter.dart';
import 'package:quds_office_editor/src/editor_reports/report_inspector_glyphs.dart';
import 'package:quds_office_engine/quds_reports.dart';

const String _xml =
    '<QudsReport pageWidth="100mm" pageHeight="100mm" name="r"><Bands>'
    '<PageHeader height="8mm"><Text name="head" x="10mm" y="0" width="30mm" height="6mm">h</Text></PageHeader>'
    '<Detail height="40mm"><Text name="body" x="10mm" y="0" width="60mm" height="6mm">&lt;b&gt;Ref.&lt;/b&gt; {{a}}</Text>'
    '<Line name="line" x1="10mm" y1="10mm" x2="50mm" y2="10mm"/>'
    '<Rectangle name="box" x="10mm" y="12mm" width="20mm" height="8mm"/>'
    '<Barcode name="code" x="10mm" y="22mm" width="60mm" height="10mm" value="{{a}}"/></Detail>'
    '</Bands></QudsReport>';

void main() {
  late ReportDesignerController c;
  setUp(() => c = ReportDesignerController.fromXml(_xml));
  tearDown(() => c.dispose());

  ReportElement element(String name) => c.template.allElements
      .map(((ReportBand, ReportElement) p) => p.$2)
      .firstWhere((ReportElement e) => e.name == name);
  List<String> keys() => c.properties.map((ReportProperty p) => p.key).toList();

  test('a text has its tags and its repeated values', () {
    final ReportTextElement body = element('body') as ReportTextElement;
    c.select(body.id);
    expect(keys(), containsAll(<String>['markup', 'hideRepeated']));
    c.setProperty('markup', 'true');
    c.setProperty('hideRepeated', 'true');
    expect(c.toXml(), contains('markup="true" hideRepeated="true"'));
    c.undo();
    expect(c.toXml(), isNot(contains('hideRepeated')));
    // Outside of the rows there is nothing to repeat.
    c.select(element('head').id);
    expect(keys(), isNot(contains('hideRepeated')));
  });

  test('a detail band has its times to print', () {
    final ReportBand detail = c.template.detail!;
    c.selectBand(ReportBandKind.detail);
    c.setProperty('copies', 'item.packages');
    expect(detail.copies, 'item.packages');
    c.setProperty('copies', '');
    expect(detail.copies, isNull);
  });

  test('the report has endless paper, and lines and codes new kinds', () {
    c.select(null);
    c.setProperty('endless', 'true');
    expect(c.template.endless, isTrue);
    c.select(element('line').id);
    c.setProperty('lineStyle', 'double');
    expect(ReportInspectorGlyphs.has('double'), isTrue);
    c.select(element('code').id);
    c.setProperty('symbology', 'gs1128');
    expect(c.toXml(), allOf(contains('gs1128'), contains('double')));
  });

  test('the canvas paints the formats of the tags', () {
    final ReportTextElement body = element('body') as ReportTextElement;
    final ReportElementPainter painter = ReportElementPainter(
      ReportLayoutPainter(),
    );
    String shown() =>
        painter.textPainter(c.template, body, body.text, 200).plainText;
    expect(shown(), '<b>Ref.</b> {{a}}');
    body.markup = true;
    expect(shown(), 'Ref. {{a}}');
    final List<FontWeight?> weights = <FontWeight?>[];
    painter.textPainter(c.template, body, body.text, 200).text!.visitChildren((
      InlineSpan s,
    ) {
      if (s is TextSpan && s.text != null) {
        weights.add(s.style?.fontWeight);
      }
      return true;
    });
    expect(weights, isNotEmpty);
    // While it is written, the text is as it is.
    expect(
      painter
          .textPainter(c.template, body, body.text, 200, plain: true)
          .plainText,
      '<b>Ref.</b> {{a}}',
    );
  });

  testWidgets('the designer paints all of it', (WidgetTester tester) async {
    (element('body') as ReportTextElement).markup = true;
    (element('line') as ReportShapeElement).lineStyle = ReportLineStyle.double;
    (element('box') as ReportShapeElement).lineStyle = ReportLineStyle.double;
    (element('code') as ReportBarcodeElement).symbology =
        ReportBarcodeType.gs1128;
    c.template.detail!.copies = 'a';
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: QudsReportDesigner(controller: c, loadBundledFonts: false),
      ),
    );
    // The fonts that load tell so a little later.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('the preview reads pictures by their path', () {
    final List<String> asked = <String>[];
    final ReportDesignerController d = ReportDesignerController(
      template: QudsReportXmlParser()
          .parse(
            '<QudsReport><Bands><Detail height="20mm"><Image x="10mm" y="0" width="10mm" height="10mm" src="C:/d/1.png"/></Detail></Bands></QudsReport>',
          )
          .templateOrThrow,
      imageLoader: (String path) {
        asked.add(path);
        return Uint8List(0);
      },
    );
    d.engine.layout(const <String, Object?>{});
    expect(asked, <String>['C:/d/1.png']);
    d.dispose();
  });
}

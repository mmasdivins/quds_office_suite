import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

const String _xml = '''
<QudsReport name="R">
  <Bands>
    <ReportHeader height="20mm">
      <Element type="Text" name="notes" x="15mm" y="0mm" width="80mm" height="15mm" editable="true" align="right" color="#FF0000">Hello {{who}}</Element>
      <Element type="Shape" name="agreed" x="100mm" y="0mm" width="5mm" height="5mm" editable="true" checkedWhen="who == 'Ann'"/>
      <Element type="Text" name="plain" x="110mm" y="0mm" width="40mm" height="6mm">Printed</Element>
    </ReportHeader>
    <Detail dataSet="items" height="10mm">
      <Element type="Text" name="qty" x="15mm" y="0mm" width="30mm" height="6mm" editable="true">{{item.qty}}</Element>
    </Detail>
  </Bands>
</QudsReport>''';

final Map<String, Object?> _data = <String, Object?>{
  'who': 'Ann',
  'items': <Object?>[
    <String, Object?>{'qty': 1},
    <String, Object?>{'qty': 2},
  ],
};

ReportTemplate _parse(String xml) =>
    QudsReportXmlParser().parse(xml).templateOrThrow;

String _pdf(String xml, {bool pdfA = false, Map<String, Object?>? data}) {
  final ReportDocumentLayout layout = QudsReportEngine(
    _parse(xml),
  ).layout(data ?? _data);
  final Uint8List bytes = ReportPdfWriter(
    options: PdfSaveOptions(pdfA: pdfA),
  ).write(layout);
  return latin1.decode(bytes);
}

void main() {
  test('editable elements become fields named after them', () {
    final String pdf = _pdf(_xml);
    expect('/FT /Tx'.allMatches(pdf), hasLength(3));
    expect('/FT /Btn'.allMatches(pdf), hasLength(1));
    for (final String name in <String>['notes', 'agreed', 'qty', 'qty_2']) {
      expect(pdf, contains('/T ($name)'), reason: name);
    }
    expect(pdf, contains('/V (Hello Ann)'));
    expect(pdf, contains('/Q 2'));
    expect(pdf, contains('1 0 0 rg)'));
    // Ticked, with a look for each state.
    expect(pdf, contains('/AS /Yes'));
    expect(pdf, matches(RegExp(r'/N <</Yes \d+ 0 R/Off \d+ 0 R>>')));
    expect(
      _pdf(_xml, data: <String, Object?>{..._data, 'who': 'Bob'}),
      contains('/AS /Off'),
    );
  });

  test('PDF/A prints them instead', () {
    expect(_pdf(_xml, pdfA: true), isNot(contains('/AcroForm')));
  });

  test('a report without them has no form', () {
    expect(
      _pdf(_xml.replaceAll('editable="true"', '')),
      isNot(contains('/AcroForm')),
    );
  });

  test('the layout still has the text and the tick', () {
    final List<ReportPrimitive> all = QudsReportEngine(
      _parse(_xml),
    ).layout(_data).pages.single.primitives;
    expect(all.whereType<ReportFieldPrimitive>(), hasLength(4));
    expect(
      all.whereType<ReportTextPrimitive>().map(
        (ReportTextPrimitive p) => p.text,
      ),
      containsAll(<String>['Hello Ann', 'Printed', '1', '2']),
    );
    expect(all.whereType<ReportPathPrimitive>(), hasLength(1));
  });

  test('XML and copies keep them', () {
    final ReportTemplate t = _parse(
      QudsReportXmlWriter().write(_parse(_xml).copy()),
    );
    final ReportTextElement notes =
        t.elementNamed('notes')!.$2 as ReportTextElement;
    final ReportShapeElement agreed =
        t.elementNamed('agreed')!.$2 as ReportShapeElement;
    expect(notes.editable, isTrue);
    expect(agreed.isCheckBox, isTrue);
    expect(agreed.checkedWhen, "who == 'Ann'");
    expect(
      (t.elementNamed('plain')!.$2 as ReportTextElement).editable,
      isFalse,
    );
  });

  test('scripts can turn them on and off', () {
    final String pdf = _pdf(
      _xml
          .replaceFirst(
            'name="qty"',
            'name="qty" beforePrint="this.editable = item.qty == 2;"',
          )
          .replaceFirst(
            'name="agreed"',
            'name="agreed" beforePrint="this.checked = false;"',
          ),
    );
    expect('/T (qty'.allMatches(pdf), hasLength(1));
    expect(pdf, contains('/AS /Off'));
  });

  test('a wrong condition is reported', () {
    final List<ReportDiagnostic> found = QudsReportEngine(
      _parse(_xml.replaceFirst("who == 'Ann'", 'NOPE(1)')),
    ).validate();
    expect(found.single.message, contains('NOPE()'));
  });
}

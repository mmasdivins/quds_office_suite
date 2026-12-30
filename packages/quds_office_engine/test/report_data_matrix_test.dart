import 'package:quds_office_engine/pdf_widgets.dart';
import 'package:quds_office_engine/quds_reports.dart';
import 'package:test/test.dart';

ReportDocumentLayout layout(
  String attrs, [
  Map<String, Object?> data = const <String, Object?>{},
]) => QudsReportEngine.fromXml(
  '<QudsReport><Bands><ReportHeader height="40mm">'
  '<Barcode x="0" y="0" width="20mm" height="20mm" $attrs/>'
  '</ReportHeader></Bands></QudsReport>',
).layout(data);

List<ReportBarcodePrimitive> codes(ReportDocumentLayout out) =>
    out.pages.single.primitives.whereType<ReportBarcodePrimitive>().toList();

void main() {
  const DataMatrixEncoder plain = DataMatrixEncoder();
  const DataMatrixEncoder gs1 = DataMatrixEncoder(gs1: true);

  test('the example of the standard', () {
    expect(plain.codewords('123456'), <int>[142, 164, 186]);
    expect(
      DataMatrixEncoder.withErrorCorrection(<int>[142, 164, 186], 5, 1),
      <int>[142, 164, 186, 114, 25, 5, 88, 102],
    );
    final List<List<bool>> m = plain.encode('123456');
    expect(m, hasLength(10));
    // Solid on the left and below, dotted above and on the right.
    expect(m.every((List<bool> r) => r.first), isTrue);
    expect(m.last.every((bool b) => b), isTrue);
    expect(m.first, <bool>[for (int i = 0; i < 10; i++) i.isEven]);
    expect(
      <bool>[for (final List<bool> r in m) r.last],
      <bool>[for (int i = 0; i < 10; i++) i.isOdd],
    );
  });

  test('letters, accents and other alphabets', () {
    expect(plain.codewords('A1é'), <int>[66, 50, 235, 106]);
    // A character that is not in Latin-1 makes all of it UTF-8.
    expect(plain.codewords('€').take(2), <int>[241, 27]);
  });

  test('GS1 fields start with FNC1 and end with it when they vary', () {
    expect(gs1.codewords('(10)AB(17)261231').first, 232);
    expect(gs1.codewords('(10)AB(17)261231'), <int>[
      232,
      140,
      66,
      67,
      232,
      147,
      156,
      142,
      161,
    ]);
    expect(() => gs1.encode('(01)12'), throwsArgumentError);
  });

  test('it grows with the data up to a limit', () {
    final Set<int> sizes = <int>{
      for (int n = 1; n <= 1304; n += 3) plain.encode('x' * n).length,
    };
    expect(sizes, <int>{
      10, 12, 14, 16, 18, 20, 22, 24, 26, 32, 36, 40, 44, 48, 52, 64, 72, //
      80, 88, 96, 104, 120, 132,
    });
    expect(() => plain.encode('x' * 1305), throwsArgumentError);
  });

  test('a report prints it without text and reads it back', () {
    const String xml =
        '<QudsReport><Bands><Detail height="40mm">'
        '<Barcode x="0" y="0" width="20mm" height="20mm" '
        'symbology="gs1DataMatrix" data="(10)A"/>'
        '</Detail></Bands></QudsReport>';
    final ReportTemplate t = QudsReportXmlParser().parse(xml).template;
    final ReportBarcodeElement e =
        t.detail!.elements.single as ReportBarcodeElement;
    expect(e.symbology, ReportBarcodeType.gs1DataMatrix);
    expect(e.showText, isFalse);
    expect(const QudsReportXmlWriter().write(t), contains('gs1DataMatrix'));

    final ReportDocumentLayout out = layout(
      'symbology="dataMatrix" data="{{Data.code}}"',
      <String, Object?>{'code': '123456'},
    );
    expect(codes(out).single.matrix, plain.encode('123456'));
    expect(const ReportPdfWriter().write(out), isNotEmpty);
  });

  test('without data it prints nothing, and wrong data warn', () {
    expect(codes(layout('symbology="gs1DataMatrix" data=""')), isEmpty);
    final ReportDocumentLayout bad = layout(
      'symbology="gs1DataMatrix" data="(01)12"',
    );
    expect(bad.warnings.join(), contains('needs 14 digits'));
  });
}

import 'dart:io';
import 'dart:typed_data';

import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

/// Decodes the 8-bit RGB PNGs that `render` writes.
({int width, int height, Uint8List rgb}) _png(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  expect(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
  var offset = 8;
  var width = 0;
  var height = 0;
  final idat = BytesBuilder();
  while (offset < bytes.length) {
    final length = data.getUint32(offset);
    final type = String.fromCharCodes(bytes, offset + 4, offset + 8);
    final body = bytes.sublist(offset + 8, offset + 8 + length);
    if (type == 'IHDR') {
      width = data.getUint32(offset + 8);
      height = data.getUint32(offset + 12);
      expect(body[8], 8);
      expect(body[9], 2);
    } else if (type == 'IDAT') {
      idat.add(body);
    }
    offset += 12 + length;
  }
  final raw = ZLibDecoder().convert(idat.takeBytes());
  final rgb = Uint8List(width * height * 3);
  for (var y = 0; y < height; y++) {
    final row = y * (width * 3 + 1);
    expect(raw[row], 0);
    rgb.setRange(y * width * 3, (y + 1) * width * 3, raw, row + 1);
  }
  return (width: width, height: height, rgb: rgb);
}

void main() {
  late Directory directory;
  late String docx;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('doc-render-');
    docx = '${directory.path}/report.docx';
    final red = PngBytes.fromRgb(
      width: 4,
      height: 4,
      pixels: Uint8List.fromList([
        for (var i = 0; i < 16; i++) ...[220, 20, 20],
      ]),
    );
    final builder = DocxDocumentBuilder()
      ..heading('Rendering check')
      ..paragraph('The quick brown fox jumps over the lazy dog.')
      ..table([
        ['Name', 'Value'],
        ['Alpha', '1'],
      ], headerFillHex: '1F4E79')
      ..image(red, widthPx: 96, heightPx: 48)
      ..pageBreak()
      ..paragraph('Second page.');
    File(docx).writeAsBytesSync(builder.build());
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test(
    'renders a page of a DOCX with text, a filled table and an image',
    () async {
      final output = '${directory.path}/page.png';
      final outcome = await docRender(docx, output: output);
      final result = outcome.result;
      expect(result['output'], output);
      expect(result['page'], 1);
      expect(result['pages'], 2);
      expect(result['dpi'], 96);
      expect(result.containsKey('imagesSkipped'), isFalse);
      final png = _png(File(output).readAsBytesSync());
      expect(png.width, result['width']);
      expect(png.height, result['height']);
      // A4 or Letter at 96 dpi.
      expect(png.width, inInclusiveRange(790, 820));
      expect(png.height, inInclusiveRange(1050, 1125));

      var ink = 0;
      var header = 0;
      var red = 0;
      for (var y = 0; y < png.height ~/ 3; y++) {
        for (var x = 0; x < png.width; x++) {
          final i = (y * png.width + x) * 3;
          final (r, g, b) = (png.rgb[i], png.rgb[i + 1], png.rgb[i + 2]);
          if (r < 128 && g < 128 && b < 128) ink++;
          if ((r - 0x1F).abs() < 8 &&
              (g - 0x4E).abs() < 8 &&
              (b - 0x79).abs() < 8) {
            header++;
          }
          if (r > 200 && g < 60 && b < 60) red++;
        }
      }
      expect(ink, greaterThan(500), reason: 'text is drawn');
      expect(header, greaterThan(1000), reason: 'the header row is filled');
      expect(red, greaterThan(1000), reason: 'the image is drawn');
      // Margins stay white.
      for (var y = 0; y < 40; y++) {
        for (var x = 0; x < png.width; x++) {
          expect(png.rgb[(y * png.width + x) * 3], 255);
        }
      }
    },
  );

  test('renders other pages, resolutions and PDF input', () async {
    final second = '${directory.path}/second.png';
    final small = (await docRender(
      docx,
      output: second,
      page: 2,
      dpi: 48,
    )).result;
    expect(small['page'], 2);
    expect(small['width'], inInclusiveRange(395, 410));

    final pdf = '${directory.path}/report.pdf';
    await docConvert(docx, output: pdf);
    final fromPdf = (await docRender(
      pdf,
      output: '${directory.path}/pdf.png',
      dpi: 48,
    )).result;
    expect(fromPdf['from'], 'pdf');
    expect(fromPdf['pages'], 2);
    expect(fromPdf['width'], small['width']);
  });

  test('renders slides and sheets', () async {
    final deck = '${directory.path}/deck.pptx';
    File(deck).writeAsBytesSync(sampleDeck(2));
    final slide = (await docRender(
      deck,
      output: '${directory.path}/slide.png',
      page: 2,
      dpi: 48,
    )).result;
    expect(slide['pages'], 2);
    expect(slide['width'] as int, greaterThan(slide['height'] as int));

    final book = '${directory.path}/book.xlsx';
    File(book).writeAsBytesSync(sampleXlsx());
    final sheet = (await docRender(
      book,
      output: '${directory.path}/sheet.png',
      dpi: 48,
    )).result;
    expect(sheet['pages'], greaterThanOrEqualTo(1));
  });

  test('refuses bad pages, resolutions and outputs', () async {
    final output = '${directory.path}/page.png';
    await expectLater(
      docRender(docx, output: output, page: 3),
      throwsA(
        isA<DocException>()
            .having((e) => e.code, 'code', DocErrorCode.invalidArgument)
            .having((e) => e.detail?['pages'], 'pages', 2),
      ),
    );
    await expectLater(
      docRender(docx, output: output, dpi: 1000),
      throwsA(
        isA<DocException>().having(
          (e) => e.code,
          'code',
          DocErrorCode.invalidArgument,
        ),
      ),
    );
    await expectLater(
      docRender(docx, output: '${directory.path}/page.jpg'),
      throwsA(
        isA<DocException>().having(
          (e) => e.code,
          'code',
          DocErrorCode.outputExtension,
        ),
      ),
    );
    expect(File(output).existsSync(), isFalse);
  });
}

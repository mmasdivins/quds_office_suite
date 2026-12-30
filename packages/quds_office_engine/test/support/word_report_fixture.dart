import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/src/opc/zip/zip_writer.dart';

/// 2 × 2 red PNG.
final Uint8List redPng = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGP4z8AARAwQCgAf7gP9'
  'i18U1AAAAABJRU5ErkJggg==',
);

const String _w =
    'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
    'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"';

/// Paragraph with [text]; [run] and [paragraph] are the inside of its
/// `w:rPr` and `w:pPr`.
String wordParagraph(String text, {String run = '', String paragraph = ''}) =>
    '<w:p><w:pPr>$paragraph</w:pPr><w:r><w:rPr>$run</w:rPr>'
    '<w:t xml:space="preserve">$text</w:t></w:r></w:p>';

/// Inline picture of [width] × [height] points.
String wordPicture(double width, double height) {
  final String size =
      'cx="${(width * 12700).round()}" cy="${(height * 12700).round()}"';
  return '<w:p><w:r><w:drawing><wp:inline><wp:extent $size/>'
      '<wp:docPr id="1" name="p"/><a:graphic><a:graphicData '
      'uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic>'
      '<pic:nvPicPr><pic:cNvPr id="1" name="p"/><pic:cNvPicPr/></pic:nvPicPr>'
      '<pic:blipFill><a:blip r:embed="rId9"/><a:stretch><a:fillRect/>'
      '</a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/>'
      '<a:ext $size/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom>'
      '</pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline>'
      '</w:drawing></w:r></w:p>';
}

/// Table with borders; each cell is the XML of its paragraphs.
String wordTable(List<List<String>> rows) {
  const String line = 'w:val="single" w:sz="8" w:color="1F4E79"';
  final StringBuffer b = StringBuffer(
    '<w:tbl><w:tblPr><w:tblW w:w="6000" w:type="dxa"/><w:tblBorders>'
    '<w:top $line/><w:left $line/><w:bottom $line/><w:right $line/>'
    '<w:insideH $line/><w:insideV $line/></w:tblBorders></w:tblPr><w:tblGrid>',
  );
  final int width = 6000 ~/ rows.first.length;
  for (int i = 0; i < rows.first.length; i++) {
    b.write('<w:gridCol w:w="$width"/>');
  }
  b.write('</w:tblGrid>');
  for (final List<String> r in rows) {
    b.write('<w:tr>');
    for (final String c in r) {
      b.write(
        '<w:tc><w:tcPr><w:tcW w:w="$width" w:type="dxa"/></w:tcPr>$c</w:tc>',
      );
    }
    b.write('</w:tr>');
  }
  b.write('</w:tbl>');
  return b.toString();
}

/// A `.docx` with [body] (`w:p` and `w:tbl` elements), on A4 with a header.
Uint8List wordDocx(String body) {
  const String head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
  const String ct =
      'application/vnd.openxmlformats-officedocument.wordprocessingml';
  const String rel =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  final Map<String, List<int>> files = <String, List<int>>{
    '[Content_Types].xml': utf8.encode(
      '$head<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Default Extension="png" ContentType="image/png"/>'
      '<Override PartName="/word/document.xml" ContentType="$ct.document.main+xml"/>'
      '<Override PartName="/word/styles.xml" ContentType="$ct.styles+xml"/>'
      '<Override PartName="/word/numbering.xml" ContentType="$ct.numbering+xml"/>'
      '<Override PartName="/word/header1.xml" ContentType="$ct.header+xml"/>'
      '</Types>',
    ),
    '_rels/.rels': utf8.encode(
      '$head<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="$rel/officeDocument" Target="word/document.xml"/></Relationships>',
    ),
    'word/_rels/document.xml.rels': utf8.encode(
      '$head<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="$rel/styles" Target="styles.xml"/>'
      '<Relationship Id="rId2" Type="$rel/numbering" Target="numbering.xml"/>'
      '<Relationship Id="rId3" Type="$rel/header" Target="header1.xml"/>'
      '<Relationship Id="rId4" Type="$rel/hyperlink" Target="https://example.com/" TargetMode="External"/>'
      '<Relationship Id="rId9" Type="$rel/image" Target="media/image1.png"/></Relationships>',
    ),
    'word/styles.xml': utf8.encode(
      '$head<w:styles $_w><w:docDefaults><w:rPrDefault><w:rPr>'
      '<w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri"/><w:sz w:val="22"/></w:rPr></w:rPrDefault>'
      '<w:pPrDefault><w:pPr><w:spacing w:after="120"/></w:pPr></w:pPrDefault></w:docDefaults>'
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/>'
      '<w:pPr><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:color w:val="1F4E79"/><w:sz w:val="32"/></w:rPr></w:style>'
      '</w:styles>',
    ),
    'word/numbering.xml': utf8.encode(
      '$head<w:numbering $_w><w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0"><w:start w:val="1"/>'
      '<w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum>'
      '<w:abstractNum w:abstractNumId="1"><w:lvl w:ilvl="0"><w:start w:val="1"/>'
      '<w:numFmt w:val="bullet"/><w:lvlText w:val="&#xF0B7;"/><w:lvlJc w:val="left"/>'
      '<w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr><w:rPr><w:rFonts w:ascii="Symbol" w:hAnsi="Symbol"/></w:rPr></w:lvl></w:abstractNum>'
      '<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>'
      '<w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num></w:numbering>',
    ),
    'word/header1.xml': utf8.encode(
      '$head<w:hdr $_w>${wordParagraph('Header of the Word')}</w:hdr>',
    ),
    'word/media/image1.png': redPng,
    'word/document.xml': utf8.encode(
      '$head<w:document $_w><w:body>$body<w:sectPr>'
      '<w:headerReference w:type="default" r:id="rId3"/>'
      '<w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" '
      'w:bottom="1440" w:left="1440" w:header="708" w:footer="708"/>'
      '</w:sectPr></w:body></w:document>',
    ),
  };
  final ZipWriter zip = ZipWriter();
  files.forEach(zip.addFile);
  return zip.close();
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:quds_office_engine/quds_word_rtf.dart' show readWordRtf;

import 'contract.dart';
import 'edit.dart';
import 'files.dart';
import 'kind.dart';
import 'limits.dart';

/// The lowest and highest resolution `render` accepts.
const docRenderMinDpi = 24.0;

/// The highest resolution `render` accepts.
const docRenderMaxDpi = 400.0;

/// The largest image `render` writes, in pixels.
const docRenderMaxPixels = 40 * 1000 * 1000;

/// `render IN -o OUT.png`: draws one page of a document as a PNG image.
///
/// Word, spreadsheet and presentation files are laid out with the same PDF
/// export as `convert`; PDF files are drawn as they are. [page] counts from
/// 1. Slides are pages, and a spreadsheet has the pages it would print.
Future<DocOutcome> docRender(
  String path, {
  required String output,
  int page = 1,
  double dpi = 96,
  bool force = false,
  DocLimits? limits,
}) async {
  if (!dpi.isFinite || dpi < docRenderMinDpi || dpi > docRenderMaxDpi) {
    throw DocException(
      DocErrorCode.invalidArgument,
      'The resolution must be between ${docRenderMinDpi.toInt()} and '
      '${docRenderMaxDpi.toInt()} dpi.',
      detail: {'dpi': dpi},
    );
  }
  if (page < 1) {
    throw DocException(
      DocErrorCode.invalidArgument,
      'Pages are counted from 1.',
      detail: {'page': page},
    );
  }
  final limit = limits ?? DocLimits.defaults();
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  final detection = detectDocument(bytes, name: path);
  if (detection.encrypted) {
    throw const DocException(
      DocErrorCode.encrypted,
      'The document is protected with a password.',
    );
  }
  if (detection.kind == DocKind.odp) {
    throw const DocException(
      DocErrorCode.unsupportedConversion,
      'Rendering odp is not supported. Convert it to pptx first.',
      detail: {'from': 'odp', 'to': 'png'},
    );
  }
  checkOutput(output, input: path, extensions: {'png'}, force: force);
  final kind = detection.kind;
  final outcome = await runLimited(
    () => _render(bytes, path, kind, page, dpi),
    timeout: limit.timeout,
  );
  return writeResult(
    outcome,
    output,
    input: path,
    extensions: {'png'},
    force: force,
  );
}

Future<DocOutcome> _render(
  Uint8List bytes,
  String name,
  DocKind kind,
  int page,
  double dpi,
) async {
  final fonts = _HostFonts();
  final warnings = <DocWarning>[];
  final pdf = kind == DocKind.pdf
      ? bytes
      : await _documentPdf(bytes, name, kind, fonts, warnings);
  final file = PdfFile.open(pdf);
  final pages = file.pageCount;
  if (page > pages) {
    throw DocException(
      DocErrorCode.invalidArgument,
      pages == 1
          ? 'The document has 1 page.'
          : 'The document has $pages pages.',
      detail: {'page': page, 'pages': pages},
    );
  }
  final list = file.displayList(page - 1);
  final scale = dpi / 72;
  final (width, height) = PdfPageRaster.sizeOf(list, scale);
  if (width * height > docRenderMaxPixels) {
    throw DocException(
      DocErrorCode.tooLarge,
      'The page would be ${width}x$height pixels. Use a lower --dpi.',
      detail: {
        'width': width,
        'height': height,
        'maxPixels': docRenderMaxPixels,
      },
    );
  }
  final image = PdfPageRaster.render(list, scale: scale, fonts: fonts.resolve);
  if (list.failed) {
    warnings.add(
      const DocWarning(
        'incomplete_page',
        'Part of the page could not be read and is missing from the image.',
      ),
    );
  }
  if (image.imagesSkipped > 0) {
    warnings.add(
      DocWarning(
        'images_skipped',
        '${image.imagesSkipped} image(s) could not be decoded and are drawn '
            'as gray boxes.',
      ),
    );
  }
  if (image.glyphsMissing > 0) {
    warnings.add(
      DocWarning(
        'glyphs_missing',
        '${image.glyphsMissing} character(s) have no font outline and are '
            'not drawn.',
      ),
    );
  }
  return DocOutcome({
    'from': kind.name,
    'page': page,
    'pages': pages,
    'width': image.width,
    'height': image.height,
    'dpi': dpi == dpi.roundToDouble() ? dpi.toInt() : dpi,
    if (image.imagesSkipped > 0) 'imagesSkipped': image.imagesSkipped,
    if (image.glyphsMissing > 0) 'glyphsMissing': image.glyphsMissing,
    '_bytes': image.toPng(),
  }, warnings);
}

/// The document laid out as PDF, as `convert` would write it.
Future<Uint8List> _documentPdf(
  Uint8List bytes,
  String name,
  DocKind kind,
  _HostFonts fonts,
  List<DocWarning> warnings,
) async {
  final set = fonts.exportSet();
  if (set.isEmpty) {
    warnings.add(
      const DocWarning(
        'no_fonts',
        'No TrueType font was found, so text uses Helvetica metrics and may '
            'be missing from the image.',
      ),
    );
  }
  final base = name.split(RegExp(r'[/\\]')).last;
  final title = base.contains('.')
      ? base.substring(0, base.lastIndexOf('.'))
      : base;
  if (kind.isSheet) {
    final book = switch (kind) {
      DocKind.xls => LegacySheetReader.readBytes(bytes),
      DocKind.ods => OdsSheetReader.readBytes(bytes),
      _ => SheetDeserializer().readBytes(bytes),
    };
    return OfficePdfExport.workbook(
      book,
      fonts: set,
      title: title,
      workbookFileName: base,
    );
  }
  if (kind.isSlides) {
    return OfficePdfExport.presentation(
      SlideDeserializer().readBytes(bytes),
      fonts: set,
      title: title,
    );
  }
  final WmlDocument document;
  switch (kind) {
    case DocKind.doc || DocKind.dot:
      final converted = convertLegacyWordToStructuredDocx(bytes, recover: true);
      document = WordDeserializer().readBytes(converted.bytes);
    case DocKind.rtf:
      if (bytes.length > 2 * 1024 * 1024) {
        throw const DocException(
          DocErrorCode.tooLarge,
          'RTF input is limited to 2 MiB.',
        );
      }
      document = WmlDocument.empty();
      document.sections.first.blocks
        ..clear()
        ..addAll(readWordRtf(latin1.decode(bytes), preserveTables: true));
    case DocKind.odt:
      document = await OdtDocumentReader.readBytes(bytes);
    default:
      document = WordDeserializer().readBytes(bytes);
  }
  return OfficePdfExport.word(document, fonts: set, title: title);
}

enum _Style { regular, bold, italic, boldItalic }

enum _Kind { sans, serif, mono }

/// System TrueType faces, read on first use. Fonts are only read.
final class _HostFonts {
  final Map<String, SfntFont?> _loaded = {};

  SfntFont? _font(String path) => _loaded.putIfAbsent(path, () {
    try {
      final file = File(path);
      if (!file.existsSync() || file.lengthSync() > 64 * 1024 * 1024) {
        return null;
      }
      final font = SfntFont.parse(file.readAsBytesSync());
      return font.hasTable('glyf') ? font : null;
    } on Object {
      return null;
    }
  });

  SfntFont? _face(_Kind kind, _Style style) {
    for (final family in _families[kind]!) {
      final font = _font(family[style.index]);
      if (font != null) return font;
    }
    return null;
  }

  List<SfntFont> get _fallbacks => [
    for (final path in _fallbackPaths) ?_font(path),
  ];

  /// The faces for the PDF export: one sans family in four styles.
  OfficeFontSet exportSet() {
    final faces = <OfficeFontFace>[
      for (final style in _Style.values)
        if (_face(_Kind.sans, style) case final font?)
          OfficeFontFace(
            font: font,
            family: 'Arial',
            weight: style == _Style.bold || style == _Style.boldItalic
                ? 700
                : 400,
            italic: style == _Style.italic || style == _Style.boldItalic,
            aliases: _sansAliases,
          ),
    ];
    final fallbacks = _fallbacks;
    final primary =
        _face(_Kind.sans, _Style.regular) ??
        (fallbacks.isEmpty ? null : fallbacks.first);
    return OfficeFontSet(
      primary: primary,
      fallbacks: [
        for (final font in fallbacks)
          if (!identical(font, primary)) font,
      ],
      faces: faces,
      defaultFamily: faces.isEmpty ? null : 'Arial',
    );
  }

  /// Host faces for text whose PDF font has no TrueType outlines.
  List<PdfRasterFace> resolve(
    String family, {
    required bool bold,
    required bool italic,
  }) {
    final kind = _kindOf(family);
    final style = bold
        ? (italic ? _Style.boldItalic : _Style.bold)
        : (italic ? _Style.italic : _Style.regular);
    final faces = <PdfRasterFace>[];
    final styled = _face(kind, style);
    if (styled != null) {
      faces.add(PdfRasterFace(styled, bold: bold, italic: italic));
    }
    for (final font in [
      _face(kind, _Style.regular),
      _face(_Kind.sans, _Style.regular),
      ..._fallbacks,
    ]) {
      if (font != null && !faces.any((f) => identical(f.font, font))) {
        faces.add(PdfRasterFace(font));
      }
    }
    return faces;
  }

  static _Kind _kindOf(String family) {
    final n = family.toLowerCase().replaceAll(RegExp(r'[\s\-_,]'), '');
    if (n.contains('courier') || n.contains('mono') || n.contains('consol')) {
      return _Kind.mono;
    }
    if (n.contains('sans')) return _Kind.sans;
    if (n.contains('times') ||
        n.contains('serif') ||
        n.contains('georgia') ||
        n.contains('garamond') ||
        n.contains('cambria') ||
        n.contains('palatino') ||
        n.contains('bookman') ||
        n.contains('minion')) {
      return _Kind.serif;
    }
    return _Kind.sans;
  }

  /// Regular, bold, italic and bold italic paths per family, best first.
  static final Map<_Kind, List<List<String>>> _families = _systemFamilies();

  static final List<String> _fallbackPaths = _systemFallbacks();

  static Map<_Kind, List<List<String>>> _systemFamilies() {
    if (Platform.isWindows) {
      final d = '${Platform.environment['WINDIR'] ?? r'C:\Windows'}\\Fonts';
      List<String> four(String a, String b, String c, String e) => [
        '$d\\$a.ttf',
        '$d\\$b.ttf',
        '$d\\$c.ttf',
        '$d\\$e.ttf',
      ];
      return {
        _Kind.sans: [four('arial', 'arialbd', 'ariali', 'arialbi')],
        _Kind.serif: [four('times', 'timesbd', 'timesi', 'timesbi')],
        _Kind.mono: [four('cour', 'courbd', 'couri', 'courbi')],
      };
    }
    if (Platform.isMacOS) {
      const d = '/System/Library/Fonts/Supplemental';
      List<String> four(String family) => [
        '$d/$family.ttf',
        '$d/$family Bold.ttf',
        '$d/$family Italic.ttf',
        '$d/$family Bold Italic.ttf',
      ];
      return {
        _Kind.sans: [four('Arial')],
        _Kind.serif: [four('Times New Roman')],
        _Kind.mono: [four('Courier New')],
      };
    }
    List<String> liberation(String dir, String family) => [
      '$dir/Liberation$family-Regular.ttf',
      '$dir/Liberation$family-Bold.ttf',
      '$dir/Liberation$family-Italic.ttf',
      '$dir/Liberation$family-BoldItalic.ttf',
    ];
    const l1 = '/usr/share/fonts/truetype/liberation';
    const l2 = '/usr/share/fonts/truetype/liberation2';
    const dejavu = '/usr/share/fonts/truetype/dejavu';
    List<String> dejaVu(String family, String italic) => [
      '$dejavu/DejaVu$family.ttf',
      '$dejavu/DejaVu$family-Bold.ttf',
      '$dejavu/DejaVu$family-$italic.ttf',
      '$dejavu/DejaVu$family-Bold$italic.ttf',
    ];
    return {
      _Kind.sans: [
        liberation(l1, 'Sans'),
        liberation(l2, 'Sans'),
        dejaVu('Sans', 'Oblique'),
      ],
      _Kind.serif: [
        liberation(l1, 'Serif'),
        liberation(l2, 'Serif'),
        dejaVu('Serif', 'Italic'),
      ],
      _Kind.mono: [
        liberation(l1, 'Mono'),
        liberation(l2, 'Mono'),
        dejaVu('SansMono', 'Oblique'),
      ],
    };
  }

  static List<String> _systemFallbacks() {
    if (Platform.isWindows) {
      final d = '${Platform.environment['WINDIR'] ?? r'C:\Windows'}\\Fonts';
      return ['$d\\segoeui.ttf', '$d\\tahoma.ttf'];
    }
    if (Platform.isMacOS) {
      return ['/System/Library/Fonts/Supplemental/Arial Unicode.ttf'];
    }
    return [
      '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
      '/usr/share/fonts/truetype/noto/NotoNaskhArabic-Regular.ttf',
      '/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf',
    ];
  }
}

const _sansAliases = [
  'Calibri',
  'Aptos',
  'Helvetica',
  'Helvetica Neue',
  'Liberation Sans',
  'DejaVu Sans',
  'Segoe UI',
  'Verdana',
  'Tahoma',
  'Open Sans',
  'Roboto',
];

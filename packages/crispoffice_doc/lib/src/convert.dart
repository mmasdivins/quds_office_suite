import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:quds_office_engine/quds_word_rtf.dart' show readWordRtf;

import 'contract.dart';
import 'edit.dart';
import 'files.dart';
import 'html_export.dart';
import 'kind.dart';
import 'limits.dart';
import 'read.dart';

const _wordInputs = {
  DocKind.docx,
  DocKind.docm,
  DocKind.dotx,
  DocKind.doc,
  DocKind.dot,
  DocKind.rtf,
  DocKind.odt,
};

/// The output extensions each input kind converts to.
const docConversions = <DocKind, Set<String>>{
  DocKind.doc: {'docx', 'odt', 'pdf', 'html'},
  DocKind.dot: {'docx', 'odt', 'pdf', 'html'},
  DocKind.rtf: {'docx', 'odt', 'pdf', 'html'},
  DocKind.odt: {'docx', 'pdf', 'html'},
  DocKind.docx: {'odt', 'pdf', 'html'},
  // Macro-enabled and template packages keep their package type when they
  // are saved again, so they are not converted to DOCX/XLSX/PPTX here.
  DocKind.docm: {'odt', 'pdf', 'html'},
  DocKind.dotx: {'odt', 'pdf', 'html'},
  DocKind.xlsx: {'csv', 'ods'},
  DocKind.xlsm: {'csv', 'ods'},
  DocKind.xls: {'xlsx', 'csv', 'ods'},
  DocKind.ods: {'xlsx', 'csv'},
  DocKind.pptx: {'odp'},
  DocKind.pptm: {'odp'},
};

/// `convert IN -o OUT`: writes [path] in the format named by the extension of
/// [output].
Future<DocOutcome> docConvert(
  String path, {
  required String output,
  bool force = false,
  List<String> fontFiles = const [],
  DocLimits? limits,
}) async {
  final limit = limits ?? DocLimits.defaults();
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  final detection = detectDocument(bytes, name: path);
  final to = fileExtension(output);
  final targets = docConversions[detection.kind] ?? const <String>{};
  if (!targets.contains(to)) {
    throw DocException(
      DocErrorCode.unsupportedConversion,
      to.isEmpty
          ? 'The output needs an extension that names its format.'
          : 'Converting ${detection.kind.name} to $to is not supported.',
      detail: {
        'from': detection.kind.name,
        'to': to,
        'supported': targets.toList()..sort(),
      },
    );
  }
  if (detection.encrypted) {
    throw const DocException(
      DocErrorCode.encrypted,
      'The document is protected with a password.',
    );
  }
  checkOutput(output, input: path, extensions: {to}, force: force);
  final fonts = to == 'pdf' ? _fonts(fontFiles) : const <_FontFile>[];
  final outcome = await runLimited(
    () => _convert(bytes, path, detection.kind, to, fonts),
    timeout: limit.timeout,
  );
  return writeResult(
    outcome,
    output,
    input: path,
    extensions: {to},
    force: force,
  );
}

Future<DocOutcome> _convert(
  Uint8List bytes,
  String name,
  DocKind from,
  String to,
  List<_FontFile> fonts,
) async {
  final limitations = <String>[];
  final warnings = <DocWarning>[];
  final Uint8List output;
  if (_wordInputs.contains(from)) {
    if (to == 'docx' && (from == DocKind.doc || from == DocKind.dot)) {
      final converted = convertLegacyWordToStructuredDocx(bytes, recover: true);
      limitations.addAll(converted.limitations.map((l) => l.name));
      if (converted.recoveredTextOnly) {
        warnings.add(
          const DocWarning(
            'recovered_text_only',
            'The document structure is damaged. Only the main text was '
                'recovered.',
          ),
        );
      }
      output = converted.bytes;
    } else {
      final document = await _word(bytes, from, limitations, warnings);
      output = switch (to) {
        'docx' => WordSerializer().writeBytes(document),
        'odt' => OdtDocumentWriter.writeBytes(document),
        'html' => Uint8List.fromList(
          utf8.encode(
            wordToHtml(document, title: _stem(name), limitations: limitations),
          ),
        ),
        _ => _pdf(document, name, fonts, limitations, warnings),
      };
      if (to == 'odt') limitations.add('partialFormatting');
    }
  } else if (from.isSheet) {
    final workbook = switch (from) {
      DocKind.xls => LegacySheetReader.readBytes(bytes),
      DocKind.ods => OdsSheetReader.readBytes(bytes),
      _ => SheetDeserializer().readBytes(bytes),
    };
    switch (to) {
      case 'xlsx':
        output = SheetSerializer().writeBytes(workbook);
      case 'ods':
        limitations.add('partialFormatting');
        output = OdsSheetWriter.writeBytes(workbook);
      default:
        final content = await readDocument(bytes, name: name);
        final sheets = content.sheets;
        if (sheets.length > 1) limitations.add('firstSheetOnly');
        output = Uint8List.fromList(
          utf8.encode(sheets.isEmpty ? '' : csvOf(sheets.first.rows)),
        );
    }
  } else {
    final presentation = SlideDeserializer().readBytes(bytes);
    limitations.add('partialFormatting');
    output = OdpPresentationWriter.writeBytes(presentation);
  }
  return DocOutcome({
    'from': from.name,
    'to': to,
    'limitations': limitations.toSet().toList(),
    'revision': docRevision(output),
    '_bytes': output,
  }, warnings);
}

Future<WmlDocument> _word(
  Uint8List bytes,
  DocKind from,
  List<String> limitations,
  List<DocWarning> warnings,
) async {
  switch (from) {
    case DocKind.doc || DocKind.dot:
      final converted = convertLegacyWordToStructuredDocx(bytes, recover: true);
      limitations.addAll(converted.limitations.map((l) => l.name));
      if (converted.recoveredTextOnly) {
        warnings.add(
          const DocWarning(
            'recovered_text_only',
            'The document structure is damaged. Only the main text was '
                'recovered.',
          ),
        );
      }
      return WordDeserializer().readBytes(converted.bytes);
    case DocKind.rtf:
      if (bytes.length > 2 * 1024 * 1024) {
        throw const DocException(
          DocErrorCode.tooLarge,
          'RTF input is limited to 2 MiB.',
        );
      }
      limitations.add('partialFormatting');
      final document = WmlDocument.empty();
      document.sections.first.blocks
        ..clear()
        ..addAll(readWordRtf(latin1.decode(bytes), preserveTables: true));
      return document;
    case DocKind.odt:
      return OdtDocumentReader.readBytes(bytes);
    default:
      return WordDeserializer().readBytes(bytes);
  }
}

/// A font file for PDF output, with its style. `style` is `regular`, `bold`,
/// `italic`, `boldItalic`, or `fallback` for other scripts.
typedef _FontFile = ({Uint8List bytes, String style});

Uint8List _pdf(
  WmlDocument document,
  String name,
  List<_FontFile> fonts,
  List<String> limitations,
  List<DocWarning> warnings,
) {
  final faces = <OfficeFontFace>[];
  final fallbacks = <SfntFont>[];
  SfntFont? primary;
  for (final file in fonts) {
    final SfntFont font;
    try {
      font = SfntFont.parse(file.bytes);
      if (!font.hasTable('glyf')) continue;
    } on Object {
      continue; // A font that does not parse is skipped.
    }
    if (file.style == 'fallback') {
      fallbacks.add(font);
      continue;
    }
    primary ??= font;
    faces.add(
      OfficeFontFace(
        font: font,
        family: 'Arial',
        weight: file.style.startsWith('bold') ? 700 : 400,
        italic: file.style.endsWith('talic'),
        aliases: _sansAliases,
      ),
    );
  }
  if (primary == null && fallbacks.isNotEmpty) primary = fallbacks.removeAt(0);
  if (primary == null) {
    limitations.add('standardFontsOnly');
    warnings.add(
      const DocWarning(
        'no_fonts',
        'No TrueType font was found, so the PDF uses Helvetica. Characters '
            'outside Latin-1 may be missing. Pass --font FILE.ttf.',
      ),
    );
  }
  final base = name.split(RegExp(r'[/\\]')).last;
  return OfficePdfExport.word(
    document,
    fonts: OfficeFontSet(
      primary: primary,
      fallbacks: fallbacks,
      faces: faces,
      defaultFamily: faces.isEmpty ? null : 'Arial',
    ),
    title: base.contains('.') ? base.substring(0, base.lastIndexOf('.')) : base,
  );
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

/// Fonts for PDF output: [files] when given (the first is the regular face,
/// the others are fallbacks), otherwise one sans family in four styles plus
/// fallbacks from the system font folders. Fonts are only read.
List<_FontFile> _fonts(List<String> files) {
  final fonts = <_FontFile>[];
  if (files.isNotEmpty) {
    for (final (index, path) in files.indexed) {
      final file = File(path);
      try {
        if (!file.existsSync() || file.lengthSync() > 64 * 1024 * 1024) {
          throw DocException(
            DocErrorCode.notFound,
            'The font $path is missing or too large.',
          );
        }
        fonts.add((
          bytes: file.readAsBytesSync(),
          style: index == 0 ? 'regular' : 'fallback',
        ));
      } on FileSystemException {
        throw DocException(
          DocErrorCode.notFound,
          'Cannot read the font $path.',
        );
      }
    }
    return fonts;
  }
  final (family, fallbacks) = _systemFonts();
  for (final candidates in family) {
    for (final MapEntry(key: style, value: path) in candidates.entries) {
      final bytes = _read(path);
      if (bytes != null) fonts.add((bytes: bytes, style: style));
    }
    // The first family that has a regular face is used.
    if (fonts.any((f) => f.style == 'regular')) break;
    fonts.clear();
  }
  for (final path in fallbacks) {
    final bytes = _read(path);
    if (bytes != null) fonts.add((bytes: bytes, style: 'fallback'));
  }
  return fonts;
}

Uint8List? _read(String path) {
  try {
    final file = File(path);
    if (!file.existsSync() || file.lengthSync() > 64 * 1024 * 1024) return null;
    return file.readAsBytesSync();
  } on FileSystemException {
    return null;
  }
}

Map<String, String> _styles(
  String regular,
  String bold,
  String italic,
  String boldItalic,
) => {
  'regular': regular,
  'bold': bold,
  'italic': italic,
  'boldItalic': boldItalic,
};

(List<Map<String, String>>, List<String>) _systemFonts() {
  if (Platform.isWindows) {
    final fonts = '${Platform.environment['WINDIR'] ?? r'C:\Windows'}\\Fonts';
    return (
      [
        _styles(
          '$fonts\\arial.ttf',
          '$fonts\\arialbd.ttf',
          '$fonts\\ariali.ttf',
          '$fonts\\arialbi.ttf',
        ),
      ],
      ['$fonts\\segoeui.ttf', '$fonts\\tahoma.ttf', '$fonts\\msyh.ttc'],
    );
  }
  if (Platform.isMacOS) {
    const dir = '/System/Library/Fonts/Supplemental';
    return (
      [
        _styles(
          '$dir/Arial.ttf',
          '$dir/Arial Bold.ttf',
          '$dir/Arial Italic.ttf',
          '$dir/Arial Bold Italic.ttf',
        ),
      ],
      ['$dir/Arial Unicode.ttf'],
    );
  }
  const liberation = '/usr/share/fonts/truetype/liberation';
  const liberation2 = '/usr/share/fonts/truetype/liberation2';
  const dejavu = '/usr/share/fonts/truetype/dejavu';
  return (
    [
      _styles(
        '$liberation/LiberationSans-Regular.ttf',
        '$liberation/LiberationSans-Bold.ttf',
        '$liberation/LiberationSans-Italic.ttf',
        '$liberation/LiberationSans-BoldItalic.ttf',
      ),
      _styles(
        '$liberation2/LiberationSans-Regular.ttf',
        '$liberation2/LiberationSans-Bold.ttf',
        '$liberation2/LiberationSans-Italic.ttf',
        '$liberation2/LiberationSans-BoldItalic.ttf',
      ),
      _styles(
        '$dejavu/DejaVuSans.ttf',
        '$dejavu/DejaVuSans-Bold.ttf',
        '$dejavu/DejaVuSans-Oblique.ttf',
        '$dejavu/DejaVuSans-BoldOblique.ttf',
      ),
    ],
    [
      '$dejavu/DejaVuSans.ttf',
      '/usr/share/fonts/truetype/noto/NotoNaskhArabic-Regular.ttf',
      '/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf',
    ],
  );
}

/// RFC 4180 CSV with CRLF line ends.
String csvOf(List<List<String>> rows) {
  String cell(String value) =>
      value.contains(RegExp(r'[",\r\n]')) || value != value.trim()
      ? '"${value.replaceAll('"', '""')}"'
      : value;
  return rows.map((row) => row.map(cell).join(',')).join('\r\n') +
      (rows.isEmpty ? '' : '\r\n');
}

String _stem(String path) {
  final base = path.split(RegExp(r'[/\\]')).last;
  final dot = base.lastIndexOf('.');
  return dot <= 0 ? base : base.substring(0, dot);
}

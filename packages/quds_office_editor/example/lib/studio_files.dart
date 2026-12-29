import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

import 'studio_pdf_faces.dart';

enum StudioSaveStage { picking, writing }

/// The selected export destination refers to one of the inputs.
class StudioExportSourceCollision implements Exception {
  const StudioExportSourceCollision();
}

class PickedOfficeFile {
  const PickedOfficeFile({
    required this.bytes,
    required this.name,
    required this.kind,
    this.path,
  });

  final Uint8List bytes;
  final String name;
  final OpcPackageKind kind;
  final String? path;
}

abstract final class StudioFiles {
  static final Map<String, SfntFont> _bundled = <String, SfntFont>{};
  static const List<String> extensions = <String>[
    'docx',
    'doc',
    'dot',
    'odt',
    'xlsx',
    'xls',
    'pptx',
    'docm',
    'xlsm',
    'pptm',
    'pdf',
    'iso',
    'cdr',
  ];

  static Future<Uint8List?> pickImage() async {
    final FilePickerResult? result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    if (result == null || result.files.isEmpty) {
      return null;
    }
    final PlatformFile file = result.files.first;
    Uint8List? bytes = file.bytes;
    if (bytes == null && file.path != null && !kIsWeb) {
      bytes = await File(file.path!).readAsBytes();
    }
    return bytes;
  }

  /// A text file whose lines are the rows of a table.
  static Future<({Uint8List bytes, String name})?> pickTable() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['csv', 'tsv', 'txt'],
      withData: true,
    );
    final file = result?.files.firstOrNull;
    if (file == null) return null;
    var bytes = file.bytes;
    if (bytes == null && file.path != null && !kIsWeb) {
      bytes = await File(file.path!).readAsBytes();
    }
    return bytes == null ? null : (bytes: bytes, name: file.name);
  }

  static Future<PickedOfficeFile?> open() async {
    final FilePickerResult? result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: extensions,
      withData: kIsWeb,
    );
    if (result == null || result.files.isEmpty) {
      return null;
    }
    final PlatformFile file = result.files.first;
    final Uint8List bytes = file.bytes ?? Uint8List(0);
    if (bytes.isEmpty && (file.path == null || file.path!.isEmpty)) {
      return null;
    }
    return PickedOfficeFile(
      bytes: bytes,
      name: file.name,
      kind: kindOf(file.name, bytes),
      path: file.path,
    );
  }

  /// Chooses a comparison source without loading it into the active editor.
  static Future<WordComparisonDocument?> pickComparisonDocument() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const <String>['docx', 'docm', 'dotx', 'dotm'],
      withData: kIsWeb,
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.single;
    final bytes = await ensureBytes(
      PickedOfficeFile(
        bytes: file.bytes ?? Uint8List(0),
        name: file.name,
        kind: OpcPackageKind.word,
        path: file.path,
      ),
    );
    if (bytes.isEmpty) throw StateError('The selected document is empty.');
    final document = await compute(decodeComparisonDocument, bytes);
    return WordComparisonDocument(document: document, name: file.name);
  }

  /// Strict read-only input validation: a spreadsheet or damaged package must
  /// never become an empty Writer document and report a misleading comparison.
  static WmlDocument decodeComparisonDocument(Uint8List bytes) {
    final package = OpcPackage.openBytes(bytes);
    if (package.kind != OpcPackageKind.word) {
      throw const FormatException(
        'Choose a Writer DOCX, DOCM, DOTX or DOTM document.',
      );
    }
    final relationship = package.packageRelationships.firstByType(
      RelationshipTypes.officeDocument,
    )!;
    final mainPart = package.getPart(
      package.packageRelationships.resolve(relationship),
    );
    if (mainPart == null) {
      throw const FormatException('The Writer document content is missing.');
    }
    _validateComparisonXml(mainPart.readText());
    return WordDeserializer().read(package);
  }

  /// The shared XML reader can read fragments and permits open elements at
  /// EOF. A comparison source must instead have one complete document/body;
  /// otherwise damaged input could import as empty and appear unchanged.
  static void _validateComparisonXml(String source) {
    final reader = XmlPullReader(source);
    String? wordNamespace;
    var depth = 0;
    var roots = 0;
    var bodies = 0;
    var declarationSeen = false;
    try {
      while (reader.next()) {
        switch (reader.eventType) {
          case XmlEventType.startElement:
            if (depth == 0) {
              roots++;
              if (roots != 1 ||
                  reader.localName != 'document' ||
                  !<String>{
                    OfficeNamespaces.w,
                    'http://purl.oclc.org/ooxml/wordprocessingml/main',
                  }.contains(reader.namespaceUri)) {
                throw const FormatException(
                  'The package must contain one Writer document root.',
                );
              }
              wordNamespace = reader.namespaceUri;
            } else if (depth == 1 && reader.localName == 'body') {
              if (reader.namespaceUri != wordNamespace || ++bodies != 1) {
                throw const FormatException(
                  'The Writer document must contain one body in its namespace.',
                );
              }
            }
            if (reader.prefix.isNotEmpty && reader.namespaceUri.isEmpty) {
              throw const FormatException(
                'The Writer document uses an undeclared XML namespace.',
              );
            }
            depth++;
          case XmlEventType.endElement:
            depth--;
          case XmlEventType.characters:
            // Decode even unmodeled text so invalid entities are not hidden
            // by the importer's preserved-content fallback.
            final text = reader.text;
            if (depth == 0 && text.isNotEmpty && !reader.isWhitespace) {
              throw const FormatException(
                'The Writer document contains text outside its root.',
              );
            }
          case XmlEventType.cdata:
            if (depth == 0) {
              throw const FormatException(
                'The Writer document contains content outside its root.',
              );
            }
          case XmlEventType.xmlDeclaration:
            if (declarationSeen || roots != 0) {
              throw const FormatException(
                'The Writer document has a misplaced XML declaration.',
              );
            }
            declarationSeen = true;
          case XmlEventType.dtd:
            throw const FormatException(
              'Document comparison does not support XML document type declarations.',
            );
          case XmlEventType.none:
          case XmlEventType.processingInstruction:
          case XmlEventType.comment:
          case XmlEventType.endDocument:
            break;
        }
      }
    } on XmlParseException catch (error) {
      throw FormatException('The Writer document XML is malformed: $error');
    }
    if (depth != 0 || roots != 1 || bodies != 1) {
      throw const FormatException(
        'The Writer document must contain one complete document and body.',
      );
    }
  }

  /// Loads picked file bytes on a worker isolate when the picker only returned a path.
  static Future<Uint8List> ensureBytes(PickedOfficeFile picked) async {
    if (picked.bytes.isNotEmpty) {
      return picked.bytes;
    }
    final String? path = picked.path;
    if (path == null || kIsWeb) {
      return picked.bytes;
    }
    try {
      return await Isolate.run(() => File(path).readAsBytes());
    } on IsolateSpawnException {
      return File(path).readAsBytes();
    } on UnsupportedError {
      return File(path).readAsBytes();
    }
  }

  static const List<String> _uiFonts = <String>[
    '/usr/share/fonts/truetype/noto/NotoNaskhArabic-Regular.ttf',
    '/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf',
    '/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    '/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf',
    '/usr/share/fonts/truetype/freefont/FreeSans.ttf',
  ];

  static const Map<String, List<String>> _familyFiles = <String, List<String>>{
    'noto naskh arabic': <String>[
      'NotoNaskhArabic-Regular.ttf',
      'NotoNaskhArabic-Regular.otf',
    ],
    'noto sans arabic': <String>['NotoSansArabic-Regular.ttf'],
    'tajawal': <String>['Tajawal-Regular.ttf'],
    'cairo': <String>['Cairo-Regular.ttf'],
    'calibri': <String>['Carlito-Regular.ttf', 'LiberationSans-Regular.ttf'],
    'carlito': <String>['Carlito-Regular.ttf'],
    'arial': <String>['LiberationSans-Regular.ttf', 'DejaVuSans.ttf'],
    'liberation sans': <String>['LiberationSans-Regular.ttf'],
    'times new roman': <String>['LiberationSerif-Regular.ttf'],
    'georgia': <String>['LiberationSerif-Regular.ttf'],
    'liberation serif': <String>['LiberationSerif-Regular.ttf'],
    'courier new': <String>['LiberationMono-Regular.ttf', 'DejaVuSansMono.ttf'],
    'tahoma': <String>['DejaVuSans.ttf'],
    'dejavu sans': <String>['DejaVuSans.ttf'],
    'dejavu': <String>['DejaVuSans.ttf'],
  };

  static List<String> get _fontSearchDirs {
    final String home = Platform.environment['HOME'] ?? '';
    return <String>[
      '/usr/share/fonts/truetype/noto',
      '/usr/share/fonts/opentype/noto',
      '/usr/share/fonts/truetype/liberation',
      '/usr/share/fonts/truetype/liberation2',
      '/usr/share/fonts/truetype/crosextra',
      '/usr/share/fonts/truetype/dejavu',
      '/usr/share/fonts/truetype/freefont',
      if (home.isNotEmpty) '$home/.local/share/fonts',
      '/usr/share/fonts/truetype',
    ];
  }

  static SfntFont? systemUiFont() =>
      fontForFamily(OfficeTypeface.arabicTheme) ?? _firstExisting(_uiFonts);

  /// Latin-capable UI face for PDF export (never Arabic-only).
  static SfntFont? latinExportFont() =>
      bundledFont('LiberationSans-Regular.ttf') ??
      fontForFamily('Liberation Sans') ??
      fontForFamily('DejaVu Sans') ??
      fontForFamily('Arial') ??
      _firstExisting(const <String>[
        '/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf',
        '/usr/share/fonts/truetype/liberation2/LiberationSans-Regular.ttf',
        '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
        '/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf',
      ]);

  /// Bold companion for [latinExportFont] (real weight, not faux stroke).
  static SfntFont? latinExportBoldFont() => _firstExisting(const <String>[
    '/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf',
    '/usr/share/fonts/truetype/liberation2/LiberationSans-Bold.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
    '/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf',
  ]);

  /// Bundled Noto Naskh, used when a named face has no Arabic coverage.
  ///
  /// Word PDF export does not call this first. [arabicFaceForDocument]
  /// embeds registered Tajawal or Cairo when those TTFs cover Arabic, and
  /// only then falls back here.
  static SfntFont? arabicExportFont() =>
      bundledFont('NotoNaskhArabic-Regular.ttf') ??
      fontForFamily(OfficeTypeface.arabicTheme) ??
      fontForFamily('Noto Sans Arabic');

  /// Multi-face pack so Latin and Arabic both get real advances when exporting.
  ///
  /// [arabic] overrides the Noto fallback. Word export passes the registered
  /// Tajawal or Cairo face so those bytes are embedded instead of Noto.
  ///
  /// Characters neither face can draw bring in the bundled faces for Hebrew,
  /// Syriac, Coptic, the wider Arabic alphabet and the signs of text editions.
  static OfficeFontSet exportFontSetCovering(
    Iterable<String> texts, {
    SfntFont? arabic,
  }) {
    final fonts = _latinArabicFonts(texts, arabic: arabic);
    return OfficeFontSet(
      primary: fonts.primary,
      fallbacks: <SfntFont>[
        ...fonts.fallbacks,
        ..._scriptFonts(texts, <SfntFont>[?fonts.primary, ...fonts.fallbacks]),
      ],
    );
  }

  /// Bundled files that cover the scripts Latin and Arabic text faces omit,
  /// in the order they are tried.
  static const List<String> _scriptFiles = <String>[
    'NotoNaskhArabic-Regular.ttf',
    'NotoSerifHebrew-Regular.ttf',
    'NotoSansSyriac-Regular.ttf',
    'NotoSansCoptic-Regular.ttf',
    'OfficeEditorialSigns-Regular.ttf',
  ];

  static List<SfntFont> _scriptFonts(
    Iterable<String> texts,
    List<SfntFont> fonts,
  ) {
    final missing = <int>{
      for (final text in texts)
        for (final cp in text.runes)
          if (cp > 0x7f && !Uax9Bidi.isInvisibleFormat(cp)) cp,
    }..removeWhere((cp) => fonts.any((font) => font.glyphIdFor(cp) != 0));
    final added = <SfntFont>[];
    for (final file in _scriptFiles) {
      if (missing.isEmpty) break;
      final font = bundledFont(file);
      if (font == null || !missing.any((cp) => font.glyphIdFor(cp) != 0)) {
        continue;
      }
      missing.removeWhere((cp) => font.glyphIdFor(cp) != 0);
      added.add(font);
    }
    return added;
  }

  static OfficeFontSet _latinArabicFonts(
    Iterable<String> texts, {
    SfntFont? arabic,
  }) {
    final SfntFont? latin = latinExportFont();
    final SfntFont? arabicFace = arabic ?? arabicExportFont();
    var needsLatin = false;
    var needsArabic = false;
    for (final String text in texts) {
      for (final int cp in text.runes) {
        if (cp >= 0x0600 && cp <= 0x06FF) {
          needsArabic = true;
        } else if ((cp >= 0x0041 && cp <= 0x007A) ||
            (cp >= 0x00C0 && cp <= 0x024F)) {
          needsLatin = true;
        }
      }
    }
    if (needsLatin && needsArabic && latin != null && arabicFace != null) {
      return OfficeFontSet(primary: latin, fallbacks: <SfntFont>[arabicFace]);
    }
    if (needsArabic && !needsLatin && arabicFace != null) {
      return OfficeFontSet(primary: arabicFace, fallbacks: <SfntFont>[?latin]);
    }
    final SfntFont? covered = exportFontCovering(texts);
    return OfficeFontSet(
      primary: covered ?? latin ?? arabicFace,
      fallbacks: <SfntFont>[
        if (latin != null && !identical(latin, covered)) latin,
        if (arabicFace != null && !identical(arabicFace, covered)) arabicFace,
      ],
    );
  }

  static SfntFont? exportFontForWord(
    WmlDocument document, {
    String? themeFamily,
  }) {
    return exportFontSetForWord(document, themeFamily: themeFamily).primary ??
        exportFontCovering(
          <String>[
            for (final WmlParagraph paragraph in document.paragraphs)
              paragraph.text,
          ],
          preferred: OfficeTypeface.preferredExportFamily(
            document,
            themeFamily: themeFamily,
          ),
        );
  }

  static OfficeFontSet exportFontSetForWorkbook(SmlWorkbook workbook) {
    Iterable<String> texts() sync* {
      yield 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
      for (final sheet in workbook.sheets) {
        yield sheet.name;
        for (final cell in sheet.allCells) {
          yield cell.asString;
        }
        for (final drawing in sheet.drawings) {
          yield drawing.visual.title;
          for (final point in drawing.visual.points) {
            yield point.label;
          }
        }
      }
    }

    final fallback = exportFontSetCovering(texts());
    final families = <String>{
      ...?workbook.styles?.fontFamilies,
      ...OfficePrint.workbookDrawingFontFamilies(workbook),
      for (final sheet in workbook.sheets)
        for (final cell in sheet.allCells)
          for (final run in cell.richString?.runs ?? const <SmlRichStringRun>[])
            if (run.family case final family? when family.isNotEmpty) family,
    };
    final substitutions = families
        .expand(OfficeFontSet.worksheetPrintFallbackFamilies)
        .toSet();
    return OfficeFontSet(
      primary: fallback.primary,
      fallbacks: fallback.fallbacks,
      faces: [
        for (final family in {...families, ...substitutions})
          ...OfficeHostFonts.pdfFacesForFamily(family),
      ],
    );
  }

  /// Font set for Word → PDF (Latin primary when the doc mixes scripts).
  ///
  /// A run or theme named Cairo embeds Cairo. Otherwise a registered Tajawal
  /// face is embedded so Arabic is not silently redrawn with Noto Naskh.
  /// Noto is used only when that named face is missing or has no Arabic
  /// coverage (nominal letters plus initial Yeh U+FEF3).
  static OfficeFontSet exportFontSetForWord(
    WmlDocument document, {
    String? themeFamily,
  }) {
    return exportFontSetCovering(<String>[
      for (final WmlParagraph paragraph in document.paragraphs) paragraph.text,
    ], arabic: arabicFaceForDocument(document, themeFamily: themeFamily));
  }

  /// Arabic face the studio actually embeds for [document].
  ///
  /// Cairo wins when a run or the theme names it and the TTF covers Arabic.
  /// Otherwise registered Tajawal is used so Word PDF does not silently
  /// substitute Noto Naskh. Noto is the fallback when that face is missing
  /// or has no Arabic coverage.
  static SfntFont? arabicFaceForDocument(
    WmlDocument document, {
    String? themeFamily,
  }) {
    if (_namesFamily(document, themeFamily, StudioPdfFaces.cairoFamily)) {
      return _coveringOrNaskh(
        StudioPdfFaces.tryFamily(StudioPdfFaces.cairoFamily),
      );
    }
    final SfntFont? tajawal = StudioPdfFaces.tryFamily(
      StudioPdfFaces.tajawalFamily,
    );
    if (tajawal != null && StudioPdfFaces.coversArabic(tajawal)) {
      return tajawal;
    }
    return arabicExportFont();
  }

  static SfntFont? _coveringOrNaskh(SfntFont? face) {
    if (face != null && StudioPdfFaces.coversArabic(face)) {
      return face;
    }
    return arabicExportFont();
  }

  static bool _namesFamily(
    WmlDocument document,
    String? themeFamily,
    String family,
  ) {
    final String key = family.toLowerCase();
    if (themeFamily != null && themeFamily.toLowerCase() == key) {
      return true;
    }
    for (final WmlParagraph paragraph in document.paragraphs) {
      for (final WmlInline inline in paragraph.inlines) {
        if (inline is! WmlRun) {
          continue;
        }
        if (inline.properties.csFont.toLowerCase() == key ||
            inline.properties.asciiFont.toLowerCase() == key) {
          return true;
        }
      }
    }
    return OfficeTypeface.preferredExportFamily(
          document,
          themeFamily: themeFamily,
        ).toLowerCase() ==
        key;
  }

  /// Picks a TrueType face that covers the most requested characters.
  static SfntFont? exportFontCovering(
    Iterable<String> texts, {
    String? preferred,
  }) {
    final Set<int> cps = <int>{};
    for (final String text in texts) {
      cps.addAll(text.runes);
    }
    final List<SfntFont?> candidates = <SfntFont?>[
      if (preferred != null && preferred.isNotEmpty) fontForFamily(preferred),
      latinExportFont(),
      systemUiFont(),
      fontForFamily('DejaVu Sans'),
      fontForFamily('Noto Sans Arabic'),
      fontForFamily('Tajawal'),
      _firstExisting(_uiFonts),
    ];
    SfntFont? best;
    var bestHits = -1;
    final int printable = cps
        .where((int cp) => cp >= 32)
        .length
        .clamp(1, 0x7fffffff);
    for (final SfntFont? font in candidates) {
      if (font == null || !font.hasTable('glyf')) {
        continue;
      }
      var hits = 0;
      for (final int cp in cps) {
        if (cp >= 32 && font.glyphIdFor(cp) != 0) {
          hits++;
        }
      }
      if (hits > bestHits && hits * 2 >= printable) {
        best = font;
        bestHits = hits;
      } else if (best == null && hits > bestHits) {
        best = font;
        bestHits = hits;
      }
    }
    return best ?? latinExportFont() ?? systemUiFont();
  }

  static Future<void> installBundledAssets() async {
    await _installAsset('LiberationSans-Regular.ttf');
    for (final file in _scriptFiles) {
      await _installAsset(file);
    }
  }

  /// Parsed package font, from the asset cache or a file next to the package.
  static SfntFont? bundledFont(String file) =>
      _bundled[file] ?? _loadBundledFile(file);

  static Future<void> _installAsset(String file) async {
    if (_bundled.containsKey(file)) {
      return;
    }
    if (!kIsWeb) {
      final SfntFont? disk = _loadBundledFile(file);
      if (disk != null) {
        return;
      }
    }
    try {
      final ByteData data = await rootBundle.load(
        'packages/quds_office_editor/fonts/$file',
      );
      _bundled[file] = SfntFont.parse(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } catch (_) {
      _loadBundledFile(file);
    }
  }

  static SfntFont? _loadBundledFile(String file) {
    final SfntFont? cached = _bundled[file];
    if (cached != null) {
      return cached;
    }
    if (kIsWeb) {
      return null;
    }
    Directory dir = Directory.current;
    for (int i = 0; i < 6; i++) {
      final String sep = Platform.pathSeparator;
      final List<String> candidates = <String>[
        '${dir.path}${sep}fonts$sep$file',
        '${dir.path}${sep}packages${sep}quds_office_editor${sep}fonts$sep$file',
      ];
      for (final String path in candidates) {
        final File fontFile = File(path);
        if (!fontFile.existsSync()) {
          continue;
        }
        final SfntFont font = SfntFont.parse(fontFile.readAsBytesSync());
        _bundled[file] = font;
        return font;
      }
      final Directory parent = dir.parent;
      if (parent.path == dir.path) {
        break;
      }
      dir = parent;
    }
    return null;
  }

  static SfntFont? fontForFamily(String family) {
    if (kIsWeb) {
      return null;
    }
    final String key = family.toLowerCase();
    final List<String> names =
        _familyFiles[key] ??
        <String>['${family.replaceAll(' ', '')}-Regular.ttf'];
    for (final String name in names) {
      for (final String dir in _fontSearchDirs) {
        final File file = File('$dir/$name');
        if (file.existsSync()) {
          return SfntFont.parse(file.readAsBytesSync());
        }
      }
    }
    return null;
  }

  static SfntFont? _firstExisting(List<String> paths) {
    if (kIsWeb) {
      return null;
    }
    for (final String path in paths) {
      final File file = File(path);
      if (file.existsSync()) {
        return SfntFont.parse(file.readAsBytesSync());
      }
    }
    return null;
  }

  static Future<String?> pickSavePath({required String fileName}) async {
    final String ext = fileName.split('.').last;
    return FilePicker.platform.saveFile(
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: <String>[ext],
    );
  }

  static String withExtension(String path, String fileName) {
    final String ext = fileName.split('.').last.toLowerCase();
    if (path.toLowerCase().endsWith('.$ext')) {
      return path;
    }
    return '$path.$ext';
  }

  static String nameOf(String path) {
    final int slash = path.lastIndexOf(Platform.pathSeparator);
    return slash < 0 ? path : path.substring(slash + 1);
  }

  static Future<void> saveOfficeToPath({
    required String path,
    required OpcPackageKind kind,
    WmlDocument? word,
    SmlWorkbook? workbook,
    PmlPresentation? presentation,
    String? password,
  }) async {
    final _OfficeDiskSaveJob job = _OfficeDiskSaveJob(
      path: path,
      kind: kind,
      word: word,
      workbook: workbook,
      presentation: presentation,
      password: password,
    );
    try {
      await Isolate.run(() => _encodeAndWriteOffice(job));
    } on IsolateSpawnException {
      _encodeAndWriteOffice(job);
    } on UnsupportedError {
      _encodeAndWriteOffice(job);
    } on ArgumentError catch (error) {
      final String text = error.toString();
      if (text.contains('isolate message') || text.contains('unsendable')) {
        _encodeAndWriteOffice(job);
        return;
      }
      rethrow;
    }
  }

  static Future<bool> save({
    required Uint8List bytes,
    required String fileName,
    String? dialogTitle,
    bool ensureExtension = false,
    String? sourcePath,
    Iterable<String> additionalSourcePaths = const [],
    void Function(StudioSaveStage stage)? onStage,
    bool Function()? shouldContinue,
  }) async {
    if (shouldContinue?.call() == false) return false;
    final String ext = fileName.split('.').last;
    onStage?.call(StudioSaveStage.picking);
    final String? path = await FilePicker.platform.saveFile(
      fileName: fileName,
      dialogTitle: dialogTitle,
      bytes: kIsWeb ? bytes : null,
      type: FileType.custom,
      allowedExtensions: <String>[ext],
    );
    if (kIsWeb) {
      return true;
    }
    if (path == null || shouldContinue?.call() == false) return false;
    onStage?.call(StudioSaveStage.writing);
    final destination = ensureExtension ? withExtension(path, fileName) : path;
    final target = File(destination);
    final inputs = [?sourcePath, ...additionalSourcePaths];
    if (inputs.isNotEmpty) {
      final targetExists = await target.exists();
      for (final input in inputs) {
        final source = File(input);
        if (target.absolute.uri.normalizePath() ==
                source.absolute.uri.normalizePath() ||
            (targetExists &&
                await source.exists() &&
                (await FileSystemEntity.identical(target.path, source.path) ||
                    await target.resolveSymbolicLinks() ==
                        await source.resolveSymbolicLinks()))) {
          throw const StudioExportSourceCollision();
        }
      }
    }
    if (shouldContinue?.call() == false) return false;
    await target.writeAsBytes(bytes, flush: true);
    return true;
  }

  /// A separate ODT copy never becomes the active Word document's save path.
  static String odtExportName(String name) {
    final clean = name.trim();
    final dot = clean.lastIndexOf('.');
    final stem = dot > 0 ? clean.substring(0, dot) : clean;
    return '${stem.isEmpty ? 'Document1' : stem}.odt';
  }

  static bool isLegacyWordName(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.doc') || lower.endsWith('.dot');
  }

  static bool isLegacyWordDoc(String name, Uint8List bytes) =>
      isLegacyWordName(name) &&
      sniffLegacyWordFile(bytes) == LegacyWordFileKind.compound;

  static String legacyDocxName(String name) =>
      suggestedLegacyWordDocxName(name);

  static Future<Uint8List> convertLegacyWordDoc(Uint8List bytes) => Isolate.run(
    () => convertLegacyWordToStructuredDocx(bytes, recover: true).bytes,
  );

  static Future<Uint8List> convertLegacySheet(Uint8List bytes) =>
      Isolate.run(() {
        // Some applications attach .xls to an existing OOXML workbook.
        if (bytes.length >= 4 &&
            bytes[0] == 0x50 &&
            bytes[1] == 0x4B &&
            bytes[2] == 0x03 &&
            bytes[3] == 0x04) {
          return bytes;
        }
        return SheetSerializer().writeBytes(LegacySheetReader.readBytes(bytes));
      });

  static OpcPackageKind kindOf(String name, Uint8List bytes) {
    // The package owns its format even when it has a misleading extension.
    if (OdtDocumentReader.isOdt(bytes)) return OpcPackageKind.word;
    final String lower = name.toLowerCase();
    if (lower.endsWith('.xlsx') ||
        lower.endsWith('.xlsm') ||
        lower.endsWith('.xls')) {
      return OpcPackageKind.sheet;
    }
    if (lower.endsWith('.pptx') || lower.endsWith('.pptm')) {
      return OpcPackageKind.slide;
    }
    if (lower.endsWith('.docx') ||
        lower.endsWith('.docm') ||
        lower.endsWith('.odt')) {
      return OpcPackageKind.word;
    }
    if (isLegacyWordName(lower)) {
      if (bytes.isEmpty) return OpcPackageKind.word;
      final legacy = sniffLegacyWordFile(bytes);
      if (legacy == LegacyWordFileKind.compound ||
          legacy == LegacyWordFileKind.zip) {
        return OpcPackageKind.word;
      }
    }
    if (lower.endsWith('.pdf')) {
      return OpcPackageKind.unknown;
    }
    try {
      return OfficeRepair.open(bytes).kind;
    } catch (_) {
      return OpcPackageKind.unknown;
    }
  }

  /// Native ODT input becomes an active DOCX document when saved by Writer.
  static String importedOdtSaveName(String name) {
    final clean = name.trim();
    final dot = clean.lastIndexOf('.');
    final stem = dot > 0 ? clean.substring(0, dot) : clean;
    return '${stem.isEmpty ? 'Document1' : stem}.docx';
  }
}

class _OfficeDiskSaveJob {
  const _OfficeDiskSaveJob({
    required this.path,
    required this.kind,
    this.word,
    this.workbook,
    this.presentation,
    this.password,
  });

  final String path;
  final OpcPackageKind kind;
  final WmlDocument? word;
  final SmlWorkbook? workbook;
  final PmlPresentation? presentation;
  final String? password;
}

void _encodeAndWriteOffice(_OfficeDiskSaveJob job) {
  final Uint8List bytes = switch (job.kind) {
    OpcPackageKind.word => WordSerializer().writeBytes(
      job.word!,
      password: job.password,
    ),
    OpcPackageKind.sheet => SheetSerializer().writeBytes(
      job.workbook!,
      password: job.password,
    ),
    OpcPackageKind.slide => SlideSerializer().writeBytes(
      job.presentation!,
      password: job.password,
    ),
    OpcPackageKind.unknown => throw ArgumentError(
      'Cannot save an unknown Office package.',
    ),
  };
  File(job.path).writeAsBytesSync(bytes, flush: true);
}

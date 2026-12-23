import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';

import 'contract.dart';

/// Every document kind the core reports.
enum DocKind {
  docx,
  docm,
  dotx,
  doc,
  dot,
  rtf,
  odt,
  xlsx,
  xlsm,
  ods,
  xls,
  pptx,
  pptm,
  odp,
  pdf;

  /// Word-processing documents.
  bool get isText =>
      const {docx, docm, dotx, doc, dot, rtf, odt}.contains(this);

  /// Spreadsheets.
  bool get isSheet => const {xlsx, xlsm, ods, xls}.contains(this);

  /// Presentations.
  bool get isSlides => const {pptx, pptm, odp}.contains(this);

  /// Binary and pre-XML formats that are read through a converter.
  bool get isLegacy => const {doc, dot, rtf, xls}.contains(this);

  /// Office Open XML packages.
  bool get isOoxml =>
      const {docx, docm, dotx, xlsx, xlsm, pptx, pptm}.contains(this);
}

/// What a file contains, found from its bytes.
final class DocDetection {
  const DocDetection(
    this.kind, {
    required this.detectedBy,
    this.encrypted = false,
    this.hasEmbeddedMacros = false,
    this.lenient = false,
  });

  final DocKind kind;

  /// `content`, or `extension` when only the name could decide.
  final String detectedBy;

  /// The document needs a password.
  final bool encrypted;

  /// The file stores a VBA project. It is never run.
  final bool hasEmbeddedMacros;

  /// A `.doc`/`.dot` name on a pre-97 Word, Write or WordPerfect file: only a
  /// lenient text reading is possible.
  final bool lenient;
}

const _cfb = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];

bool _startsWith(Uint8List bytes, List<int> prefix, [int at = 0]) {
  if (bytes.length < at + prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[at + i] != prefix[i]) return false;
  }
  return true;
}

String _extension(String name) {
  final base = name.split(RegExp(r'[/\\]')).last;
  final dot = base.lastIndexOf('.');
  return dot < 0 ? '' : base.substring(dot + 1).toLowerCase();
}

/// Detects the kind of [bytes] by content. [name] only decides between
/// otherwise identical kinds and for encrypted packages, whose kind is hidden.
DocDetection detectDocument(Uint8List bytes, {String name = ''}) {
  final extension = _extension(name);
  if (bytes.isEmpty) {
    throw const DocException(
      DocErrorCode.unsupportedFormat,
      'The file is empty.',
    );
  }
  if (_isPdf(bytes)) {
    return const DocDetection(DocKind.pdf, detectedBy: 'content');
  }
  if (_startsWith(bytes, ascii.encode(r'{\rtf'))) {
    return const DocDetection(DocKind.rtf, detectedBy: 'content');
  }
  if (_startsWith(bytes, const [0x50, 0x4B, 0x03, 0x04]) ||
      _startsWith(bytes, const [0x50, 0x4B, 0x05, 0x06])) {
    return _zip(bytes);
  }
  if (_startsWith(bytes, _cfb)) return _compound(bytes, extension);
  if (extension == 'doc' || extension == 'dot') {
    final legacy = sniffLegacyWordFile(bytes);
    if (legacy == LegacyWordFileKind.wordForDos ||
        legacy == LegacyWordFileKind.wordPerfect) {
      return DocDetection(
        extension == 'dot' ? DocKind.dot : DocKind.doc,
        detectedBy: 'extension',
        lenient: true,
      );
    }
    throw DocException(
      DocErrorCode.unsupportedFormat,
      'The file is named .$extension but is a ${legacy.label}.',
    );
  }
  throw const DocException(
    DocErrorCode.unsupportedFormat,
    'The file is not a supported office document or PDF.',
  );
}

bool _isPdf(Uint8List bytes) {
  // Readers accept a little leading noise before the header, as viewers do.
  final end = bytes.length < 1024 ? bytes.length : 1024;
  final head = latin1.decode(Uint8List.sublistView(bytes, 0, end));
  return head.contains('%PDF-');
}

DocDetection _zip(Uint8List bytes) {
  final ZipReader zip;
  try {
    zip = ZipReader.fromBytes(bytes);
  } on Object {
    throw const DocException(
      DocErrorCode.corrupt,
      'The ZIP container is damaged.',
    );
  }
  bool has(String name) {
    try {
      return zip.contains(name);
    } on Object {
      return false;
    }
  }

  String? text(String name, int limit) {
    try {
      if (!zip.contains(name)) return null;
      return utf8.decode(zip.read(name, maxBytes: limit), allowMalformed: true);
    } on Object {
      throw DocException(DocErrorCode.corrupt, 'The part $name is damaged.');
    }
  }

  final mimetype = text('mimetype', 256)?.trim();
  if (mimetype != null && has('content.xml')) {
    final kind = switch (mimetype) {
      'application/vnd.oasis.opendocument.text' ||
      'application/vnd.oasis.opendocument.text-template' => DocKind.odt,
      'application/vnd.oasis.opendocument.spreadsheet' ||
      'application/vnd.oasis.opendocument.spreadsheet-template' => DocKind.ods,
      'application/vnd.oasis.opendocument.presentation' ||
      'application/vnd.oasis.opendocument.presentation-template' => DocKind.odp,
      _ => null,
    };
    if (kind != null) {
      return DocDetection(
        kind,
        detectedBy: 'content',
        hasEmbeddedMacros: zip.fileNames.any(
          (name) => name.startsWith('Basic/') && name.endsWith('.xml'),
        ),
      );
    }
  }
  final types = text('[Content_Types].xml', 4 * 1024 * 1024);
  if (types == null) {
    throw const DocException(
      DocErrorCode.unsupportedFormat,
      'The ZIP file is not an office document.',
    );
  }
  String? main(String marker) {
    final match = RegExp(
      'ContentType="(application/vnd\\.[^"]*$marker[^"]*)"',
    ).firstMatch(types);
    return match?[1];
  }

  final kind =
      switch (main(r'\.main\+xml')) {
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml' =>
          DocKind.docx,
        'application/vnd.openxmlformats-officedocument.wordprocessingml.template.main+xml' =>
          DocKind.dotx,
        'application/vnd.ms-word.document.macroEnabled.main+xml' ||
        'application/vnd.ms-word.template.macroEnabledTemplate.main+xml' =>
          DocKind.docm,
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml' ||
        'application/vnd.openxmlformats-officedocument.spreadsheetml.template.main+xml' =>
          DocKind.xlsx,
        'application/vnd.ms-excel.sheet.macroEnabled.main+xml' ||
        'application/vnd.ms-excel.template.macroEnabled.main+xml' =>
          DocKind.xlsm,
        _ => null,
      } ??
      switch (main(r'(presentation|slideshow|template)\.main\+xml')) {
        'application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml' ||
        'application/vnd.openxmlformats-officedocument.presentationml.slideshow.main+xml' ||
        'application/vnd.openxmlformats-officedocument.presentationml.template.main+xml' =>
          DocKind.pptx,
        'application/vnd.ms-powerpoint.presentation.macroEnabled.main+xml' ||
        'application/vnd.ms-powerpoint.slideshow.macroEnabled.main+xml' ||
        'application/vnd.ms-powerpoint.template.macroEnabled.main+xml' =>
          DocKind.pptm,
        _ => null,
      };
  // A package without a declared main part is still recognised by its parts.
  final fallback =
      kind ??
      (has('word/document.xml')
          ? DocKind.docx
          : has('xl/workbook.xml')
          ? DocKind.xlsx
          : has('ppt/presentation.xml')
          ? DocKind.pptx
          : null);
  if (fallback == null) {
    throw const DocException(
      DocErrorCode.unsupportedFormat,
      'The ZIP file is not an office document.',
    );
  }
  return DocDetection(
    fallback,
    detectedBy: 'content',
    hasEmbeddedMacros: zip.fileNames.any(
      (name) => name.toLowerCase().endsWith('vbaproject.bin'),
    ),
  );
}

DocDetection _compound(Uint8List bytes, String extension) {
  final CfbfFile file;
  try {
    file = CfbfFile.fromBytes(bytes);
  } on Object {
    // Damaged Word directories can still hold readable text.
    if (extension == 'doc' || extension == 'dot') {
      return DocDetection(
        extension == 'dot' ? DocKind.dot : DocKind.doc,
        detectedBy: 'extension',
      );
    }
    throw const DocException(
      DocErrorCode.corrupt,
      'The compound document directory is damaged.',
    );
  }
  bool has(String name) {
    try {
      return file.entryByName(name) != null;
    } on Object {
      return false;
    }
  }

  if (has('EncryptionInfo') && has('EncryptedPackage')) {
    final kind = switch (extension) {
      'docx' => DocKind.docx,
      'docm' => DocKind.docm,
      'dotx' => DocKind.dotx,
      'xlsx' => DocKind.xlsx,
      'xlsm' => DocKind.xlsm,
      'pptx' => DocKind.pptx,
      'pptm' => DocKind.pptm,
      _ => null,
    };
    if (kind == null) {
      throw const DocException(
        DocErrorCode.encrypted,
        'The document is protected with a password.',
      );
    }
    return DocDetection(kind, detectedBy: 'extension', encrypted: true);
  }
  if (has('WordDocument')) {
    var template = extension == 'dot';
    var encrypted = false;
    try {
      final word = file.readStream('WordDocument');
      if (word != null && word.length >= 12) {
        final flags = word[10] | (word[11] << 8);
        template = (flags & 0x0001) != 0;
        encrypted = (flags & 0x0100) != 0;
      }
    } on Object {
      // The header decides nothing then; readers report the damage.
    }
    return DocDetection(
      template ? DocKind.dot : DocKind.doc,
      detectedBy: 'content',
      encrypted: encrypted,
      hasEmbeddedMacros: has('Macros'),
    );
  }
  if (has('Workbook') || has('Book')) {
    return DocDetection(
      DocKind.xls,
      detectedBy: 'content',
      encrypted: has('EncryptionInfo'),
      hasEmbeddedMacros: has('_VBA_PROJECT_CUR'),
    );
  }
  if (has('PowerPoint Document')) {
    throw const DocException(
      DocErrorCode.unsupportedFormat,
      'PowerPoint 97–2003 (.ppt) files are not supported. Save as .pptx.',
    );
  }
  throw const DocException(
    DocErrorCode.unsupportedFormat,
    'The compound document is not a Word or Excel file.',
  );
}

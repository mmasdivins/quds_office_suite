import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';

import 'contract.dart';
import 'files.dart';
import 'kind.dart';
import 'limits.dart';

/// Inspects CrispOffice self-declared AI-origin information without writing.
///
/// DOCX-family and ODT carriers bind ranges in the normalized body paragraph
/// text. JSON inputs are explicit portable text/origin bundles. No heuristic
/// AI classifier, remote detector, or authentication claim is involved.
Future<DocOutcome> docAiOrigin(
  String path, {
  DocLimits? limits,
  bool includeRecords = false,
}) async {
  final limit = limits ?? DocLimits.defaults();
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  return runLimited(
    () => _inspectOrigin(bytes, path, includeRecords),
    timeout: limit.timeout,
  );
}

Future<DocOutcome> _inspectOrigin(
  Uint8List bytes,
  String path,
  bool includeRecords,
) async {
  if (fileExtension(path) == 'json') {
    final String raw;
    try {
      raw = utf8.decode(bytes);
    } on FormatException {
      return _outcome(
        'json',
        OfficeAiOriginVerification(status: OfficeAiOriginStatus.malformed),
        coverage: 'portable-text',
      );
    }
    final verification = OfficeAiOriginBundle.verifyJson(raw);
    OfficeAiOrigin? origin;
    if (includeRecords &&
        (verification.status == OfficeAiOriginStatus.matching ||
            verification.status == OfficeAiOriginStatus.changedOrUnbound)) {
      origin = OfficeAiOriginBundle.parse(raw).origin;
    }
    return _outcome(
      'json',
      verification,
      coverage: 'portable-text',
      records: origin?.toJson(),
    );
  }
  final DocDetection detection;
  try {
    detection = detectDocument(bytes, name: path);
  } on DocException catch (error) {
    if (error.code != DocErrorCode.unsupportedFormat) rethrow;
    return _outcome(
      fileExtension(path).isEmpty ? 'unknown' : fileExtension(path),
      OfficeAiOriginVerification(status: OfficeAiOriginStatus.unsupported),
      coverage: 'unsupported',
    );
  }
  if (detection.encrypted) {
    throw const DocException(
      DocErrorCode.encrypted,
      'The document is protected with a password; AI-origin data was not read.',
    );
  }
  final WmlDocument document;
  switch (detection.kind) {
    case DocKind.docx || DocKind.docm || DocKind.dotx:
      document = WordDeserializer().readBytes(bytes);
    case DocKind.odt:
      document = await OdtDocumentReader.readBytes(bytes);
    default:
      return _outcome(
        detection.kind.name,
        OfficeAiOriginVerification(status: OfficeAiOriginStatus.unsupported),
        coverage: 'unsupported',
      );
  }
  final data = document.aiOrigin;
  return _outcome(
    detection.kind.name,
    OfficeAiOriginData.verifyOptional(data, document.aiOriginBodyText),
    coverage: 'body-paragraph-text',
    records: includeRecords ? data?.manifest?.toJson() : null,
  );
}

DocOutcome _outcome(
  String kind,
  OfficeAiOriginVerification verification, {
  required String coverage,
  Map<String, Object?>? records,
}) => DocOutcome({
  'kind': kind,
  'verificationScope': 'CrispOffice self-declared AI-origin records',
  'coverage': coverage,
  ...verification.toJson(),
  'text': switch (verification.status) {
    OfficeAiOriginStatus.matching =>
      'Recorded text matches its self-declared AI-origin information. '
          'The declaration is not authenticated.',
    OfficeAiOriginStatus.changedOrUnbound =>
      'AI-origin information is present, but the document or a recorded '
          'range has changed or cannot be bound. '
          '${verification.matchingEntries} of ${verification.entryCount} '
          'entries still match. The declarations are not authenticated.',
    OfficeAiOriginStatus.absent =>
      'No CrispOffice AI-origin record was found. '
          'This does not establish human authorship.',
    OfficeAiOriginStatus.malformed =>
      'CrispOffice AI-origin information is malformed. '
          'No authorship conclusion can be drawn.',
    OfficeAiOriginStatus.unsupported =>
      'This verifier does not support this file or AI-origin record version. '
          'No authorship conclusion can be drawn.',
  },
  'records': ?records,
});

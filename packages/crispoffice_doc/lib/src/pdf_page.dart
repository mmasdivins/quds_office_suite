import 'package:quds_office_engine/quds_office_engine.dart';

import 'contract.dart';
import 'files.dart';
import 'limits.dart';

/// Read searchable text on one physical PDF page in reading order.
Future<DocOutcome> docPdfPage(
  String path, {
  required int page,
  int maxChars = 12000,
  DocLimits? limits,
}) async {
  if (page < 1 || maxChars < 1 || maxChars > 12000) {
    throw const DocException(
      DocErrorCode.invalidArgument,
      'Page must be positive and maxChars must be in 1..12000.',
    );
  }
  final limit = limits ?? DocLimits.defaults();
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  return runLimited(() {
    final pdf = PdfFile.open(bytes);
    if (page > pdf.pageCount) {
      throw const DocException(
        DocErrorCode.invalidArgument,
        'Page is outside the PDF.',
      );
    }
    if (pdf.permissions?.canCopy == false) {
      throw const DocException(
        DocErrorCode.permissionDenied,
        'The PDF restricts text copying.',
      );
    }
    final index = page - 1;
    final list = pdf.deferredDisplayList(index);
    final blocks = PdfExtract.readingBlocksFromLists(
      structure: pdf.structTree,
      lists: [PdfDisplayList(page: list.page, runs: list.selectableRuns)],
      redactions: pdf.redactions,
      pageCount: pdf.pageCount,
      pageIndex: index,
      language: pdf.info.language,
    );
    final text = blocks
        .map((block) => block.textOnPage(index))
        .where((part) => part.isNotEmpty)
        .join('\n');
    final truncated = text.length > maxChars;
    var end = maxChars;
    if (truncated) {
      final last = text.codeUnitAt(end - 1);
      if (last >= 0xd800 && last <= 0xdbff) end--;
    }
    return DocOutcome({
      'page': page,
      'pages': pdf.pageCount,
      'text': truncated ? text.substring(0, end) : text,
      'truncated': truncated,
    });
  }, timeout: limit.timeout);
}

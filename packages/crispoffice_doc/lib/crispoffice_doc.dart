/// Read, inspect, edit, convert and create office documents without Flutter.
///
/// Every command returns a [DocOutcome] or throws a [DocException]. The CLI
/// (`crispoffice doc`) and the MCP server (`crispoffice mcp`) wrap the same
/// functions, so their results are identical.
library;

export 'src/ai_origin.dart' show docAiOrigin;
export 'crispoffice_doc_assistant.dart';
export 'src/commands.dart';
export 'src/contract.dart';
export 'src/files.dart';
export 'src/kind.dart' show DocDetection, DocKind, detectDocument;
export 'src/limits.dart' show DocLimits, classifyDocError, runLimited;
export 'src/read.dart' show ExtractOptions, docMaxExtractChars;
export 'src/word_render.dart' show DocIncludes;
export 'src/convert.dart' show csvOf, docConvert, docConversions;
export 'src/edit.dart'
    show docApply, docInspect, docInspectItems, docRevision, docValidate;
export 'src/mcp.dart' show DocMcpServer, DocMcpTool, serveDocMcp;
export 'src/operations.dart' show docOperations, operationSchema;
export 'src/pdf_page.dart' show docPdfPage;
export 'src/create.dart'
    show
        DocCreateSource,
        docCreate,
        docCreateSourceLimit,
        markdownToDocx,
        outlineToPptx,
        parseCsv,
        rowsToXlsx;
export 'src/edit.dart' show docVba;
export 'src/find.dart' show docDiff, docFind, docMaxFindMatches;
export 'src/check.dart' show docCheck, docMaxIssues;
export 'src/compare.dart' show docCompare, docCompareMaxCells, docConsolidate;
export 'src/merge.dart' show docMerge, docMergeMaxRecords;
export 'src/split_join.dart'
    show
        docJoin,
        docJoinMaxInputs,
        docSplit,
        docSplitModes,
        docSplitNamePattern;
export 'src/cite.dart' show docCite;
export 'src/render.dart'
    show docRender, docRenderMaxDpi, docRenderMaxPixels, docRenderMinDpi;
export 'src/zotero.dart' show ZoteroSource, docZoteroLookup, docZoteroMaxItems;
export 'src/zotero_library.dart' show docZoteroLibrary;
export 'src/structure_diff.dart' show docDiffMaxChanges, docStructureDiff;

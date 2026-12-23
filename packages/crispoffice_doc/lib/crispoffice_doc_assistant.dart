/// Browser-safe document context and reviewable text edits for an assistant.
///
/// The generated [DocAssistantProposal.macro] is the native plan accepted by
/// the document CLI and MCP tools. Applying it in an editor uses the same
/// operation handlers; the editor remains responsible for authorization and
/// undo history. This entry point imports no filesystem or network code.
library;

export 'package:quds_office_engine/quds_office_engine.dart'
    show
        OfficeAiOrigin,
        OfficeAiOriginEntry,
        OfficeAiOriginManifest,
        OfficeAiOriginData,
        OfficeAiOriginBundle,
        OfficeAiOriginLimits,
        OfficeAiOriginStatus,
        OfficeAiOriginVerification,
        OfficeAiOriginEntryVerification,
        normalizeOfficeAiOriginText;

export 'src/assistant.dart';
export 'src/contract.dart';
export 'src/macro_source.dart'
    show
        docCompileMacro,
        docCompileMacroTool,
        docMacroCompileSchema,
        docMacroSourceSchema;
export 'src/operations.dart' show docOperations, operationSchema;

# crispoffice_doc

The shared core behind `crispoffice doc` and `crispoffice mcp`. It reads,
checks, edits, compares and converts office documents and PDFs in pure Dart, on
top of `quds_office_engine`, without Flutter, FFI or credential stores. Only the
Zotero functions use the network, and only to reach Zotero.

Each command is one function that returns a `DocOutcome` (a JSON-ready
`result` and warnings) or throws a `DocException` with a stable `error.code` and
exit code. The CLI prints the outcome as an envelope; the MCP server returns
the same `result` as `structuredContent`.

```dart
final outcome = await docExtract('report.docx');
print(outcome.result['text']); // markdown

await docCompare('v1.docx', 'v2.docx', output: 'redline.docx');
```

## Functions

| Function | Command | What it does |
| --- | --- | --- |
| `docInfo`, `docExtract` | `info`, `extract` | Kind and counts; text as markdown, plain text or JSON |
| `docInspect` | `inspect` | The structure operations address (paragraph anchors, tables, content controls, sheets, shapes) and a `revision` hash |
| `docFind` | `find` | Matches by text, regex or formatting, with operation selectors |
| `docCheck` | `check` | Lint with suggested fix operations; package integrity; slide layout |
| `docDiff`, `docStructureDiff` | `diff` | Text diff and structural change list |
| `docOperations`, `operationSchema` | `operations` | Every operation with its JSON Schema |
| `docValidate`, `docApply` | `validate`, `apply` | Run a plan (DOCX, XLSX, PPTX, ODT) to a new file |
| `docCompare`, `docConsolidate` | `compare` | Redline of two versions; several reviewers merged into one |
| `docMerge` | `merge` | Mail merge from JSON, CSV or XLSX |
| `docSplit`, `docJoin` | `split`, `join` | One file per chapter/section/page; documents appended into one |
| `docConvert`, `docCreate` | `convert`, `create` | Format conversion (including Word to HTML); new files from markdown, rows or an outline |
| `docRender` | `render` | One page or slide as a PNG |
| `docVba` | `vba` | Run VBA source against a document |
| `docZoteroLookup`, `docCite` | `zotero`, `cite` | Zotero lookups in a CSL style; citations and bibliography inserted as Zotero fields |
| `serveDocMcp` | `crispoffice mcp` | The MCP server over stdio, confined to one root folder |

Every function takes `DocLimits` (input size, time, plan steps). Writing
functions write through a temporary file and never overwrite their input.

The contract (`crispoffice-doc/1`) and the design are described in
[`docs/roadmaps/document-cli-and-mcp.md`](../../docs/roadmaps/document-cli-and-mcp.md),
what was added after comparing other office servers in
[`docs/roadmaps/document-operations-gaps.md`](../../docs/roadmaps/document-operations-gaps.md).
The command line is documented in
[`packages/crispoffice_cli/README.md`](../crispoffice_cli/README.md#documents).

## In-app writing assistants

Import `package:crispoffice_doc/crispoffice_doc_assistant.dart` in browser or
native hosts. This entry point exposes the versioned contract, operation
schemas and `DocAssistantCapture` without importing filesystem or network
adapters. The main library exports the assistant types for headless consumers
as well.

The host captures the current `WmlDocument`, a document identity, a monotonic
editor revision, and a `DocAssistantSelection`. Paragraph indexes and UTF-16
offsets follow the same ordering as `office_inspect` and `docx.replaceText`.
Capturing does not save, change the document, or contact a model.

```dart
final capture = DocAssistantCapture.capture(
  document,
  documentId: 'open-document-1',
  documentName: 'Report.docx',
  revision: editorRevision,
  selection: const DocAssistantSelection(
    startParagraph: 0,
    startOffset: 0,
    endParagraph: 0,
    endOffset: 12,
  ),
  scope: DocAssistantScope.selection,
);

// After receiving literal text from the host's provider and showing a preview:
final proposal = capture.proposal(
  responseText,
  mode: DocAssistantEditMode.replaceSelection,
);
final edit = capture.apply(proposal, document, revision: editorRevision);
// An editor puts apply/undo/redo inside one of its existing history commands.
edit.undo();
edit.redo();
```

`DocAssistantContext.toInferenceJson()` is untrusted **data** for the host's
prompt. It contains the chosen text, scope and truncation flags, with no
document name, identity, revision or selection coordinates. `toJson()` retains
those fields for local/MCP edit contracts; it is not the inference payload.
Neither form contains provider credentials. Context is capped at 24,000
UTF-16 code units by default without splitting a surrogate pair. Document scope
prioritizes the selected passage as `selectedText` and uses the remaining
budget for body text; the two together stay within the cap. `truncated` and
`selectionTruncated` disclose omitted content. None scope exposes no text.
Body text includes table and frame paragraphs; headers, footnotes, endnotes
and comments are not silently included in that context.

Every proposal contains a native `OfficeMacro` plan accepted by the existing
CLI and MCP APIs. Model output is a literal replacement string: it cannot
choose a tool, a different document, a path, or a command. Single-paragraph
replacement and insertion use `docx.replaceText`; newlines become paragraph
breaks through `docx.paragraphSplit`, preserving the existing prefix, suffix
and surrounding run formatting. Whole adjacent paragraphs can be replaced
using reverse `docx.paragraphDelete` steps. That operation requires complete
plain paragraphs in one section or text container, without anchored comments,
bookmarks, fields, links, notes, pictures or content controls. New output
inherits the first selected paragraph's formatting. Partial selections across
paragraphs remain available as context or for insertion after the selection.
Insertion is capped at 64,000 UTF-16 code units and 256 paragraphs; a whole
paragraph rewrite can consume at most 256 source paragraphs.

The host checks the active document identity, current selection, disposal and
read-only state again when Apply is pressed. The core additionally checks
document identity, host revision, paragraph identities, current source text,
protection, signatures, pending tracked changes and exact field boundaries.
Rewrites cannot flatten a field, citation, note reference or picture into plain
text; ordinary prose beside these references remains editable.
An incomplete selected context cannot be used to replace its complete source.
Unsupported operations fail atomically. Structural edits refuse documents
with paragraph-indexed index marks rather than leaving those marks stale.
The Studio bridge in `studio_assistant_document.dart` commits these operations
to the existing editor history and restores selection on Undo.

The context's `hostRevision` is **not** `office_apply.expectRevision`: the latter
is a hash of an input file. When replaying a generated plan against a file,
use the exact source document version, obtain its revision with `office_inspect`,
validate the plan and pass that file revision to `office_apply`. The tests cover
both the file MCP server and the in-memory macro MCP adapter with the same plans.

## AI-origin declarations and verification

The browser-safe entry point also exports `OfficeAiOrigin`,
`OfficeAiOriginEntry`, `OfficeAiOriginManifest`, `OfficeAiOriginData` and
`OfficeAiOriginBundle`. A host can supply an origin record for its literal
response when creating a proposal:

```dart
final origin = OfficeAiOrigin.create(
  text: responseText,
  providerId: providerId,
  endpointOrigin: configuredEndpoint.origin,
  requestedModel: requestedModel,
  reportedModel: reportedModel,
  task: 'draft',
);
final proposal = capture.proposal(
  responseText,
  mode: DocAssistantEditMode.insert,
  origin: origin,
);
```

The host computes the resulting body and exact fragment range and adds
`docx.recordAiOrigin` as the plan's last step. The same operation validates the
body hash, UTF-16 range and text hash in the editor and MCP/CLI. Text and origin
data roll back together if any step fails and share one Undo/Redo snapshot.
The engine persists the bounded record in an owned DOCX part and in ODT
metadata. Subsequent text changes conservatively unbind previous entries;
appending a new entry never moves or rebinds an old claim to identical text.

For files, `docAiOrigin(path, includeRecords: true)` reads DOCX-family, ODT or
portable JSON bundles. `crispoffice doc origin` and the read-only
`office_ai_origin` MCP tool return the same result. States are `matching`,
`changedOrUnbound`, `absent`, `malformed` and `unsupported`.
Every result identifies the record as **self-declared**, with
`authenticated: false`. A matching hash is not an authenticated provider
claim; an absent record does not establish human authorship.

No prompts, keys, filenames, local document IDs or source-document text enter
the origin metadata. Requested and provider-reported model names are separate
declarations. Ordinary text copying, PDF export, generic cross-document paste
and arbitrary external editor rewrites do not have a preservation guarantee.
See the [format specification](../../docs/ai-origin-format.md) for precise
bindings, bounds, carriers and limitations. This format is not C2PA and does
not establish AI Act compliance.

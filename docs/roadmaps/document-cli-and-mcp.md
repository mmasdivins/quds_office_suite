# Documents from the command line and over MCP

Status: implemented (2026-12-15). P0–P3 are in `packages/crispoffice_doc` and
`crispoffice_cli`; P4 is `.github/workflows/crispoffice-cli-release.yml`. After
comparing other office MCP servers, more commands and operations were added;
they are listed under [Later additions](#later-additions) and in
[document-operations-gaps.md](document-operations-gaps.md). Open: the Open XML
SDK validation of created files in CI, and a first tagged release.

This plan makes the headless document engine (`quds_office_engine`) usable
by programs that are not CrispOffice Studio. It adds two front ends:

- a `crispoffice doc …` command group, and
- a `crispoffice mcp` stdio server.

Both front ends call one shared command core and return the same JSON.

## Why

| Consumer | Needs | Front end |
| --- | --- | --- |
| **AIToolkit chat** (`ki.akademie-rs.de`, Python/Gradio) | Read uploaded office files, edit or convert them, and create new ones from LLM tool calls, one stateless call per tool. Runs on a Linux VPS without Dart. | CLI (compiled Linux binary, called as a subprocess) |
| **Desktop agents** (Claude Code, Claude Desktop, Codex) | Edit local DOCX/XLSX/PPTX through a standard protocol instead of ad-hoc Python scripts. | MCP |
| **CrispCloud and others** | The same features, without reimplementing them. | Either |

The CLI is the priority because AIToolkit can use it directly. MCP comes second
and reuses the same core.

## What already exists

The engine already provides most of the functionality. It is reachable only
from Studio and from development scripts that need a Dart SDK and a repository
checkout (`dart run tool/…`).

| Capability | Where | Gap |
| --- | --- | --- |
| Text extraction for DOCX, XLSX, PPTX, ODT/ODS/ODP and PDF | `lib/src/extract/office_text_extractor.dart` (`OfficeTextExtractor.extract`) | `.doc`/`.dot`/RTF are not routed, although `legacy_doc_parser` is already a dependency. Exposed through no CLI. |
| Addressable structure (paragraphs, tables, sheets, shapes) | `OfficeOperationCatalog.inspect` (`lib/src/automation/office_operations.dart:579`) | Exposed only through the dev CLI and the per-document MCP server. |
| Transactional edit operations: 66 DOCX, 10 XLSX and 9 PPTX | `OfficeOperationCatalog`, `lib/src/automation/operations/` | `operations` lists **parameter names only**. An LLM needs types, required fields, enums and a one-line description for each. |
| Plan validation and execution with limits | `OfficeMacroPolicy` (`office_macro_runtime.dart`): 64 MiB input, 128 MiB expanded, 4096 parts, 1000 steps, 30 s | Good. Keep these as the defaults. |
| VBA subsets compiled to plans (Excel, Word, PowerPoint) | `office_vba_language.dart` | Dev CLI only. |
| DOCX to PDF in pure Dart | `OfficePdfExport.word`, `tool/docx_to_pdf.dart` | Dev script only. |
| `.doc` to structured DOCX | `packages/legacy_doc_parser` (`convertLegacyWordToStructuredDocx`) | Not exposed. |
| Dev CLI | `tool/macros/office_macro.dart` (`operations`, `inspect`, `validate`, `run`, `compile*`, `*-vba`) | Not shipped; needs `dart run` inside the repository. |
| MCP stdio server | `tool/macros/office_macro_mcp.dart` and `lib/src/automation/office_macro_mcp.dart`. Tools: `office_document_inspect`, `office_macro_validate`, `office_macro_run`, `office_macro_compile`, `office_macro_record_start`, `office_macro_record_stop` | One process per **fixed document**, chosen at launch. That suits a local client but not an agent that works on many files. |
| Shipped CLI | `packages/crispoffice_cli` (`crispoffice`): `args` `CommandRunner` with a global `--json` flag | Accounts and calendar only. |

## Decisions

1. **One core, two front ends.** Create a new pure-Dart package
   `packages/crispoffice_doc` that depends on `quds_office_engine` only: no
   Flutter, no `ffi`, no mail or credential packages. It exposes one function
   per command that takes typed arguments and returns a JSON-ready result
   (see the contract below). `crispoffice_cli` registers the `doc` and `mcp`
   commands on top of it.
2. **`doc` commands never touch credential stores**, the network, or files
   other than the named input, plan and output.
3. **Reuse `OfficeMacroSession` and `OfficeMacroPolicy`.** Do not write a
   second edit path. The new MCP server may reuse `local_mcp_stdio.dart` and
   `mcp_tool_session.dart`, which have already been hardened.
4. **Keep `tool/macros/office_macro_mcp.dart`** for existing per-document users.
   It may later become a thin wrapper over the core.
5. **Embedded macros stay inert.** Nothing executes VBA that is stored inside
   a document. VBA runs only when its source is passed explicitly.

## Contract

The contract is versioned as `crispoffice-doc/1`. Any change that breaks a
caller bumps the major version. `crispoffice doc version` reports the version.

### Invocation and output

```text
crispoffice --json doc <command> [arguments]
```

- With `--json`, stdout carries exactly **one** JSON object. Without it, the
  same information is printed for people. Diagnostics go to stderr.
- Success:

  ```json
  {"ok": true, "contract": "crispoffice-doc/1", "command": "extract",
   "result": { }, "warnings": [{"code": "…", "message": "…"}]}
  ```

- Failure, also on stdout when `--json` is given:

  ```json
  {"ok": false, "contract": "crispoffice-doc/1", "command": "apply",
   "error": {"code": "operation_invalid", "message": "…", "step": 3, "detail": { }}}
  ```

- Exit codes:

  | Code | Meaning |
  | --- | --- |
  | 0 | Success |
  | 64 | Usage error (`usage`, `invalid_argument`, `unsupported_conversion`, and for MCP `path_outside_root`, `permission_denied`) |
  | 65 | Input is not a supported, readable document (`unsupported_format`, `corrupt`, `encrypted`) |
  | 66 | Input file missing (`not_found`) |
  | 67 | Plan invalid (`operation_invalid`, `revision_mismatch`) |
  | 73 | Output refused (`output_exists`, `output_is_input`, `output_extension`, `output_failed`) |
  | 75 | Limit exceeded (`too_large`, `timeout`, `too_many_steps`) |
  | 70 | Internal error (`internal`, a bug) |

- `error.code` values are stable strings. Messages are English and may change.
- Warning codes so far: `encrypted` (`info` on a protected file),
  `structure_unavailable` (an ODT read as plain paragraphs),
  `recovered_text_only` (a damaged `.doc`), `lenient_text` (Word for DOS,
  Write or WordPerfect named `.doc`).
- **Type detection is by content, not by file extension.** A `.docx` that is
  really a `.doc` is reported as `doc`.
- **Writing:** an output must not exist (use `--force` to replace) and must not
  be the input. It is written to a temporary file beside the target and renamed
  only after success. The input is never modified.
- **Limits** default to `OfficeMacroPolicy` and can only be lowered with
  `--max-bytes`, `--timeout-ms` and `--max-steps`.
- **Optimistic concurrency:** `inspect` returns `revision`, a content hash.
  `apply --expect-revision R` fails with `revision_mismatch` if the input has
  changed since.

### Commands

| Command | Arguments | `result` |
| --- | --- | --- |
| `version` | — | `{contract, version, gitHash, engineVersion}` |
| `info IN` | — | `{kind, detectedBy, bytes, encrypted, hasEmbeddedMacros, legacy, counts: {paragraphs, tables, sections, sheets, slides, pages?}}`. `kind` is one of `docx docm dotx doc dot rtf odt xlsx xlsm ods xls pptx pptm odp pdf`. |
| `origin IN` | `--records` | `{kind, verificationScope, coverage, assertion: "self-declared", authenticated: false, status, entryCount, matchingEntries, entries, text, records?}`. Local DOCX/ODT/portable-JSON verification. Status is `matching`, `changedOrUnbound`, `absent`, `malformed` or `unsupported`; no inference of human authorship follows from absence. See [AI-origin format](../ai-origin-format.md). |
| `extract IN` | `--as text\|markdown\|json` (default `markdown`), `--max-chars N`, `--sheets A,B`, `--range A1:F50`, `--slides 1-5`, `--include notes,comments,headers,footnotes` (default `notes,footnotes`) | `{kind, text, truncated, sheets?: [{name, rows, truncated}], slides?: [{index, title, text, notes}], blocks?, pages?}`. With `--as json`, Word-like documents also return `blocks` (`heading`, `paragraph`, `listItem`, `table`, `notes`, `comments`, `headers`). Markdown keeps headings, lists and tables. Covers every `kind` above; `.doc`/`.dot` go through `legacy_doc_parser`, with its lenient text fallback for old Word, Write and WordPerfect. |
| `inspect IN` | `--max-items N` | `{kind, revision, document}` with the structure from `OfficeOperationCatalog.inspect`: the indexes that operations refer to. Must be bounded and say when it is truncated. |
| `operations` | `--format docx\|xlsx\|pptx`, `--names-only` | `{format: {op: {description, params: JSONSchema}}}`. The schema states types, required fields and enums for every parameter. This is the main **new** work in this command. |
| `compile-macro` | `--format docx\|xlsx\|pptx`, `--language L`, `--source FILE\|-`, `--entry Main` | `{language, macro, steps}` with the native plan. Compilation takes no document path. |
| `validate IN` | `--plan FILE\|-`, `--parameters FILE` | `{valid, steps, warnings}` without writing anything. |
| `apply IN -o OUT` | `--plan FILE\|-`, `--parameters FILE`, `--expect-revision R`, `--force` | `{output, kind, steps, revisionBefore, revisionAfter, receipt}`. If any plan step fails, nothing is written. The plan is the existing native macro JSON. |
| `convert IN -o OUT` | `--force` | `{output, from, to, limitations: [...]}`. Required pairs: `doc/dot/rtf → docx` and `docx → pdf`. `odt ↔ docx` and `xlsx → csv` where the engine supports them. Every other pair is `unsupported_conversion`. The output format comes from the `OUT` extension. |
| `create -o OUT` | `--from-markdown FILE\|-` (DOCX), `--from-rows FILE\|-` (XLSX: CSV, or JSON `[{sheet, rows}]`), `--from-outline FILE\|-` (PPTX: JSON `[{title, bullets, notes}]`), `--template FILE` (optional: take styles from it) | `{output, kind, counts}`. Markdown needs headings, paragraphs, bold, italic, links, nested lists, tables and footnotes (`[^1]`). |
| `vba IN -o OUT` | `--source FILE.bas\|-`, `--dialect excel\|word\|powerpoint`, `--entry Main` | As for `apply`. Compiles with the existing dialects, then runs the native plan. |

`-` means stdin. Callers pass a plan or markdown as stdin, never as an
argument.

### Later additions

Added after the first phases, with the same contract:

| Command | `result` |
| --- | --- |
| `find IN [--find T]` | Matches with the selectors operations take, or the formats in use |
| `check IN` | `{issues: [{severity, code, message, where, fix?}]}`: placeholders, references, headings, citations, formula errors, names, alt text, pending changes, package integrity (malformed XML, missing parts, missing content types), slide layout |
| `diff A B` | `{same, added, removed, diff, structure?: [{path, before, after}]}` |
| `compare BEFORE AFTER… -o OUT` | `{same, changedParagraphs, insertedParagraphs, deletedParagraphs, movedParagraphs, formattedParagraphs, revisions, authors?, conflicts?, unmarked?}` |
| `merge TEMPLATE --data D` | One document, or `{outputs}` with `--out-dir` |
| `split IN --out-dir DIR` | `{by, parts, outputs, titles}` |
| `join A B… -o OUT` | `{inputs, sections, revision, output}` |
| `render IN -o OUT.png` | `{output, page, pages, width, height}` |
| `zotero --item K` / `cite IN -o OUT` | CSL-rendered citations; Zotero fields inserted (exit 69 when Zotero cannot be reached) |

`convert` also writes HTML from every Word format. `apply` runs on ODT
through the Word model. Every Word step takes `track` and `author`, and a
paragraph may be addressed by its `inspect` anchor.

### MCP server

```text
crispoffice mcp --root DIR [--write [--allow-overwrite]] [--allow-network] [--max-bytes N] [--timeout-ms N]
```

- Uses the stdio transport of the MCP specification 2025-11-25, like the
  existing bridge.
- **Workspace-rooted:** every path argument is relative to `--root`. Absolute
  paths, `..` and symlinks that lead outside the root are rejected with
  `path_outside_root`. This replaces the "one document per process" model.
- **Read-only by default.** Tools that write are not even listed without
  `--write`. A separate `--allow-overwrite` flag allows callers to use
  `force` on a distinct output when the tool supports it.
- **Network tools are opt-in.** `--allow-network` enables the Zotero tools.
  The [isolated Linux profile](../../tool/hosted-mcp/README.md) mounts input
  and output separately and disables external network access at the OS level.
- File tools share the CLI command implementations: `office_version`,
  `office_info`, `office_ai_origin`, `office_pdf_page`,
  `office_extract`, `office_inspect`, `office_find`, `office_check`,
  `office_diff`, `office_zotero`, `office_cite`*, `office_operations`,
  `office_macro_compile`, `office_validate`,
  `office_apply`*, `office_compare`*, `office_merge`*, `office_split`*,
  `office_join`*, `office_render`*, `office_convert`*, `office_create`*,
  `office_vba`*. The starred tools write.
  `office_pdf_page` and `doc pdf-page IN --page N` return text in reading
  order for one physical PDF page, with its page number and truncation status.
  - The input schema of each tool is the command's arguments.
  - `structuredContent` is exactly the CLI's `result`; the text content
    summarises it.
  - Errors use `isError: true` with the same `error` object.
  - `tools/list` publishes `readOnlyHint`, `destructiveHint` and
    `idempotentHint`. The workspace marks tools destructive when the host
    permits replacement through `force`.
- One request at a time per process is enough. Each call runs in an isolate
  with the policy limits, as the existing bridge does.

## Phases

Each phase ends with merged tests and an updated `packages/crispoffice_cli/README.md`.

1. **P0, skeleton and reading.** Package `crispoffice_doc`, the `doc` group,
   the JSON envelope, exit codes, and `version`, `info` and `extract`,
   including `.doc` routing. *Already useful: AIToolkit can replace its weak
   `.doc` extraction.*
2. **P1, editing and conversion.** `inspect`, `operations` with real JSON
   Schemas, `validate`, `apply` and `convert` (`doc → docx`, `docx → pdf`).
3. **P2, MCP.** `crispoffice mcp --root`, with tools listed and called through
   the shared core.
4. **P3, creation.** `create` (markdown → DOCX, rows → XLSX, outline → PPTX)
   and `vba`.
5. **P4, distribution.** CI release binaries `crispoffice-linux-x64`,
   `-linux-arm64`, `-windows-x64.exe` and `-macos-arm64`, built with
   `dart compile exe` and published with SHA-256 checksums. A Linux binary must
   run on Ubuntu 22.04+ without a Dart SDK.

## Acceptance

- **Unit tests per command:** success, every documented `error.code`, the exit
  code, and that the input is unchanged.
- **Parity test:** for each fixture and command, the CLI's `result` equals the
  MCP `structuredContent`.
- **Hostile input:** truncated ZIP, zip bomb, a `.doc` with a broken compound
  directory, wrong extension, encrypted file. Each one fails with a code,
  within limits, and never crashes or hangs. Reuse the existing fuzz
  reproducers.
- **Path tests for MCP:** `..`, absolute, symlink out of root, and write tools
  without `--write`.
- **Round trip:** `create` → `extract` gives back the text. `apply` →
  `inspect` shows the change. Outputs open in the Open XML SDK validator that
  CI already uses.
- **Performance:** `extract` of a 20-page DOCX finishes in under 1 s on the
  Linux binary, and startup is under 200 ms.

## Out of scope

- Writing binary `.doc`/`.xls`/`.ppt`.
- Evaluating fields or recalculating a whole workbook beyond what the engine
  already does.
- Running embedded macros.
- Network access beyond the Zotero lookup used by `zotero`, `cite` and
  `office_zotero`.
- Mail, calendar and accounts over MCP, which have their own grant-based
  bridge (`productivity_live_mcp.dart`).

## Consumers

The AIToolkit integration that depends on this contract is described in
`AIToolkit/OFFICE_TOOLS_INTEGRATION.md`
([CrispStrobe/AIToolkit](https://github.com/CrispStrobe/AIToolkit)).

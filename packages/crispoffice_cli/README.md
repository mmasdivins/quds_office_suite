# CrispOffice CLI

Manages CrispOffice accounts, calendars and documents from a terminal. It is
pure Dart and uses the same Exchange (EWS), CalDAV and document code as the
desktop app.

```bash
dart compile exe bin/crispoffice.dart -o crispoffice.exe
```

## Accounts

```bash
crispoffice accounts add --provider ews --url mail.example.com \
  --domain EXAMPLE --login ada --mailbox ada@example.com
crispoffice accounts add --env-file account.env
crispoffice accounts list
crispoffice accounts test ada
crispoffice accounts services ada --use calendar,tasks
crispoffice accounts remove ada --yes
```

`add` asks for the password, or reads it with `--password-stdin` or from
`--env-file` (`EWS_SERVER`, `EWS_LOGIN`, `EWS_PW`, `EWS_DOMAIN`, `EWS_MAIL`, or
`CALDAV_URL`, `CALDAV_LOGIN`, `CALDAV_PW`). A password is never accepted as an
argument. `add` signs in before it saves. Adding the same account again updates
its password.

Google and Microsoft accounts give access to tasks. They sign in with the
browser and need the OAuth client ID of a desktop app:

```bash
crispoffice accounts add --provider microsoft --client-id ID --write-tasks
crispoffice accounts add --provider google --client-id ID \
  --client-secret-file secret.txt
```

### Tags for one account

An account can add its own tags to new events. With this rule, every event that
gets the tag `Feiertag` is also tagged `Frei`:

```bash
crispoffice accounts tags ada --add Feiertag=Frei
crispoffice accounts tags ada --remove Feiertag
```

The rules apply to `add`, `import`, and `holidays`. They are stored with the
account on this computer. The desktop app does not use them, and neither do
commands with `--env-file`.

## Where passwords are kept

The CLI uses the store that is selected in CrispOffice, and can change it:

```bash
crispoffice credentials show
crispoffice credentials use vault --copy
crispoffice --keychain ~/work.keychain-db credentials use keychain
```

| Store | Contents | Shared with the app |
| --- | --- | --- |
| `system` | Windows user encryption, Linux Secret Service, or macOS login keychain | Windows and Linux |
| `keychain` | An existing macOS keychain file | Yes |
| `vault` | A file encrypted with a master password | Yes |
| `session` | Nothing is saved | – |

`--copy` copies the saved accounts and leaves the old store unchanged. Restart
the app after changing the store. `--store` uses another store for one command.
The vault asks for its master password, or reads it with
`--vault-password-file`.

On macOS, the app's system store is private to the app. Choose the vault or a
keychain file to share accounts with it. macOS can ask whether the program may
use an item that the app created, or read the app's data. On Windows, run the
CLI as the same user as the app.

## Calendar

```bash
crispoffice calendar calendars
crispoffice calendar tags
crispoffice calendar list --from 2027-01-01 --to 2027-03-31 --tag Lehre
crispoffice calendar add --title Klausur --date 2027-02-08 --tag Lehre,Prüfung
crispoffice calendar add --title Beratung \
  --start 2027-02-09T14:00 --end 2027-02-09T15:00
crispoffice --json calendar list --title Klausur
crispoffice calendar edit --id ID --on 2027-02-08 --title Nachklausur
crispoffice calendar delete --tag Lehre --to 2027-12-31 --yes
crispoffice calendar export termine.ics --tag Lehre
crispoffice calendar import termine.ics --tag Import --dry-run
```

Commands use the primary calendar unless `--calendar` names another one. Adding
or importing skips events with the same title and dates. `delete` only lists its
matches until `--yes` is given; Exchange moves them to Deleted Items. Repeating
events and meetings can be listed but not deleted.
For a reviewed bulk delete, pass the JSON preview's `revision` to
`--expect-revision` with `--yes`. The command checks the matches again before
deleting anything.

`import` adds repeating events as single entries, from today for two years
unless `--from` and `--until` say otherwise. It keeps exceptions and the time
zones that the file defines. Hourly rules and rules by week number are refused.

## Holidays in Baden-Württemberg

```bash
crispoffice calendar holidays --dry-run
crispoffice calendar holidays --set public,school --to 2030-12-31
crispoffice calendar delete --tag Schulferien --to 2031-01-01 --yes
```

| Set | Tag | Source |
| --- | --- | --- |
| `public` | `Feiertag` | Calculated for any year |
| `school` | `Schulferien` | [Kultusministerium](https://km.baden-wuerttemberg.de/de/service/ferien), until 7 September 2030 |
| `university` | `Semesterferien` | [University of Tübingen](https://uni-tuebingen.de/studium/studienorganisation/semester-und-studienplanung/semestertermine/), until 30 September 2027 |

The published dates are part of the program, so later ones need an update of
`lib/src/holidays.dart`. Days that each school chooses itself are not included.

## Documents

`crispoffice doc` reads, checks, edits, compares and converts office documents
and PDFs without the app. Programs call it with `--json` and get exactly one
JSON object on stdout:

```json
{"ok":true,"contract":"crispoffice-doc/1","command":"info","result":{},"warnings":[]}
{"ok":false,"contract":"crispoffice-doc/1","command":"info","error":{"code":"not_found","message":"…"}}
```

It reads DOCX, DOCM, DOTX, DOC, DOT, RTF, ODT, XLSX, XLSM, ODS, XLS, PPTX,
PPTM, ODP and PDF. The kind comes from the content, not the extension, so a
`.doc` that is really a DOCX is read as one. A `.doc` from Word for DOS, Write
or WordPerfect gets a lenient text reading, with a warning.

```bash
crispoffice --json doc version
crispoffice --json doc info report.docx
crispoffice doc extract report.docx                 # markdown
crispoffice --json doc extract slides.pptx --as json --slides 1-5
crispoffice --json doc extract book.xlsx --sheets Sales --range A1:F50
crispoffice doc extract old.doc --as text --max-chars 20000
```

`extract` keeps headings, lists, tables, links and footnotes in markdown.
`--include` chooses the extra content (`notes,comments,headers,footnotes`,
default `notes,footnotes`).

### Commands

Reading and checking:

| Command | Result |
| --- | --- |
| `version` | Contract, version, commit and engine version |
| `info IN` | Kind, size, whether it is encrypted or stores macros, and counts |
| `origin IN [--records]` | Local verification of self-declared AI-origin information in DOCX/ODT or portable JSON bundles; optional parsed declarations |
| `pdf-page IN [--page N]` | Searchable PDF text for one physical page, in reading order with page and truncation information |
| `extract IN` | The text as `markdown` (default), `text` or `json` |
| `inspect IN` | Paragraphs (with anchors), tables, content controls, equations, sheets or shapes with the indexes that operations use, and a `revision` |
| `find IN [--find T]` | Matches (literal, regex, whole words, or only with given formatting) with the selectors operations take; without `--find`, the formats in use |
| `check IN` | Problems to fix: unfilled placeholders, broken references, empty headings, formula errors, images without alt text, pending changes, broken package parts, and on slides text past the edge, overflowing or overlapping; each with a suggested fix operation |
| `diff A B` | A line diff of two documents' text and a list of structural changes: headings, styles, tables, pictures, notes, sheets, names, charts, slides (`--no-structure` to skip) |
| `render IN -o OUT.png [--page N] [--dpi D]` | One page or slide as a PNG (pages count from 1) |

Editing and writing (always to a new file):

| Command | Result |
| --- | --- |
| `operations` | Every edit operation for docx, xlsx and pptx, with a JSON Schema for its arguments |
| `compile-macro --format F --language L --source FILE` | Native JSON plan, compiled without opening a document |
| `validate IN --plan P` | Whether a plan works, without writing anything |
| `apply IN -o OUT --plan P` | The plan's result as a new file |
| `compare BEFORE AFTER… -o OUT` | A redline: BEFORE with every difference to AFTER as tracked changes (words, paragraphs, moves, styles, character formatting); with several copies, all reviewers merged under their names, clashes listed as `conflicts` |
| `merge TEMPLATE --data D (-o OUT \| --out-dir DIR)` | Mail merge from JSON, CSV or XLSX: one document, or one file per record |
| `cite IN -o OUT --item KEY --paragraph N` | A Zotero citation inserted, with `--bibliography` refreshed |
| `split IN --out-dir DIR [--by heading1\|heading2\|section\|pagebreak]` | One Word file per chapter, section or page, named `<stem>-01-<heading>` (`--name-pattern`) |
| `join A B… -o OUT [--page-break\|--section-break]` | The documents appended to A, each in a new section (default) or after a page break; lists, styles, notes and comments carried over |
| `convert IN -o OUT` | The document in the format named by `OUT` |
| `create -o OUT --from-…` | A new DOCX, XLSX or PPTX from markdown, rows or an outline |
| `vba IN -o OUT --source S` | The result of VBA source, as a new file |
| `zotero --item KEY` | Zotero items rendered in a CSL style: citation arguments and bibliography text (reads only) |

Outputs are written to a temporary file beside the target and renamed only
when everything succeeded. An output must not exist (`--force` replaces it) and
is never the input; the input is never changed. `--plan -`, `--source -` and
`--from-markdown -` read stdin.

### AI-origin information

```bash
crispoffice --json doc origin report.docx
crispoffice doc origin report.odt --records
crispoffice --json doc origin response.crispoffice-ai.json
```

This verifies CrispOffice records without calling a model or remote detector.
The result reports `matching`, `changedOrUnbound`, `absent`, `malformed` or
`unsupported`, with `assertion: "self-declared"` and `authenticated: false`.
Matching hashes bind recorded fragments to content; they do not authenticate
the provider, model or declaration. Absence does not establish human authorship.
PDF/plain-text files are currently unsupported by this verifier, not classified
as human-written. A finding is a successful inspection; unreadable files and
shared size/time limits use the ordinary command error contract.

`--records` includes parsed declarations and hashes, without document or answer
text. A normal result omits the detailed records. See the
[format specification](../../docs/ai-origin-format.md) for exact coverage,
normalization, carriers and limits.

### Editing

A plan is the engine's macro JSON. `inspect` gives the indexes and a revision;
`apply --expect-revision` refuses to work on a file that changed since:

```bash
crispoffice --json doc inspect report.docx            # → "revision": "sha256:…"
cat >plan.json <<'JSON'
{"version": 1, "name": "retitle", "format": "docx",
 "steps": [{"tool": "docx.replaceText", "arguments": {"paragraph": 0, "text": "Annual report 2027"}}]}
JSON
crispoffice --json doc validate report.docx --plan plan.json
crispoffice --json doc apply report.docx -o report-2027.docx --plan plan.json \
  --expect-revision sha256:…
crispoffice --json doc operations --format docx       # what steps exist
```

- **ODT**: plans also run on ODT files, through the Word model; the result is
  written as ODT again, with a `converted` warning.
- **Tracked or not**: every Word step can be recorded as a tracked change with
  `"track": true` (and `"author"`), or made directly with `"track": false`.
  Without `track`, the document's own Track Changes setting decides, as in
  Word. Steps that cannot be tracked (tables, pictures, sections) say so.
- **Anchors**: a Word step's `paragraph` may be an index or the paragraph's
  `anchor` from `inspect` (`p:1a2b3c4d`). An anchor follows the paragraph while
  earlier steps insert, delete or move others, and is refused once its text
  has changed.
- **Steering tasks**: ExcelLLMAddin tasks (`{"ops": [{"op": "set_value", …}]}`)
  are accepted wherever a plan is; their `assert` ops are checked before
  anything is written.

### What operations exist

`crispoffice doc operations` lists them all with JSON Schemas. Highlights:

- Word text: `replaceText`, `findReplace` (regex, whole words, `match` by
  bold/italic/font/color/highlight/style/heading, `format` to apply),
  `fillPlaceholders`, `replaceUnderHeading`, `contentControlText` (form and
  template fields by index, tag or title), `mailMerge`, paragraphs
  (`paragraphInsert`, `paragraphDelete`, `paragraphMove`, `paragraphSplit`).
- Word layout: styles (`applyStyle`, `styleDefinition`), paragraph and run
  formatting, sections and page setup, tables, lists, TOC, `pageBreak`, text
  and picture `watermark`, `documentProperties`, `protection`.
- Word references: footnotes and endnotes (`addNote`, `editNote`,
  `deleteNote`), comments, bookmarks and cross-references, equations
  (`equationInsert` from linear input like `a^2+b^2=c^2`, `equationDelete`),
  and Zotero citations (`citationInsert`/`Update`/`Delete`/`Unlink`,
  `bibliographyInsert`/`Update`) as fields Zotero can refresh.
- Word review: `revisionAccept`, `revisionReject`, `trackChanges`, and `track`
  on every step.
- Spreadsheets: `rangeValues`, `rangeFormula` (fills relative references),
  `rangeFormat` (with underline, strike, vertical alignment), `rangeBorder`,
  `numberFormat`, `rangeClear`, `sheetAdd`/`Delete`/`Copy`/`Hidden`/`TabColor`,
  `rowsInsert`/`Delete`, `columnsInsert`/`Delete`, `sort`, `autoFilter`,
  `dataValidation` (lists from values or a range), `conditionalFormat`,
  `definedName`, `cellComment`, `cellHyperlink`, `findReplace`, `printArea`,
  `pivot` (a formula summary), `chartAdd` (column, bar, line, pie, area,
  scatter, stacked, doughnut; one series per value column), plus merges,
  widths, heights and freezing.
- Presentations: `shapeText`, `shapeTextFrame`, `shapeFormat`,
  `shapeGeometry`, `slideNotes`, `slideHidden`, `slideOrder`, `slideAdd`,
  `slideDuplicate`, and `slideDelete`.

### Comparing documents

`diff` reports; `compare` writes a document:

```bash
crispoffice --json doc diff v1.docx v2.docx
crispoffice doc compare v1.docx v2.docx -o redline.docx --author "Legal"
crispoffice doc compare base.docx ada.docx bo.docx -o merged.docx   # reviewers by file name
```

The redline compares the accepted text of both files, as Word does. Accepting
every change gives AFTER, rejecting gives BEFORE. Differences that cannot be
tracked (inside fields, content controls or table cells) are listed under
`unmarked` with a warning.

### Converting and creating

```bash
crispoffice doc convert old.doc -o old.docx
crispoffice doc convert report.docx -o report.pdf --font /usr/share/fonts/truetype/dejavu/DejaVuSans.ttf
crispoffice doc convert report.docx -o report.html
crispoffice doc convert book.xlsx -o book.csv
crispoffice doc create -o notes.docx --from-markdown notes.md --template letterhead.dotx
crispoffice doc create -o data.xlsx --from-rows data.csv
crispoffice doc create -o talk.pptx --from-outline outline.json   # [{"title", "bullets", "notes"}]
crispoffice doc vba book.xlsx -o book2.xlsx --source fill.bas
```

Supported conversions: `doc`, `dot` and `rtf` to `docx`, `odt` or `pdf`;
`docx`, `docm`, `dotx` and `odt` to `pdf` or `odt`/`docx`; `xlsx`, `xlsm`,
`xls` and `ods` to `csv`, `xlsx` or `ods`; `pptx` and `pptm` to `odp`; every Word
format to `html` (one page with pictures inlined, notes at the end and tracked
changes as `<ins>`/`<del>`). The result lists what was not kept
(`limitations`). PDF output uses `--font`, or common TrueType fonts from the
system font folders; these are the only other files a `doc` command reads.

Markdown for `create` may use headings, paragraphs, bold, italic, code, links,
nested lists, tables, block quotes and footnotes (`[^1]`).

### Zotero

`doc zotero` and `doc cite` look items up by key in the Zotero app on this
computer (Zotero 7, with *Allow other applications on this computer to
communicate with Zotero* on in Settings → Advanced) or, with `--library
users/ID` or `groups/ID`, on zotero.org (private libraries need an API key in
`ZOTERO_API_KEY`). Zotero renders the citation and the bibliography in the
CSL `--style` (default `apa`):

```bash
crispoffice --json doc zotero --item ABCD2345 --item WXYZ6789 --style chicago-author-date
crispoffice doc cite paper.docx -o cited.docx --item ABCD2345 --paragraph 3 --locator 12 --bibliography
```

Citations are native Zotero fields, in DOCX and in ODT, so Zotero's *Refresh*
in Word or LibreOffice updates them later. When Zotero cannot be reached the
command fails with `unavailable` (exit 69).

### Exit codes and limits

| Exit | Meaning | `error.code` |
| --- | --- | --- |
| 0 | Success | |
| 64 | Usage error | `usage`, `invalid_argument` |
| 65 | Not a readable document | `unsupported_format`, `corrupt`, `encrypted` |
| 66 | Input missing | `not_found` |
| 67 | Plan invalid | `operation_invalid`, `revision_mismatch` |
| 69 | Service unavailable (Zotero) | `unavailable` |
| 70 | Internal error | `internal` |
| 73 | Output refused | `output_exists`, `output_is_input`, `output_extension`, `output_failed` |
| 75 | Limit exceeded | `too_large`, `timeout`, `too_many_steps` |

Each command runs in its own isolate. The limits are 64 MiB of input and 30
seconds, and can only be lowered with `--max-bytes` and `--timeout-ms`. `doc`
commands never touch credential stores and never run macros stored in a
document. Only `zotero` and `cite` use the network, and only to reach Zotero.
The contract is described in
[`docs/roadmaps/document-cli-and-mcp.md`](../../docs/roadmaps/document-cli-and-mcp.md).

## MCP server

`crispoffice mcp --root DIR` serves the same commands over MCP (stdio) to
desktop agents. Every path is relative to `DIR`; absolute paths, `..` and
symbolic links that lead outside it are refused (`path_outside_root`). Tools
that write (`office_apply`, `office_compare`, `office_merge`, `office_render`, `office_cite`,
`office_split`, `office_join`, `office_convert`, `office_create`, `office_vba`)
are offered only with `--write`, and always write new files.
To permit replacing a distinct output with `force`, start the server with
`--write --allow-overwrite`. Compilation through `office_macro_compile`
is available in read-only mode. `--allow-network` enables the optional Zotero
tools. For OS-level isolation, use the
[Linux hosting profile](../../tool/hosted-mcp/README.md).

```json
{"mcpServers": {"office": {
  "command": "crispoffice",
  "args": ["mcp", "--root", "/home/ada/Documents", "--write"]}}}
```

The tools are `office_version`, `office_info`, `office_ai_origin`,
`office_pdf_page`, `office_extract`, `office_inspect`,
`office_find`, `office_check`, `office_diff`, `office_compare`,
`office_merge`, `office_zotero`, `office_render`, `office_split`,
`office_join`, `office_operations`, `office_validate`, `office_apply`,
`office_convert`, `office_create`, `office_cite` and `office_vba`.
The Zotero tools `office_zotero` and `office_cite` ask the local Zotero app,
or zotero.org when a library is named. Their `structuredContent` is exactly the `result` of the
matching `doc` command; errors set `isError` and return the same `error`
object.

`office_ai_origin` is available without `--write`. Pass a relative `path` and
optional `includeRecords: true`; it returns the same local verification result
as `doc origin` and never makes a network request.

## Binaries

The workflow `crispoffice-cli-release.yml` builds `crispoffice-linux-x64`,
`-linux-arm64`, `-windows-x64.exe` and `-macos-arm64` with `dart compile exe`
and smoke-tests each one without a Dart SDK. A tag `crispoffice-cli-vX.Y.Z`
publishes them with `SHA256SUMS`. The Linux binaries run on Ubuntu 22.04 and
later.

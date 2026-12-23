# Document operations: comparison and gaps

Status: 2026-12-15. This compares the operations of `crispoffice doc` /
`crispoffice mcp` with other MCP servers and agent toolkits for Word,
LibreOffice and Excel, and lists what was added to close the gaps. Only tool
names and capabilities of other projects were looked at; no code was taken
(MROffice is AGPL, opendocswork-mcp's licence is unclear).

## Compared

| Project | Approach | Notes |
| --- | --- | --- |
| GongRzhe/Office-Word-MCP-Server | python-docx, 54 tools | rich table formatting, footnote add/delete, read-only comments, no tracked changes |
| ykarapazar/word-mcp-live | GongRzhe fork + live Word (COM/JXA), 120 tools | tracked changes, comments, cross-references, equations, snapshots |
| SecurityRonin/docx-mcp | direct OOXML | edits as tracked changes, compare/redline, footnote validation, properties |
| knorq-ai/docx-mcp-server | Node | batch replace, paraId anchors, tracked edits by default |
| documonster | own engines, sandboxed | search by formatting, formats in use, dry runs, template fill, diff, sheet_edit batches |
| MCP-Doc, opendocswork-mcp | python-docx / Rust | replace a section by heading; validation with fix hints; template batches |
| MROffice (AGPL) | whole-document revisions | optimistic revision check, preview before apply |
| jwingnut / patrup / WaterPistolAI mcp-libre | LibreOffice UNO | track changes, search, Calc charts and pivots |
| Microsoft Agent 365 Word | Graph | create, read, comments |
| haris-musa / negokaz excel-mcp-server | openpyxl / Node | ranges, formats, sheets, rows, sort, validation, conditional formats, charts, pivots |
| CrispStrobe/ExcelLLMAddin | VBA + Office.js | read/write range, formula fill, format, number format, merge, widths, add/rename sheet, chart, recalc, steering recipes |
| criptogus/HermesOffice | own engines + Electron app, CLI/MCP | batch ops with filters, dry run, `docs_check`/`sheet_check` lint, PNG rendering, slide layout audit, native charts |
| AtlasOmnia/workbench (Hermes Office Desktop) | live Office for the web via Office.js | approval per edit, verified receipts, undo, bounded exact-match edit plans |
| DECRUX9812/hermes-office (Office Desk) | paper-docx/pptx/xlsx | tracked edits, redline compare, receipts with revert, cell-level xlsx diff, LibreOffice recalc |
| theWDY/office-editor-mcp | python-docx/openpyxl/python-pptx | granular tools, pivots, charts, merge documents, OCR, translation |
| Zotero MCP servers (54yyyu, RogerAylagas, …) | Zotero API, Word fields | library access; a few write `ZOTERO_ITEM` fields into DOCX; none into ODT |
| JSv4/Docxodus (MIT) | .NET 10 + WASM successor of Open-Xml-PowerTools; MCP server (23 tools), npm, Python | redline compare (moves, formatting, headers/footers, accepted views, `accept(compare) ≡ after`), N-way reviewer consolidation with conflicts, semantic change sets, content-derived paragraph anchors, anchor-addressed edit session with undo, tracked edits, content-control filling, DOCX↔HTML, markdown projection, document merge/split, deliverable validation, hash receipts |

## What CrispOffice already had that most lack

Editing existing footnotes/endnotes, editing style definitions, text columns,
section formats, TOC add/update/remove, bookmarks and cross-references,
comment edit/reply/resolve/delete, frames, VBA subset, conversion between
DOCX/ODT/DOC/RTF/PDF and XLSX/ODS/XLS/CSV, revisions (`sha256`) checked before
apply, read-only MCP by default and paths confined to a root.

## Gaps closed

Word (`docx.*` operations, also in plans, `doc apply` and `office_apply`):

| Operation | Gap it closes |
| --- | --- |
| `findReplace` | find & replace, literal or regex (`$1`), whole words, case; only where text has given formatting (`match`: bold, italic, underline, strike, font, size, color, highlight, character or paragraph style, heading); apply `runFormat` to matches; scope body, notes, headers, comments or all |
| `fillPlaceholders` | template filling of `{{name}}`, failing on placeholders without data |
| `replaceUnderHeading` | replace everything under a heading (by text or index) |
| `pageBreak` | page break at an offset |
| `tableDelete` | delete a table |
| `watermark` | set or remove a text watermark, or a picture watermark (`file`, washed out, centred behind the text of every page) |
| `revisionAccept` / `revisionReject` | accept or reject one tracked change or all |
| `trackChanges` | turn the document's Track Changes setting on or off |
| `track`, `author` on every operation | each step is made directly (`"track": false`) or recorded as a tracked change (`"track": true`) by `author`; without `track` the document's own setting decides. Text replacement, run and paragraph formatting, paragraph insert and delete, `findReplace`, `fillPlaceholders` and `replaceUnderHeading` can be tracked (deleted text stays until accepted, formatting keeps the previous properties for Reject); structural steps (tables, images, sections) say so and need `"track": false`. Before, documents that track changes could not be edited at all |
| `equationInsert` / `equationDelete` | native Word equations from linear (UnicodeMath) input such as `a^2+b^2=c^2`; `inspect` lists them as linear text |
| `protection` | restrict editing (read only, comments, forms, tracked changes) without a password, or lift such protection; a protected document accepts only this step |
| `paragraphMove` | move a paragraph; tracked, Word shows "moved from"/"moved to" with native move ranges |
| paragraph anchors | `inspect` gives each body paragraph a content-derived `anchor` (`p:…`); any `paragraph` argument takes it instead of an index, so later steps of a plan keep their target while earlier steps add or remove paragraphs, and a changed paragraph is refused instead of edited by mistake |
| `contentControlText` | fill content controls (form/template fields) by index, tag or title, removing the placeholder look; `inspect` lists them with kind and text |
| `mailMerge` | repeat the body once per record, filling `{{name}}`, `«name»` and `MERGEFIELD`; `doc merge` writes one file per record from JSON, CSV or XLSX |
| `documentProperties` | title, subject, author, keywords, description, category, company |
| `citationInsert` / `citationUpdate` / `citationDelete` / `citationUnlink` | Zotero citations as native `ADDIN ZOTERO_ITEM CSL_CITATION` fields that Zotero refreshes |
| `bibliographyInsert` / `bibliographyUpdate` | Zotero bibliography fields |

Read commands (CLI and MCP):

| Command / tool | Gap it closes |
| --- | --- |
| `doc find` / `office_find` | search with the same matcher, returning the selectors that `replaceText`/`runFormat` take; without a search text it lists the formats in use; also searches spreadsheets |
| `doc check` / `office_check` | lint before handing on: unfilled placeholders, broken cross-references, empty headings, broken citations, formula errors after recalculation, broken names, images without alt text, pending changes; each issue with a suggested fix operation |
| `doc diff` / `office_diff` | compare two documents of any readable format: text, plus a structural change list (heading outline, styles in use, tables, pictures, notes, comments, sections, content controls, sheets, names, charts, slides) |
| `doc compare` / `office_compare` | a redline DOCX: BEFORE with every difference to AFTER as tracked changes, word by word and paragraph by paragraph, moved paragraphs as native moves, including changed paragraph styles and character formatting; existing tracked changes are compared as accepted (as Word and Docxodus do). With several changed copies, all reviewers are merged into one document under their names, with clashing paragraphs listed as `conflicts` (Docxodus' consolidate) |
| `doc merge` / `office_merge` | mail merge into one document or one file per record |
| `doc split` / `office_split` | one Word file per chapter (heading 1 or 2), section or page break, each keeping styles, lists and notes (Docxodus' DocumentBuilder split) |
| `doc join` / `office_join` | documents appended into one, in new sections or after page breaks, with styles, list numbering, notes, comments, tracked changes and bookmarks carried over and renumbered (Docxodus' DocumentBuilder merge, theWDY's merge) |
| `doc convert … -o OUT.html` | any Word document as one self-contained HTML page: headings, formatting, lists, merged cells, inlined pictures, notes with back-links, tracked changes as `<ins>`/`<del>` (Docxodus' DOCX→HTML) |
| `doc zotero` / `office_zotero` | look up Zotero items (the Zotero app's local API, or zotero.org with `ZOTERO_API_KEY`) rendered in a CSL style: citation arguments and bibliography text |
| `doc cite` | look up, insert the citation and refresh the bibliography in one step |
| `doc render` / `office_render` | a page or slide of any document (DOCX, ODT, DOC, RTF, XLSX, ODS, PPTX, PDF) as a PNG, rendered in pure Dart, so agents can check their work visually |
| `inspect` | now also lists tracked changes (ids), Zotero citations and bibliographies, equations, protection and document properties |
| `doc check` package integrity | XML parts that do not parse, relationships to missing parts, parts without a content type (what makes Office "repair" a file) |
| `doc check` on PPTX | slide layout: shapes past the slide edge, text that overflows its box (estimated from the font size), overlapping text boxes, with suggested `shapeGeometry` / `shapeFormat` fixes |
| ODT editing | plans, `inspect`, `cite` and `merge` work on ODT through the Word model and write ODT back; Zotero citations stay editable reference marks |

Spreadsheet (`xlsx.*`):

| Operation | Gap it closes |
| --- | --- |
| `rangeValues`, `rangeFormula` | write a 2D block; fill a formula with relative references (ExcelLLMAddin `write_range`, `write_formula`) |
| `rangeFormat`, `numberFormat`, `cellFormat` (+ italic, font, wrap, number format) | ExcelLLMAddin `set_format`, `set_number_format`; italic was not writable before; number formats on imported styles were lost before |
| `rangeClear` | clear contents, formats or both |
| `sheetAdd`, `sheetDelete`, `sheetCopy`, `sheetHidden`, `sheetTabColor` | ExcelLLMAddin `add_worksheet`; sheet management |
| `rowsInsert`, `rowsDelete`, `columnsInsert`, `columnsDelete` | with formulas, names, rules, filters and charts adjusted |
| `sort`, `autoFilter`, `printArea` | |
| `dataValidation`, `conditionalFormat` | including colour scales, data bars, top/bottom, duplicates |
| `definedName`, `cellComment`, `cellHyperlink`, `findReplace` | |
| `chartAdd` | ExcelLLMAddin `create_chart`: column, bar, line, pie, area, stacked area, scatter, stacked and 100 % stacked column, stacked bar, doughnut; one series per value column, header row as series names |
| `rangeBorder` | cell borders (all, outline, inside or one edge; thin to double, dashed, dotted; colour) |
| `cellFormat` / `rangeFormat` underline, strike, vertical alignment | |
| `dataValidation` `source` | list validation from a cell range |
| `pivot` | a pivot summary (rows, optional columns, sum/count/average/min/max, totals) as live SUMIFS-style formulas that recalculate; not a native PivotTable |
| `mergeCells` (`center`), `columnWidth` (`chars`), `rowHeight` (`pt`) | ExcelLLMAddin units |

ExcelLLMAddin steering tasks (`{"ops": [...]}`, as `excel-steer` and
`run_steering` use them) are accepted wherever a plan is; `assert` ops are
checked against the result before anything is written.

## Still open

- Native PivotTables (with caches) and slicers: `pivot` writes a formula
  summary instead.
- Native charts inside DOCX and PPTX (XLSX charts are native).
- Presentations: adding and deleting shapes. Plans already support reordering,
  inserting, deleting and duplicating slides. Duplication requires an
  ungrouped slide with supported top-level shapes.
- HTML → DOCX (the reverse of the HTML export); comments, headers and
  footers in the HTML export.
- Split: a page break inside a paragraph splits at the next paragraph; lists
  that run across parts restart. Join: picture bullets become plain bullets.
- From Docxodus: header/footer comparison in redlines (the redline covers
  the body); moves inside one changed paragraph; full OOXML schema
  validation (`doc check` validates the package, not each element against
  the schema).
- Tracking structural changes (inserted or deleted tables, pictures, section
  breaks); those steps need `"track": false`.
- Rendering: CFF fonts embedded in PDFs use a substitute system font, text is
  not shaped (Arabic joining), ODP is not rendered.
- Picture watermarks are washed out only as far as the picture model allows
  (brightness and contrast ±50 %), less than Word's Washout.
- Receipts that can revert an edit: not needed for files (inputs are never
  changed), but live-app editing would need them.

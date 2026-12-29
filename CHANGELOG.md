# Changelog

This repository is a Dart workspace. Each published package keeps its own changelog:

- [`packages/quds_office_engine/CHANGELOG.md`](packages/quds_office_engine/CHANGELOG.md)
- [`packages/quds_office_editor/CHANGELOG.md`](packages/quds_office_editor/CHANGELOG.md)

## Unreleased — Signed and encrypted mail

- Fix messages that left Studio **unencrypted or unsigned although the option
  was on**: when they were put in the Outbox, sent again from it, or sent
  through it by an Exchange, Microsoft 365, Gmail or JMAP account. A message is
  now protected once, before it is stored, and every attempt sends exactly that.
- Refuse a message that cannot be protected, say why, and keep the draft. Before,
  another identity's key could sign it, and a key for a longer address could be
  taken for the recipient's.
- Encrypt for one recipient only. Everybody else got a message that nobody but
  the first recipient could read.
- Keep hidden recipients (Bcc) out of the headers, and keep Cc, Message-ID, the
  thread, the formatting and the attachments of a protected message.
- Keep the choice to sign or encrypt in a saved draft, and do not copy such a
  draft in readable form to the mailbox's Drafts folder.
- `crispoffice mail send --sign/--encrypt` follows the same rules.
- Move Sign and Encrypt to the composer's tools, in all three languages. As
  buttons beside Send they did not fit a phone.

## Unreleased — Studio in German and Arabic

- Show the buttons and dates of all dialogs in the language chosen in Studio,
  and Arabic dialogs from right to left.
- Start in the language of the device until another one is chosen.
- Name the cause of a failed download or save in plain words.
- Show everything about Zotero in German and Arabic.
- Show the thesaurus, the dialog for spelling and grammar, and the state of a
  check in German and Arabic.
- Choose between the spellings when Latin letters become Arabic. The Studio remembers the choice on this device, for the keyboard too, until you let it forget.
- Checking Greek accents word by word shows the words first that are wrong most often, and offers their other readings, for 10,000 words. For a word that the rules do not know it offers the forms that are possible.
- If no reading fits when you check marks word by word, the pencil lets you set them yourself, letter by letter. Readings of words that the rules do not know are remembered; "Forget my readings" deletes them.
- Find and replace find Hebrew, Greek, Arabic and Syriac words however they are marked: `שלום` finds `שָׁלוֹם`. "Match points and accents exactly" turns this off. The searches in Notes, Tasks, Contacts and Calendar do the same. "Whole words only" knows the letters of all languages, so `r` is no longer found in `für`, and the list of matches shows the text around each match.
- Sorting follows the dictionary in tables, sheets, notes, contacts, mail folders and lists of mail: `Österreich` no longer comes after `Zypern`, nor `ἀρχή` after `ὥρα`. A sheet with numbers, words and blank cells in one column is sorted in this order, and equal rows keep theirs.
- Formulas compare words: `="Ö"<"P"` gave `#VALUE!`, and `="a"="A"` was false. Text comes after numbers.
- Find in a PDF: Hebrew and Greek words are found however they are marked, `über` finds `ÜBER`, and `finden` a word that is printed with a ligature. The filters for tracked changes and for the outline, form fields and layers of a PDF ignore marks, too.
- The searches in Mail and its archive, and mail rules, find Hebrew, Greek and Arabic words however they are marked: `محمد` finds `مُحَمَّد`. Before, the index cut such words into single letters.
- "Find wrong marks" (Insert > Scripts > Add marks) finds Hebrew points, Greek accents and Arabic vowel signs that cannot be right, such as a dagesh in ח, a circumflex on ε or tanwin after the article, says why and offers corrections.
- Checking marks word by word begins with the words that are probably wrong. A dropdown shows all uncertain words, or all.
- A name or another word that the rules do not know needs one choice when you check marks word by word: it goes to all places of the word, which you can still open and set one by one.
- Checking Hebrew points word by word offers other readings, too, for 29,000 words that are sometimes pointed wrongly.
- Hebrew points and Greek accents by the rules of Niqqud Noto 2.007 and Polytonic Gentium 6.106: `לשון הכתוב`, `על מנת`, `οὔ` before punctuation, `ἆρ’`.
- Greek that has accents in part: labels of diagrams stay bare, and `του` after a word gets its accent where it needs one.
- Check the words before Hebrew points, Greek accents or Arabic vowel signs are added by rules, the uncertain ones first.
- Show the problems of a report in German and Arabic, also with the names and values in them.
- Show the menu of the text completely in German and Arabic.
- Show the report designer and Report Studio in German, and in Arabic what was
  still English there.
- Complete only the bare words of a Greek edition that has accents in part.
- Translate search and replace, the messages for files that do not open, PDF
  conversion, comment replies, style and animation names, the list of
  shortcuts, text analysis, dictionaries, font packs and live access.

## Unreleased — Writing in Arabic, Hebrew, Greek and related scripts

- Add a keyboard to Studio (Insert > Scripts > Keyboard, Ctrl/Cmd+Shift+K) for
  Arabic, Persian, Urdu, Ottoman Turkish, Hebrew, Biblical Hebrew, Ancient
  Greek (dead keys or Beta Code), Syriac and Coptic. It can be tapped or put on
  the computer's own keys, and has palettes for vowels, accents, cantillation,
  punctuation and transliteration. It types into documents, sheets, slides and
  text fields, and into messages, notes, tasks, events and contacts: there it
  opens with the button in the title bar or in the message's own tools, and
  dialogs move up to make room for it.
- Give the keyboard one slim row of icons: a globe with a menu for the layout,
  one for the computer's keys, and a sign for each palette. The space bar names
  the layout. On phones the keys no longer show the letters of a US keyboard.
- Fix the palette of Arabic vowel signs, which showed empty circles.
- Choose the category in the function guide, the group of PDF templates and the
  category of notes from a menu instead of rows of buttons.
- Fix Home and End in Arabic and Hebrew lines, and place spaces at the end of a
  line on the side where the paragraph ends.

## Unreleased — Documents on a phone

- Wrap the text of a document to the window with View > Wrap text to window, or
  the button in the status bar on a phone. The letters have their real size
  there, larger ones after zooming in, and nothing has to be moved sideways. The
  document keeps its pages for saving, printing and export.
- Write messages in the whole window of a phone: Send stands at the top, the
  tools in one row above the keyboard, and the addresses and the subject fold
  into one line while the text is written. Before, the keyboard left the text
  one line or none. Letters follow the size set in the system.
- Dialogs are 56 pixels wider on a phone.
- Quoted messages say `2026-11-19 08:15 UTC` instead of
  `2026-11-19T08:15:00.000Z`.

## Unreleased — Clearer dialogs

- Link dialogs start empty, not with a sample address or `/etc/os-release`. A
  web address may be typed without `https://`, and a reference is chosen from a
  menu of the document's headings.
- Page Layout shows A4 as 210 × 297 mm, not 210.002 × 297 mm. Sizes are kept
  exactly.
- Document review has its comparison options in one menu. On a phone they took
  three rows, and the hint below them was out of sight.
- Local text analysis folds in the source, checksums and licences of the German
  model, as for the other languages.
- Thesaurus and Text analysis are no larger than what they have to say.

## Unreleased — PDF files on Linux

- Archive and redact PDF files on Linux again. Studio refused both because the
  private folder for the work was made readable for others.
- Type Arabic in Latin letters, as it sounds: `mar7aba` and a space give مرحبا,
  with other spellings to choose from. Escape takes it back.
- Add vowel points to Hebrew, accents to Ancient Greek and vowel signs to Arabic
  text by rules, on this device, and remove them by kind. Hebrew can also get
  dagesh and the dots of shin and sin alone. Convert Beta Code to
  Greek and Latin letters to Arabic. Each is one undo step and keeps the
  formatting. The results need checking.
- Add vowel signs to Arabic, points to modern Hebrew and accents to Greek with a
  language model. For Arabic and Hebrew it is right more often than the rules. It
  is downloaded once when the user agrees, listed in Downloads, and runs on this
  device, also in browsers.
- List the words where that model is not sure, each with up to three readings to
  choose from, before anything enters the text.
- Offer the fonts Tashkeel Kitab, which shows vowel signs, and Poetry Kitab,
  which names the metre of a verse. What they add is not part of the text and
  not in exported PDF files. See the [guide](docs/scripts.md).

## Unreleased — Studio assistant tools

- Add reviewed BYOK tools for the current editor, native file workspaces,
  Mail, Calendar, and Tasks. Spreadsheet, Word, and presentation plans use
  the shared operation catalog and an undoable editor transaction.
- Add page-addressed PDF reading to the CLI and MCP, and add local OCR,
  forms, and bookmarks to the Studio assistant. Add slide insertion,
  duplication, and deletion to the shared plan catalog.
- Add saved-account Calendar CLI workflows in Studio, with reviewed batches
  and revision-checked deletions. The Pages build retains public assistant
  activation as a separate release decision.

## Unreleased — Document assistant

- Add an in-app writing assistant to Studio Documents with drafting, rewriting,
  shortening, translation, summarization and document questions. Provider
  settings support BYOK, model discovery, custom API roots, Nebius, Scaleway,
  Hetzner, Ollama and other OpenAI-compatible services.
- Keep keys in the selected native credential store or browser session memory;
  persist provider preferences separately. Bind credentials to their exact API
  endpoint and cancel provider work when its request is stopped or closed.
- Review insertions and replacements before applying through the shared
  document operations used by MCP and the CLI. Keep Undo/Redo, revision and
  selection checks, bounded context, and read-only/protected document guards.
  See the [assistant guide](docs/roadmaps/document-assistant.md).
- Identify the actual configured endpoint origin before sending, including
  overridden provider presets, and explain that generated facts and references
  need checking. Correct the release/privacy draft for optional inference and
  record the [EU AI Act follow-up](docs/roadmaps/document-assistant-ai-act.md).
- Keep filenames, document identities, host revisions and selection coordinates
  local; send only the chosen text, scope and truncation information to inference.
- Attach typed, self-declared AI-origin records to accepted text through the
  shared native operation plan. Preserve exact fragment/body bindings in DOCX
  and ODT, including atomic rollback and Undo/Redo after saving. Add response
  and document information views, explicit portable JSON copying, and local
  CLI/MCP verification with honest matching/changed/absent/unsupported outcomes.
  These records are unsigned; PDF/plain-text preservation and authenticated
  marking remain open release work. See the [format](docs/ai-origin-format.md).

## Unreleased — Documents from the command line and MCP

- `crispoffice doc` reads, inspects, finds, checks, edits, compares and
  converts DOCX, DOC, RTF, ODT, XLSX, XLS, ODS, PPTX, ODP and PDF without the
  app, with one JSON result per call and stable exit codes. `crispoffice mcp
  --root DIR` offers the same commands to AI agents over MCP, read-only unless
  `--write` is given, and confined to one folder.
- Edits run as plans of engine operations, on ODT too. Every Word step can be
  a tracked change or a direct edit, and paragraphs can be addressed by
  content anchors that survive earlier steps. New Word operations: equations,
  editing protection, mail merge, picture watermarks, content-control
  filling, paragraph moves, Zotero citations with CSL style and locale. New
  spreadsheet operations: borders, underline and vertical alignment, list
  validation from ranges, more chart kinds with several series, and pivot
  summaries.
- `compare` writes a redline (words, paragraphs, moves, styles, character
  formatting) and merges several reviewers' copies with a conflict list.
  `diff` lists structural changes beside the text diff. `check` finds unfilled
  placeholders, broken references, formula errors, broken package parts and
  slide layout problems, each with a suggested fix.
- `merge`, `split`, `join`, `render` (a page or slide as PNG) and Word → HTML
  conversion; `zotero` and `cite` work with the local Zotero app or
  zotero.org.
- Saving a Word document now removes header and footer parts that no section
  uses any more.

## Unreleased — Mail organization

- Studio's **Search saved mail** now saves, reopens, renames, updates and
  deletes named header queries with a fixed account scope. Definitions survive
  restart; opening or searching again uses current retained headers. Missing
  accounts remain explicit, conflicting edits are refused, and deleting a
  search leaves mail and Outbox data intact.
- Shared loaded conversations can expand and collapse with accessible mouse
  and keyboard controls, observed unread/flag counts, and English/German/Arabic
  host text. Hidden children are excluded from visible-selection bulk actions.
- Mail store schema 9 adds bounded saved-search definitions through additive,
  transactional migration; existing account, mail, draft and Outbox data remain
  preserved. Background refresh and full server-wide conversations remain open.

## 1.5.0 / 1.6.0

Engine **1.5.0**, reports **1.5.0**, editor **1.6.0**, and Report Studio **1.5.0**.

- Reports ask for prompted values before preview, print, and export. A
  report can hold several detail sections, a crosstab, and a nested
  subreport. Text can mix runs and links. Fonts can embed italic. Barcodes
  include EAN-13. Excel gains pictures and a sheet header; tall images
  continue on the next page.
- The new sales order template (Arabic and English) shows those pieces
  together, including a delivery schedule drawn by a subreport.
- PDF reading can turn a file into Word, Excel, or PowerPoint. Stamps can
  use a supplied Arabic font. Redaction removes text operators inside the
  rectangle. GSUB ligatures are applied when the face has them.
- Report Studio drops File › Convert PDF. The parameter dialog collects the
  run values.

## 1.4.0 / 1.4.0

Engine **1.4.0**, editor **1.4.0**, and Report Studio **1.4.0**.

- A shape map labels each region from an attribute, a calculated column, or
  a formula. The title, the region labels, and the legend each keep their
  own font.
- The designer puts insert tools in a side toolbox, and the map is its own
  tool. Title, labels, and the legend each open a format box.

## 1.2.0 / 1.2.0

Engine **1.2.0**, editor **1.2.0**, and Report Studio **1.2.0**.

- Band reports can print one page per table row, the same job as a mail
  merge, kept in a single PDF or Word file. The new **Class certificates**
  template (Arabic and English) is the example: eight students, eight pages.
  Word mail merge (`MERGEFIELD`, one document per record) is unchanged.

## 1.1.0 / 1.1.0

Engine **1.1.0**, editor **1.1.0**, and Report Studio **1.1.0**.

- Pinching with two fingers (trackpad or touch screen) zooms the report
  canvas and the preview.
- Report Studio no longer shows a message when it opens or saves a report
  with problems. The error and warning count in the status bar opens a
  problems panel under the canvas instead. Each problem says what is wrong,
  what kind of problem it is, and where; clicking it goes there and marks
  the property to fix.
- Report templates are ready-made `.qrep` files instead of code. In Report
  Studio, **File › Save as template** turns the open report into a template,
  listed under **New from template › My templates**. Any `.qrep` in the
  studio's templates folder is offered too.
- The report inspector replaces an embedded image in place: click its
  thumbnail, and every element showing it updates.
- Reports with expression errors open in the designer with the errors listed
  instead of failing to load.
- `SUM(item.x)` in a template variable totals the detail rows instead of
  returning 0.
- Report Studio has light and dark themes and an English or Arabic
  interface. Both follow the system by default, and the language falls back
  to English. You can change them from the settings button in the title bar.
- Report Studio prints. Use Ctrl+P, the printer button, **File › Print…**,
  or **Print** on the toolbar to open the system print dialog at the
  report's page size. It uses the `printing` package.
- A redesigned report inspector:
  - Icon buttons with tooltips.
  - A variables explorer with dotted folders (`stats.sum` →
    `{{Variables.stats.sum}}`).
  - Image thumbnails.
  - Font cards.
  - A font picker that previews each installed font in its own script.
- The report designer can be localized (`ReportDesignerStrings`, English and
  Arabic, with full right-to-left layout).

## 1.0.0 / 1.0.0

First stable release of both packages (engine **1.0.0**, editor **1.0.0**).
The public API now follows semantic versioning.

- Fidelity fixes for Word, Excel, and PowerPoint files from other suites ([#2](https://github.com/MohammedAsaadAsaad/quds_office_suite/issues/2), [#3](https://github.com/MohammedAsaadAsaad/quds_office_suite/issues/3), [#4](https://github.com/MohammedAsaadAsaad/quds_office_suite/issues/4)), plus LibreOffice outline lists, style bold inheritance, and Excel header codes and cell alignment in PDF export. The engine README compares LibreOffice's own PDFs with the engine's for the same files.
- Calculated columns show up in report suggestions, variables, and fields.
- `.qrep` files are ZIP packages: `layout.xml` plus pre-saved images (`ReportPackage`, `QudsReportEngine.fromPackage`). Legacy plain-XML files still open.
- The designer and Report Studio embed, rename, insert, and remove report images (undoable) and save them inside the `.qrep`.
- The report inspector has Properties / Variables / Images tabs and a resizable width; Report Studio remembers the width in `settings.json`.
- Reports embed TrueType fonts in the `.qrep` (`fonts/<family>/regular.ttf|bold.ttf`), so they export with the designed faces anywhere. The inspector gains a Fonts tab; Report Studio lists installed fonts for one-click embedding and imports `.ttf` files.
- Reports declare their data in `<DataSchema>`: typed fields and tables, plus calculated columns that are evaluated at export. Sample data is saved in the `.qrep` as `data/sample.json`.
- The designer and Report Studio have a **data explorer** (F6), a Power BI-style grid. You can browse and edit tables and fields; add, rename, and delete rows and columns, including calculated `ƒx` columns; and import CSV or JSON. Renaming a column or field rewrites its bindings.
- Every report element has a unique name. `QudsReportEngine` can fill a report from code by name: `setText`, `setImage`, `setTableRows`, `setChartPoints`, `setVisible`, and `elementAs<T>`. It can also hold host data (`engine.data`) and export it with `export(format)`.
- Report templates are categorized (sales, finance, inventory, analytics, human resources), and each of the eight families ships an Arabic and an English version (16 templates). Templates carry pre-saved images (logo, stamp, signature, seal, product photos). Report Studio's **New from template** goes category, then family, then language. Adds `AMOUNTWORDS` / `words:` (English amounts in words) and `dateAr:` (Arabic month names).
- Report Studio **1.0.0 installers** ([release `studio-v1.0.0`](https://github.com/MohammedAsaadAsaad/quds_office_suite/releases/tag/studio-v1.0.0)):
  - A new app icon and a `.qrep` document icon (`tool/make_icons.py`) for Windows, Linux, macOS, and web.
  - Windows: an Inno Setup installer with an uninstaller, and a portable zip. Linux: a `.deb` and a tar.gz with `install.sh` / `uninstall.sh`.
  - On its first run the studio registers itself for `.qrep` files (the freedesktop MIME type plus a desktop entry on Linux, `HKCU` registry keys on Windows), so opening a `.qrep` file launches the studio. **File › Open .qrep files with Report Studio** registers it again.
  - The `report-studio-release` workflow builds all packages and attaches them to the GitHub release when a `studio-v*` tag is pushed.
  - The engine and editor READMEs link to the downloads, and the engine's pub.dev screenshots include the studio.

## 0.6.0 / 0.6.0

- Engine **0.6.0**: band report engine (`quds_reports.dart`): `.qrep`
  templates, expressions, typed variables, charts, six templates, and
  PDF / XLSX / DOCX export. Also PDF fidelity waves (GPOS marks, FreeText
  appearances, page graft, AcroForm write, JBIG2 MMR, CMS digest check).
- Editor **0.6.0**: `QudsReportDesigner` (canvas, inspector, toolbar, live
  preview, autocomplete) and the redesigned inspector.
- New app [`apps/quds_report_studio`](apps/quds_report_studio): a standalone
  desktop report editor.

## 0.5.3 / 0.5.1

- Engine **0.5.3**: `pdf_widgets` chrome (page numbers, barcodes, QR, SVG
  subset), bilingual catalog, skip BiDi format marks, keep Arabic tashkeel
  on its letter in PDF.
- Editor **0.5.1**: `PdfViewerOptions` and viewer/editor callbacks (fit,
  swipe, snap/fling, night invert).

## 0.5.0

- Engine: `pdf_templates` with 100+ skins (`SheetSkin`), Flutter twins,
  named `OfficeColors`, RTL table cell start alignment.
- Editor: Studio gallery lands on templates; each sample is English then
  Arabic; category chips for every domain.

## 0.4.0

- Engine: `PdfToolbox` page graft, quarter-turn `/Rotate`, shaped PDF watermark,
  two-slides-per-page export.
- Editor: page-owned PDF selection, select-all / select-page, display-list
  search with Arabic folding.
- Package READMEs rewritten to cover the public surface and the honest limits.

## 0.3.1

- Engine patch: `pdf_widgets` stays on a dedicated import (no Flutter name clashes).

## 0.3.0

- Phase 6 PDF file: `PdfFile`, display list, `QudsPdfViewer` / `QudsPdfEditor`.
- PDF widget composer (`pdf_widgets.dart`); Word widget DSL removed.
- Animated PDF zoom, host fonts, Studio PDF gallery.
- pub.dev **0.3.0** — Office + PDF diversity highlighted in package docs.

## 0.2.0

- English documentation for the engine, editor, and repository landing page.
- Word widget DSL, section landscape, find/print/stats, and editor chrome updates.

## 0.1.0

- First public GitHub release of the suite.
- Packages are published **separately** on pub.dev.

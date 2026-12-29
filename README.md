# CrispOffice

CrispOffice is an office workspace for documents, spreadsheets, presentations,
PDF, mail, calendars, tasks, and contacts. Its pure-Dart document engine also powers the
Flutter editing surfaces and report designer.

CrispOffice began as a fork of
[Quds Office Suite](https://github.com/MohammedAsaadAsaad/quds_office_suite) by
Mohammed Asaad Asaad. The engine is also used by
[CrispCloud](https://github.com/CrispStrobe/CrispCloud).

**Try it in the browser:** <https://crispstrobe.github.io/CrispOffice/> — the
workspace compiled to WebAssembly. It installs as a PWA and keeps working
offline after the first visit. Local document, spreadsheet, presentation and
PDF work runs in the browser; native integrations such as direct mail account
connections remain desktop-only.

**Nightly downloads:** [GitHub Releases](https://github.com/CrispStrobe/CrispOffice/releases)
contains automated development prereleases for new `main` revisions. The nightly
workflow checks daily at 02:17 UTC and skips already-published revisions. Each
successful nightly includes macOS, Windows x64, Linux x64, Android arm64, an
unsigned iOS/iPadOS device bundle and Web
packages with `SHA256SUMS`. The five newest published nightlies are retained;
older nightly releases and their matching tags are removed, while beta and other
releases are untouched. Temporary nightly build artifacts expire after three days.
If a build fails, no incomplete prerelease is published. Nightlies are for testing,
not production or App Store distribution.

## What you can do

| Area | What you can do |
| --- | --- |
| **Documents** | Edit DOCX and ODT, import legacy Word files, and export to PDF. Work with layouts, styles, tables, fields, equations, images, comments, tracked changes, and Zotero citations. Use recovery copies and keep several files open in tabs. |
| **Spreadsheets** | Edit XLSX, import XLS, and exchange ODS files. Use formulas, cell formatting, charts, validation, conditional formatting, filters, frozen panes, and print layouts. |
| **Presentations** | Edit PPTX slides, text, shapes, images, and notes. Use transitions, animations, and presenter view. |
| **PDF** | Read and search pages, add annotations and bookmarks, fill forms, organise and rotate pages, review redactions, and use local OCR where supported. |
| **Mail** | Work with multiple account inboxes and the unified inbox. Search cached and server mail, read conversations, use folders (including create/rename/delete on Exchange) and tags, manage Automatic Replies (Out of Office), compose formatted messages, and manage drafts and the Outbox. Supports IMAP/SMTP, Exchange (EWS and ActiveSync with push notifications), Gmail, and Microsoft 365. |
| **Calendar** | Browse day, week, and month ranges, combine visible calendars, create or edit appointments on writable accounts, and respond to Exchange meeting invites (Accept / Tentative / Decline). Calendar tools also support ICS exchange and holiday data. |
| **Tasks, Contacts, and Notes** | Manage device and connected task lists, completion, and due dates. Browse, edit, and search connected Exchange contacts (including GAL directory search) and synced Exchange notes (notebooks, categories, create/edit/delete), or start email from a contact. |
| **Reports** | Design banded reports and export them as PDF, XLSX, or DOCX in [Report Studio](apps/quds_report_studio). |

On desktop, **File** is in the top bar. The first editor ribbon tab is named
**Document**, **Workbook**, **Presentation**, or **PDF**. Open Mail, Calendar,
Tasks, Contacts, or Notes from the organizer menu beside the editor switchers. Open
editor sessions, their edits, and their undo history stay available when you
switch workspaces.

Web links in mail, Word documents, and PDFs are checked on the device before
opening. In **Downloads → Link-safety data**, you can turn warnings on or off,
install additional domain lists, update them, or remove them. The
[shared Dart package and CLI](packages/crisp_link_safety) explain the built-in
rules and starter list.

## AI Assistant

The sparkle button opens the assistant for the current editor. In Documents,
the writing panel drafts, translates, summarizes, answers questions, rewrites
a named section or the whole document, and proposes native formatting such as
italicizing every match. Review changes before applying them. One Undo
restores the original, including objects removed by a full rewrite.

The Documents panel’s **More assistant actions** menu opens advanced document
operations or a file workspace. The other editors open their own assistant.

| Context | Examples of model tools |
| --- | --- |
| **Documents** | Read shared paragraphs and structure, locate exact text, propose native text or formatting edits, and stage reviewed macro plans. |
| **Spreadsheets** | Read cells and formulas, validate an edit plan, and review and apply workbook changes. |
| **Presentations** | Read slides and notes, and review a plan against a detached deck before applying it. |
| **PDF** | Read and navigate pages, use eligible local OCR, inspect and fill forms, and add bookmarks. |
| **File workspace** | Select a directory and allow read-only access or explicitly enable new output files using the document CLI/MCP capabilities. |
| **Mail, Calendar, and Tasks** | Grant access to the relevant live scope and review suggestions through the normal account workflows. Calendar also offers account-scoped tools for searches, appointments, ICS exchange, and holiday batches. |

In **Assistant settings**, choose your provider and enter a model ID or pick
one from its saved model list. Studio loads a missing list automatically for a
configured endpoint. The refresh icon reloads it. Presets include Nebius,
Scaleway, Hetzner, Ollama, and other OpenAI-compatible endpoints. The default
output limit is 8,192 tokens.

Choose selected text, document text, or no document context before sending.
Explicit assistant requests send the prompt, chosen context and bounded recent
conversation directly to the configured inference endpoint. This optional
feature can use a remote service. Ordinary document editing runs locally.

Web search is off by default. Enable it with a separate Tavily key. **Confirm
each web search** asks before sending the query and is on by default. Turning
it off lets the assistant send queries automatically. Enter accepts the
focused action in assistant review dialogs. Escape closes the review.

Provider keys and the Tavily key use the configured credential store. Applied
writing suggestions can carry inspectable AI-origin information in DOCX and ODT.
See the [assistant guide](docs/roadmaps/document-assistant.md),
[model system prompt and tool definitions](packages/quds_office_editor/example/lib/studio_document_assistant_prompt.dart),
and [AI Act assessment](docs/roadmaps/document-assistant-ai-act.md).

## Arabic, Hebrew, Greek and related scripts

Studio has keyboards for Arabic, Persian, Urdu, Ottoman Turkish, Hebrew,
Biblical Hebrew, Ancient Greek, Syriac and Coptic, takes Arabic typed in Latin
letters (`mar7aba`), and adds or removes Hebrew points, Greek accents and Arabic
vowel signs on the device. See the [guide](docs/scripts.md).

## CLI, MCP, and macros

The [CrispOffice CLI](packages/crispoffice_cli/README.md) runs without the desktop
app. It manages supported mail and calendar account operations and provides
`crispoffice doc` for inspecting, extracting, searching, checking, editing,
comparing, redlining, joining, splitting, rendering, converting, mail merging,
and citing documents.

`crispoffice mcp --root DIR` exposes the same document commands to agents over
stdio. It starts read-only. Enable writes explicitly for a separate output
file, with a further opt-in to replace an existing output. Studio also offers
scoped live access for supported productivity workflows. The
[isolated Linux MCP worker](tool/hosted-mcp/README.md) uses rootless Podman with
controlled input and output mounts, no external network, and resource limits.

[Macro automation](docs/MACROS.md) covers the native CrispOffice plan format
and the supported Word, Excel, and PowerPoint VBA subsets. Studio, CLI, and
MCP can compile explicit source to a plan and execute supported operations
through their respective review and write controls.

## Screenshots

Captured from CrispOffice using sample documents.

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/crispoffice/documents.png" alt="CrispOffice Documents editing a sample brief"/><br/><b>Documents</b></td>
    <td width="50%"><img src="docs/screenshots/crispoffice/spreadsheets.png" alt="CrispOffice Spreadsheets with a budget and chart"/><br/><b>Spreadsheets</b></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/crispoffice/presentations.png" alt="CrispOffice Presentations editing a sample slide"/><br/><b>Presentations</b></td>
    <td><img src="docs/screenshots/crispoffice/pdf.png" alt="CrispOffice PDF with a page preview sidebar"/><br/><b>PDF</b></td>
  </tr>
</table>

## Desktop shortcuts

| Action | macOS | Windows and Linux |
| --- | --- | --- |
| Paste with source formatting | Cmd+V | Ctrl+V |
| Paste as plain text | Cmd+Shift+V | Ctrl+Shift+V |
| Insert a line break inside a cell | Option+Enter | Alt+Enter |
| Print with preview | Cmd+P | Ctrl+P |
| Export to PDF with preview | Cmd+Shift+P | Ctrl+Shift+P |

Print and PDF export share controls for paper size, orientation, margins,
scaling, borders, and page range.

## Run from source

Use the Flutter SDK version in [.fvmrc](.fvmrc).

```bash
git clone https://github.com/CrispStrobe/CrispOffice.git
cd CrispOffice
flutter pub get
cd packages/quds_office_editor/example
flutter run -d macos
```

On Windows or Linux, select the corresponding desktop device.

On Windows, this script also builds from a long path and limits the load on the
computer:

```powershell
powershell -ExecutionPolicy Bypass -File tool\build_windows.ps1 -Jobs 2 -Hunspell
```

A full clone downloads about 700 MB, and checking it out adds another 1.1 GB.
Most of that is archived validation evidence, which building and running the
app do not need. This clone leaves it out and takes about 270 MB in total. On
Windows, run it in Git Bash:

```bash
git clone --filter=blob:none --no-checkout https://github.com/CrispStrobe/CrispOffice.git
cd CrispOffice
git config core.longpaths true   # Windows only
printf '%s\n' '/*' '!/docs/validation/' '!/docs/evidence/' \
  '!/packages/legacy_doc_parser/doc/evidence/' |
  git sparse-checkout set --no-cone --stdin
git checkout main
```

Git fetches an omitted file when a command needs it. `git sparse-checkout
disable` restores the complete tree.

## Engine and packages

- [quds_office_engine](packages/quds_office_engine) provides document models,
  file I/O, formulas, layout, and PDF export in pure Dart.
- [quds_office_editor](packages/quds_office_editor) provides Flutter editing
  surfaces for documents, spreadsheets, presentations, and PDF.
- [quds_reports](packages/quds_reports) and
  [Report Studio](apps/quds_report_studio) provide report templates, editing,
  and export.
- [crispoffice_cli](packages/crispoffice_cli) manages accounts and calendars,
  including holidays in Baden-Württemberg, from a terminal. Its `doc` commands
  read, check, edit, compare, merge, split, join, render and convert office
  documents and PDFs without the app, and `crispoffice mcp` offers the same to
  AI agents over MCP ([documents](packages/crispoffice_cli/README.md#documents)).
- [crispoffice_doc](packages/crispoffice_doc) is the shared core of those
  commands: one Dart function per command, with tracked edits, redlines,
  Zotero citations and mail merge.
- The [Mail](docs/roadmaps/mail/README.md) and
  [Tasks](docs/roadmaps/tasks/README.md) roadmaps track provider capabilities
  and sync coverage.

Layout can vary between applications, especially for complex documents.
See the [format fidelity record](docs/office-capabilities-20261114.md) and
[remaining gaps](docs/office-remaining-gaps.md) for details.

## Contributing and licence

See [CONTRIBUTING.md](CONTRIBUTING.md) for development and verification.
CrispOffice is distributed under the [MIT licence](LICENSE).

# In-app document assistant

Implemented in Studio Documents on 2026-12-16. This is a BYOK writing
assistant: the user chooses the inference service and model, and sends requests
using their own account. The implementation is fresh Dart code inspired by
ExcelLLMAddin's provider-selection workflow. It does not import or copy that
project's GPL implementation.

## Use it

1. Open a document and choose **AI Assistant**, the sparkle button beside the
   ribbon tabs. On a wide window the assistant sits beside the page; on a
   narrow window it opens over the document and can be closed from its header.
2. Open **Assistant settings** with the gear, select a provider, and use its
   saved key or enter a new one. The base URL is editable for project-specific
   or custom endpoints. Studio reuses the saved model list for that endpoint
   and loads one automatically when a configured connection has no list. The
   refresh icon reloads it. Type to filter the dropdown or enter a custom model ID.
3. Select **Selected text**, **Document text**, **Document and parts**, or
   **No document context**.
   **Review shared text** previews what the document contributes. A selected
   passage is the default context when the panel opens with a selection;
   otherwise the default is document text.
4. Open **Writing action** to choose **Draft**, **Improve writing**,
   **Summarize**, **Shorten**, or **Translate**, or type a question. The menu
   fills the prompt for editing.
   Click **Send**, or press Ctrl+Enter / Cmd+Enter in the assistant panel.
5. Read or copy the answer. For an edit, the model calls
   `propose_document_edit` with a target and typed blocks. **Review
   replacement** or **Review insertion** previews that proposal. **Apply
   edit** commits it as one undoable command, with native title, heading, and
   list styles where requested.

With **Document text** as context, a request such as “Expand the Overview”
can target that section without a selection. The model reads the heading
boundaries supplied in the first request and proposes an inclusive paragraph
range. It can fetch more structure when needed. The preview shows the original
paragraphs, and Studio rechecks the captured document before applying.
An explicit whole-document rewrite can replace a document with comments,
links, or other attached content. The review explains what the replacement
removes. One Undo restores the original document and its attachments.

The writing panel can also stage a native document macro. For a request such
as “Italicize every occurrence of CrispOffice,” it discovers `docx.runFormat`
through `document_operations`, finds exact text ranges with
`find_document_text`, and stages the operations with `propose_document_plan`.
The macro review shows the proposed operations and matched text before Apply.

For **Translate** or a request such as "Translate it to German, preserve
formatting," the assistant can stage a native plan that translates a complete
paragraph and places each translated phrase in a run with the corresponding
original format. `docx.replaceStyledParagraph` takes the exact original
paragraph and ordered text segments, each with a source run index. The
paragraph's style and list settings stay in place. This operation accepts
ordinary text runs. For paragraphs with bookmarks, linked text, comments,
tabs, or other inline content, use `docx.replaceRunText` to replace text
within a particular run and retain its local formatting and hyperlink.
Field results and atomic references are guarded. The editable span
tool works on selected text and also uses exact run edits. Span reads
are paged and a proposal supports up to 48 operations.

`read_document_formatting` returns the shared text with paragraph properties
and UTF-16 ranges for character runs. `read_document_styles` lists the native
style IDs. Use `document_operations` to discover range formatting, named
character styles, and paragraph styles and to get the arguments for a reviewed
native plan. Both text operations use the same schema and native engine in
Studio, CLI and MCP.

Choose **Document and parts** to let the model list and read headers, footers,
footnotes, endnotes, and comments on demand. **Review shared text** lists
available auxiliary parts. Use `list_document_parts` for their selectors and
`read_document_part` for paragraphs and runs. Pass `sourceRun` to inspect
the imported paragraph and run property markup of that run. Use the same
story selector when staging exact text and formatting changes. The engine
validates ownership of edited headers and footers, including linked or opaque
parts, before review and apply. The model receives regular body text under
the default **Document text** scope.

The info button shows guidance, the selected model, and the actual endpoint.
The Send tooltip and context preview also identify the endpoint. The key is
obscured in settings. A stop action cancels a pending request.
English, German and Arabic chrome follows the workspace language.

The [Documents system prompt and tool schemas](../../packages/quds_office_editor/example/lib/studio_document_assistant_prompt.dart)
define the writing workflow. The app supplies tools according to the current
context and editor state. **Document tools** can be disabled in Assistant
settings for models that only support chat. A chat answer is available to read
or copy. The edit action requires an explicit, validated proposal.

**Web search** is off by default. Enable it in Assistant settings with a Tavily
key. **Confirm each web search** is on by default and shows each query before
sending it to Tavily. Turn it off to send queries automatically when the
assistant calls web search. The tool assistant still prompts before sharing
results. Search and model API keys have separate credential slots.
Studio can handle several read or search calls in one response. It asks for
one edit proposal after any supporting tool results are available.

New configurations default to **8,192 output tokens**. A truncated reply is
discarded before review. **Model response timeout (seconds)** defaults to
180 and accepts 15 to 900 seconds for each model call. Studio distinguishes
its own deadline from an HTTP timeout reported by the model provider or
gateway. Stop cancels a pending call. On formatting requests with a quoted
target in shared body text, Studio supplies matching ranges on the first
model call so the model can propose the edit directly.

## DOCX run editing compared to the reference projects

| Project | Granularity and write path |
| --- | --- |
| [crisp-docx](https://github.com/CrispStrobe/crisp-docx/tree/26dff5224c8806b271ce6c69c6e1d497ccef26d3) | Extracts and writes body paragraphs and runs with native property fragments and note references. Its separate workflows include token alignment, package cleanup, note conversion, and formatting transplant. |
| [CrispTranslator](https://github.com/CrispStrobe/CrispTranslator/blob/21dfd575d87f888f18ce0dade9ea1fb7767f7276/translator.py) | Extracts formatted runs, translates whole paragraphs, and maps the resulting tokens to source formatting using aligners such as SimAlign. Its main walker visits body, table, and header/footer paragraphs. |
| [CrispTranslator-flutter](https://github.com/CrispStrobe/CrispTranslator-flutter/blob/68fdeeb55e9de358755289b2a0f1b99f47e9b8ce/lib/services/docx_translator.dart) | Reads and writes body, table, and footnote runs in the archive and has a word aligner. Separate header/footer extraction is a placeholder in this service. |
| CrispOffice | Reads body and opted-in auxiliary stories down to run offsets. The model can propose exact run edits or assign source formatting to reordered segments, and the editor shows the plan before applying it as one undoable change. |

The remaining parity work is to integrate a deterministic alignment backend,
extend paragraph style remapping to preserve and reposition inline anchors,
and expose the applicable package-level repair, note conversion and
formatting-transplant operations through equivalent reviewed workflows.
Typed story access covers the editor model. Add byte-preserving OPC part
operations separately, with explicit sharing and a package diff for review.

## Device-managed AI and MCP access

Use a standard user account for the person whose access you want to limit.
An administrator sets **DisableAiAndMcp** through the device's protected
configuration. On Windows set a machine-wide policy DWORD:

    reg add "HKLM\SOFTWARE\Policies\CrispStrobe\CrispOffice" /v DisableAiAndMcp /t REG_DWORD /d 1 /f /reg:64

Run that command in an elevated administrator session. On macOS deploy a
forced boolean preference named **DisableAiAndMcp** under
**com.crispstrobe.crispoffice** using device management. On Linux install
the following file at **/etc/crispoffice/policy.json** with root ownership and
permissions that prevent ordinary users from changing the file or directory:

    {"DisableAiAndMcp":true}

A managed offline distribution can also compile with the boolean Dart
definition **CRISPOFFICE_RESTRICT_AI_AND_MCP=true**. Verify the policy for the
restricted account with **crispoffice --json doc policy**. Restart the app
after deploying the policy to end requests that were already in flight.
The policy covers CrispOffice Studio AI and Tavily requests, connected
Zotero requests, file MCP and Studio Live MCP grants. Local document
editing and local CLI document commands remain available.

This is a product access control for CrispOffice. If a parent or school
needs to prevent access outside CrispOffice, restrict other apps, alternate
executables and browser destinations with OS parental controls or device
management. Ordinary versions of connected mail, calendar and other services
have separate access controls.

### iPhone and iPad

For a school or organization, use MDM to install CrispOffice as a managed app
and send this **legacy managed app configuration** for bundle
**com.crispstrobe.crispoffice**:

    {"DisableAiAndMcp":true}

For a console that accepts a property-list payload, send the equivalent
dictionary:

    <dict>
      <key>DisableAiAndMcp</key>
      <true/>
    </dict>

Set the value's type to **Boolean** in the MDM console. On iOS and iPadOS
CrispOffice reads the system's **com.apple.configuration.managed** dictionary
each time it checks the restriction. Use the vendor's app configuration
screen for an installed managed app. For declarative MDM that uses an
**AppManaged** declaration, deliver this payload using
**LegacyAppConfigAssetReference**. [Apple's managed app configuration
documentation](https://developer.apple.com/documentation/devicemanagement/configuring-managed-apps-and-extensions)
explains the legacy path and the newer ManagedApp framework.

Test on an enrolled iPhone and iPad before rollout. Confirm that local editing
still works, the AI assistant cannot send any requests and Live MCP cannot
issue a grant. For a strict rollout, supervise the devices and control app
installation and unenrollment. Keep the approved app installed as a managed
app and restart it after applying the policy if any sessions were already
open.

For a family without MDM, Apple Screen Time can restrict the app as a whole,
its schedule or its installation. CrispOffice has no linked parent account
that can switch individual in-app features remotely. A signed restricted
build with **CRISPOFFICE_RESTRICT_AI_AND_MCP=true** is an available deployment
option. A consumer family control would need a separate parent-authorized
policy, default-off cloud AI for minors, and age-appropriate service settings.
Apple's Declared Age Range can inform eligibility on supported devices.
It is an age-range signal. The policy that enables AI and any consent to
send data are separate decisions.

## Zotero in the Documents assistant

The assistant can read active citation and bibliography fields with
**read_document_citations**. The result includes a visible excerpt, native
field index, story and offsets. Notes require **Document and parts**. CLI
inspection and file MCP inspection also return note IDs and field offsets.
For a citation-style change or a refresh, **propose_zotero_action** offers
an **Open Zotero** button. That opens the existing native document-style or
refresh workflow after the user acts. Zotero processes active fields and
the bibliography together and Studio reviews the resulting edit. Plain-text
references require source identification before conversion.

The Assistant, CLI and file MCP can find literal text or formatted runs by
paragraph style, character style, heading level and direct formatting. Note, header and
comment searches are available with **Document and parts** selected.

## Providers and keys

All providers use OpenAI-compatible Chat Completions and model discovery.
Model names are account-dependent and are not baked into the application.

| Preset | Default API root | Credential |
| --- | --- | --- |
| Nebius | `https://api.tokenfactory.nebius.com/v1` | API key |
| Scaleway | `https://api.scaleway.ai/v1` | API key; project-specific base URLs are supported |
| Hetzner | `https://inference.hetzner.com/v1` | Inference Token |
| OpenAI | `https://api.openai.com/v1` | API key |
| Mistral | `https://api.mistral.ai/v1` | API key |
| OpenRouter | `https://openrouter.ai/api/v1` | API key |
| Groq | `https://api.groq.com/openai/v1` | API key |
| Together AI | `https://api.together.ai/v1` | API key |
| Cerebras | `https://api.cerebras.ai/v1` | API key |
| Google Gemini | `https://generativelanguage.googleapis.com/v1beta/openai` | API key |
| Cohere | `https://api.cohere.ai/compatibility/v1` | API key |
| Hugging Face | `https://router.huggingface.co/v1` | Access token |
| Requesty | `https://router.requesty.ai/v1` | API key |
| Ollama | `http://localhost:11434/v1` | Optional |
| Custom OpenAI-compatible | User supplied | Optional, depending on endpoint |

The three requested cloud endpoints were checked against
[Nebius documentation](https://dev.nebius.com/cookbook/first-agent-on-nebius),
[Scaleway documentation](https://www.scaleway.com/en/docs/generative-apis/api-cli/using-generative-apis/),
and [Hetzner documentation](https://docs.hetzner.com/ai/inference-api/api-usage/text-generation/).
The provider catalog includes a primary documentation URL for each preset.

Non-secret preferences use Studio's existing settings backend. Native keys use
the selected credential backend: OS storage, a chosen macOS keychain, the
encrypted vault, or session memory. **Credential storage** in the assistant
settings opens that existing selection/unlock UI. Browser keys stay in session
memory by default. A host may inject another supported credential backend.

Keys are scoped to the provider and complete normalized API root, including
port and project path. Changing an endpoint clears the visible key and cannot
retrieve the saved key for another route. Keys are not included in document
files, preference JSON, conversation messages, logs or error diagnostics.
Save and deletion require confirmation from the credential backend.

Optional-key endpoints have a **Use API key** switch. With it turned off,
generation and saving preferences do not open the credential store, so local
Ollama works without an OS keyring. Turning authentication off does not delete
an existing stored key; **Remove saved key** is the explicit removal action.

## Context and conversation

The host keeps a bounded, typed `crispoffice-doc/1` context snapshot for local
edit safety. Its inference projection carries only the chosen text, scope and
truncation flags. Document names, identities, host revisions, paragraph counts
and selection coordinates stay local. The assistant does not read other files,
mail, calendar data, credentials, hidden provider reasoning or external URLs.

- **Selected text** sends the selected body passage. Paragraph indexes and
  UTF-16 offsets remain in the local operation contract.
- **Document text** sends bounded body text and identifies a selected writing
  target when present. Selected text is prioritized within the context budget.
- **Document and parts** also authorizes the on-demand auxiliary story tools.
- **No document context** omits the entire document payload, including its
  name and selection. The captured insertion target stays local.

The combined document context is limited to 24,000 UTF-16 code units and cuts
at a complete Unicode code point. Clipping is shown explicitly. A clipped
selection cannot be replaced with a generated answer. The current prompt is
limited to 6,000 characters, and at most four complete recent conversation
pairs, totaling at most 16,000 characters, are sent again. Up to twelve answers
are retained in panel memory. Changing context scope or provider/model starts
a new conversation. Closing the panel or changing the open document clears
its state and cancels pending work.

The system instruction treats document text as untrusted, preserves the
requested language and facts, and separates chat from document proposals.
The host validates the proposal's target and block kinds against the
advertised schema. It builds the editing plan locally from those validated
blocks.

## Shared API and MCP integration

The web-safe public API is
`package:crispoffice_doc/crispoffice_doc_assistant.dart`. It exports the existing
document contract/error types and these host-facing types:

| Type | Responsibility |
| --- | --- |
| `DocAssistantCapture` | Capture source, revision, selection and bounded context without I/O or mutation. |
| `DocAssistantContext` | Keep local edit guards in `toJson()`; serialize only the model-facing text/scope in `toInferenceJson()`. |
| `DocAssistantProposal` | Bind proposed text and optional paragraph roles to a captured target and build a canonical `OfficeMacro` plan. |
| `DocAssistantAppliedEdit` | Restore identity-preserving before/after states for one Undo/Redo command. |
| `StudioAssistantDocument` | Bind that core to `WordEditorController`, active document identity, selection, editing mode and undo history. |
| `OfficeAiOrigin` / `OfficeAiOriginEntry` | Declare a response's configured provider/model and bind its text hash to an exact body fragment. |
| `OfficeAiOriginData` / `OfficeAiOriginManifest` | Preserve bounded declarations in document carriers and report their current content bindings. |
| `OfficeAiOriginBundle` | Carry text and its self-declared record together in an explicit portable JSON copy. |

The assistant generates native `OfficeMacro` plans using operations from
`OfficeOperationCatalog`. Applying calls those same operation handlers that
power `crispoffice doc validate/apply`, `office_validate`, `office_apply`, and
the per-document MCP adapter. It does not create a second text-editing engine
or launch an MCP subprocess for an already open document. A parity test sends
a generated plan through the actual CLI command core and `DocMcpServer`.

An editor `hostRevision` is distinct from the file-content hash returned by
`office_inspect`: external callers still use the file's `revision` for
`office_apply.expectRevision`. The existing CLI/MCP envelopes and protocol
version remain compatible. The studio assistant does not open a new listener
or expose credentials through MCP.

The provider transport represents tool calls as typed data. The host only
accepts tools advertised for that request and controls previews and network
approval.

## AI information, saving and copying

Each completed answer captures the provider setting and actual endpoint origin
used for that request, the requested model, an optional provider-reported model,
the task, a declared UTC observation time and a SHA-256 text hash. API keys,
endpoint paths/query strings, prompts, filenames and local document identifiers
are excluded. Requested and reported model names remain separate; neither is
authenticated by this record.

**AI information** displays the response's record. Its **Copy with AI information**
action copies a portable JSON bundle containing the answer and record. The ordinary
**Copy text** action copies just the answer and omits the record. Text
copied through system selection also has no preservation guarantee. No hidden
Unicode watermark or visible footer is injected into document prose.

Accepting an insertion or replacement appends `docx.recordAiOrigin` to the
native macro plan. The record binds the generated fragment and the complete
body-text snapshot, after CRLF/CR-to-LF normalization. Human text outside the
fragment is not labelled AI-generated. Appending another record retains each
earlier entry's original binding. Any body-text change conservatively makes
previous entries changed/unbound; identical text elsewhere is not treated as
the original fragment. Unsafe boundaries inside CRLF sequences are refused.
The text and metadata share atomic rollback and one Undo/Redo step, including
Undo after saving.

DOCX uses a dedicated CrispOffice OPC relationship and bounded JSON part; ODT
uses a named metadata property with a base64-encoded UTF-8 JSON payload. Save,
reopen and supported DOCX/ODT conversion retain the record. These are
CrispOffice extensions; other editors may strip them. Malformed or unknown
bounded records are retained, and new declarations cannot silently overwrite
them. Current limits are 128 entries, 256 KiB for the JSON carrier or portable
bundle, and 8 Mi UTF-16 code units for input body/text before normalization.

The panel's document information action inspects the current document without
an inference request. For saved files, these use the same local verifier:

```bash
crispoffice --json doc origin report.docx
crispoffice doc origin report.odt --records
crispoffice --json doc origin response.crispoffice-ai.json
```

The read-only MCP tool is `office_ai_origin` with `path` and optional
`includeRecords`. Its states are `matching`, `changedOrUnbound`, `absent`,
`malformed` and `unsupported`. Matching means that content matches a
**self-declared** record; every result states `authenticated: false`. An absent
record says nothing about whether the text was written by a person.

PDF export, ordinary plain-text export/copy, generic cross-document paste and
mail-merge derivatives do not yet preserve the record. This version does not
implement signed claims, trusted timestamps, C2PA manifests, robust watermarking
or a general AI-text detector. See the [format specification](../ai-origin-format.md)
and the [release assessment](document-assistant-ai-act.md) for precise limits.

## Editing and transport boundaries

Insertion uses the captured cursor or the end of the captured selection.
Multiline generated text creates real paragraphs, retaining inherited
paragraph/run styling and unaffected surrounding text. Replacement supports
ordinary text within one paragraph and up to 256 complete adjacent plain
paragraphs in one section or table cell. The latter uses reverse paragraph
deletion before splitting the replacement into its new paragraphs. Partial
selections across paragraph boundaries, intervening objects, and whole
paragraphs with links, fields, comments, bookmarks, notes or content controls
are explicitly refused. These ranges remain available as context for reading,
copying or insertion. Existing index marks prevent edits that change paragraph
structure because those marks use paragraph indexes.

Before applying, the bridge rechecks document identity, live content revision,
source text/paragraph identity, selection, IME state and editing mode. It checks
again after the preview dialog closes. Failed multi-step plans restore the
original state. It refuses to modify protected/signed documents, pending
tracked changes, unsupported fields/anchors, and inactive header/footer,
comment or note editing targets. Read-and-copy mode can still ask questions.

Each inference request has a 90-second total deadline. The transport bounds
request and response sizes, refuses redirects, cancels in-flight clients and
streams, and performs no automatic retries. Remote endpoints require HTTPS;
HTTP is accepted only for loopback servers. An output stopped by the provider's
token limit is reported as incomplete rather than offered as an editable final
answer. The output budget is configurable, initially 2,048 tokens. Provider
errors show fixed messages rather than raw response bodies.

The PWA service worker bypasses authenticated and `no-store` requests entirely
and refuses to persist `private`/`no-store` responses. This also protects a
custom same-origin API: its model-discovery Authorization header cannot be
stored in the application offline cache.

Browser calls go directly to the chosen provider and require its CORS support.
An HTTPS browser app may also restrict connections to local HTTP endpoints.
The native app avoids those browser restrictions. There is no shared proxy
that receives everyone's keys or document text.

## Using AI at work and for publication

The assistant generates text that may contain incorrect facts, invented
references, misleading summaries or translation errors. Check names, numbers,
quotations and references against the original sources before applying or
sharing an answer. The review dialog lets you decide what enters the document;
clicking Apply is not evidence that the facts have been verified.

Before sending, check the actual endpoint origin shown in the panel, the full
API URL in settings, and the chosen shared context. A preset name can be kept
while its URL is overridden. Follow your organisation's rules for approved
providers and document handling. An EU-based provider's name alone does not
establish the processing location, retention policy or contractual terms of
every model or endpoint it offers.

Organisations should give staff guidance appropriate to their use and
experience, covering these limitations, sensitive document handling and who
reviews published material. Keep a proportionate record of that guidance.
Reading this page alone is not a declaration of compliance with Article 4;
see the Commission's [AI literacy questions and answers](https://digital-strategy.ec.europa.eu/en/faqs/ai-literacy-questions-answers).

The self-declared origin records provide inspectable engineering evidence, but
the assistant has no verified output-marking/detection guarantee across its
provider and export combinations. Keep the
[EU AI Act assessment and scoped follow-up](document-assistant-ai-act.md) with
the release decision. A visible AI heading and review-before-apply do not
resolve that separate question.

## Validation

Focused tests cover transport, provider settings, secure storage, UI, context
capture, plan parity and editor Undo/Redo. They use mock HTTP and in-memory
credentials; they do not consume paid inference or require live API keys.

```bash
cd packages/crispoffice_doc
dart test test/assistant_test.dart test/ai_origin_test.dart test/mcp_test.dart test/edit_test.dart

cd ../quds_office_editor/example
flutter test --no-pub test/studio_assistant_*_test.dart
node --test tool/custom_service_worker_test.mjs
```

The Studio CI job analyzes and tests the assistant files; the package CI job
tests the shared document core. The provider tests include cancellation,
timeouts, delayed completion, output limits, redirect rejection, endpoint-bound
keys, credential-store changes and sanitized failures. UI tests exercise
explicit sending, model discovery, reviewed application, stale targets,
read-only documents, context changes and narrow English/German/Arabic layouts.
Origin tests cover hashes and Unicode, changed/unbound ranges, malformed and
future carriers, collision-safe DOCX storage, both ODT writer paths, save after
Undo, bounded portable copying, and file/native MCP parity. Verifier tests
explicitly distinguish absence from proof of human authorship.

## Follow-up work

### Studio tool access

Use the **AI Assistant** sparkle in the editor toolbar. In Documents,
**More assistant actions** opens advanced document operations or **Work with
files**. The other editors open their current-editor assistant directly.
On desktop, its folder icon opens **Work with files**. The chosen directory is the
root for the document command catalog shared with MCP. Studio offers **Read
only** first and requires an explicit **Allow new files** choice to expose
write tools. Studio presents the tool name and arguments before running it,
then offers a separate review of the result before sending it to the configured
endpoint. Tool arguments use relative paths, and file outputs go under the
chosen root. Results can contain local paths. Studio does not send the root
when advertising tools.
Users can grant automatic reads and result sharing to the configured endpoint
for one assistant dialog. The grant covers selected read tools. Creation,
editor changes, and productivity actions retain their reviews.

The current editor exposes:

| Editor | Studio tools |
| --- | --- |
| Documents | Read body paragraphs and use the shared Word plan catalog, including explicitly tracked steps. The writing panel still supports reviewed literal edits and binds applied text to its AI-origin entry. |
| Spreadsheets | Read bounded cell ranges and formulas. Validate and recalculate plans on a detached workbook, preview the current selection, and apply through one Undo entry. |
| Presentations | Read slide text and notes. Validate plans on a detached deck and apply reviewed changes through one Undo entry. |
| PDFs | Read and navigate by physical page, run the installed local OCR model for one eligible page, inspect editable form fields, fill forms, and add bookmarks. |

Editor plans require the revision returned by a current read. Preview and
publication recheck that revision. The dialog shows the exact plan before
execution and a bounded preview of the current view before publication. Review
the plan itself for changes outside that view. Studio uses the native
protection controls for document protection and the writing panel for bound
AI-origin declarations.

For Documents, Spreadsheets, and Presentations,
`office_macro_compile` compiles explicit native JSON or the corresponding
bounded VBA dialect locally. It produces a plan for review without accessing
the editor contents. Submit the source or a native plan to `studio_preview_plan`
to execute after review. The review includes each bound operation and a list
of changed file parts. See [Macro automation](../MACROS.md) for tool discovery,
accepted languages, and host limits.

In Mail, Calendar, and Tasks, **AI Assistant** uses the same scoped grants and
review queues as Live MCP access. The grant's options determine which fields,
messages, folders or actions are available. Suggestions use the normal review
dialog, including the final confirmation for sending mail. Closing the
assistant withdraws its grant. No inference provider gets account credentials
or the loopback grant ticket.

Native Calendar also offers **Calendar assistant tools** for a saved account
you select locally. This uses the calendar CLI implementation for calendar
enumeration, date and tag searches, appointments, ICS exchange, and holiday
batches. Pick a directory to enable ICS exchange. Bulk writes present a dry
run for approval, then recheck it before applying.

Tool answers support copying a portable JSON bundle with self-declared AI
information. Tool results are displayed separately from generated answers.
A reviewed answer from Mail can be copied with AI information and attached
using **Paste AI handoff** in Tasks or Calendar. Review the pasted text, enter
a new request, and approve the destination tool or proposal in that workspace.
A native file workspace is required for file operations, while web editors
can use supported tools on the open document.

### Remaining coverage

The handoff is an explicit clipboard transfer between scopes. Automatic
multi-workspace orchestration and assistant-driven account setup are open.
Account and key management is handled by the existing local UI.
The [release assessment](document-assistant-ai-act.md) tracks wider marking,
clipboard and PDF/print preservation, and live privacy and store materials.

Future extensions can reuse these provider and document contracts for:

- Streaming display while keeping incomplete output ineligible for edits.
- Rich edits across partial paragraph boundaries and tracked-change proposals,
  after canonical range/structure contracts can preserve their metadata.
- Header/footer, note, comment and citation-aware writing with their own
  captured story targets.
- Richer spreadsheet and presentation previews that show every affected
  range or object, including changes outside the current view.
- Additional tool workflows with a review phase for writes.

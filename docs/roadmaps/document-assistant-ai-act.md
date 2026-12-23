# Document assistant: EU AI Act assessment and follow-up

Assessment date: **16 December 2026**. Scope: the optional BYOK writing
assistant in Studio Documents, including direct provider calls, displayed
answers, clipboard output, canonical document edits and subsequent exports.

This is an engineering and release assessment, not legal certification.
The implementation needs a verified marking/detection approach for covered
generated text before it can be described as ready for a public EU release.
The linked website privacy policies also need updating for optional inference.
The feature PR remains in draft because a push to `main` deploys the public
Pages application. Publishing the development branch does not establish that
the complete system is compliant.

## Working classification

The intended use is general writing assistance. No high-risk use case has been
added as a product function. Reassess the classification before adding such
purposes as applicant ranking or educational assessment; see
[Article 6](https://ai-act-service-desk.ec.europa.eu/en/ai-act/article-6) and
[Annex III](https://ai-act-service-desk.ec.europa.eu/en/ai-act/annex-3).

Our working interpretation is that the branded, runnable assistant should be
assessed as an AI system supplied by CrispOffice, with separate upstream
model/inference and professional deployer roles. BYOK alone does not decide
those roles. The generic document-operation library has a different component
boundary. Record the final distribution/role assessment before release;
[Article 3](https://ai-act-service-desk.ec.europa.eu/en/ai-act/article-3) defines
providers, deployers and downstream providers.

MIT licensing does not create a blanket exemption: Article 2(12) expressly
retains systems falling under Article 50. The personal-use deployer exclusion
does not exempt the supplier of a consumer assistant. See
[Article 2](https://ai-act-service-desk.ec.europa.eu/en/ai-act/article-2).

This assessment uses the enacted July 2026 amendments, not the November 2025
proposal. Article 50 applies from 2 August 2026; the limited transition for
qualifying pre-existing systems ended on 2 December 2026. A new assistant
launched now cannot rely on that transition. Sources:
[Commission enactment notice](https://digital-strategy.ec.europa.eu/en/news/ai-omnibus-enters-force),
[Article 50 FAQ](https://digital-strategy.ec.europa.eu/en/faqs/transparency-obligations-under-article-50-ai-act),
and [Article 111(4)](https://ai-act-service-desk.ec.europa.eu/en/ai-act/article-111).

## Findings in the implementation

| Area | Finding | Action |
| --- | --- | --- |
| AI interaction identification | The panel is visibly labelled AI Assistant before use. Localised guidance on model limitations is available from the info button. | Keep the label readable and the guidance accessible in narrow layouts and before the first request. |
| Recipient disclosure | The Send tooltip, context preview, and info dialog identify the actual endpoint origin. | The full path remains inspectable in settings. The provider name alone makes no residency guarantee. |
| User control | Context preview, explicit Send, cancellation, reviewed edits and one-step Undo/Redo are implemented. | Retain these controls; they protect the workflow but do not certify legal editorial review. |
| Output marking | Typed self-declared records now bind response text and accepted fragments; DOCX/ODT storage and a portable JSON copy have a local verifier. The records are unsigned and do not provide a verified marking/detection guarantee across outputs/providers. | Foundation implemented. The adequate marking solution, authenticated provenance and unsupported output paths remain open release work. |
| Provider evidence | Presets establish endpoint compatibility, not marking, residency or retention guarantees. | Assess each supported configuration and arbitrary custom endpoints explicitly. |
| Privacy/release descriptions | Older release text and the linked live policies described document text as staying on the Mac. | Repository draft corrected; live EN/DE policies and store declarations still require review/publication. |
| Inference minimisation | The original model payload included filenames, document IDs, revision counters and selection coordinates. | Implemented: those guards stay local; inference receives chosen text, scope and clipping flags. |
| AI literacy | Usage controls alone did not explain typical model errors or organisational responsibilities. | Guidance added; organisations still need measures suited to their own staff and use. |

The current [Article 50](https://ai-act-service-desk.ec.europa.eu/en/ai-act/article-50)
separates interaction disclosure, machine-readable output marking/detection,
and disclosure by deployers publishing certain public-interest text. An AI
label in the panel addresses only part of that analysis. The publication
exception requires human review or editorial control and editorial
responsibility; merely pressing Apply is insufficient evidence of that process.

## Which text operations need further assessment?

The Commission's final [Article 50 guidelines, C/2026/6005](https://publications.europa.eu/resource/cellar/caabe0cd-de39-11f1-ba80-01aa75ed71a1.0006.01/DOC_1),
paragraphs 89–92, distinguish minor editing from generation and explicitly
include summaries among changes requiring marking. Paragraph 74 allows
upstream marking without transferring the system provider's responsibility.
The guidelines are interpretive guidance, not a court ruling.

Our product decision for implementation planning is:

| Function | Working treatment |
| --- | --- |
| Draft and explanatory answers | Covered generated text; include in marking/detection work. |
| Summarise | Include in the covered path, even if source facts are retained. |
| Improve writing / shorten | Do not exempt a whole mode based on its name or system prompt. It can substantially rewrite content. |
| Minor proofreading and faithful translation | Assess narrowly against actual intended behaviour and the editing exception. Added facts or reframing change the assessment. |

Do not use a model's own assertion that it preserved meaning as legal evidence
of exemption. Do not equate human approval with the editing exception.

## Scoped engineering and release tasks

These are engineering and release acceptance criteria. Status below reflects
implemented and tested work; the remaining criteria are not satisfied by the
existence of this document or by an unsigned content hash.

### AI-REG-01 — Role, intended use and release scope

- Record which entity supplies each distributed app and hosted surface.
- Document the ordinary-writing intended use and the boundary with model
  providers, inference operators and professional deployers.
- Decide which operations/provider configurations can be released with a
  supported marking solution or a documented exception assessment.
- Obtain targeted legal review of that boundary and the selected solution.

### AI-REG-02 — Marking and detection strategy

- Evaluate the [voluntary transparency Code of Practice](https://digital-strategy.ec.europa.eu/en/policies/code-practice-ai-generated-content)
  and relevant public standards against the actual text workflow.
- Collect evidence for upstream marking/detection by provider and model, or
  implement a suitable system-level solution. Preserve any supplied marks.
- Document effectiveness, interoperability, robustness, reliability, technical
  limitations and verification for each released output path.
- Treat arbitrary endpoints as unverified until there is evidence; a model
  catalogue or an OpenAI-compatible response is not that evidence.

### AI-REG-03 — Shared response and document contracts

**Foundation implemented.** The shared engine defines immutable, bounded
`OfficeAiOrigin`, per-fragment entries, manifests, raw-data wrappers and portable
text bundles. Records contain the configured endpoint origin, separate
requested/reported model names, task, declared UTC observation time and text
hash; they contain no prompts, keys, filenames or source text. The assistant
supplies the record through a native `docx.recordAiOrigin` macro step, with
atomic text/metadata rollback and Undo/Redo. File and in-memory MCP paths use
the same dispatcher. See the [versioned format](../ai-origin-format.md).

This is a self-declaration, not an authenticated provider statement or secure
timestamp. Integrating verifiable upstream evidence or a selected system-level
marking scheme remains part of AI-REG-02/03.

- Define typed, versioned output-origin/marking data in the shared assistant
  contracts, bound to the returned text and actual endpoint/model.
- Carry required evidence through `AssistantResponse`, reviewed proposals,
  editor transactions and relevant MCP/CLI interchange without adding a
  second document-editing engine or allowing model-supplied operations.
- Define handling for mixed human/AI text and subsequent edits. Preserve
  transaction rollback and Undo/Redo semantics.
- Do not store API keys, full prompts or unrelated document contents in
  provenance metadata. A complete permanent prompt history is not the goal.

### AI-REG-04 — Output preservation and detection tests

**Partially implemented.** Executable tests cover displayed response records,
explicit JSON copying, native plan replay, fragment/body hash comparison,
DOCX/ODT save/reopen, supported conversions, mixed human/AI text and subsequent
body changes. Each entry keeps its original body binding; appending new records
never silently makes old claims current again. Inspection is available in the
app, `crispoffice doc origin` and read-only `office_ai_origin` MCP.

Verification reports `matching`, `changedOrUnbound`, `absent`, `malformed` or
`unsupported`, always with `authenticated: false`. The verifier compares a
declaration with content; it is not a classifier for arbitrary AI-written text.
No conclusion of human authorship follows from absent metadata. Unknown and
malformed bounded data are preserved rather than silently replaced.

**Open paths:** ordinary text copying/export, generic cross-document clipboard
operations, mail-merge derivatives, PDF export/print and arbitrary external
editor rewrites. The PDF work must span the writer and page placement/grafting,
range extraction and merge paths: the existing graft assembler rebuilds the
catalog and does not preserve metadata. Adding an XMP field only to the initial
writer would therefore be insufficient. C2PA 2.5 supports relevant document and
text carriers in its specification; our custom record is not a C2PA
implementation or a demonstrated alternative compliance mechanism. See the
[C2PA 2.5 specification](https://spec.c2pa.org/specifications/specifications/2.5/specs/C2PA_Specification.html).

- Cover displayed answers and clipboard output as well as inserted text.
- Test save/reopen, supported DOCX/PDF/text and other enabled conversions,
  copy/paste, human edits and mixed documents.
- Provide or integrate an available detector/verifier with an understandable
  result; distinguish verified marking from unknown origin or lost metadata.
- Document unsupported paths. A private `aiGenerated` flag or an unverified
  visible badge alone does not establish the final output's detectability.

### AI-REG-05 — Privacy and publication materials

- Publish accurate [English](https://www.crispstro.be/en/crispoffice-privacy/)
  and [German](https://www.crispstro.be/de/crispoffice-datenschutz/) policies
  describing optional direct inference requests and chosen context/history.
  Both linked pages were still dated 21 November 2026 at this assessment.
- Revalidate app-store answers and privacy declarations for the released
  binary; use the corrected [submission draft](../release/app-store-submission.md).
- Assess provider contracts, data handling and processing locations separately
  from AI Act transparency. Do not promise that an EU preset guarantees GDPR
  compliance or zero provider retention.
- Inference context minimisation is implemented: document names, identities,
  revisions and selection coordinates remain in local contracts. The external
  payload contains chosen text, scope and truncation flags, verified against
  captured HTTP request bodies. None scope omits the document payload entirely.
- Disclose that accepted fragments persist the chosen endpoint origin, model
  declarations, observation time and hashes in document metadata. This does not
  include keys, prompts, filenames or source-document text; explicit portable
  copying includes the answer itself. Other document recipients can inspect it.
- Keep organisational deployment guidance and publication/editorial
  responsibility guidance alongside the feature documentation.

## AI literacy and publishing users

Current [Article 4](https://ai-act-service-desk.ec.europa.eu/en/ai-act/article-4)
requires proportionate measures supporting staff/agents' AI literacy, without
guaranteeing an individual's level. Product guidance is one input, not a
substitute for an organisation's contextual assessment.

For workplace use, explain likely factual/reference errors, limitations of
summaries and translations, context sharing, approved endpoints, and who
checks published material. Use the Commission's
[AI literacy FAQ](https://digital-strategy.ec.europa.eu/en/faqs/ai-literacy-questions-answers)
when planning those measures.

For publication, distinguish substantive review from merely accepting a
suggestion. The provider marking question remains separate from the
public-interest publication disclosure rule and its editorial exception.
This assessment does not require adding a visible AI footer to every private
document.

## Release status and evidence

Studio tool-assisted answers also support portable JSON with self-declared
AI-origin data. This path can disclose reviewed file output, PDF form and OCR
data, or productivity tool results to the selected inference endpoint.
Qualification and privacy publication must cover these additional paths.
Structured editor plans and reviewed productivity writes do not currently
carry the fragment bindings used by the literal Word writing panel.

The public GitHub Pages build sets `CRISPOFFICE_ASSISTANT_ENABLED=false`
while the public release follow-up is open. The editor tools are enabled by
default in native Studio and development builds.

The feature has transport, UI, contract/MCP parity, rollback, Undo/Redo and
browser-build verification. Those tests establish software behaviour; they
do not establish upstream marking guarantees, contractual data handling or
legal compliance.

The recipient/literacy corrections, inference minimisation, typed record
contract, DOCX/ODT carriers and local verifier have focused runtime and analyzer
coverage. The complete AI-REG-02 marking decision, authenticated evidence,
remaining AI-REG-04 output paths and live privacy-page/store review remain open.
Keep the PR in draft and the status visible in the release decision. Passing
content-hash tests is not a reason to describe the system as AI Act compliant.

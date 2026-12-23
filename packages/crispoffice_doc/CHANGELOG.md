# Changelog

## Unreleased

- Split model-facing context from local edit guards with `toInferenceJson`.
  Add optional typed origin records to reviewed proposals and the shared native
  `docx.recordAiOrigin` operation; restore metadata with text on rollback and
  Undo/Redo. Export the browser-safe origin types and add `docAiOrigin` plus the
  read-only `office_ai_origin` MCP tool for DOCX/ODT and portable JSON bundles.
  Verification reports content matches to self-declared records, never
  authenticated authorship or a claim that unmarked text is human-written.

- Add a browser-safe writing-assistant contract for bounded body/selection
  context, literal text proposals, and atomic edits through the same operation
  handlers used by the document CLI and MCP tools. Prioritize selected text
  within a shared context budget and reject stale or truncated replacement
  sources. Support multiline insertion, same-paragraph replacement, and whole
  adjacent plain-paragraph rewrites with reversible history snapshots. Keep
  credentials, provider requests, filesystem access and edit approval in the
  host. Protect unsupported story targets, fields, tracked changes, signatures,
  index marks and paragraph ownership.

## 0.1.0

- Shared document inspection, extraction, editing, conversion, creation, VBA
  plan compilation and workspace-rooted MCP tools using `crispoffice-doc/1`.

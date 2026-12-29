# CrispOffice Active Plan

- [x] Zotero archive parity — Native Dart verification and field-level comparison for portable libraries alongside item selection and CSL export.
- [x] Zotero transfers — Linux desktop bridge to the native CrispZotLib host. Compare, verify, export and restore archives, then explicitly load the restored CSL.
- [x] CLI-20 citation matching — Preview and explicitly reconnect complete basic citations between verified local exports. Check URI replacement against real Zotero archives from the three CLI hosts.
- [x] CLI-20 DOCX checks — Verified 15 real Zotero citations across Dart, Python and TypeScript restores using the command pipeline and DOCX engine. Independently checked ten Word XML payloads.
- [x] CLI-20 desktop validation — All 88 Flutter transfer, format and dialog tests passed on Linux with Zotero 11 exports. Each of three restores checked 15 citations through reconnect, undo, redo and DOCX save/reopen. The full editor ran in Flutter’s headless test engine with archive selection injected.
- [ ] CLI-21 — Cover a restored library with nested collections and attachments in the editor, including a collection selected from a library over the 500-reference import limit.

To rerun CLI-20 from `packages/quds_office_editor`, resolve workspace dependencies and set `FLUTTER_ROOT` to a precached Linux x64 SDK. Run `CRISPZOT_LOW_MEMORY=1 tool/test_zotero_gui.sh original.zip dart.zip python.zip typescript.zip` with successive exports of the same small isolated library. This runs the compiler and Flutter test engine sequentially with a 1450 MiB compiler old-generation heap cap. Omit the ZIPs for fixture-only runs or unset the variable for the standard Flutter runner.

Lean, actionable todo list. All completed Phases 1–4 tasks (Tasks 1–29) are archived in [HISTORY.md](HISTORY.md).

**Status legend:** `[ ]` Planned · `[~]` In progress · `[x]` Done (move to [HISTORY.md](HISTORY.md) upon completion)

---

## Next

- [ ] **Word documents of old versions**
  - Text boxes, WordArt and pictures that text flows around (VML) are kept, but not seen.
  - Embedded objects can be resized, cropped and described. A border, a rotation or a place beside the text is not saved.

- [ ] **Portable Zotero libraries** — Qualify the new ZIP picker in installed desktop and web editors, including cancellation, file-provider streaming and collection selection. Check linked user and group items against the original Zotero profile. See [Zotero support](docs/zotero-support.md#portable-crispzotlib-libraries).

- [ ] **Sheets, as people know them from other programs**
  - Pivot tables have one field for the rows, one for the columns and one for the values. Those from Excel with more fields, filters or groups are kept, but cannot be calculated again here.
  - Surface charts become columns in `.xls` and ODS files.
  - Old `.xls` files lose pictures of the kind PICT, from old Macs.
  - Charts on slides with a picture behind them have a white ground if their letters are dark.
  - Formulas with a range of cells in another file keep their last value, and only those with single cells are calculated.

## Vowel points and accents by a model (`packages/crisp_marker`)

- [ ] **Try the marks on real devices**: Studio in a browser on a phone, and the time that a document of ten pages takes.

## Optional Future / Environment-Gated Items

- [ ] **Live Interactive OAuth Qualification (Microsoft 365 Graph & Google)**
  - Run read-only smoke verification against real M365 Graph & Google accounts once interactive browser OAuth client registrations are configured.
- [ ] **Live JMAP & VPN-Gated EWS Qualification**
  - Run read-only smoke verification against a live JMAP server (e.g., Fastmail/Stalwart) and EWS `GetInboxRules` / Public Folders / Streaming Push while connected to corporate VPN.
- [ ] **Optional Non-Core Protocols (Low Priority)**
  - RSS/Atom feeds, NNTP newsgroups, XMPP/Matrix chat, or an optional server-side Web relay if browser-hosted mail is ever required.

# CrispOffice text origin records, version 1

Status: an implemented, bounded **self-declared content record and hash
comparison format**. It is not a digital signature, a trusted timestamp, a
general AI-text detector, C2PA Content Credentials, or evidence that the whole
assistant meets Article 50. The remaining release assessment is tracked in
[the document-assistant roadmap](roadmaps/document-assistant-ai-act.md).

The engine, document-operation contracts, MCP/CLI access and app use the same
pure-Dart types exported by `quds_office_engine`. No provider call, network
lookup, key, filesystem access or Flutter dependency is involved in verification.

## What a result means

The declaration records that CrispOffice handled a particular generated output
with the stated provider configuration. Anyone able to change the file can
replace both the text and the unsigned record. SHA-256 comparison detects a
content mismatch against the retained declaration; it cannot establish who
created the record, whether the named provider generated the text, or whether
the observation time is accurate.

| Status | Meaning |
| --- | --- |
| `matching` | Every declared fragment under inspection matches its recorded text and body snapshot. The declaration remains unauthenticated. |
| `changedOrUnbound` | At least one declaration cannot be matched to the inspected text/body. Some other entries may still match; see `matchingEntries` and per-entry results. |
| `absent` | No declaration is available. Origin is unknown; this does not establish human authorship. An empty manifest also has this result. |
| `malformed` | A purported supported carrier cannot be interpreted safely: for example invalid JSON, duplicate keys, invalid ranges or a missing required field. |
| `unsupported` | A carrier declares an unknown version, feature, algorithm, vocabulary value, or field, or the requested document format has no implemented verifier. Its origin is unknown. |

`OfficeAiOriginVerification.toJson()` always includes
`"assertion":"self-declared"` and `"authenticated":false`, in addition to
`status`, `entryCount`, `matchingEntries` and `entries`. Entry results contain
`index`, `status`, `start` and `end`. A portable single-output bundle has counts
but no document-range entries.

There is no document-wide AI-generated label or inference about the rest of a
mixed document. Counts describe declarations, not unique characters or a
percentage of the document. Distinct overlapping declarations are permitted.

## Shared public types

| Type | Responsibility |
| --- | --- |
| `OfficeAiOrigin` | Immutable declared output metadata, normalized text length and digest. |
| `OfficeAiOriginEntry` | An origin record with a half-open document body range and its own complete body snapshot binding. |
| `OfficeAiOriginManifest` | Immutable collection of entries plus the body snapshot at the time the manifest was created. Historical entry bindings are retained unchanged. |
| `OfficeAiOriginData` | Lossless bounded raw carrier string, parsed manifest when supported, otherwise `parseFailure`. |
| `OfficeAiOriginBundle` | Explicit portable JSON containing output text and its origin record. |
| `OfficeAiOriginVerification` | Safe comparison result suitable for UI, MCP or CLI responses. |

The core factory calls are:

```dart
final origin = OfficeAiOrigin.create(
  text: responseText,
  providerId: configuredProviderId,
  endpointOrigin: configuredEndpoint.origin,
  requestedModel: configuredModel,
  reportedModel: validatedReportedModel,
  task: assistantTask,
  recordedAtUtc: observedAt.toUtc(),
);

final entry = OfficeAiOriginEntry.create(
  origin: origin,
  bodyText: resultingDocument.aiOriginBodyText,
  start: normalizedStart,
  end: normalizedEnd,
);

final manifest = OfficeAiOriginManifest.create(
  bodyText: resultingDocument.aiOriginBodyText,
  entries: [...previousEntries, entry],
);

final carrier = OfficeAiOriginData.fromManifest(manifest);
final result = OfficeAiOriginData.verifyOptional(
  resultingDocument.aiOrigin,
  resultingDocument.aiOriginBodyText,
);

final portableJson = OfficeAiOriginBundle.create(
  text: responseText,
  origin: origin,
).toJsonString();
final portableResult = OfficeAiOriginBundle.verifyJson(portableJson);
```

Factories reject invalid input with `FormatException`. `fromJson` accepts
`Map<String, Object?>`; each object has `toJson()`. Manifest and bundle also
have `toJsonString()`. Bundle `parse(String)` validates a portable envelope and
exposes only the typed `text` and `origin`; `verifyJson(String)` converts parse
failures to statuses. An empty or whitespace-only portable input is `absent`;
arbitrary nonempty plain text passed to that JSON API is `malformed`.

`OfficeAiOriginData.parse(String)` retains the supplied string exactly, even
when its bounded JSON is malformed or unsupported. In those cases `manifest`
is null and `parseFailure` is set. Oversized carriers and raw strings containing
unpaired UTF-16 surrogates throw instead of being silently truncated or changed
during UTF-8 encoding. A new append must refuse to replace a malformed or
unsupported carrier; otherwise unknown future fields could be lost.

## Text normalization and binding

The shared function `normalizeOfficeAiOriginText` applies exactly this order:

1. Reject text beyond the input length bound or containing unpaired UTF-16
   surrogates.
2. Replace CRLF with LF.
3. Replace each remaining CR with LF.

It does not trim, collapse spaces, change punctuation or apply NFC/NFKC. Composed
and decomposed Unicode spellings remain different. Hashes are lowercase
hexadecimal SHA-256 over UTF-8 bytes of the normalized string. Lengths and
half-open `[start,end)` offsets count UTF-16 code units, including two units for
a supplementary character such as an emoji.

For document binding, `WmlDocument.aiOriginBodyText` projects the model's
paragraphs in their existing enumeration order with
`paragraphs.map((p) => p.text).join('\n')`. The core then normalizes that entire
projection. Offset calculation must use the same order: normalize the raw
prefix including its paragraph separators. Normalizing every paragraph before
joining can disagree when a paragraph ends in CR and the inserted separator is
LF. Formatting, comments and other data outside this text projection are not
covered by its hash. This is a body-text binding, not a byte-level signature of
the DOCX/ODT package or an assertion about every document part.

An entry carries both the generated fragment digest and its own full body
digest/length. The manifest also carries the body digest/length at its latest
creation. Verification proceeds as follows:

1. If there are no entries, return `absent`.
2. Compare the candidate full body with the manifest binding. A mismatch makes
   all entries `changedOrUnbound` and `matchingEntries` zero.
3. For each entry, compare the candidate body to that entry's original body
   binding, then compare its selected substring to the origin digest/length.
4. Return `matching` only if all entries match. Otherwise return
   `changedOrUnbound`, retaining the count and indices of any matching entries.

When a user changes the body and later applies another assistant result, the
new manifest may have a current body binding while old entries retain older
bindings. Old entries then remain unbound and the new entry can match. Merely
finding the same sentence elsewhere never relocates or rebinds an old claim.
Reordering surrounding text likewise invalidates the full-body binding.

If the exact normalized body is restored, its previous binding can match again;
the record does not claim to prove an intervening edit history. Conservative
invalidation after an unrelated body edit is a deliberate limitation of this
first implementation. There is no inferred rebasing, permanent prompt history
or document-wide provenance chain.

## Versioned JSON

The following protocol strings are exact and case sensitive:

| Object | `protocol` value |
| --- | --- |
| Origin | `crispoffice-ai-origin/1` |
| Manifest | `crispoffice-ai-origin-manifest/1` |
| Portable bundle | `crispoffice-ai-origin-bundle/1` |

### Origin object

All fields are required except `reportedModel`. Optional fields are omitted,
not encoded as null.

| Field | Value or interpretation |
| --- | --- |
| `protocol` | `crispoffice-ai-origin/1` |
| `assertion` | `self-declared` |
| `digitalSourceType` | `https://schema.org/TrainedAlgorithmicMediaDigitalSource` |
| `providerId` | Captured configured provider identifier. |
| `endpointOrigin` | Actual canonical HTTP(S) endpoint origin only. |
| `requestedModel` | Captured model requested for this response. |
| `reportedModel` | Optional validated identifier reported in the response; still an unauthenticated declaration. |
| `task` | Captured assistant task. |
| `recordedAtUtc` | Declared observation time in canonical Dart UTC ISO-8601 form, such as `2026-12-16T12:00:00.000Z`. No trusted timestamp claim. |
| `algorithm` | `sha256` |
| `encoding` | `utf-8` |
| `normalization` | `crlf-cr-to-lf/1` |
| `textSha256` | Lowercase 64-character hexadecimal digest. |
| `textLength` | Positive normalized UTF-16 length. |

The vocabulary URL comes from Schema.org's
[`digitalSourceType`](https://schema.org/digitalSourceType) and
[`TrainedAlgorithmicMediaDigitalSource`](https://schema.org/TrainedAlgorithmicMediaDigitalSource).
It describes the generated **fragment**, not the entire mixed document. Reusing
that value does not make the enclosing custom JSON a Schema.org JSON-LD
document. Schema.org also has a
[composite source value](https://schema.org/CompositeWithTrainedAlgorithmicMediaDigitalSource),
but this format deliberately makes no aggregate document-level classification.

Endpoint validation rejects credentials, every path (including a trailing
slash), query strings, fragments, non-HTTP(S) schemes, invalid ports and
noncanonical origins. Local HTTP endpoints can be represented. No network
request is made to validate them. The type contains no API key, prompt, source
document name, local document identifier or full endpoint path. Fields reflect
the captured request, not settings changed after that request.

### Entry object

An entry contains exactly `origin`, `start`, `end`, `bodySha256` and
`bodyLength`. The latter two bind to the normalized full body when this entry
was created. Its range must be nonempty, fit its declared body length and have
the origin's text length. Creation also requires a matching substring; parsing
can retain a structurally valid but content-mismatching declaration for a
truthful `changedOrUnbound` result.

### Manifest object

A manifest contains exactly `protocol`, `assertion`, `algorithm`, `encoding`,
`normalization`, `bodySha256`, `bodyLength` and `entries`. The assertion and hash
method strings have the same values as an origin. `entries` is an array of the
entry objects above. Creation copies the array into an unmodifiable list and
does not replace any entry's binding. Exact duplicate canonical entries are
rejected; distinct entries with overlapping ranges are allowed.

### Portable bundle object

A bundle contains exactly `protocol`, `text` and `origin`. `text` is the actual
generated output, unlike the metadata-only document carrier. Creating a bundle
requires that it matches its origin. Parsing allows a structurally valid
modified text so verification can report `changedOrUnbound`. Output uses LF
normalization. A user who shares a portable bundle shares its complete text as
well as the declared provider/model/time information.

### Limits and forward compatibility

| Item | Maximum |
| --- | --- |
| Raw carrier or portable bundle | 256 KiB UTF-8, including JSON syntax/text |
| Manifest entries | 128 |
| Input text/body | 8 Mi UTF-16 code units before normalization |
| Provider identifier | 128 UTF-16 code units |
| Requested or reported model | 1,024 UTF-16 code units each |
| Task | 64 UTF-16 code units |
| Endpoint origin | 2,048 UTF-16 code units |
| JSON nesting / value nodes | 16 / 8,192 |

Metadata strings are nonempty, have no leading/trailing whitespace and contain
no C0/C1 controls. Canonical dates, digest syntax and integer ranges are checked.
Unknown keys are `unsupported`, including within entries and origin objects;
they are not silently ignored. Duplicate decoded JSON keys are `malformed`,
including duplicates spelled using different JSON escapes. Nonfinite numbers,
invalid JSON, excessive depth and excessive counts are rejected. The byte limit
means a long output can be hashable but too large for portable JSON copying;
the caller must report that copy failure without discarding the answer.

## Document and clipboard carriers

### DOCX

The writer uses a bounded UTF-8 JSON package part, normally
`/customXml/crispOfficeAiOrigin.json`, with collision suffixes as needed, and
content type `application/vnd.crispoffice.ai-origin+json`. A dedicated document
relationship identifies it with `urn:crispoffice:relationships:ai-origin`.
This is a CrispOffice extension, not a standard custom-XML data binding, signed
package or C2PA manifest. It carries the raw `OfficeAiOriginData.rawJson` string.

### ODT

The writer uses a `meta:user-defined` property named `CrispOfficeAiOrigin` with
`meta:value-type="string"`. Its content is `base64:` followed by base64 of the
UTF-8 raw carrier. This prevents XML newline/control handling from changing a
preserved carrier. The reader also accepts a bounded raw-JSON property for
compatibility. Base64 decoding is bounded to 256 KiB; the encoded bound is
`7 + 4 * ceil(256 KiB / 3)` characters.

### PDF

Current PDF export remains available but does **not** carry these origin
records. The document-to-PDF writer and PDF graft path therefore lose this
custom metadata. The current PDF origin-inspection result is `unsupported`,
not an assertion that the PDF contains no AI-generated content. Implementing a
preserved PDF carrier and its verifier remains separate work.

### Portable JSON and ordinary copy

The explicit **Copy with AI information** action copies the portable envelope.
A cooperating tool can parse and compare it without a provider connection.
Ordinary plain-text copying, pasting into an unrelated application, Markdown
or text export, screenshots, and a separately copied substring do not preserve
this custom carrier. This stage does not insert invisible Unicode watermarks
or silently modify the human-readable answer. A detached sidecar can also be
separated from the text it describes.

Neither DOCX nor ODT extension preservation is promised for another editor's
save/conversion pipeline. Removing metadata does not make text known-human:
inspection returns unknown/absent. The native document operation, transaction
history and Undo/Redo must preserve or remove the carrier together with the
corresponding model state; a null origin field must not resurrect stale imported
metadata during save.

## Standards and release boundary

[C2PA 2.5](https://spec.c2pa.org/specifications/specifications/2.5/specs/C2PA_Specification.html)
defines signed provenance claims, bindings and format-specific embedding,
including document and text formats. This custom unsigned JSON implements none
of its signature/trust machinery and must not be described as C2PA. The
[official C2PA SDK format table](https://opensource.contentauthenticity.org/docs/sdk-repos/c2pa-rs/docs/supported-formats/)
also distinguishes experimental plain-text support; standard availability is
not proof that this application's output paths preserve verifiable credentials.

The Commission's
[voluntary transparency Code of Practice](https://digital-strategy.ec.europa.eu/en/policies/code-practice-ai-generated-content)
and the Bundesnetzagentur's
[official final-Code summary](https://bundesnetzagentur.de/EN/Areas/Digitalisation/AI/04_Transparency/code_of_practice/start.html)
describe further measures, including signed/time-stamped metadata in the Code.
This implementation provides a shared data contract, a comparison mechanism
and explicit limits for continuing that work. It does not substitute a custom
flag for a demonstrated marking/detection solution or settle the legal
assessment of provider configurations, plain-text paths and public release.

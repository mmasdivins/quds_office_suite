# VBA conformance cases, version 1

The `vba-excel`, `vba-word`, and `vba-powerpoint` compilers share a versioned, document-independent
corpus for supported language behavior and deliberate refusals. The suites
cover String intrinsics, explicit Variant states/conversions, and the bounded
Word paragraph and PowerPoint shape adapters. Each executes the public compiler, compares
the complete native operation list or a positioned diagnostic, and checks
native-plan JSON round trips for every successful case.

The canonical fixtures are:

| Suite | Cases | Scope |
| --- | ---: | --- |
| [`split_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/split_v1.json) | 58 | Direct Split assignment, binary delimiters and result limits, zero-based/empty arrays, replacement ownership, source-order evaluation and positioned refusals across all three adapters |
| [`word_text_selectors_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/word_text_selectors_v1.json) | 64 | Variant substring expressions, named body/story/section indexes, typed collection identity, source-order evaluation and positioned refusals |
| [`mid_assignment_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/mid_assignment_v1.json) | 77 | Local `Mid` / `Mid$` String edits, array/helper ownership, source-order evaluation, UTF-16 and positioned refusals across all three adapters |
| [`word_table_navigation_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/word_table_navigation_v1.json) | 32 | Typed row/column cell selection, named indexes, captured aliases/helpers, existing cell operations and positioned refusals |
| [`word_integer_arithmetic_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/word_integer_arithmetic_v1.json) | 54 | Integer division and signed Mod, rounding, precedence, Empty/Null, Long bounds, complete cell plans and positioned refusals |
| [`word_cell_suffix_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/word_cell_suffix_v1.json) | 73 | Direct cell appends, named Text, aliases/helpers, evaluation order, Unicode and strict paragraph/story/argument refusals |
| [`word_cell_prefix_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/word_cell_prefix_v1.json) | 78 | Direct/projected cell prefixes, named Text, captured aliases/helpers, portable text constants, strict argument/content/selector boundaries |
| [`word_cell_paragraphs_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/word_cell_paragraphs_v1.json) | 32 | Explicit cell paragraph selection, Style/Shading, retained aliases/helpers, existing formatting, strict selectors and direct/projected range refusals |
| [`word_join_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/word_join_v1.json) | 25 | Join of fixed/dynamic String arrays, lower bounds, array lifecycle, delimiters, Unicode, exact output limits and positioned refusals |
| [`string_intrinsics_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/string_intrinsics_v1.json) | 69 | Strict String intrinsics, UTF-16 and publication boundaries |
| [`text_intrinsics_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/text_intrinsics_v1.json) | 95 | Binary forward/reverse search, replacement, Trim families, UTF-16, strict argument shapes and shared work/output limits |
| [`variant_conversions_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/variant_conversions_v1.json) | 120 | Empty/Null lifecycle, operators, explicit conversions and deliberate limits |
| [`variant_composition_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/variant_composition_v1.json) | 38 | Nested nullable results, unchanged strict operands and static scalar/object boundaries |
| [`word_paragraphs_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/word_paragraphs_v1.json) | 44 | Word object bindings, prefix insertion, font/paragraph formatting, shared language behavior and deliberate refusals |
| [`word_font_position_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/word_font_position_v1.json) | 12 | Signed point displacement, explicit zero, typed/named helpers, header/footer identity, dialect bounds and positioned read/fraction refusals |
| [`word_numeric_intrinsics_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/word_numeric_intrinsics_v1.json) | 58 | Abs/Int/Fix/Sgn arithmetic, Word plans, Empty/Null composition, strict conversions, negative zero, subnormals, numeric bounds and positioned refusals |
| [`word_comparison_colors_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/word_comparison_colors_v1.json) | 30 | Binary StrComp, UTF-16 ordering, Empty/Null, strict arguments, every fixed font palette entry, automatic versus packed RGB, helpers and independent footer targeting |
| [`powerpoint_shapes_v1.json`](../packages/quds_office_engine/test/fixtures/vba_conformance/powerpoint_shapes_v1.json) | 20 | PowerPoint selectors and typed bindings, text/font/alignment/geometry mappings, explicit collection guards and positioned refusals |

The same fixture bytes are consumed by each VM test and the portable
JavaScript runner; there is no separately maintained copy of expected results.

The Split corpus independently specifies 46 complete successful plans and
12 positioned refusals. The portable adapter mapping changes only the output
sink and corresponding native plan, so the same source behavior is checked in
Word, Excel and PowerPoint. Unit tests separately exercise exact slot/String
budgets, repeated allocation, helper ownership, empty-array lifecycle and
enumeration locks. Specification-derived cases follow Microsoft's String-array
assignment and binary splitting examples; strict types, allocated empty bounds,
error precedence and resource limits are explicit Quds contracts. Native
DOCX/DOCM, CLI/MCP and portable tests execute the actual seven-operation table
example separately. See the [Split contract](vba-macros-details.md#splitting-source-string-arrays)
and [local qualification](validation/word-vba-split-20261122/README.md).

The text/selector suite independently specifies 34 complete plans and 30
positioned diagnostics. It distinguishes Microsoft substring and collection
member contracts from Quds exact-index, invalid-argument precedence and
no-document-read rules. Typed collection helpers, all six header/footer
variants, projected cell paragraphs and inactive source are covered. The
original String corpus's three unsuffixed-function refusal cases are now
positive plans; its total case count is unchanged. Native document/CLI/MCP
checks separately execute the complete reference-label BAS. See the
[local qualification](validation/word-vba-text-selectors-20261122/README.md).

The Mid assignment corpus independently specifies 41 successful plans and
36 positioned diagnostics. A portable adapter mapping changes only the fixed
output sink and corresponding native-step expectation, allowing the same local
String behavior to run through Word, Excel and PowerPoint. It distinguishes
the documented no-growth replacement rules from the explicit strict-String,
exact-index, lvalue and source-evaluation contracts. No case claims an
installed Office observation. The VM and JavaScript runner consume the exact
same corpus bytes; the actual Word BAS separately exercises serialization,
opaque-part preservation and transaction boundaries. See the
[String-editing contract](vba-macros-details.md#replacing-part-of-a-source-string)
and [local qualification](validation/word-vba-mid-assignment-20261122/README.md).

The integer arithmetic suite specifies 44 complete Word plans and ten
positioned diagnostics. The same exact corpus runs on the VM and compiled
JavaScript. Positive published examples are `spec-derived`; strict coercion,
rounded-result bounds and signed remainder are explicit `dialect-contract`
cases. In particular, the documented MS-VBAL absolute-remainder discrepancy
is not presented as resolved by an Office-host run. The complete grouped BAS
separately exercises document publication, preservation, replay and rollback.
See the [arithmetic contract](vba-macros-details.md#integer-division-and-remainder)
and [local record](validation/word-vba-integer-arithmetic-20261122/README.md).

The table navigation suite independently specifies 20 complete plans and 12
positioned refusals. It verifies row/column axis mapping, typed collections,
named argument binding, preserved aliases/helpers and direct-cell origin
restrictions. Its expectations distinguish Microsoft member documentation from
the explicit Quds no-read and strict-index contracts; no installed Word result
is claimed. The same corpus runs through the generic VM/JavaScript conformance
driver. Native document preservation and the complete BAS example are qualified
separately; see the [selector contract](vba-word-macros-details.md#table-row-and-column-navigation)
and [local record](validation/word-vba-table-navigation-20261122/README.md).

The cell suffix suite independently specifies 27 complete plans and 46
positioned diagnostics. It distinguishes direct `Cell.Range.InsertAfter`
from projected paragraph and whole-story ranges, checks inactive source,
captures receiver-before-argument evaluation and verifies retained aliases and
named helpers. Separate tests cover exact String, operation-count and encoded
JSON limits. Microsoft examples support direct cell insertion; native
preservation and formatting restrictions are explicit Quds contracts. No case
claims installed Word execution. The VM and compiled JavaScript consume the
same corpus bytes. See the [append contract](vba-word-macros-details.md#appending-existing-cell-text)
and [local qualification](validation/word-vba-cell-suffix-20261122/README.md).

The cell prefix suite specifies 34 complete plans and 44 positioned diagnostics.
Its expectations come from Microsoft API/constant definitions and explicit Quds
limits, with no installed Office-host claim. It covers receiver-before-argument
order, named calls, retained selectors, typed helpers, portable text constants,
normalization and publication refusals. Its former direct `InsertAfter`
refusal now checks the still-unsupported paragraph Range projection. The same fixture bytes run on VM and
compiled JavaScript. Native document preservation and CLI/MCP tests separately
qualify the actual complete BAS.

The cell paragraph suite independently specifies 14 complete successful plans
and 18 positioned diagnostics. It covers direct and Item selection, existing
style names/constants, palette/RGB/automatic backgrounds, alias and helper
identity, source-only loops, existing body/header behavior, and strict
cell-paragraph boundaries. Its prior InsertBefore refusal examples now exercise
still-unsupported InsertAfter, including inactive source; supported prefixes are
qualified by the separate prefix corpus. The VM and portable JavaScript runner consume the same
fixture bytes; no case claims observation from an installed Office host. Native
document and transaction checks are separate. See the
[contract](vba-word-macros-details.md#formatting-a-cell-paragraph) and
[local qualification](validation/word-vba-cell-paragraphs-20261122/README.md).

The Join suite independently specifies 16 complete successful Word plans and
nine positioned diagnostics. It exercises allocated local String arrays,
negative/nonzero bounds, fixed/dynamic lifecycle, default/empty/multicharacter
delimiters, empty elements, Unicode, unchanged array contents and the exact
String limit. Type/allocation restrictions, Empty/Null behavior and budgets
are labeled `dialect-contract`; no case claims installed Office execution.
The same bytes run in `office_vba_join_conformance_test.dart` and the portable
`web_vba_join_conformance.dart` via `VBA_CONFORMANCE_BASE64`. See the
[Join contract](vba-macros-details.md#joining-source-string-arrays) and
[qualification](validation/word-vba-cell-text-20261122/README.md).

The comparison/color suite checks complete Word plans and positioned refusals.
Its expectations were independently authored from Microsoft contracts and
explicit Quds restrictions, including source-only binary comparison, strict
coercion, and automatic color identity. It uses the common portable runner;
native document fidelity, CLI/MCP execution, policy and rollback are tested
separately by `office_vba_word_comparison_colors_integration_test.dart` and the
actual [BAS example](../packages/quds_office_engine/example/macros/word_comparison_colors.bas).
See its [local qualification](validation/word-vba-comparison-colors-20261121/README.md)
for the executed source and runtime evidence.

The numeric suite uses the same portable runner, with its exact JSON bytes
supplied through `VBA_CONFORMANCE_BASE64`. Arithmetic expectations come from
the linked Microsoft function contracts. Explicit conversion restrictions,
portable bounds, negative-zero normalization and `Sgn(Null)` diagnostics are
identified as the Quds dialect contract. No numeric case claims observation
from an installed Office host.

These cases distinguish three kinds of evidence. A passing case derived from
Microsoft documentation does not establish that an installed Office application
produced the result. No case in any delivered corpus claims Office host execution.

## Case format

The root object contains exactly `schemaVersion`, `suite`, `dialect`, and
`cases`. Version 1 uses `schemaVersion: 1`, a dialect of `"vba-excel"`,
`"vba-word"`, or `"vba-powerpoint"`, a suite identifier, and a nonempty array of cases. Case identifiers
must be unique. A suite admits only native operations for its selected format.
Every case contains `id`, `feature`, `source`, `expected`, and `provenance`.

```json
{
  "schemaVersion": 1,
  "suite": "vba-string-example",
  "dialect": "vba-excel",
  "cases": [
    {
      "id": "len-basic",
      "feature": "Len",
      "source": "Sub Main()\n  Worksheets(1).Range(\"A1\").Value2 = Len(\"abc\")\nEnd Sub\n",
      "expected": {
        "steps": [
          {
            "tool": "xlsx.cellValue",
            "arguments": {"sheet": 0, "cell": "A1", "value": 3}
          }
        ]
      },
      "provenance": {
        "kind": "spec-derived",
        "references": [
          "https://learn.microsoft.com/en-us/office/vba/language/reference/user-interface-help/len-function"
        ],
        "note": "Expected from the published String contract; no Office host was executed."
      }
    }
  ]
}
```

The runner compiles every case as module `Conformance`, entry point `Main`,
using the suite's dialect and the corresponding native format:

| Dialect | Native format | Required operation prefix |
| --- | --- | --- |
| `vba-excel` | `xlsx` | `xlsx.` |
| `vba-word` | `docx` | `docx.` |
| `vba-powerpoint` | `pptx` | `pptx.` |

Worksheet selectors in VBA source and supported Word paragraph selectors are
one-based; native integer sheet and paragraph selectors are zero-based. Word
selectors follow the documented Quds recursive body traversal, with actual
paragraph existence checked only at execution. The expectation includes the
entire ordered list of native steps, including operations emitted while
evaluating helper arguments.

A refusal case instead uses exactly one diagnostic expectation:

```json
"expected": {
  "diagnostic": {"code": "vba_type_error", "line": 2, "column": 47}
}
```

Line and column are one-based UTF-16 positions in that case's source. The
validator rejects positions outside the source, malformed native steps,
duplicate identifiers, missing/unknown fields, invalid provenance, and unknown
schema versions. Message prose is intentionally excluded from expectations;
the diagnostic code and position provide the stable contract. Unexpected
exceptions and native-plan round-trip changes fail the run.

## Provenance

| Kind | Meaning | Required evidence |
| --- | --- | --- |
| `spec-derived` | Expected behavior derived from a published language/function contract | Nonempty HTTPS `references` and a descriptive `note` |
| `dialect-contract` | Intentional subset restriction, resource limit, or explicit portability choice | Contract/reference links and a note stating the restriction |
| `office-host` | Result actually observed from an Office host | References, note, and a `host` object with application, version, platform, observation time, and evidence URL |

For `office-host`, `host` has exactly `application`, `version`, `platform`,
`observedAt`, and `evidence`. The timestamp must include a timezone; evidence
must be an HTTPS URL to the actual observation. This metadata is validated for
shape, not authenticated by the test runner. Reviewers must inspect the
referenced capture before accepting a host-compatibility claim. Never relabel
a specification-derived expected value as an observed Office result.

The first suite records clamping, optional length, signed-Long boundaries,
strict actual-String and exact-integer types, eager source-order evaluation,
Unicode BMP/supplementary/combining characters, internal surrogate halves and
recombined-pair round trips, malformed-UTF-16 refusals at native write boundaries,
static checking of unused code, unsupported neighboring syntax, and shared
work/string budgets. Full VBA coercion, numeric `Len`, implicit Empty/Null
coercion in the strict String signatures, byte variants, and unsuffixed
substring functions remain outside that slice. Three existing refusal codes
now reflect that Empty/Null are valid source states rejected by the strict
String argument check; all other original String expectations are retained.
See the [dialect contract](VBA_MACROS.md#string-intrinsics) for precise limits.

The text-intrinsic suite independently specifies binary search offsets,
reverse-match ending bounds, replacement suffixes and nonoverlap, empty/no-op
paths, Trim's U+0020 boundary, source-order behavior and resource refusals.
Its UTF-16 and strict typing cases explicitly identify dialect choices;
specification-derived cases do not claim an observed Office result.
See the [text contract](VBA_MACROS.md#binary-search-replacement-and-trimming).

The Variant suites independently specify defaults in locals/functions/arrays,
`ReDim`/`Preserve`/`Erase`, `ByVal`, predicates, typed Empty defaults and Null
failures, eager arithmetic/comparison/Boolean semantics, concatenation's Null
exception, conditions/selection, ties-to-even Long boundaries, invariant numeric
input/output (including binary64 subnormals), exact diagnostics, native Empty
clears and Null refusals, Unicode, shared conversion work, compositional nullable
results and static scalar/object boundaries. Expectations
were authored from the cited specification or stated dialect policy before
running the implementation. See [the Variant contract](VBA_MACROS.md#variant-states-and-explicit-conversions).

The later `office_vba_text_construction_test.dart` suite extends shared String
checks with Space/String repetition, signed ChrW/AscW UTF-16 units, strict
argument and allocation limits, surrogate recombination and publication guards.
These are independently authored source-contract tests, separate from the
versioned JSON corpus above. The runnable Word construction example is checked
on both the VM and compiled JavaScript. The full signed ChrW lower bound and
String-only character operand are explicit dialect choices in the
[construction contract](VBA_MACROS.md#text-construction-and-unicode-code-units).

`office_vba_word_shading_test.dart` and its native/integration suites qualify
typed Shading selectors, exact named colors/palette values, sparse native
background ownership, explicit automatic overrides, source refusals and atomic
publication. They are separate from the original paragraph corpus and do not
claim general Range, texture, character-shading or Office-host parity. See the
[shading contract](VBA_WORD_MACROS.md#paragraph-background-shading).

The Word suite independently specifies `ThisDocument`, Document/Paragraph/Range
aliases and `ByVal`, prefix insertion and evaluation order, nested `With`,
font and paragraph formatting, named alignment constants, exact half-point and
twentieth-point serialization bounds, Unicode/XML publication, and reuse of
shared String, Variant, procedure, array and control-flow behavior. Refusals
cover live reads, whole-range Text replacement, Excel roots, Word Range
iteration, scalar/object mismatches, strict argument types, invalid XML,
attribute-normalization hazards and shared resource limits. Native range
formatting targets the current paragraph text and excludes a Word paragraph
mark; a compile-only case does not claim successful execution on an empty or
missing paragraph. See the [Word dialect contract](VBA_WORD_MACROS.md).

The original three Excel fixture files and canonical receipt bytes remain
unchanged by the Word extension. The portable harness checks their previously
accepted receipt hashes as well as VM/JavaScript equality. The fourth suite
adds 44 Word cases. The PowerPoint suite adds 20 cases, the text-intrinsic
continuation adds 95, Word positioning adds 12, and numeric intrinsics add 58,
for **456 canonical cases across eight suites per runtime**. The receipt shape
is unchanged: its existing `dialect` field identifies the selected adapter.

The PowerPoint suite independently specifies explicit presentation/slide/shape
and TextRange bindings, `.Item`, exact names, one-based index conversion,
`ByVal` rebinding, MsoTriState and packed RGB values, point/degree geometry,
all four supported alignments, Unicode, and shared source control flow.
Refusals cover live reads in inactive code, cross-host objects, group paths,
mixed/toggle formatting and unsupported publication values. Complete expected
plans include `topLevel: true`; actual native collection identity and rollback
are exercised separately by runtime tests and the portable transaction smoke.

Fixtures remain schema version 1. New capabilities add suites and cases;
the versioned schema does not promise that an intentionally unsupported syntax
will remain unsupported forever. A deliberate diagnostic change must identify
its corresponding new capability and retain unrelated expectations.

## Run and compare the same corpus

Resolve the repository's pinned dependencies first. From
`packages/quds_office_engine`, run the following as a Bash script so a failed
execution cannot be mistaken for two matching empty receipts:

```bash
set -e
dart test test/office_vba_conformance_test.dart \
  test/office_vba_text_conformance_test.dart \
  test/office_vba_text_intrinsics_test.dart \
  test/office_vba_word_text_integration_test.dart \
  test/office_vba_string_intrinsics_test.dart \
  test/office_vba_string_intrinsics_integration_test.dart \
  test/office_vba_variant_conformance_test.dart \
  test/office_vba_word_conformance_test.dart \
  test/office_vba_powerpoint_conformance_test.dart \
  test/office_vba_variant_conversions_test.dart \
  test/office_vba_variant_conversions_integration_test.dart \
  --concurrency 1 --timeout 4x

python3 ../../tool/ci/macros.py
```

`tool/ci/macros.py` runs all shared cases and all `web_*_smoke.dart` programs on the
Dart VM and in JavaScript, as one program that is compiled only once, and compares
what they print. CI runs the same script.

The generic `web_vba_conformance.dart` runner has no `dart:io` dependency.
The original `web_vba_string_conformance.dart` entry point delegates to it for
compatibility. The base64 definition embeds
the exact fixture bytes into the VM/JavaScript programs. It prints a canonical
JSON receipt with sorted object keys, normalized integral numbers, every case's
actual result, and its provenance kind. A mismatch throws instead of producing
a successful receipt. Each fixture is deliberately compact enough for a single
compiler-definition argument; split future large suites instead of duplicating
their expectations in generated Dart code.

`office_vba_conformance_test.dart` additionally tests malformed fixture
rejection, provenance requirements, expected-outcome mismatches, and receipt
determinism. `office_vba_string_intrinsics_integration_test.dart` exercises the
same feature through native runtime transactions, MCP, and real CLI processes,
including unchanged outputs after compile failures and whole-run rollback.
`office_vba_variant_conformance_test.dart` executes the Variant suite; the
Variant unit and integration tests additionally cover native cell clearing,
formatting preservation, the runnable report, policies, recording isolation,
real CLI publication and rollback.

`office_vba_text_conformance_test.dart` executes the additional 95 text cases.
`office_vba_word_text_integration_test.dart` runs the committed Word BAS through
CLI/MCP and detached native execution, including preserved rich text and DOCM
contents, recording replay, policy refusals and unchanged outputs on errors.
The [text continuation record](validation/word-vba-continuation-20261121/README.md)
retains the source-specific receipts and branch reconciliation.

The [qualification record](validation/office-vba-string-conformance-20261120/README.md)
records actual commands and source identities. GitHub Actions are not required
for this local qualification.

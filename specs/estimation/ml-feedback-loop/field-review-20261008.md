# Field review: 2026-10-08

## Scope and acceptance

Review all 31 notes available after pull `20261008-1`, including historical
notes, and the supplied `/tmp/medata-device.log` and archive. Every note gets
an evidence-backed disposition in `tasks-field-review.md`: a verified change,
an existing fix, positive/test feedback, or an explicit outstanding task.
Routing is not evidence that a defect is fixed.

Implement changes in the capability's existing spec, keeping its requirements,
design and decision log aligned. Validate through the Makefile. UI acceptance
still needs a person to inspect the built app; a successful build does not
close a device look-check. Do not infer a calibration constant from a single
plate or promote note text into benchmark truth.

This is a review record under the existing feedback-loop requirements 4.2,
4.4, 4.8 and 7.4, not a new product capability. Existing platform assumptions
apply: iOS SwiftUI changes stay in the app; deterministic geometry changes
stay in the shared pipeline; corpus paths remain external to the repository.

## Investigations

- Exact mass entry: note `07F11C0F` shows the existing gram editor as an
  unlabelled secondary value beside serving controls. Make its action explicit
  and retain precise gram adjustment alongside household servings.
- Glucose graph: note `BB0F26DC` shows blood readings without a connecting
  trace. Keep sensor and blood series separate while connecting blood points.
- Estimation: notes `B8054189` and `46532F72` join respectively to captures
  `1791427272712-success` and `1791427374723-success`, both on
  `coreml_ace00f0017db`. Compare the recorded geometry with replay before
  choosing a correction.
- Historical notes: check each against current code, existing specifications
  and available corpus evidence; missing bundles remain an explicit limit.

## Pulled logs

The installed build identifies itself as
`d99da07-dirty-20261007-103744`, matching the newest notes. The three note-save
lines report linked meals and successful screenshots. The supplied filtered
log starts after the captures, so it contains no estimation-stage trace for
those attempts; the indexed outcomes and bundles carry that evidence.

Widget wakes report refreshed, readingYoung, gated, notNewer and one
requestFailed outcome followed by a successful refresh. Negative rendered
ages reach -135 seconds and match the documented vendor timestamps that can
lead wall time. No new widget defect is established by this log; see
`docs/agent-notes/widget-extension.md`.

## Changes

| Note | Change | Owning task |
|---|---|---|
| `07F11C0F` | Explicit **Edit grams** on review/history; entering 76 replaces the portion, with 1 g nudges while editing. New correction notes store grams directly, preserving 76 g instead of restoring 75.96 g through a rounded slice count. | `serving-adjust/tasks-ios-app.md` 8, 10 |
| `BB0F26DC` | Blood measurements retain their points and gain a separate dashed, straight connecting trace in chronological order across all graph ranges. | `data/fingerprick-glucose/tasks.md` 24 |
| `C6D8A995` | Records manual-carb rows open the existing prefilled editor. Select mode and deletion keep their existing behaviour. | `data/manual-carb-intake/tasks.md` 20 |
| `B8054189`, `46532F72` | Two-view harness summaries retain measured seed/grown areas and the growth-gate result. Previously they reported default zero areas despite the device recording 202.6/392.3 cm². | `estimation/two-view-trust/tasks.md` 24 |

Independent reviews found no blocking regressions in the gram, graph or
Records changes. Existing Settings fixes address the database duplication and
Insulin submenu notes. Historical mask reconciliation, reference-card and
orientation fixes are recorded against their notes without treating missing
historical bundles as successful replays.

## Estimation finding

The latest retained replays reproduce 135.9096 cm³ / 54.36 g in Single and
668.25 cm³ / 267.30 g in Double. The first note states 76 g; the second
states overestimation without an independent weight. The photographs look
like the same two slices, with a card added for Double, but that observation
does not attach a benchmark weight to another capture.

Both outcomes call the support `foodSupport`, but their adopted planes differ:
Single sits roughly 22 mm above its surrounding-table datum; Double sits
near its table datum. Under Double's own plane, the same-frame height-field
integral is about 478.8 cm³, still much larger than Single's separate estimate.
A hull correction alone does not resolve that disagreement. Geometry,
calibration and benchmark truth remain unchanged; two-view-trust Decision 14
records the evidence and rejected alternatives.

The device outcomes also establish that the two-view plane-only refit has
executed on the phone. Its old execution gate can close; the support accuracy
question remains open. The latest captures already carry R19
`coreml_ace00f0017db`, superseding the older training task's deployment status
without changing that pre-existing edited file.

## Remaining acceptance and evidence

- Exact grams: `serving-adjust/tasks-ios-app.md` 9, including fractions,
  long labels and larger text.
- Blood graph: `data/fingerprick-glucose/tasks.md` 25; Records editor and
  selection: `data/manual-carb-intake/tasks.md` 21.
- Older food-number visibility and reference-card markers:
  `ui/meal-review/tasks.md` 24. Their original bundles are unavailable.
- Same weighed bread on a flat board and the patterned plate, plus an empty
  plate at matching camera distances, in both modes:
  `estimation/two-view-trust/tasks.md` 26.
- Retain a current-build reproduction of the older degenerate-plane refusal:
  `estimation/two-view-trust/tasks.md` 27. A marble-depth cause is unproven.
- Retain current-model masks and corrections for multi-food misses, plate
  leakage and edge/table speckle:
  `estimation/estimation-quality/tasks-mask-post-processing-cleanup.md` 6.
- Oversized meals outside the frame remain the existing capability backlog:
  `specs/BACKLOG.md` 4.

## Validation

- `make build` passed.
- `make app CONFIG=Release SEGMENTER=model` passed with the bundled model.
- `make test` passed: **730 XCTest tests**, 3 skipped, 0 failures;
  **612 swift-testing tests in 71 suites**, 0 failed bundles. The existing
  cross-path growth regression now checks all measured summary fields. The
  opt-in support-plane corpus sweep remains outside this default suite.
- Narrow before/after replay retained identical accuracy output and volumes,
  including the earlier good 80 g Double capture at 224.154 cm³ / 85.18 g.
- `make spell`, `git diff --check` and rune parsing of every changed task
  ledger passed. All 31 review dispositions and all nine durable triage
  routes were checked programmatically.

All 31 review tasks record a disposition; unresolved work stays open in the
owning ledgers above. The rolling non-meal triage records nine routed notes.

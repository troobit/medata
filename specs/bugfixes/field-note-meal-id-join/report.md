# Bugfix Report: Field notes with only a meal ID stay unmatched

**Date:** 2026-10-10
**Status:** Fixed and locally verified

## Description of the Issue

Two retained bread notes, `0339F20D` and `7FE847B8`, carry a meal ID but no
outcome ID or capture timestamp. Both are indexed as `never_present` despite
their outcomes and capture bundles being present in the corpus.

**Reproduction steps:**

1. Capture a food, relabel it in review, and save a note carrying its meal ID.
2. Ingest the note, its matching outcome and the original capture bundle.
3. The note remains unmatched when the corrected class differs from the mask.

**Impact:** Evidence survives on disk but is omitted from the joined learning
path. A history note outside the timestamp window has the same problem.

## Investigation Summary

- Compared all 37 indexed notes with the previous 31-note review; inspected
  the six additional screenshots and the two bread notes' JSON.
- Queried `outcomes.meal_id` and `captures.timestamp_ms`: both bread notes
  have one exact matching outcome and a retained `.fixture`.
- Read `_resolve_joins`, `_resolve_one`, timestamp verification and their
  callers. Missing bundles and missing outcomes do not explain these rows.
- Added ingestion regressions before changing the resolver. Six cases fail
  on the original code; the explicit-outcome precedence case passes.

## Discovered Root Cause

**Defect type:** Omitted identity lookup.

The resolver reads the note's outcome ID, then falls back to capture time and
mask classes. It ignores the meal ID already stored on both note and outcome.
Review snapshots contain corrected food labels, while the bundle retains the
original mask classes. Their disagreement defeats the heuristic fallback;
history notes can also exceed its time window. The final `never_present`
reason describes the failed heuristic rather than the available meal evidence.

## Resolution for the Issue

The resolver now uses a unique meal-to-outcome lookup when no explicit outcome
ID exists. It records `meal_id` as the route, reports `ambiguous_meal` when
multiple outcomes match, and preserves explicit-outcome precedence. A known
attempt with no matching bundle reports `missing_bundle` rather than attaching
to another nearby capture. Existing timestamp/class fallback remains when
neither identity resolves an outcome.

**Approach rationale:** stable identity survives corrections and delayed notes
without changing the phone or corpus schema.

**Alternatives considered:** relaxing class checks risks mixing different
meals; adding outcome IDs only to future notes leaves existing evidence lost;
choosing the latest matching outcome guesses which attempt the note describes.

## Regression Test

**Test file:** `tools/field_loop/tests/test_pull_ingest.py`.

Coverage: corrected labels, delayed history notes, explicit-outcome precedence,
ambiguous meal outcomes, notes joining when their bundles arrive later, repeat
ingest idempotence and refusal to substitute a nearby unrelated bundle.

**Run command:** `run_silent make test-python PYTHON=/opt/homebrew/bin/python3`.

## Affected Files

| File | Change |
|---|---|
| `tools/field_loop/ingest.py` | Meal identity lookup during note joining |
| `tools/field_loop/tests/test_pull_ingest.py` | Ingestion regressions |
| `specs/estimation/ml-feedback-loop/` | Design, decision and task record |
| `docs/agent-notes/ml-feedback-loop.md` | Operational gotcha and recovery |

## Verification

Red run: six failures and 269 passes in the field-loop suite. Green run:
`make test-python PYTHON=/opt/homebrew/bin/python3` passes all 129 food-database
and 275 field-loop tests. Seven added cases cover the repaired behaviour.

After a SQLite backup, re-ingested saved pull `20261008-2` through the Makefile,
without a phone connection. Its integrity check passes and all 24 meal-linked
notes join, compared with 11 previously. Both bread notes now use `meal_id`,
name their retained fixtures, and still have no benchmark link. Original
note files and snapshots are preserved. No iOS code or installed app changed.

`make spell`, `git diff --check`, Python syntax validation and Ruff's `E9,F`
checks pass. The broader host Ruff configuration retains 18 pre-existing
style/file-mode findings (`UP031`, `EXE001`, `I001`); comparison against HEAD
shows no added findings. An existing unused test import was removed. Rune
parses the affected ledgers and all 226 checked documentation links resolve.

## Prevention

Use stable saved identity before timestamp or label similarity. A corrected
label is evidence about food identity, not evidence that a capture is absent.
Do not choose an arbitrary attempt when a meal maps to multiple outcomes.

## Related

- [Feedback-loop intake record](../../estimation/ml-feedback-loop/field-intake-20261010.md).
- [Feedback-loop requirements 2.1 and 3.5](../../estimation/ml-feedback-loop/requirements.md).

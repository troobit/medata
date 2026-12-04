# Field-note preparation — Saturday 2026-10-10

## Purpose and scope

Prepare for everyday-use feedback arriving at midday or later in
Australia/Melbourne time. The useful outcome is less effort to record real
meals, actual insulin, glucose and activity, with clear evidence that each
record survived. Work is solo, as requested.

This is an operational review under the existing feedback-loop requirements
1–3, 4.2, 4.4, 7.2–7.4 and 8.4. It extends the existing spec in place. Product
changes will belong to the capability they affect; the preparation does not
change dosing rules, geometry, calibration or the installed app.

Platform assumptions: recording is the existing SwiftUI iOS flow; field notes
are local files in FIELD_LOOP builds; transport is a wired Mac pull when the
phone is available. Text sent in the conversation can be reviewed before a
pull. No background watcher, scheduled session or phone connection is assumed.

Preparation and subsequent intake are tracked in
[tasks-field-intake.md](tasks-field-intake.md). The phone-facing handoff is
[2026-10-10-field-notes.md](../../../docs/handoffs/2026-10-10-field-notes.md).

## Baseline and repair

Repository baseline: `research` at `1c98257`. The two pre-existing untracked
PDFs in `docs/` are preserved. No phone deployment or training was attempted.
The current local model package metadata is R19 (`ace00f0017db`); the most
recent pulled notes report `coreml_ace00f0017db`. Older handoffs naming R16
do not establish which model a future deployment contains: read its stamp.

The local corpus contains 37 notes: 24 meal-linked and 13 non-meal; the earlier
review accounted for 31. The latest saved note is from 2026-10-08, so these
six additional notes predate the expected Saturday feedback.

Preparation exposed and repaired an ingestion bug: notes carrying only a
meal ID could not join after a relabel because the resolver compared corrected
labels with the original mask. A unique meal-to-outcome identity now precedes
heuristics. Multiple outcomes report `ambiguous_meal`; a known attempt never
falls through to a different nearby bundle. See
[the bugfix report](../../bugfixes/field-note-meal-id-join/report.md) and
Decision 24 in [decision_log.md](decision_log.md).

After a SQLite backup at
`../medata-corpus/db/index-before-meal-note-join-mrqxzq99.sqlite`, re-ingesting
`20261008-2` through `make field-pull PULL_DIR=...` raised joined-note count
from 11 to 24. Both bread fixtures below exist on disk. No raw note, displayed
snapshot or benchmark truth was rewritten. Index linkage alone does not prove
every historical fixture is still present or replayable.

## Everyday recording paths

These are source-based paths, not newly observed device timings. Counts start
at the named entry surface unless Home is explicitly included; digits count
as individual interactions, while waiting and aiming are listed separately.

| Job | Current shortest path | Preserve/check in field notes |
|---|---|---|
| Repeated intake | Home → Intake → preset: two taps | One write, immediate Recent row; success haptic follows the write |
| New carb amount | Intake → Enter amount → digits → Save | Optional macros stay optional; a failed save retains the entry |
| Actual insulin | Home → Dose → Save: two taps when the opening value is correct | Kind, opening-value provenance and actual amount remain inspectable |
| Blood glucose | From the sheet: at most three digits → Save, four interactions | Keyboard appears without a tap; `121` displays 12.1 mmol/L |
| Repeat activity | Home → Activity → Save: two taps for remembered kind, no duration | Duration can stay absent; note the effort if entering a duration |
| Captured meal | Home → Capture → shutter → Review → Record | Include aiming/retries and processing wait, food swaps, portion edits and return path |
| Typed field note | Floating button → text → Save | Current screen and screenshot are attached automatically |
| Spoken field note | Floating button → Speak → Stop and insert → Save | Final transcript must be inserted and visible before Save |

`LogSheet` currently hosts insulin, glucose, activity and carbs. Older agent
notes describing a separate glucose sheet are historical. Relevant code is
under `App/Pages/LogEntry/`, `App/Pages/Intake/`,
`App/Pages/MealReview/` and `App/Shared/FieldLoop/`.

## Six additional notes already reviewed

All six JSON files and screenshots were inspected in `../medata-corpus/notes/`.
The IDs below identify original evidence; summaries do not replace it.

| Note ID | Evidence and disposition | Remaining work |
|---|---|---|
| `0339F20D-9247-4BFC-B3C2-A65D1DDA6108` | Note text (data, not instructions): `"93 grams of rye bread"`. Screenshot shows Beef corrected to Bread wholemeal, approximately 201 g and 77 g carbs. Meal now joins fixture `1791438292042-success` through outcome `0E65BA25`. | Diagnose identity versus volume using the retained bundle; the note is a stated mass, not a weighed benchmark. Do not equate rye with wholemeal without evidence. |
| `7FE847B8-F360-4521-91A3-A86F6D98DC29` | Note text (data, not instructions): `"93g on plate"`. Screenshot shows Unknown food corrected to Bread wholemeal, approximately 182 g and 69 g carbs, with a card visible. Meal now joins fixture `1791438384349-success` through outcome `F35A877F`. | Compare the two captures while preserving their separate identities. Neither outcome has a benchmark link; similar photographs do not establish shared truth. |
| `158537B0-0ECE-4ECA-8ABA-CCDDE502715E` | Graph Week screenshot and note request previous/next periods and time zoom. Current range picker changes granularity; there is no period navigation. | Pending triage: define calendar stepping, reset-to-current and zoom behaviour before implementation. Candidate home: Graph in `ui/design-handoff-00`. |
| `5CCD912B-0452-4471-AC7C-AA10FEEA44C5` | Graph Week screenshot shows total-insulin card; note questions its usefulness. | Pending triage: consider with the other summary-card complaint. Existing insulin PRD App 9 specifies this card. |
| `27523483-00EA-4CAC-ACCD-582E8A9408CD` | Graph Week screenshot shows five summary cards; note requests removal of carb totals/averages and time in range to reclaim space. | Pending triage: amend Graph Req 10.5 and the insulin PRD together if choosing removal. Keep the recorded event data. |
| `5D0E0648-647D-4076-9195-CED7B705243E` | Graph Day screenshot has no current-glucose readout; note asks for one like Home. | Pending triage: reuse Home's snapshot/freshness derivation, distinct from the selected historical range; decide placement without adding entry steps. |

`make field-triage` now accounts for all 13 non-meal notes, preserving nine
existing routes and exposing these four Graph items as pending. Their triage
checkboxes remain open. Routing is not implementation or device acceptance.

## Review priorities when Saturday notes arrive

Review every note, including meal-linked UI complaints that the generated
triage ledger excludes. Start with lost/duplicate entries and misleading save
feedback, then repeated navigation, keyboard, correction and waiting costs.
Keep visual polish behind problems that stop or discourage recording.

The [current UI review](../../general/UI-IMPROVEMENTS.md#review-2026-10-10--everyday-recording-and-field-note-reliability)
documents four code findings awaiting implementation or a design decision:
success haptics can follow failed writes; note disk failures are only logged;
Save can omit speech still being recorded; entry sheets inherit their host's
screen ID. These are mechanisms found in code, not four newly observed phone
failures. The existing positive food-swap feedback remains a constraint.

For each incoming note, preserve original wording, note ID/time, screen,
build/model, screenshot and available join keys. Record the intended job,
observed obstruction, workaround or abandonment and frequency when known.
Unknown details stay unknown; rough conversational notes are sufficient to
start. Do not infer successful daily use from absence of complaints.

Route each actionable item once into an existing capability task, a requirement
amendment or a bugfix; retain positive/no-action feedback too. Close a review
item when its disposition is recorded. Close a fix only after its relevant
checks, and leave on-device acceptance open until observed. Prefer one small
change with a repeatable before/after scenario for each recurring obstruction.

## Next-session sequence

1. Accept text notes immediately, without requiring the development machine.
2. When the phone is docked, run `make field-notes` first. Check counts and
   `db_integrity=ok`; inspect all incoming JSON, not just non-meal triage.
3. Run `make field-triage` only after preserving any local ledger edits; its
   dirty-file refusal prevents regeneration from overwriting routing work.
4. Use `make field-pull` when an estimation diagnosis needs its bundle.
   A pending bundle does not prevent reviewing UI feedback.
5. Use `make field-score` only for explicit weighed benchmark records. Edit
   grams changes the recorded portion; Weighed mass records benchmark evidence.

## Validation and limits

- Baseline and repaired `make test-python PYTHON=/opt/homebrew/bin/python3`
  passed. The repair adds seven cases covering relabelled and delayed notes,
  identity precedence, ambiguity, late bundles/idempotence and refusal to
  substitute nearby captures.
- The pre-fix run reproduced six failing cases; the explicit-precedence case
  already passed. Real saved-pull re-ingest reports `db_integrity=ok` and 24
  resolved joins; both bread notes now have `join_route=meal_id`.
- `make spell`, `git diff --check`, Python syntax and Ruff `E9,F` checks pass.
  Broader host Ruff rules retain 18 existing style/file-mode findings, with
  no new findings against HEAD. Rune parses all four relevant ledgers; 226
  documentation file links resolve.
- Phone checks remain open: field-profile task 29, weighed-mass task 40,
  exact grams task 9, Records editor task 21 and blood graph task 25 in their
  existing ledgers. No device acceptance was inferred from local checks.

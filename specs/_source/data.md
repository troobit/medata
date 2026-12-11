# Data (DATA)

What is recorded, and the decisions computed from it. This domain owns the event log and every record shape, the glucose readings and the single "current glucose" derivation, the dose calculation, scheduled doses, and the boundary with `~/repos/medreg`, where all regression and parameter fitting live. How records are captured is `frontend.md`; where readings come from is `integrations.md`; where data may travel is PLT-2.

## 1. Event log

- **DATA-1.1** Every discrete event SHALL be one row of a single `events` table: unique id, timestamp (UTC milliseconds), `event_type`, `value`, and JSON `metadata`.
- **DATA-1.2** `value` SHALL hold the canonical scalar for the type (meal and intake: carbohydrate g; insulin: actual units; `bsl`: mmol/L; activity: per DATA-6); everything else lives in `metadata`.
- **DATA-1.3** A new metric SHALL be a new `event_type` constant with no schema change and no SQL `CHECK`. Defined types: `meal`, `intake`, `insulin`, `bsl`, `activity`.
- **DATA-1.4** Queries SHALL return events in chronological order with `[start, end]` range and type filters.
- **DATA-1.5** Every write, update or delete SHALL emit one change notification per operation (one per batch); a batch that changes nothing emits nothing. Dependent views refresh from it.
- **DATA-1.6** The store SHALL sit behind one interface with typed save/delete per event type; looking up a meal by an id whose event has another type SHALL report `mealNotFound`. Storage mechanics are PLT-1.

## 2. Meal records

- **DATA-2.1** Each estimated meal SHALL be one `meal` event whose id is the meal UUID and whose `value` is the **uncorrected** pipeline carbohydrate total.
- **DATA-2.2** `metadata` SHALL hold the meal record as protobuf-JSON of `MealRecord.proto`, round-tripping without loss.
- **DATA-2.3** The meal record SHALL carry at least: capture path; photo source (`camera` or `library`); per class — class, pre-β volume, β and calibration status, corrected volume, mass, carbohydrate, protein, fat, fibre, energy, density and coefficient sources; totals; all confidence sub-factors and per-stage Δθ; scale and support-plane records; food-region coverage; palette version; food-database edition; segmenter source; build stamp; photo asset id; candidate evidence with its produced marker (EST-7); and, where remote estimation ran, its record (EST-19.9).
- **DATA-2.4** A meal is recorded when estimation completes. The review's primary action updates the recorded total; `Retake` and `Delete` discard the meal (UI-5.1, UI-5.10).
- **DATA-2.5** Per-meal artefacts (mask as an indexed PNG with a palette-versioned colour table; depth maps) SHALL be written under `meals/{id}/`; a failed artefact write SHALL NOT fail the meal save.
- **DATA-2.6** Meals from the development stub SHALL carry `segmenterSource = dev_stub` (`demo_seed` for seeded demos) and SHALL be excluded from accuracy, calibration and training outputs.
- **DATA-2.7** A stored meal SHALL never be re-estimated or rewritten because the pipeline, palette or calibration changed; a field added later is absent, not defaulted, on older records.

## 3. Corrections overlay

- **DATA-3.1** Corrections to a meal's displayed amounts SHALL be append-only rows linked by meal id; each further adjustment appends a row. Each row SHALL name its author: the user, or a remote model by exact model id (EST-19.4).
- **DATA-3.2** A row SHALL carry the corrected total, per-class corrected values, a predicted → corrected class map, and a machine-written note of the amounts as gram tokens. Free text belongs only in field notes (TRN-9).
- **DATA-3.3** Every surface that shows a meal's carbohydrate — Records, Graph, meal detail, dose calculation — SHALL use the corrected total where one exists and name relabelled foods by their corrected class. A `corrected` marker shows where the user made a correction; the model tag shows where a remote model did (UI-14.8).
- **DATA-3.4** Corrections SHALL cascade-delete with their meal; they SHALL NOT change any model, density or β automatically.
- **DATA-3.5** Before any fat strategy changes a dose (DATA-15.4), corrections SHALL also carry corrected fat and protein.

## 4. Correction corpus

The product's most valuable long-term asset: every prediction with what the user said it should have been.

- **DATA-4.1** One record SHALL exist per detected food per capture, keyed `(meal_id, predicted_class)`, with an immutable predicted side (class, pre-β volume, β, density, carbohydrate coefficient, mass, carbohydrate), an immutable remote side where remote estimation answered (exact model id, model tag, template version, the model's name, grams and carbohydrate, applied or not), and a corrected side updated in place.
- **DATA-4.2** A record SHALL be written at the moment of change (upsert), so termination before the primary action loses nothing.
- **DATA-4.3** A record SHALL distinguish: unchanged; affordance opened and dismissed; relabelled (shortlist position or "not in shortlist", and `shortlist_source`); rejected; amount corrected (corrected-to-predicted mass ratio); added food (`added_<n>`); not in database (with search text); capture abandoned; set by a remote model and kept, adjusted or reverted by the user; and `was_reverted` (set by any reversal, never cleared).
- **DATA-4.4** Each record SHALL carry the build stamp, segmenter source, palette version, class index, and the densities and coefficients themselves, so it reads as a training example without the app or the mask.
- **DATA-4.5** Correction records SHALL NOT be discarded by age, count, meal deletion, retake, `Delete All Records`, the debug data reset or any artefact sweep.
- **DATA-4.6** The corpus SHALL be browsable and exportable on-device without network (JSONL) and SHALL contain no imagery. A failed write SHALL NOT affect the meal.

## 5. Manual intake and presets

- **DATA-5.1** A manual entry and a quick-add tap SHALL each write one `intake` event (whole grams 1–999, timestamp defaulting to now and back-datable), distinguishable from photo meals and counted in the same totals and Graph series.
- **DATA-5.2** Protein, fat and fibre SHALL be optional; empty is stored as absent.
- **DATA-5.3** Quick-add presets SHALL be one flat, user-editable collection (`quick_presets`): name, fixed carbohydrate, optional macros, no food-database lookup. First use seeds `A pint` 17 g, `Bagel` 45 g, `Chips` 40 g.
- **DATA-5.4** A preset made from a meal SHALL carry only the meal's displayed corrected total and a nullable `source_meal_id`, written once and never dereferenced; later changes to the meal do not change the preset. Replaying it writes an ordinary `intake`.
- **DATA-5.5** Manual and quick-add entries SHALL be editable (value, macros, timestamp) and deletable, keeping their event id on edit.

## 6. Activity events

- **DATA-6.1** An `activity` event SHALL carry id, timestamp, a stable kind key (never the display label), optional duration in minutes (absent, never zero), optional note, and provenance `manual` or `healthkit`.
- **DATA-6.2** Kinds SHALL include `swim`, `waterpolo`, `cycle`, `run`, `walk`, `gym`, `other`, each with a fixed character `aerobic`, `anaerobic` or `mixed`; the set is extensible without migration. No intensity, effort or calorie figure is collected.
- **DATA-6.3** Imported workouts (INT-3) SHALL use the source's stable UUID as the event id and skip ids already stored. A manual and an imported copy of the same session are separate records; nothing that consumes activity SHALL count them twice (DATA-12.5).
- **DATA-6.4** The store SHALL answer "activity within a lookback before instant t" (default 36 h).

## 7. Insulin events

- **DATA-7.1** An `insulin` event SHALL follow medreg's insulin-event convention (`~/repos/medreg/docs/insulin-event-convention.md`): `value` = actual units (non-negative), timestamp = administration time, `metadata` with `kind` (`bolus` | `basal`), `insulin_type` (free text), `schema_version` 1, and `note` absent when not given.
- **DATA-7.2** `insulin_type` SHALL come from Settings per-kind defaults (bolus `Fiasp`, basal `Lantus`), never asked at entry.
- **DATA-7.3** The store SHALL reject a dose below 0 U or above 60 U.
- **DATA-7.4** Links from an insulin event to a scheduled-dose occurrence SHALL live in Medata-owned side records keyed by the event id.
- **DATA-7.5** WHEN a bolus seeded by a meal or intake suggestion is saved, the event SHALL carry the calculation snapshot under `metadata.calculation`: its own schema version, `calculatorVersion`, source event id, both clocks (DATA-12.8), band and ratio, measured glucose with time and provenance, target and sensitivity, activity coefficients and event ids, unoffset IOB, every applied term, missing inputs, assumptions, and suggested units. Editing the units SHALL keep the suggestion. Basal entries carry no snapshot; an insulin event without one has the shape of DATA-7.1.

## 8. Glucose readings

- **DATA-8.1** Each reading SHALL be one `bsl` event (value mmol/L to one decimal) whose metadata records source id, native instant before snapping, native sample identity where one exists, provenance (`sensor` | `blood`) and recording route.
- **DATA-8.2** Sensor readings SHALL be snapped to the nearest 5-minute wall-clock mark; a sensor reading SHALL be treated as present when any source already stored a sensor reading at that mark (keep first). The same physical reading from two sources SHALL be stored once.
- **DATA-8.3** Blood readings SHALL be stored at their exact instant, off the grid. Meter readings deduplicate on (source id, native sample id); hand entries never deduplicate. Range for hand entry 1.0–30.0 mmol/L.
- **DATA-8.4** WHEN a kept reading and a new value at the same mark differ by more than 0.3 mmol/L, the discrepancy SHALL be counted (shown in Settings) and the stored value left unchanged.
- **DATA-8.5** A value in mg/dL SHALL be divided by 18.0182 and rounded to one decimal **once**, before deduplication.
- **DATA-8.6** Each delivery batch SHALL commit in one transaction and notify only if it wrote rows. Ingestion SHALL never modify, reorder or delete existing events; upstream deletion or revoked sharing stops ingestion but deletes nothing.
- **DATA-8.7** WHEN a blood reading is recorded and a sensor reading exists within the preceding 15 minutes, the blood event SHALL record that sensor value, its instant and the signed difference. Nothing consumes this yet.
- **DATA-8.8** Glucose readings are never interpreted: no alerts, alarms, high/low warnings or sensor correction.

## 9. Current glucose, trend and display snapshot

- **DATA-9.1** One pure shared derivation SHALL produce the reported current reading for every surface: the latest blood reading within the **hold window** of now (default 15 min, adjustable in Settings), else the latest reading of any provenance. A reading back-dated beyond the hold window is never reported as current. All surfaces SHALL agree at the same moment and name the provenance.
- **DATA-9.2** Age SHALL be measured from the reading's own instant; a future-dated reading counts as zero age.
- **DATA-9.3** The trend SHALL be the least-squares slope (mmol/L per min) over readings of a **single provenance** in `[now − 30 min, now]` — sensor when qualifying, else blood, never mixed — reported only with ≥ 2 readings spanning ≥ 10 minutes. It maps to seven states by |slope|: < 0.056 steady; 0.056–0.111 slow; 0.111–0.166 medium; ≥ 0.166 fast (thresholds open, DATA-O1).
- **DATA-9.4** Target band: low < 3.9, in range 3.9–10.0 inclusive, high > 10.0 mmol/L.
- **DATA-9.5** WHEN a blood reading is deleted, every current-value surface SHALL report what it would have had that reading never existed, without waiting for new data.
- **DATA-9.6** The app SHALL publish a versioned display snapshot for the widgets — reading value and instant, provenance, trend, band status, absolute `holdsUntil`, and the sensor readings of the last 3 hours for the chart widget (UI-11.2) — recomputed on every `bsl` change, written atomically.
- **DATA-9.7** The snapshot SHALL be monotonic in reading instant for every writer: a candidate not newer than the stored reading is dropped, except that a never-recorded state is always written, a sensor candidate during an active blood hold contributes only its trend, and a write following a deletion may roll back over exactly the reading it removed. The guard lives in the snapshot store.
- **DATA-9.8** A missing, undecodable or unknown-version snapshot SHALL read as never-recorded. The database remains the source of record; a widget-side fetch changes only the snapshot.

## 10. Deletion

- **DATA-10.1** Every record type SHALL be individually deletable. A glucose reading deleted inside the live polling window may be re-ingested by the next poll; this is accepted (so may an imported workout inside the import window).
- **DATA-10.2** Bulk deletion (selection, date range, all) SHALL run in one transaction with chunked `IN` lists below SQLite's bound-variable limit, and notify once.
- **DATA-10.3** Deleting a meal SHALL cascade to its event row, side tables, corrections and artefact directory (best-effort, after commit), and SHALL NOT touch the correction corpus or the user's photo.
- **DATA-10.4** Deleting an insulin event SHALL remove only its own linkage records.

## 11. Export

- **DATA-11.1** The whole dataset SHALL export as one archive (the SQLite file plus artefacts, including calculation snapshots) through the share sheet, readable by medreg without an adapter (DATA-16.4). Privacy limits are PLT-2.6.

## 12. Dose calculation

The suggestion is a transparent rule applied to the user's own configured parameters and recorded context. It never doses or records automatically and carries no advice or confidence range.

- **DATA-12.1** The calculation SHALL be a pure function of stated inputs (carbohydrate, ratio, glucose, target, sensitivity, activity, insulin history, both clocks, time zone) with no network call, no model, and no dependency on or from estimation. The calculator module has no dependencies, and persistence does not depend on it.
- **DATA-12.2** Terms, in order: **meal coverage** = carbohydrate g ÷ band ratio; less the **activity reduction** (DATA-12.5) applied to meal coverage; plus the **glucose correction** = (measured − target) ÷ sensitivity, which may be negative; the subtotal **floored at zero**; less **unoffset IOB** capped at that subtotal; **rounded once**, half away from zero, to whole units (3.5 → 4, 0.6 → 1).
- **DATA-12.3** Ratio: one per band, stored and labelled only as g/U (the reciprocal is display-only), accepted 1–60 g/U. Seeds overnight 10, breakfast 5, lunch 10, dinner 10 g/U; whether a seed or a configured value was used SHALL be visible. Settings records the ratios' provenance (hand-chosen, or transcribed from a medreg fit with a reference).
- **DATA-12.4** The band SHALL come from the local wall-clock hour of the subject's own timestamp, using the device time zone, with medreg's four boundaries; bands are not configurable.
- **DATA-12.5** Activity: each kind MAY have a user-chosen reduction fraction of meal coverage (default 0; no generic response is inferred). The greatest applicable reduction among activities in the lookback (default 36 h) SHALL apply **once**; the events behind it SHALL be listed in the working.
- **DATA-12.6** Glucose correction: target and sensitivity (mmol/L per U) are user-configured with **no seed**. The glucose used is the reported reading of DATA-9.1 at the reference instant, ≤ 30 minutes old (future-dated up to 150 s tolerated for grid snapping), labelled with its time and provenance.
- **DATA-12.7** IOB SHALL be the sum over prior **bolus** doses of units × fraction remaining on medreg's curve (peak 75 min, duration 360 min); basal is excluded. A bolus within ±45 minutes of any recorded meal or intake is offset by that food; only the rest form **unoffset IOB**. The query after saving a food entry SHALL exclude that entry, so it cannot offset its own pre-bolus. IOB SHALL agree with medreg within 0.01 U on shared fixtures (0, 30, 75, 180, 360 min). An insulin event whose kind cannot be classified is a development assertion.
- **DATA-12.8** Clocks: the ratio follows the meal's timestamp; glucose, activity and IOB follow the **reference instant** — the dosing moment in live review and manual entry, the subject's instant when recomputing history.
- **DATA-12.9** Usual-meal assumption: disabled until the user configures a time window and grams. It SHALL supply a labelled assumption only when that window is past, outside the current meal's association window, has no recorded meal or intake, and has a matching prior bolus; it MAY then explain that bolus by the food-offset rule. It SHALL never explain away a bolus inside the current meal's pre-bolus window, SHALL create no event, and SHALL add no meal dose.
- **DATA-12.10** A missing input (no target, sensitivity, reading or coefficient) SHALL omit its term, name it in the working, and leave meal coverage available. Nothing is fabricated.
- **DATA-12.11** With no carbohydrate total there SHALL be no suggestion. A result of 0 U SHALL be presented with its working. The same inputs SHALL always give the same number. A degraded estimate (EST-12.8) SHALL present and seed its dose like any other, with `degraded` named in the working and in the seed's source line (PRD-7.6).
- **DATA-12.12** The working SHALL list each term on its own line, the unrounded result to at least one decimal, and the rounding step, summing exactly (`12.0 − 1.4 = 10.6 → 11 U`). It states arithmetic only. Presentation is UI-10.
- **DATA-12.13** Every surface SHALL recompute from recorded events and the settings in force at read time; a history readout is a present-tense statement of the rule. The calculation as it was made survives only in the snapshot of the bolus actually saved (DATA-7.5). A readout computed for an earlier carbohydrate total SHALL NOT be adopted after the total changes.
- **DATA-12.14** Producing a suggestion SHALL write nothing. IOB and correction SHALL drive no alert, gate or refusal. A rule change SHALL bump `calculatorVersion`.

## 13. Dose sheet seeds

- **DATA-13.1** The dose sheet's opening value SHALL be, in order: (1) a suggestion ≥ 1 U armed by a just-recorded meal or intake (45-minute lifetime); (2) a scheduled dose's nominal amount when opened by `Adjust`; (3) the last saved value **for that kind**, surviving termination; (4) 10 U.
- **DATA-13.2** The source SHALL always be named beneath the value (`from 60 g at 5 g/U`, `scheduled basal`, `last bolus`, or the plain unit label for the default) and replaced by the plain label on first edit.
- **DATA-13.3** Recording a zero-dose meal SHALL clear an older pending seed; a failed save arms nothing; a basal entry never inherits a meal seed. A value above the entry maximum seeds the maximum while the working states the exact value. The saved amount is exactly what was entered.

## 14. Scheduled doses

- **DATA-14.1** The user MAY define scheduled doses (local time of day, nominal units, kind, enabled), each editable and deletable; first use seeds 15 U basal at 07:30 and at 19:30. Editing a schedule SHALL NOT alter recorded doses.
- **DATA-14.2** A scheduled dose becomes due each enabled day and stays outstanding until logged or closed; at most one occurrence per schedule is outstanding — a new due instance closes the previous as missed; removing a schedule closes its outstanding occurrence as skipped.
- **DATA-14.3** Each occurrence SHALL be stored with outcome (outstanding, logged, missed, skipped), scheduled time, nominal-or-adjusted flag and the discharging insulin event id. Missed or skipped writes no insulin event.
- **DATA-14.4** `Log` SHALL record the nominal dose as an ordinary insulin event at the moment of logging, idempotently per occurrence (a stale follow-up's `Log` writes nothing). Delivery and actions are INT-9 and UI-2.2.
- **DATA-14.5** There SHALL be no per-occurrence skip, no question about why a dose was missed, and no adherence figures, streaks or scores.

## 15. Evidence programmes

These need months of recorded data, not code. None of them changes a number until its gate passes.

- **DATA-15.1** No suggestion SHALL be scored or graded in the app. Before outcome scoring is specified, a retrospective SHALL run off-device over the export: meal confidence distribution; FPU distribution; share of meals pairable with a bolus within 45 min; glucose coverage over 6 h after each; rate of further boluses; share of windows surviving confounding filters (stacking, a bolus shared by two carbohydrate events, intervening carbohydrate). IF too few unconfounded windows survive, THEN scoring SHALL NOT be built, and the filters SHALL NOT be loosened.
- **DATA-15.2** Fat and protein grams SHALL be readable from each meal's record; FPU = (fat × 9 + protein × 4) / 100 is computed at read; intakes without macros read as absent. A corrected meal's fat and protein are marked stale.
- **DATA-15.3** Candidate fat strategies (proportional uplift; immediate-plus-delayed split; protein-only delayed; FPU extended over a duration) SHALL be distinct, identified iterations tried one at a time; an adopted one ships disabled, refuses stale figures, and uses a disjunctive threshold (high FPU **or** high protein) from this user's distribution. A delayed dose records its actual elapsed time and reuses the reminder machinery.
- **DATA-15.4** No fat strategy SHALL change a number until corrections carry fat and protein (DATA-3.5), the data show a delayed rise for this user, and the fat estimate has been checked against a weighed meal.
- **DATA-15.5** Direction of activity, stated once: *activity reduces insulin requirement; more cardiovascular work reduces it further; the effect decays over roughly a day.* Fitted activity coefficients come only from medreg (DATA-16).

## 16. medreg boundary

Dosing parameters are regression outputs; the regression lives in `~/repos/medreg`.

- **DATA-16.1** Fitting, sensitivity estimation and any regression over the event log SHALL happen only in medreg, off-device, from the export. The app SHALL behave identically whether or not medreg has run, and SHALL NOT modify medreg.
- **DATA-16.2** Parameters SHALL reach the app only by the user entering them in Settings.
- **DATA-16.3** Units, ratio direction, band hours and the IOB curve SHALL match medreg so values transcribe without conversion.
- **DATA-16.4** The export SHALL load in medreg with no adapter, verified whenever an event shape changes (`medreg.ingest.load_events`).
- **DATA-16.5** Every analysis SHALL take the ratio table and calculation snapshots as declared inputs, keep assumed facts distinguishable from measured ones, and apply any parameter change only through an explicit user action.

## Decisions

| Date | Decision |
|---|---|
| 2026-12-03 | A remote estimate is applied as a correction authored by that model. The meal's `value` stays the on-device total, so the baseline is always recoverable. |
| 2026-12-03 user | A hand-logged workout and its Apple Health import stay separate records, never counted twice; no merge rule is built. |
| 2026-12-03 user | A degraded estimate gives a dose like any other, labelled degraded: provenance is shown, results are not hidden. |

## Open

| ID | Item | Closes when |
|---|---|---|
| DATA-O1 | Trend thresholds were derived for 15 minutes; re-derive for the 30-minute window and observed cadence | Thresholds derived from recorded data |
| DATA-O2 | medreg's loader with the nested `metadata.calculation` key | Export round-trip through `medreg.ingest.load_events` passes |
| DATA-O3 | Device pass: photo → working → Record → Dose → save → inspect stored snapshot; reminder repeats, `Log` from lock screen, stale follow-up writes nothing | Seen on the reference device |
| DATA-O7 | Glucose-versus-meal correlation views | Own specification respecting DATA-15.1 |
| DATA-O8 | Device checks: a correction survives force-quit before Record; deleting the meal leaves its corpus row; the corrections export works offline; release rows carry the real segmenter source | Seen on the reference device |

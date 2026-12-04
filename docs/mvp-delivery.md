# MVP delivery pathway

The executable code is the source of truth. This file is the handoff: update it
when a step ships or evidence changes the next step. The target is one technical
user taking a food photo, receiving a local volume/carbohydrate estimate, recording
it, and getting an inspectable insulin estimate using glucose, activity and history.

For Saturday's everyday-use feedback, use
[the field-note handoff](handoffs/2026-10-10-field-notes.md). The
[2026-10-09 MVP handoff](handoffs/2026-10-09-mvp-device-session.md) retains the
device acceptance sequence; read the new deployment's model stamp rather
than its historical R16 label.

## Current executable path

- `make dev` builds and installs Release with the bundled model (local package
  R19, `ace00f0017db`, verified 2026-10-10), Single-view
  LiDAR capture on the paired iPhone 16 Pro. Review appears before PhotoKit finishes.
- `PipelineEstimator` → support plane → height field/volume → food database →
  `MealRecord` → `MealReviewView` is the local measurement path.
- CGM/Apple Health/manual readings enter `events` as `bsl`; manual and connected
  Apple Health workouts enter `activity`. Dose entry records actual insulin.
- `DoseComputation` now joins those records to the pure `Dosing` calculator:
  meal coverage, configured activity reduction, configured glucose correction,
  zero floor and unoffset insulin on board. Each term is inspectable in Working.
- Training runs are owned by the user's external terminal. Keep the bundled
  model usable while the queue refines candidates; don't restart a second trainer.

## Execute in this order

The local quantity chain to inspect is `volume cm³ × food density g/cm³ = mass g`,
then `mass g × carbs per 100 g / 100 = carbs g`. The stored volume includes its
class calibration; pre-calibration volumes are retained for relabelling. Correct
food identity/density and measured geometry separately when a plate estimate is
wrong. The dose calculation then uses that corrected carbohydrate total.

1. **Contextual dose, working and durable inputs** — implemented and desk-verified.
   Set glucose target/sensitivity and chosen activity reductions in Insulin settings.
   Enable usual-breakfast assumptions only with a chosen time and carbohydrate
   amount. Calculation inputs are preserved beside actual boluses so future
   fitting can distinguish observed and assumed facts. Deployment needs the phone
   unlocked. The last recorded attempt (2026-10-06) installed the build but
   SpringBoard denied launch while the phone was locked; check the phone state
   before retrying.
   Task state: `rune list specs/data/contextual-dosing/tasks.md`.
2. **One live meal** — install with `make dev`; use `1-VIEW · LiDAR`; capture a
   familiar plate. Correct its identity/portion if necessary. Tap the dose to see
   each term, Record, then Home → Dose → save the actual units. Check Records and
   Graph for the meal, bolus, glucose and activity. Record what fails here before
   expanding the implementation.
3. **Automatic activity** — implemented. Connect Apple Health workouts in Insulin
   settings, allow the workout read access, and check a real workout in Records.
   Foreground imports use stable IDs and provenance; manual activity stays usable.
   Coefficients are chosen percentages, awaiting personal refinement from outcomes.
4. **Volume improvement from weighed plates** — add weighed mass in review, then
   `make field-pull` and `make field-score`. Diagnose segmentation, support plane,
   volume and food-density errors separately. Select one change from that evidence;
   preserve capture/model lineage. Web nutrition lookup can qualify food identity
   and grams per 100 g, but measured local volume remains the geometry input.
5. **Personal refinement** — export recorded glucose, meals, actual insulin,
   activities and calculation snapshots. Fit ratios/sensitivity/activity in medreg,
   showing how assumptions affect the result; import chosen parameters into
   Settings. Never silently turn an assumed meal or dose into a measured event.

## Continue without a paid coding session

```sh
git status --short
rune list specs/data/contextual-dosing/tasks.md
run_silent make test
run_silent make app CONFIG=Release SEGMENTER=model
run_silent make dev
# After a weighed capture:
make field-pull
make field-score
```

The first three commands work without a phone. `make dev` needs the paired phone
unlocked for device development services and installation. Use Settings → Insulin for personal calculation parameters,
Settings → Glucose for data sources, and Home → Activity for the current workout.
Source navigation and known traps are in `docs/agent-notes/dosing-calculator.md`,
`ui-capture-flow.md`, `support-plane-fit.md` and `segmenter-run-queue.md`.

Settings → Export produces a ZIP containing `meals.sqlite`. After extracting it,
this exports the actual boluses and the terms that produced their suggestions:

```sh
sqlite3 -header -csv meals.sqlite \
  "SELECT timestamp, value AS actual_units,
   json_extract(metadata, '$.calculation.sourceEventID') AS meal_id,
   json_extract(metadata, '$.calculation.carbsG') AS carbs_g,
   json_extract(metadata, '$.calculation.suggestedUnits') AS suggested_units,
   json_extract(metadata, '$.calculation.glucoseMmolL') AS glucose_mmol_l,
   json_extract(metadata, '$.calculation.correctionUnits') AS correction_units,
   json_extract(metadata, '$.calculation.activityReductionUnits') AS activity_reduction,
   json_extract(metadata, '$.calculation.unoffsetIOBUnits') AS unoffset_iob
   FROM events WHERE event_type = 'insulin' AND json_valid(metadata)
   AND json_type(metadata, '$.calculation') = 'object';" > dose-decisions.csv
```

The original nested JSON also preserves assumptions, event IDs and both clocks.
History's pill recomputes with current settings; use the saved snapshot to review
the original calculation. Activity fitting and online nutrition lookup remain
future steps; current dosing uses chosen parameters and recorded context locally.

## Latest verification

- 2026-10-08: `make test` passed: XCTest 730 executed, 3 skipped, 0 failures;
  Swift Testing 612 tests, 0 failed bundles. Eight new contextual tests cover
  signs, rounding, age, live versus meal clocks, and assumptions; the persistence
  test verifies suggested units and actual units stay distinct in the stored JSON.
- `make app CONFIG=Release SEGMENTER=model` and `make spell` passed on 2026-10-08.
- The last recorded `make dev` attempt installed Release with R16 on 2026-10-06,
  but SpringBoard denied launch while the phone was locked. The current device
  state has not been checked; match the new deploy stamp before accepting a pass.
- R19 training and validation on the 2,506-image v3 anchor completed on
  2026-10-07. Local package metadata now names R19 (`ace00f0017db`); the latest
  pulled field notes also report `coreml_ace00f0017db`. Saturday preparation
  did not install a build or close any device acceptance task.

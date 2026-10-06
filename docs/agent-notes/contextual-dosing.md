# Contextual dosing

`Dosing` remains a Foundation-only calculator; `DoseComputation` reads the
existing event store and Settings. The local photo → volume → mass → carbs path
does not wait for these history queries or call a remote dosing model.

## Calculation and clocks

- Meal coverage = carbs / the meal's local time-band ratio in g/U.
- Activity subtracts the greatest configured per-kind meal reduction once across
  the configured lookback (default 36 h). Coefficients default to zero; no generic
  exercise response is inferred. Glucose correction is a separate term.
- Glucose correction = (measured mmol/L − chosen target) / chosen mmol/L per U.
  No target or sensitivity is seeded. Reads up to 30 minutes old contribute;
  the 150-second future tolerance accounts for CGM grid snapping. Missing inputs
  are named in the working and leave meal coverage available.
- Floor the subtotal at zero, subtract the existing unoffset IOB capped at that
  subtotal, and round once in whole units. The floor is an explicit working term.
- Live review/manual entry supplies `referenceInstant: Date()` so glucose,
  activity and IOB reflect the dosing moment. The ratio still follows the meal
  timestamp. Historical recomputation defaults to the subject's instant.
- The existing ±45-minute food-offset rule remains: this is *unoffset* IOB,
  not total physiological IOB. Changing that rule is a separate calculation
  change, identifiable by the saved `calculatorVersion`.

## Assumptions and actual records

Usual breakfast is disabled until configured. It supplies an assumption only
after its window, with no recorded food nearby and a matching prior bolus. A
bolus inside the current meal's pre-bolus window is never explained away by the
assumption. No fake meal or insulin event is written; the assumed grams do not
add a second meal dose. This currently explains food-offset membership, not a
carbs-on-board absorption model.

`DoseReadout.seed` carries `DoseCalculationSnapshot` into `InsulinDoseModel`.
Saving an actual bolus puts it under `events.metadata.calculation`, alongside
`events.value` (actual units). The snapshot preserves the meal ID, both clocks,
ratio, measured glucose/time/provenance, coefficients, activity IDs, IOB and all
applied terms, missing inputs, assumptions and suggested units. It is versioned
data without a new table or a Dosing → Persistence dependency. Editing the units
preserves the original suggestion for later comparison. Basal entries inherit
neither a meal seed nor its snapshot. Recording a zero-dose meal clears an older
pending seed. Existing insulin rows retain their metadata shape when no snapshot
exists; the nested snapshot has its own schema version.

Manual intake keeps its saved event ID, and quick-add returns the committed entry
to its view. The post-save dose query excludes that exact food row, preventing it
from offsetting its own pre-bolus; the snapshot also links to the real intake ID.
A failed quick-add does not arm a suggestion for food that was never recorded.

Review/detail/manual readouts refresh on `eventsDidChange`. A changing carb
total cannot adopt a readout from an earlier asynchronous query. History's dose
pill still recomputes using current settings; the original calculation is kept
in the actual bolus metadata for export/review.

## Activity import

`HealthActivityImporter` is owned by AppRoot and injected outside presentations,
like `DoseSeedHolder`. Settings → Insulin connects workout read access explicitly;
enabled imports run on launch/foreground. The previous seven days of completed
workouts use HealthKit UUIDs as event IDs; existing IDs are skipped before save.
Duration is minutes, provenance is `healthkit`, and the source app is in the note.
No background delivery promise is made. Disconnect keeps recorded workouts and
stops further imports. A user-deleted imported workout can return on the next
query while still inside that seven-day window, like reimported glucose.

Supported mapping: swimming/cycling/running/walking/strength → existing kinds;
other workout types → Other. A manually logged copy and a Health copy are separate
records; dose reductions never compound by their count. Read authorisation is
opaque: zero available workouts may mean there are none or access was declined.

## Next work

`docs/mvp-delivery.md` and `specs/data/contextual-dosing/tasks.md` are the executable
handoff. The desk checks exercise contextual arithmetic and snapshot persistence;
the real photo, workout permission and saved-bolus pass require the paired phone.
Settings → Export includes the full event DB, including the new nested metadata.
History fitting and parameter selection remain in medreg; online nutrition lookup
and a fitted activity response have not been implemented by this iteration.

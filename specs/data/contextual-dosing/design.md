# Contextual dosing delivery

This is an implementation waypoint for the single-user MVP. The code and
`docs/mvp-delivery.md` determine the next action; older insulin-dosing iteration-1
restrictions on glucose/activity terms are superseded for this feature by the
user's 2026-10-06 delivery instruction.

Keep `Dosing` pure and Foundation-only. Supply an optional glucose correction
`(glucose - configured target) / configured sensitivity`, and a configured
activity fraction reducing the meal term. Apply whole-unit rounding once after
all terms and the existing unoffset IOB subtraction; floor the result at zero.
Unconfigured or unavailable inputs leave the carb calculation available and
state the missing input in the working. No personal target, sensitivity or
activity effect is fabricated.

The App queries glucose relative to the dosing moment in live review and the
subject's timestamp in historical recomputation, preserves the
fingerprick hold convention, and labels reading time/provenance. Recent activity
comes from the existing event API. A chosen per-kind reduction can apply once to
the meal term within its configured lookback; list the events behind it.
AppRoot owns an optional Apple Health workout importer that catches up on launch
and foreground after explicit connection in Insulin settings. Completed workouts
in the prior seven days carry stable UUIDs, duration and HealthKit provenance.
Import skips existing event IDs and never assigns an automatic activity coefficient.

An enabled usual-breakfast entry supplies a labelled assumption only when that
breakfast is in the past, outside the current meal's association window, and no
recorded meal/intake occupies its window. It may explain a prior breakfast bolus
using the existing food-offset rule; it creates neither a meal nor insulin event.

Saving a bolus seeded by a meal attaches a versioned calculation snapshot to the
existing insulin event metadata, retaining suggested and actual units separately.
Basal entry cannot inherit a meal suggestion. Persistence stores data only and
does not import `Dosing`. Existing rows remain readable without migration.

Verification: pure arithmetic and assumption boundaries in SwiftPM, snapshot
persistence round-trip, `make test`, and `make app CONFIG=Release`. Device acceptance
is photo → inspect working → Record → Dose → save → inspect recorded events.

References: [UCSF dose calculations](https://diabetesteachingcenter.ucsf.edu/about-diabetes/type-2-diabetes/use-insulin-type-2-diabetes/calculating-insulin-dose),
[ADA exercise variability](https://diabetes.org/health-wellness/fitness/exercise-and-type-1).

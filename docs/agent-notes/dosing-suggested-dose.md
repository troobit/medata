# Dosing: loading a suggested dose, the pill and the working sheet

How the `Suggested dose` phase of `specs/dosing/tasks.md` (tasks 8 and 9) is built, and what is not obvious from the code. Package: `Sources/Dosing/DoseContextLoader.swift`, `SuggestedDoseModel.swift`, `Sources/MedataKit/DoseSources+Glucose.swift`. App: `Medata/Shared/Components/DosePill.swift`, `Medata/Shared/EntryPrefill.swift`, `Medata/Pages/DoseWorking/`. The calculation itself is in `dosing-calculation.md`.

## The read

- `DoseContextLoader(sources:log:settings:)` is made once in `MedataApp` over the app's one `EventLog` and one `InsulinSettingsStore`. It needs the log because Records' reads are instance methods, and the store because the activity window depends on the stored lookback and the model listens to that store's `changes()`, which a second store would not share.
- `load` runs two event reads (insulin, meal and intake in one; activity in the other) and then `sources.currentGlucose`. The log's reads are half-open, so each upper bound is the window's end plus one millisecond.
- A basal dose and an insulin event with no value are dropped here. An activity with no kind is dropped. A meal or intake with a NULL `value` loads with nil grams; a value is rounded to whole grams.
- `DoseSources(glucose:)` in `MedataKit` maps `GlucoseService.current(at:in:)`; a point with no `seq` is no reading. The value is `(mmol × 10).rounded()`.
- On the seeded database (1,000,000 readings, 20,000 events) the read and the calculation take about 30 ms on the Mac. `SizeTests` traces every statement `load` runs and checks its query plan: no scan, and both event reads use `event_stream_time`. The test lives in `MedataKitTests` because `EventSeeder` does.

## SuggestedDoseModel

- It starts observing in `init`, so a view makes it in `.task`, not in its own `init` (a view's `init` runs at every parent render).
- One function, `observe()`, starts the `ValueObservation`; a changed setting and the minute tick call it again in place of reading by another path. For `.present` the observation's closure reads the clock at each fetch, so every value is the context at the moment it was read. A `generation` count drops a value from an observation that has been replaced.
- The minute tick reads again and does not only recalculate, because the reading that is current can change with no write: a `bgl` reading leaves glucose's hold window.
- Setting `subject` recalculates at once on the held context. The tests show "no read" by counting calls of the stub `currentGlucose`, which each load makes once.
- After a read that throws, `working` and `given` are nil and the observation has ended; the next setting change or tick starts it again.
- `tick()` is internal so a test can call it; the timer task sleeps to the next whole minute of the injected clock.
- The test fixture's loader captures the stub glucose, the log and the settings, never the fixture: an observation can release what its closure holds on GRDB's queue, and a fixture released there would close the database on it.

## The pill and the working sheet

- `DosePill`'s `tier` is a `Color?`: the tier's confidence token. Estimation's tier type does not exist yet, and the pill needs nothing else of it. With nil the tint is the app's white, so the label is `surfacePrimary`; the default label is white on white.
- XCUITest sees the pill as the button `DosePill` with label `6 U`, one image with the identifier `syringe` and one static text.
- `CarbohydrateAmountForm` takes the `DoseWorking` to show and a closure for the tap; the preset editor passes neither and has no pill. `CarbohydrateEntryForm` owns the model, which it gets from `EntryServices.suggestedDose` (nil in tests that do not set it), and feeds it `EntryFormModel.doseSubject()` on every change.
- A tap copies the working the pill is showing into `shownWorking` and presents `.doseWorkingSheet`, so the sheet does not change under the user when a reading arrives.
- `DoseWorkingPage` has no title: the sheet holds the lines and a Close button only (7.9). Each text has the identifier `DoseWorking.<kind>`; a `no bolus recorded` line is the button `DoseWorking.unbolused`.
- A `no bolus recorded` tap sets `EntryPrefill.insulin` and calls `router.open(.entry(.insulin))`, as the design says. On a new carbohydrate entry the form holds a typed amount whenever a pill shows, so by platform 6.10 the insulin mode opens only once the user has closed the working sheet and the form. Nothing reads `EntryPrefill` yet; the Entry page takes it in task 14.
- `Occurrence` (in `ScheduledDoses.swift`) and `InsulinPrefill` (in `InsulinSheet.swift`) exist now because `EntryPrefill` holds them; the rest of both files comes with tasks 10 and 12.

## UI tests

- `MEDATA_INSULIN_SETTINGS` (Debug only) stores `InsulinSettings` JSON before anything reads them. `DosePillTests` sets every ratio to 10.0 g/U, so a typed amount gives the same dose at any time of day.
- The `dose` debug seed is one 30 g intake an hour ago with no bolus.
- "The tap writes nothing" is checked with `PRAGMA data_version` on a read-only SQLite connection the test keeps open on the app's database file (`MEDATA_DIRECTORY` under `/tmp`): the value changes only when another connection commits a change. The UI-test bundle imports `SQLite3` for it.
- A new launch's first write (the seed) happens before the test opens its connection, so the two values compared are both after it.

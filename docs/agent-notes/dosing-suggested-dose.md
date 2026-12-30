# Dosing: reading and showing a suggested dose

The *pill* beside a carbohydrate total shows the suggested dose, follows every change while it is on screen, and opens the working on a tap. `DoseContextLoader` reads what the calculation needs in one transaction, `SuggestedDoseModel` keeps it current, and `DosePill` and `DoseWorkingPage` draw it. Package: `DoseContextLoader.swift` and `SuggestedDoseModel.swift` in `Packages/MedataKit/Sources/Dosing/`; app: `Medata/Shared/Components/DosePill.swift`, `Medata/Pages/DoseWorking/`. The rules are [dosing 6](../../specs/dosing/requirements.md#6-suggested-dose) and [7](../../specs/dosing/requirements.md#7-working).

The *subject* is the meal or intake the dose is for. The calculation itself is in [dosing-calculation.md](dosing-calculation.md).

Numbers such as 6.6 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/dosing/decision_log.md).

## The read

- `DoseContextLoader.load` returns `DoseInputs` with a nil subject. A nil subject also means a correction, so a caller that has a subject must set it before calculating.
- Its windows are built from `DoseCalculator.duration` and `beside`, so a change to the rule moves them.
- `EventLog.events` is half-open; the loader's upper bound is a millisecond past the last instant wanted.
- It must read the clock inside the observation's fetch, not once before it. A reading stored 40 s after a captured reference would be later than that reference and be left out.
- `DoseSources(glucose:)` in `MedataKit` is the only place dosing's glucose comes from. A point with no `seq` is no reading.

## SuggestedDoseModel

- Nothing is read in its initialiser: form views build and discard models at every render. The page runs `observe()` in `.task`.
- A changed setting and a new minute cancel the observation and start another. A read made beside a running observation could finish after a newer value and put an old dose back.
- The working sheet reads `model.working`, so it moves on with the pill while it is open.
- A failed read ends the observation. The next minute or setting starts another; an `.at` model has no minute, so only a setting does.
- `event=dose_read ms=` is timed from inside the fetch to the end of the calculation on the main actor, so it holds the wait between the two.
- `clock.sleeps`, `clock.pass(to:)` (`DoseSourcesStub.swift`) drive the minute in tests.

## Traps

- **A saved intake counts twice without an identity.** The observation delivers the stored intake while the sheet is closing. With a nil subject id it is another uncovered meal, and the pill shows about double the dose until the sheet has gone. `EntryFormModel.newID` is the subject's id and the stored event's. The meal review does the same with the id the meal will be stored with.
- **Closures given to the model must not capture a test.** The observation holds them and can release them on GRDB's own queue; `DosingDatabase.deinit` then closes the database from that queue and traps (`dispatch_sync called on queue already owned by current thread`).

## The pill, the working sheet and the prefill

- `CarbohydrateAmountForm` takes `suggestedDose` and `showWorking`; the preset editor passes neither.
- The sheet is attached to the form, not to the pill, so it stays open if the pill goes.
- `DoseWorkingPage` holds its own `NavigationStack` and Close. A page that shows a pill needs a `SuggestedDoseModel`, a `Bool`, `.task { await dose.observe() }` and `.pageSheet(DoseWorkingPage.sheetName, …)`.
- A neutral pill is white glass with a dark label: the app's tint is white, and a default label on it is white on white.
- On a new entry the pill shows only with an amount typed, so the form always holds work when a `no bolus recorded` line is tapped, and the insulin mode always waits for the form (Q47). It opens at once only over an unchanged edit.
- What becomes of `EntryPrefill.insulin` is in [dosing-insulin-sheet.md](dosing-insulin-sheet.md).

## UI tests

- `DosePill` has a fixed size, so whatever shares its line has to give way (6.8). `TotalBlock` does it with `ViewThatFits`: the markers beside the total, or beneath it. Without the fixed size the pill is the one element there that shrinks, and its `U` wraps and is cut off.
- `MEDATA_INSULIN_SETTINGS` is the JSON text of `dosing.settings`. `DosePillTests` sets all four ratios to 10.0 g/U, so a dose is the same at any hour. `MEDATA_SEED=dose` writes 20 g four hours ago and 60 g two hours ago, with no bolus.
- `AppDatabase.changes()` shows that nothing was written, with `PRAGMA data_version` from a second SQLite connection to the app's file; it moves on at each commit by another connection.
- Identifiers: `DosePill`, `DoseWorkingPage` (a collection view), `WorkingLine.<kind>`, `DoseWorkingClose`.

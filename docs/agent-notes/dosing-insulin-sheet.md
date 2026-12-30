# Dosing: the insulin sheet and saving a dose

The insulin form of the entry sheet: which dose it opens with and why, how a save stores the dose with its calculation, and how the sheet opens by itself after food is recorded. Package: `InsulinSheet.swift`, `InsulinDoseSaver.swift` in `Packages/MedataKit/Sources/Dosing/`. App: `Medata/Pages/Entry/InsulinFormModel.swift`, `InsulinEntryForm` in `EntryForm.swift`, `Medata/App/RootTabs.swift`, `Medata/Shared/Components/ScheduleQuestion.swift`. The rules are [dosing 8](../../specs/dosing/requirements.md#8-insulin-sheet-opening-value) and [9](../../specs/dosing/requirements.md#9-calculation-snapshot).

The *prefill* is what a page hands the sheet as it opens it: a meal or intake to dose for, or a scheduled dose. The form itself is in [records-entry.md](records-entry.md).

Numbers such as 8.3 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/dosing/decision_log.md).

## What the form opens with

- `loadInsulinSheetContext` reads every source once; `InsulinSheetContext.opening(for:markers:zone:)` is the table of section 8 and is pure.
- `context.carbohydrate` is nil where 8.3 does not hold, a dose under 1 U included. The correction's pill shows only while it is nil.
- `lastUnits` goes by the dose's time, not by when it was entered.
- Uncovered food alone can make the correction 1 U or more with no reading. Its line is then `correction` (Q50).
- `InsulinFormModel.chosen` passes `[]` for the markers, so the source line of a corrected meal does not say `corrected`, or name a remote model, as row 3 of section 8 asks.

## The form

- `InsulinFormModel` wraps `EntryFormModel<InsulinFields>`. `fill()` runs in `.task`, since nothing may read the database in a model's initialiser. A key typed before it returns is kept. For a dictated dose it does nothing: the form holds what was said, the source line is `U` and no calculation is stored.
- "Changed by the user" is `fields.units != InsulinFields.units(opening?.units)`. `NumberEntry` compares unequal to its prefilled state even when the same digits are typed back, so a retyped value reads `U`.
- `opening` is kept after the value is typed over, and `save` passes it on: 6 U offered and 5 U taken is stored with the calculation for 6 (9.1). The saver drops it for a basal dose.
- The pill's dose is live (`SuggestedDoseModel`); the opening value is the one read as the sheet opened. The two can differ after a minute or a new reading.
- With a source line the row has no unit of its own, because the line reads `U` once the value is changed.

## Saving

- `InsulinDoseSaver` takes only the `ScheduledDoseStore` and uses its database, event log, settings, clock and `afterChange`. `UserDefaults` is written and `afterChange` called after the commit. `write` is the same save and also returns the stored event, by which voice names the dose it can undo.
- No snapshot is stored where a record it names has been deleted since the sheet opened: the foreign keys would refuse it, and the dose must still be saved.
- An edit goes through `EntryFormModel.save()` and touches nothing of dosing's.

## Opening by itself, and the prefill

- `EntryServices.offerBolus` runs after a new intake is stored and its form holds no work. It calls `router.open(.entry(.insulin))`; the router closes the form first and opens the insulin mode in its place.
- `RootTabs` takes `EntryPrefill`, not the page: the page is remade when the mode changes, and `.id(prefillsTaken)` starts it again when a prefill arrives over an insulin form already showing.
- `EntryConfiguration(mode:carrying:)` gives a page only what is for its mode, so the mode menu cannot carry a meal's time into another form.
- A prefill set over an insulin form with typed input waits. The router sees a link to the mode already showing and keeps nothing pending, so `entryDidDismiss` opens the insulin mode again itself.
- `dropReplacedPrefill` clears what a waiting open carried when a later link replaces it. Without it the next insulin sheet opens at the time of a meal nobody chose.
- `prefillForShownForm` requires the insulin form to be the top surface. Replacing the page while its working sheet is still over it removes the view that calls that sheet's `didDismiss`, and the router then waits for good.

## The question

- `ScheduleQuestion` is held in `RootTabs` and its alert shows while `router.surfaces` is empty. An alert asked for while the sheet is still closing is dropped by SwiftUI.

## Debug launch environment

- `MEDATA_NOW=2026-08-25T17:30`: the app's clock starts there, local time, and runs on. The entry form's date picker is still limited by the real clock.
- `MEDATA_SCHEDULES`: the JSON of `dosing.schedules`, e.g. `[{"id":"<uuid>","minuteOfDay":1170,"units":15,"kind":"basal","isOn":true}]`. With no `effectiveFrom` (milliseconds) the dose has been on from always, so yesterday's is outstanding and a dose saved early logs that one with no question.
- `MEDATA_ADJUST`: opens the insulin sheet at launch as `Adjust` does, for the scheduled dose that is due, with no notification to tap.
- `MEDATA_SEED=insulin`: a 7 U bolus 8 hours ago, a 20 U basal dose 22 hours ago and a `bgl` of 12.4 five minutes ago.
- A target or sensitivity outside its range in `MEDATA_INSULIN_SETTINGS` is read as not set, and the correction then has no pill.

## Tests

- `InsulinSheetTests` (UI) shares `AppDatabase` with `DosePillTests`: a second connection that counts rows and reads `PRAGMA data_version`. The line beneath the value is `staticTexts["EntrySource"]`.
- To backdate an entry in a UI test, call `app.turnEntryTime(showing:through:)` (`Destinations.swift`) with each hour on the way: `["16", "15"]`, not `["15"]`. `adjust(toPickerWheelValue:)` from 17 straight to 15 sends two changes, 16:30 and 15:30, 2 to 10 ms apart. SwiftUI's `DatePicker` writes the bound value back after the first, so the second change reads that value again: the wheel rests on 15 and the form holds 16:30.
- A touch does not do this. A slow drag over several hours, a fast flick and a single step each send one change, for the hour the wheel comes to rest on, so what the user picks is what is stored.
- `EntryFixture` has a clock the store's `@Sendable` closures can read, held in a `Mutex`.

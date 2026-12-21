# Dosing: the insulin sheet's opening value, the dose saver and the Entry page wiring

How the `Insulin sheet` phase of `specs/dosing/tasks.md` (tasks 12 to 14) is built, and what is not obvious from the code. Package: `Sources/Dosing/InsulinSheet.swift`, `InsulinDoseSaver.swift`, `ScheduledDoseStore.confirm` in `ScheduledDoses.swift`. App: `Medata/Pages/Entry/InsulinSheetModel.swift`, `InsulinEntryForm` in `EntryForm.swift`, `Medata/Shared/Components/ScheduleQuestion.swift`, `RootTabs`, `MedataApp.entryServices`.

## The opening value

- `loadInsulinSheetContext(_:loader:prefill:schedules:now:)` takes the stored scheduled doses as a parameter, because `Adjust` needs the schedule's kind and units and the function reads only the database. An `adjust` whose schedule is gone is dropped: the sheet opens as a plain new dose.
- It makes one `loader.load` at `now`, used for the correction, the carbohydrate source and nothing else, and a second at the subject's own time for a `no bolus recorded` line. The subject's time and offset are the stored event's; the time in `InsulinPrefill.unbolused` is only what the form shows.
- "The stored meal or intake with the latest time" is the latest of all, one timed after `now` included. Such a one is not within the last 45 minutes, so the carbohydrate source then does not apply. "No bolus timed after it" is strictly after; a bolus at the same millisecond does not end the source. Basal doses are ignored.
- The latest meal or intake is the only one judged. Where it is too small to suggest a unit on its own, its working still counts the earlier ones as carbohydrate not yet covered, so it can apply.
- `correction` is always held, at 0 U too; the pill needs it. Its source line is `correction from 12.4`, or `correction` alone where the working used no reading (carbohydrate not yet covered can suggest a unit with no reading).
- The ratio in `from 60 g at 5 g/U` drops a zero tenth (`5`, `7.5`). The time in `for 60 g at 13:05` is the subject's instant at `now`'s offset, the device's.
- `lastUnits` is read with SQL in `Dosing`: the latest `insulin` event of each kind with a value, at any time.
- The cap at 60 is `HandEntry.units.upperBound`; `Opening.working` keeps the uncapped `suggested`.
- `DoseContextLoader.log` is internal so the sheet and `shouldOfferBolus` read events through the app's one log.

## The saver

- `InsulinDoseSaver(schedules:)` takes only the store and uses its `storage`, `log`, `settings`, `now`, `zone` and `afterChange`, which are internal for that. That is what makes the after-change closure the same one.
- The clock is read once, before the transaction; `HandEntry.insulin` refuses a time after it.
- The snapshot's names are the subject, the reduction's activities, the boluses behind insulin remaining and the stored items behind carbohydrate not yet covered. The existence of all of them, and of the reading, is checked before the insert, since the foreign keys would otherwise fail the whole save. `reading_seq` is `working.correction.reading?.seq`: nil where no reading met the 30-minute rule.
- `adjust` logs its occurrence whatever kind the dose has. Where it is no longer outstanding the matcher runs as for any dose.
- A `.log` or `.ask` whose occurrence already has a link row is `.saved`: the matcher reads no link rows.
- `loggedThrough` is written after the commit with `try?`, as in `ScheduledDoseStore.log`.
- `confirm` checks only that the dose exists and has no link. It does not check whether the occurrence has been logged since by another dose.
- With a schedule switched on before yesterday's due time and never logged, yesterday's occurrence is outstanding until today's comes due, and a dose of that kind entered hours before today's is logged against yesterday's (11.9, "until that occurrence ends") and no question is asked.

## The Entry page

- `RootTabs` takes `EntryPrefill` (`take()` reads and clears) in the same step that sets `showsEntry` to true, so the form's model, made in the view's `init`, is built with it. `EntryConfiguration(mode:taking:)` gives the insulin part to the insulin mode only; an `unbolused` prefill also sets the configuration's time.
- Where the insulin form is already showing, `router.open(.entry(.insulin))` does nothing (platform 6.12). `RootTabs` watches `prefill.insulin` and takes it; `EntryPage` gives the insulin form `.id(configuration.insulin)`, so the form is made again on the prefill and the working sheet the old form presented closes. The `.id` is on the form, not on the page: an `.id` between the sheet's `NavigationStack` and `EntryPage` stopped the preset list's toolbar `+` from presenting the preset editor.
- `InsulinSheetModel` owns the insulin form's `EntryFormModel` and the dosing state. The view calls `fieldsChanged()` from `onChange(of: form.fields)`. "The value is changed" is `NumberEntry` inequality, which includes its prefilled flag, so a value typed back to the same digits still counts.
- A re-chosen value goes in with `EntryFormModel.reopen(with:)`, which also moves the opening state, so a form on its opening value holds no work and a link is not deferred.
- The `Opening` last chosen is kept after the value is changed and is what the save passes, so a bolus keeps its calculation whatever units are saved (9.1). The source line reads `U` from the `changed` flag.
- A value typed before the context has been read is kept; the context then only feeds the pill.
- The correction pill is drawn from a `SuggestedDoseModel` with no subject, so it follows new readings; whether it may show (`offersCorrection`) comes from the context read once.
- `afterCarbohydrateSave` reads `shouldOfferBolus` in a `Task`. `EntryServices.finish` has already cleared the held-work flag, so whether the read returns before or after the sheet has closed, the router opens the insulin mode.
- The question alert is on `RootTabs` and shows only while `router.surfaces` is empty, so it never competes with the sheet that is closing.
- An edit never touches dosing: `savesThroughDosing` is false, `load()` returns at once and the form's save is the entry sheet's own.

## Debug hooks and UI tests

- `MEDATA_NOW` (seconds since 1970, Debug only) holds `MedataApp.now` at one instant. The entry services, the scheduled-dose store, the saver, the insulin sheet's read, the suggested-dose models and the `dose`, `missed`, `high`, `level` and `doses` seeds use it. The glucose service and the other seeds still read the real clock.
- `MEDATA_SCHEDULES` stores the `dosing.schedules` JSON before the store is made; `effectiveFrom` is in milliseconds. `MEDATA_ADJUST` sets `EntryPrefill.insulin` to the first outstanding occurrence at launch, standing in for Home's `Adjust` until the card exists.
- `InsulinSheetTests` (UI) runs at 17:30 on 25 August 2026 local and reads the result of a save with `SELECT count(*)` on a read-only SQLite connection to the app's database file.
- The compact `EntryTime` picker has two buttons; the first opens the calendar. A tap near the top of the window closes it.
- `MedataTests/InsulinSheetModelTests` builds the same closures `MedataApp.entryServices` does. Its clock closure must not touch the main actor: `InsulinDoseSaver.save` reads it off the main actor.

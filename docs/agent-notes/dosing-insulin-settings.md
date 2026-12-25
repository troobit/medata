# Dosing: Insulin settings

The Settings page where the user types what every dose is worked out from (ratios, sensitivities, the target, activity reductions, the usual meal) and their scheduled doses and reminders. App: `Medata/Pages/Settings/Insulin/`; tests: `MedataTests/InsulinSettingsModelTests`, `MedataUITests/InsulinSettingsTests`. The ranges and the store are in `Packages/MedataKit/Sources/Dosing/InsulinSettings.swift`. The rules are [dosing, Insulin settings](../../specs/dosing/requirements.md#10-insulin-settings).

Numbers such as 10.4 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/dosing/decision_log.md).

- `InsulinSettingsStore.store` holds one `Mutex` for every store in the process while it reads, changes and writes the JSON, so two writers cannot each store over the other's change.
- `InsulinSettingsModel` is made in `AppData` and put in the environment, so `SettingsPage.Row.page` needs no argument for it. It copies the settings and the doses and reads them again after each of its own writes.
- A number or a name is stored when its editing ends: the field loses the keyboard, or its row goes away with the keyboard up. The row then shows what is stored, so a value outside its range visibly goes back (10.4). Storing at each key would put `1.2` in force on the way to `12.5`.
- `NumberField(editingEnded:)` reports the end, and a field given one has `Done` above the number pad, which has no return key. The item is there only while the field has the keyboard, or every field on the page would add one. As a `.keyboard` toolbar item appears, iOS 27 logs `Invalid frame dimension (negative or non-finite)`, with a `Spacer` in it or without; nothing is drawn wrong. A drag of the list ends the editing too.
- An emptied field clears the target and a sensitivity. A ratio, a reduction, the lookback and a dose's units have no absent state on the page and keep their value.
- A ratio that was never set shows the default in force and is not stored by a tap that changes nothing.
- `changeDose` starts from what the store holds, not from the row's copy, so two edits in a row do not undo each other.
- The switch changes the dose at once and asks for permission after, in a `Task`. A `Toggle` whose setter waits shows its old state first.
- The page reads the permission each time the app becomes active, since it is changed in the system's settings. It asks only through `requestPermissionIfUndetermined`.
- A time of day is a compact `DatePicker` on 1 January 2001 in the current calendar and zone. `Start` and `End` of the usual meal have a `Set` button until they have a time.
- Identifiers: `InsulinProduct.<kind>`, `InsulinRatio.<band>` with `InsulinRatioHours.` and `InsulinRatioPer10.`, `InsulinTarget`, `InsulinSensitivity.<band>`, `InsulinReduction.<kind>`, `InsulinLookback`, `InsulinMealStart`, `InsulinMealEnd`, `InsulinMealGrams`, `InsulinMealClear`, `ScheduleTime.<n>`, `ScheduleOn.<n>`, `ScheduleUnits.<n>`, `ScheduleKind.<n>`, `ScheduleAdd`, `ReminderInterval`, `ReminderRepeats`; `Done` is `NumberFieldDone`.

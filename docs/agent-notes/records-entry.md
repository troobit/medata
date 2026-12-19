# Records: hand entry, presets and the entry sheet

How `specs/records/tasks.md` tasks 2–5 are built, and what is not obvious from the code. Package sources are in `Packages/MedataKit/Sources/Records/` (`HandEntry.swift`, `NumberEntry.swift`, `Presets.swift`, `EventText.swift`) and `Sources/MedataKit/ExportSetting.swift`; app sources in `Medata/Pages/Entry/` and `Medata/Shared/Components/` (`NumberField`, `CarbohydrateAmountForm`).

## HandEntry

- Every function takes `now:` (default `.now`) so tests can put a time one millisecond after it. A time equal to `now` is accepted.
- Glucose and alcohol are checked as counts of tenths (`glucoseTenths`, `alcoholTenths`), so a value with a finer fraction (`6.25`) is out of range, and the stored `Double` is the one nearest the count.
- `product` is optional. Until dosing supplies the insulin settings, `EntryContext.product` returns nil and a dose is stored with no `product` key.
- `HandEntry.edit(event, to: draft)` is how a form changes a stored event: it copies time, value and kind, replaces only the intake's own `detail` keys, and replaces `product` only when the kind changes. Keys another module wrote stay. `update` then writes it; `mark`, `seq`, `id` and the zone are constants of `Event`.
- The insulin kind is a string (`HandEntry.insulinKinds`); dosing's `InsulinKind` is its own type, so `Records` does not define one.

## NumberEntry and NumberField

- `NumberEntry` keeps the value as an integer count of the smallest unit, so leading zeros are not kept: `0`, `0`, `5` is 5, and one delete empties it ("a one-digit value becomes nil"). A digit over the maximum while a prefilled value is untouched is discarded and the value stays replaceable.
- The property test models the field as the digit string of the accepted keys. Its maximum is drawn from the fields' real maxima (5, 60, 300, 999) as well as at random: with only random maxima up to 3000 the boundary was never hit and a `<` in place of `<=` passed.
- `NumberField` follows the swift guide's "Forwarding Keystrokes from a SwiftUI TextField": the hidden `TextField` starts as 500 zero-width spaces, is never written while focused, and each `onChange(old, new)` is read as deletes for the characters removed after the common prefix, then digits added. The padding is restored when focus leaves. Resetting the text after each key loses keys typed before the reset reaches the `UITextField`; the UI test types a digit straight after a delete to catch that.
- The hidden field sits between the value and the unit with `.foregroundStyle(.clear)` and a 2 pt frame, so its caret marks the field that has the number pad. The row is one accessibility element whose value is `"<text> <unit>"`, empty when empty.
- `focusOnAppear` is set on the insulin units, the glucose value and the amount form's carbohydrate. The last is not in 2.3 but is what makes "digits + 1" true for typed carbohydrate (design, Entry sheet).
- `EntryTests.testTypedCarbohydrateSavesWithItsAmountOnTheButton` waits 5 s for the number pad after `Enter amount` pushes the amount form. With the Mac under load (a full `make test` while another worktree's tests run) the pad came later than that in 3 of 8 runs on 2026-12-19; alone it passed every time, and the code was unchanged. Rerun before looking for a cause.

## Presets

- One JSON array under `records.presets`, keys `id`, `name`, `carbs_g`, `protein_g`, `fat_g`, `alcohol_std` (the intake's `detail` names; records Q22). Names are stored trimmed. The starting presets have fixed ids.
- `save` validates (`Presets.validated`) before it reads, so an invalid save on a fresh store writes nothing, not even the starting presets.
- `UserDefaults` is not `Sendable` in the iOS 27 / macOS 27 SDKs though documented thread-safe; `Presets` holds it `nonisolated(unsafe)`.
- `changes()` observes `UserDefaults.didChangeNotification` for that defaults object and yields only when the stored data differs, so any `Presets` in the process is heard. The observer token is removed when the stream ends.
- `ExportSetting` is in `MedataKit`, as the design places it, because the modules cannot depend on `MedataKit`; `Presets.exportSettings` there builds the one row. Dosing and glucose add their rows the same way.

## Entry sheet

- `EntryPage(configuration:context:surface:)`. `RootTabs` builds `EntryConfiguration(mode:)` from the router and passes `.entry(mode)` as the surface; Records presents it with `EntryConfiguration(editing:)` and the page-sheet surface `RecordEditor`. `EntryConfiguration.Record` is nested so it cannot clash with GRDB's `Record`.
- `EntryContext` carries the `EventLog`, `Presets`, and three closures: `product` (nil until dosing), `carbohydrateSaved` (called after a new intake from the preset list, the amount form or `Save and add preset`, never after an edit; empty until dosing), and `now`. `MedataApp` builds it only when `eventLog` exists.
- Each form owns an `@Observable` model (`CarbohydrateEntry`, `InsulinEntry`, `GlucoseEntry`, `ActivityEntry`, `PresetList`, `PresetEditor`) that `MedataTests/EntryModelTests` drives without the view. Models read `context.now()` when they open and again inside `save`; `EntryTime` keeps `touched` and the fixed time (an edited record's or the opener's).
- Holding work: each form reports `holdsWork` with `.onChange(initial: true)`, so a form that appears after a mode switch clears the flag the previous form set. The preset editor reports for `.pageSheet("PresetEditor")`.
- The mode menu is a `Menu` holding a `Picker` in the principal toolbar slot (identifier `EntryModeMenu`); its carbohydrate item is `.intake`, and the amount form maps back to it for the checkmark. `Enter amount` is `router.setEntryMode(.carbohydrate)`.
- A preset tap and `Save and add preset` run through their own `SaveAction`, so they get the same disable-while-writing, feedback, dismiss and `Couldn't save` as `SaveButton`.
- Save controls sit in `entrySaveBar`, a bottom `safeAreaInset`, so they stay above the number pad.
- The editor's UI tests open it from a Records row (`RecordsTests`, `records-timeline.md`); its rules are also covered in `EntryModelTests`.

## Tests

- Async app tests use synchronous `write`/`read` helpers, as the package tests do, because `storage.database.write { }` in an `async` function resolves to GRDB's `@Sendable` overload and cannot capture main-actor state.
- `MedataTests` needs `@testable import Records` to build `Event` and `Reading` values directly.
- UI tests open each mode with `XCUIDevice.shared.system.open` on a running app launched with `MEDATA_RESET_DEFAULTS`, so the starting presets are present. Number-pad keys are `app.keys["1"]` and `app.keys["Delete"]`.

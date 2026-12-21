# Dosing: schema, settings and the calculation

How the `Calculation` phase of `specs/dosing/tasks.md` (tasks 1–7) is built, and what is not obvious from the code. Sources: `Packages/MedataKit/Sources/Dosing/`; tests: `Tests/DosingTests/`.

## Module and schema

- `Dosing` depends on `Platform`, `Records` and GRDB, and has its own library product so the app can `import Dosing`. `Schema.all` lists `DosingSchema.create` straight after `EventLog.schema`.
- Adding the tables changed the schema, so `Storage` erases an existing database on the first launch of this build (platform Decision 3).
- A foreign-key cascade into `dose_snapshot_name` does fire `dose_snapshot_named_deleted`: deleting a named event removes the name row, and the trigger removes the snapshot, whose own cascade removes its other name rows. The trigger stays `AFTER DELETE ON dose_snapshot_name`.
- `DosingSchemaTests` runs each deletion case through `RecordDeletion` in the `.rows`, `.dates` and `.all` scopes. Its `.dates` scope is the span of the records being deleted, so a fixture must put no other record inside that span.
- `EventSeeder.seed` writes dosing's rows into the seeded database itself (1,000 snapshots, three names each, 1,000 links, 1,000 `noeat` rows), so the copy kept for the phone checks has them. `note` and `reading_note` still stand for modules not yet built.
- `ExportArchiveTests` lists the archive's tables by name; a module that adds a table adds it there.

## Arithmetic

- `Tenths` encodes as a bare integer. Its `description` is the display form, with U+2212 for minus (`−1.4`), which is what the working's strings use.
- `roundedQuotient`, `tenths(_:)` and `wholeUnits(_:)` are public free functions; Insulin settings needs `roundedQuotient` for `= N U per 10 g`.
- `LocalInstant.minuteOfDay` is the instant plus the offset, floored to the minute; `Band` and the usual meal's window both read it.
- `Band` is `CodingKeyRepresentable`, so `[Band: Tenths]` is a JSON object, not an array of pairs.

## Settings

- Each setting type declares only `raw` in its body and has its failable initialiser in an extension. That keeps the internal memberwise `init(raw:)`, which the starting values (`Fiasp`, 36, 30, 4) use.
- `RangedSetting`'s protocol extension supplies `Codable` as the bare value; a stored value outside its range fails to decode, and `read()` then gives the starting settings. A key missing from the stored JSON reads as its starting value.
- `set` has two overloads: one for a setting that always has a value, one over an optional key path, where nil clears. `\.ratios[.lunch]` and `\.sensitivities[.lunch]` are optional key paths; `\.[reduction: .run]` is not, and reads 0 where none is stored.
- Reductions are keyed by the activity's stored kind string (`"water polo"`), in the settings and in `DoseSettings`, because an event's kind is an open set of strings. A kind with no entry has 0.
- The usual meal's start, end and grams are three settings; `usualMeal` is non-nil only with all three. Clearing it is three `set(…, to: nil)` calls, and so three elements on `changes()`.
- The value is stored as a JSON string with sorted keys, and that string is the export row. `changes()` is the store's own subscriber list, shared by copies of one store; a second `InsulinSettingsStore(defaults:)` does not share it. The streams end when the store is released.
- The app's export closure in `MedataApp` adds `InsulinSettingsStore().exportSettings()`.

## The calculation

- `DoseCalculator.calculate` holds steps 0 to 8, the usual meal included. Events are sorted by time, then identity, before use, so the order they are passed in changes nothing, including the last bit of the two floating-point sums.
- `Bolus.units` is an `Int` and `Activity.kind` a `String`. `GlucoseReading.time` is a `Date`; every event time is a `LocalInstant` with the event's stored offset.
- `DoseInputs.boluses` has no kind: basal doses are left out by the loader. "A basal dose changes nothing" is therefore the loader's test, not the calculator's.
- `reduction.activities` is empty when the percentage is 0, so a snapshot names no activity that had no effect.
- An intake of 0 g, and a meal with no total, is in neither `uncovered.items` nor `unbolused`. Either still counts as food near a bolus for the usual meal (14.2 says any stored meal or intake).
- The usual-meal check and `unbolused` read the whole arrays passed in, which is why the loader's windows run 405 minutes back and 45 forward; the two sums take only events from the reference instant back to under 360 minutes.
- For a subject, the reduction's lookback ends at the reference instant, not at the subject's time; for an earlier intake it ends at that intake's time.
- `DoseWorking.json()` uses sorted keys and dates as milliseconds since 1970. `UncoveredItem.Source` uses Swift's synthesised enum coding (`{"stored":{"_0":"…"}}`).

## Golden files

- `Tests/DosingTests/Golden/v<DoseRule.version>/` holds one file per entry of `DoseRuleTests.golden`: the inputs and their working. The folder is in the test target's `exclude:` and is read through `#filePath`.
- `DOSING_WRITE_GOLDEN=1 swift test --filter DoseRuleTests` writes the files the current version lacks and never writes over one. A changed rule raises `DoseRule.version`, then that command writes `v2/`; `v1/` stays.
- Tests run in parallel, so the run that writes the files can fail a test that reads one before it is written. Run once more.
- The fractions are compared exactly. A change in the Mac's `exp` would show as a golden failure with no change to the rule.

## Working lines

- `WorkingLines.make` takes the tier's name as a `String?`; `Dosing` cannot import `Estimation`.
- A line is a `kind`, a `text` and, for a term, its `units`. Sub-lines of the two sums are `.item`. The `.unbolused` kind carries the subject's identity and time for the sheet's button.
- Strings the requirements fix are verbatim. The others were chosen here: `60 g · breakfast 5.0 g/U default`, `10 % · run at 06:30`, `9.5 cgm at 07:25 · target 6.0 · breakfast 2.5 mmol/L per U`, `4 U at 05:30 × 0.450`, `20 g ÷ 10.0 g/U − 25 % × 0.450`, `insulin remaining`, `carbohydrate not yet covered`, `removed`.
- The result line lists the terms that are not zero with their signs. A removed amount is one of them (`−1.0 − 3.0 + 4.0 = 0.0 → 0 U`), so the terms always sum to the figure. With one term or none it is `6.0 → 6 U`.
- Coverage has a line whenever there is a subject, at 0 g too; every other term has one only when it is not zero. The correction's absent inputs are listed whether or not anything else is.

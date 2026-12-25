# Dosing: schema, settings, the calculation and its working

Given the carbohydrate about to be eaten, the app adds up a suggested insulin dose from the user's own settings, the current glucose, recent insulin and recent activity. `DoseCalculator.calculate` is that sum: a pure function whose result, the *working*, holds every term. This note covers it, the settings it reads, dosing's tables, and the lines that show the working. Package sources: `Packages/MedataKit/Sources/Dosing/`; tests in `Tests/DosingTests/`. The rules are [dosing 1 to 5](../../specs/dosing/requirements.md#1-dose-calculation), with a worked example in section 1.

The *subject* is the meal or intake the dose is for. A *snapshot* is the calculation stored with a saved dose. How a dose is read and shown is in [dosing-suggested-dose.md](dosing-suggested-dose.md); scheduled doses are in [dosing-schedules.md](dosing-schedules.md).

Numbers such as 5.3 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/dosing/decision_log.md).

## Module and schema

- `Dosing` depends on `Platform`, `Records` and GRDB. `DosingTests` also depends on `MedataKit`, for `Schema.all`, `SchemaCatalogue` and `RecordDeletion`.
- `DosingSchema.create` runs after Records' and glucose's schema functions. The four tables are `records` in `SchemaCatalogue`.
- A foreign key cascade into `dose_snapshot_name` does fire `dose_snapshot_named_deleted`, so deleting a named event removes the snapshot whole. The deletion tests fail with the trigger emptied.
- `Delete All Records…` with 1,000 snapshots stays inside Records' 2 s bound on the Mac (`SizeTests`). The phone is not measured.

## Settings

- `InsulinSettings` is one JSON string under `dosing.settings`. Each value is a `RangedSetting`, a `RawRepresentable` struct whose failable initialiser holds the range and whose `range` the settings page can use for its fields.
- `set` has two forms: one for a setting that always has a value, one for a setting that can be absent, where nil clears it. Per-band and per-kind settings are key paths too: `\.ratios[.breakfast]`, `\.[reduction: .run]`. A refused value throws `EntryError.outOfRange`, as hand entry does.
- `init(from:)` reads each setting on its own. With the synthesised one, a setting added by a later build, or one value outside a narrowed range, would make the whole text unreadable and reset every setting.
- The usual meal's start, end and grams are stored separately, so a half-typed one is kept; `dose.usualMeal` is nil until all three are set.
- `Band` and `ActivityKind` are `CodingKeyRepresentable`, so a dictionary keyed by them is a JSON object and not an array of pairs.
- `exportSettings()` gives the settings in force, so the starting values are in the archive when none is stored.

## The calculation

- `DoseCalculator.calculate` is the whole rule, in the order of the design's steps. The loader may pass more events than count.
- Times are compared as whole milliseconds (`Date.milliseconds`), and `LocalInstant` drops anything below one when it is made. A calculation read back from its JSON is therefore equal to the one that was stored.
- Events are sorted by time and identity first. The two sums are floating point, so the order of adding could otherwise change the last digit.
- The subject is left out by identity from the assumed-meal and `no bolus recorded` steps as well as from the uncovered sum. While a stored intake is edited, its time in the form counts and its stored time does not.
- A stored meal with no total, or an intake of 0 g, still stops the usual meal being assumed: food was recorded.
- The usual meal's window is compared in whole minutes with both ends included. An end before the start runs through midnight.
- A reduction of 0 per cent keeps no activity and an intake of 0 g is no item, so a snapshot does not name them (Q45).
- `Bolus(_ event:)` is nil for a basal dose, which is how basal doses stay out (5.3).

## Rule version and golden files

- `Tests/DosingTests/Golden/v<version>/` holds inputs with their working, one file a case, one value a line (`DoseJSON.encode(_:pretty:)`) so a change reads in a diff. A file in the folder that is no case in `GoldenTests.cases` fails the test. The test reads them from the source folder (`#filePath`), and the target excludes the folder.
- If a rule change makes `GoldenTests` fail, raise `DoseRule.version` and run `MEDATA_WRITE_GOLDEN=1 swift test --package-path Packages/MedataKit --filter GoldenTests`. It writes only files that are missing, so it cannot replace a version's answers.
- `DoseJSON` is the one encoder for a calculation: instants in milliseconds, amounts as counts of tenths, keys sorted. The snapshot is stored with it. The files hold the curve's fractions in full, so another `exp` in the last digit would also fail the test.
- The version 1 files were checked against a separate implementation written from the requirements; all agreed.

## Working lines

- `WorkingLine.units` is what a line adds to the result, with its sign (U+2212 for minus), so the figures of the lines sum to the result. The amount the floor removed is a line and a term (Q46).
- `tier` is the tier's name as text, since `Dosing` cannot import `Estimation`.
- An activity that ended on another day than the reference shows its date; every other time in the working is within six hours.

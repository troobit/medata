# Glucose: rules, display, ingestion, snapshot and the service

What happens to a glucose reading once a source delivers it: duplicates are refused, it is stored, the current value and its trend are worked out, and a snapshot file is written for the widgets, which never open the database. Package sources: `Sources/WidgetShared/` (`GlucosePoint`, `GlucoseRules`, `GlucoseDisplay`, `GlucoseSnapshot`), `Sources/Glucose/` (`GlucoseSchema`, `GlucoseIngestor`, `GlucoseSource`, `GlucoseSettings`, `GlucoseService`); tests in `Tests/WidgetSharedTests/` and `Tests/GlucoseTests/`. The rules are [glucose 1, 2, 7 and 8](../../specs/glucose/requirements.md#1-readings).

`cgm` is a reading from a sensor, `bgl` one from a meter or typed by hand. The *hold window* is how long a `bgl` reading stays the current one ahead of `cgm` readings. The *latest deletion* is the time of the latest `cgm` reading the user has deleted: what LibreLinkUp or the sensor delivers at or before it is dropped, so a deleted reading does not come back (7.1). Late readings are stored: out of the sensor's reach, or between two fetches, older readings arrive after newer ones.

Numbers such as 7.2 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/glucose/decision_log.md).

## Modules and wiring

- `GlucoseTests` also depends on `MedataKit`, for `Schema.all`, `SchemaCatalogue` and `RecordDeletion`.
- `MedataWidgets` links `WidgetShared`, `LibreLinkUp` and `Platform`, not `Glucose`: whatever a widget needs of a rule or a setting has to be in one of those.
- The app's entitlements hold HealthKit and its background delivery; `Medata-Info.plist` holds `UIBackgroundModes` (`fetch`, `bluetooth-central`) and `BGTaskSchedulerPermittedIdentifiers` (`rtob.MeData.glucose.refresh`). What uses them is in [glucose-health-librelinkup.md](glucose-health-librelinkup.md) and [glucose-sensor.md](glucose-sensor.md).
- The network lint rule exempts `LibreLinkUp` and `RemoteEstimation` only: `URLSession` in `Glucose` fails the build.

## Rules (`GlucoseRules`)

- Beside the design's five functions there are three more, each used in more than one module: `tenths(_:)` (comparison in whole tenths), `milliseconds(of:)` (a time as Records stores it, with the same microsecond allowance as `Date.milliseconds` there) and `currentGlucose(_:holdWindow:at:)` (the current point with the trend of the same instant).
- `minute(of:)` works from `milliseconds(of:)`, so the ingestor, the merge and a stored time agree on which minute a reading is in.
- `current`: of two points at one time, the one with the greater `seq` is the latest, and a point with no `seq` (widget-fetched) is later than a stored one. The order of the array does not matter.
- `trend`: the span test is on the earliest and latest point of one provenance inside the window, both window edges included. The slope is fitted on minutes from the first point and on deviations from the means.
- `trend` adds 1e-9 to the slope's magnitude before it is compared with the thresholds, so a slope equal to one is in the state above it (8.6). The fit can leave such a slope a few units in the last place below: a rise from 8.0 to 9.11 over ten minutes fits to just under 0.111. Tests check each threshold itself and slopes either side of it.

## Display and TimelinePlan

- `GlucoseDisplay.value` is `String(format: "%.1f")`, which rounds an exact half to even (6.25 gives `6.2`). Stored values have one decimal place, so this is not reached.
- `TimelinePlan.Settings` (hold window, target) is in `WidgetShared` because the widgets do not link `Glucose`; the snapshot carries the same two values.
- Entries are at `now` and at wall-clock whole minutes after it, up to `now + 31 min`. A hold window that ends between two minutes switches at the next whole minute, so up to a minute late.
- With `chart`, an entry is also made at `now + 5k min` for k = 1…36, whether or not the display changed; these are not aligned to whole minutes. Each entry's `chart` is the `cgm` points with `date − 3 h ≤ time ≤ date`. Without `chart` it is empty.

## Schema

- `glucose_state` is created with its one row (`id` = 1, checked), so every write to it is an `UPDATE`.
- `health_sample_id` is unique through a partial index (`WHERE health_sample_id IS NOT NULL`).
- In `GlucoseSchemaTests`, `PRAGMA foreign_key_list(glucose_reading)` through `Row.fetchAll` returns no rows; `SELECT * FROM pragma_foreign_key_list('glucose_reading')` returns the key. `RecordDeletionTests.noSettingsTableHasAForeignKeyToARecord` uses the first form.

## Ingestor

- `ingest` is synchronous (`storage.database.write`). An asynchronous caller gets GRDB's asynchronous overload unless it calls from a synchronous function.
- Errors: `IngestError.unrecognised` for a value not finite or not above 0, or a time not finite or beyond about the year 5100 (so the conversion to milliseconds cannot trap).
- An empty delivery from LibreLinkUp or the sensor changes nothing: the exemption stays set for the first delivery that carries readings (Q23).
- `noteDeletion(of:log:in:)` sets the latest deletion. `RecordDeletion` calls it before it deletes, in the same transaction; a test that deletes through `EventLog` alone has to call it. The value is `GlucoseState.cgmDeletedThrough`, in the column `cgm_delivered_through`, whose name stays because a changed table erases the records (Q30).
- `missing(from:)` gives the points later than that whose minute is free. The LibreLinkUp source's drain uses it ([glucose-health-librelinkup.md](glucose-health-librelinkup.md)).
- Readings are sorted by time with arrival order as the tie-break, then handled one at a time, each `cgm` reading with its own read of the two minutes either side. That is one query per reading; a 90-day Apple Health first read of a `cgm` writer is about 130,000.
- `IngestResult.disputed` counts readings newly marked in this delivery, not refusals that differed. `refused` includes an Apple Health `bgl` sample already held. Readings dropped by the rule of 7.1 are in no count.
- A `bgl` reading gets a `glucose_reading` row only from Apple Health with a sample identifier. A `cgm` reading from Apple Health keeps no sample identifier and is deduplicated by minute.
- A writer already in `glucose_health_writer` keeps its provenance; only its name is updated. A source that passes a stale provenance cannot undo the user's choice.
- The health anchor is written only when the delivery has one, and only for `appleHealth`.
- The `ingest` log line is in [glucose-logging.md](glucose-logging.md).

## Snapshot

- `SharedContainer.write(_:to:)` is the one atomic, protected write; the snapshot, the gate and the widget-fetched file use it.
- `SharedContainer.glucose` is optional: nil when the App Group container cannot be reached, as in `swift test`. File locations are functions of a directory (`SharedContainer.snapshot(in:)` …), so tests pass a temporary one.
- `GlucoseSnapshot.read` returns nil for no file, an unreadable file or another `version`. Dates are encoded with `JSONEncoder`'s default, which round-trips a `Date` exactly.
- `merged(with:)` returns the points oldest first. It compares with `cgmDeliveredThrough` in whole milliseconds, as the ingestor does. Only `cgm` points are taken from the fetched set.
- The property test builds the snapshot from every stored reading. The real snapshot holds three hours, so `merged` also gives fetched points older than that which the app holds; the chart draws three hours and the rules look back 30 minutes, so none is shown.

## Settings

- `GlucoseSettings` clamps in `didSet` and in its initialisers; a stored value outside the ranges is brought in when read. The hold window rounds to the nearest 5. Its limits, 5 to 30 minutes, are in `GlucoseSettings.holdWindow` and again in the stepper of `GlucoseSettingsPage.swift`: change both.
- `cgmConnection` starts as `.libreLinkUp`. The requirements give no starting value.
- Export rows: `glucose.hold` (`20`) and `glucose.target` (`4.0-8.0`), owner `glucose`.

## Service

- `init` reads the database once, publishes, and starts a task over `ValueObservation.tracking { … }.values(in:)`. The observation's first value equals the read and is not published again. `tracking`, not `trackingConstantRegion`: the reads depend on which kinds are stored.
- One publish per transaction: write `snapshot.json`, then `reloadWidgets`. When the write throws, `reloadWidgets` is not called.
- The three-hour window is taken from `Date.now` when the observation fetches, which is at a database change. Points that age out stay in `recent` until the next change; the rules ignore nothing because of that, and the snapshot is only larger.
- The window has no upper bound, so a reading timed ahead of the clock is in `recent` and becomes current when its time comes.
- `current(at:in:)` is `nonisolated`, since dosing calls it inside a database read. It takes the hold window from a `Mutex` that `settings`' `didSet` updates; `settings` and `defaults` stay on the main actor.
- `theDisputedCountFollowsAMarkBeingSetAndAMarkedReadingBeingDeleted` fails in about one full `swift test` run in eight: the observation does not deliver the disputed mark within 5 seconds. Run alone, the suite passes. The cause has not been found.
- Creating a `GlucoseService` inside a `database.read` traps (`Database methods are not reentrant`): its initialiser reads.
- Tests wait for a publish by polling the reload count, then wait 150 ms to show no second one came.

## App

- `AppData.init` creates the service as the database opens, with `SharedContainer.glucose` (or `<data directory>/glucose` when the container is unreachable) and `WidgetCenter.shared.reloadAllTimelines`, and puts it in the environment on `RootTabs`.
- `RootTabs` gives the Graph `settings.target`; `GraphPage` passes a change to `GraphModel.setTarget`, which builds the series again.
- The export's settings closure adds `GlucoseSettings(defaults: .standard).exportSettings()`.

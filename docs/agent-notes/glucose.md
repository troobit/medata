# Glucose: rules, ingestion, snapshot and service

How `specs/glucose/tasks.md` tasks 1–6 are built, and what is not obvious from the code. Package sources: `Sources/WidgetShared/` (`GlucosePoint`, `GlucoseRules`, `GlucoseDisplay`, `GlucoseSnapshot`), `Sources/Glucose/` (`GlucoseSchema`, `GlucoseSource`, `GlucoseIngestor`, `GlucoseSettings`, `GlucoseService`), `Sources/LibreLinkUp/` (module only so far). Tests in `Tests/WidgetSharedTests/` and `Tests/GlucoseTests/`.

## Modules and wiring

- `LibreLinkUp` depends on `Platform` and `WidgetShared`; `Glucose` on `Platform`, `Records`, `WidgetShared`, `LibreLinkUp` and GRDB. `MedataKit` depends on both and lists `GlucoseSchema.create` in `Schema.all`. `GlucoseTests` also depends on `MedataKit`, for `SchemaCatalogue` and `RecordDeletion`.
- `MedataWidgets` links `Launchers`, `WidgetShared`, `LibreLinkUp` and `Platform` (pbxproj IDs `…0304`–`…0306` and `…0603`–`…0605`).
- The lint rule for network use already allowed only `LibreLinkUp` and `RemoteEstimation`; the fixture `lint-fixtures/Packages/MedataKit/Sources/Glucose/NetworkUse.swift` shows `Glucose` is held to it.
- `MedataApp.init` creates `GlucoseService` after the export, with `WidgetCenter.shared.reloadAllTimelines`. Without the App Group container it logs `app_group_unavailable` and writes the snapshot beside the database, where no widget reads it. `RootTabs` takes the service and passes `settings.target` to `GraphPage`, which hands a new range to `GraphModel.target`; the model rebuilds on a change.

## Rules (`GlucoseRules`)

- Every time comparison is in whole milliseconds, by the same floor-plus-a-microsecond conversion `Records` uses (`GlucoseRules.milliseconds`, a copy because `WidgetShared` imports Foundation only). Comparing `Date`s instead puts a reading exactly on a window edge on either side depending on how its `Date` was made.
- `minute` floors, so a time before 1970 gets the right minute.
- `current`: of two readings at one time, the later in the array wins. Callers pass readings ordered by `(time, seq)`.
- `trend`: a slope equal to a threshold must land in the state above it (8.6). The least-squares fit can leave such a slope a few units in the last place below, so the magnitude gets 1e-9 before the comparison; `aSlopeEqualToAThresholdTakesTheStateAbove` fails without it.
- `currentGlucose` is `current` and `trend` at one instant; the service, the timeline plan and the dose all use it.

## Display and timeline

- `GlucoseDisplay` formats the value with the `en_IE` locale, as `Records`' `EventText` does, so the value reads the same everywhere. It carries the reading time, not an age.
- `TimelinePlan.entries` evaluates at `now`, then at each following whole wall-clock minute for 31 minutes (so a hold window or trend ends at most a minute late), emitting an entry where the display differs from the last one emitted. With `chart`, every 5 minutes for 3 hours is always an entry. `TimelinePlan.Settings` is the hold window and target as the snapshot carries them.
- The trend symbol names are checked against the system catalogue on macOS in `everyTrendSymbolIsInTheSystemCatalogue` (AppKit `NSImage(systemSymbolName:)`).

## Ingestion

- One write transaction per delivery. Validation (finite, above 0, finite time) runs before the transaction, so an unrecognised delivery opens none.
- Readings are inserted one draft per `EventLog.insert` call so that a later reading of the same delivery finds an earlier one by `EventLog.readings(kind: "cgm", …)` over ±2 minutes.
- Values compare in whole tenths: 5.4 − 5.1 is 0.30000000000000071 in binary.
- An Apple Health `bgl` reading's row in `glucose_reading` holds its sample identifier; a disputed mark is an upsert on `reading_seq`. Writers are upserted by bundle identifier and keep the provenance the user set; only the name follows the source.
- A LibreLinkUp or sensor delivery with no reading changes neither the delivered-through time nor the exemption (decision Q23).
- `SourceFailure` has only `unrecognised` so far; task 7 adds the other cases.
- `Date(milliseconds:)` and `Date.milliseconds` in `Records` are public so `Glucose` stores and reads `cgm_delivered_through` by the same conversion as `reading.time`.

## Snapshot

- `snapshot.json` is JSON with the encoder's default dates (seconds from the reference date, exact for a `Double`). `SharedContainer.write` replaces the file atomically (a new inode each write; `aWriteReplacesTheFileWhole` checks it) with `completeUntilFirstUserAuthentication` on iOS.
- `merged(with:)` is the ingestor's rule for a non-exempt LibreLinkUp delivery; `GlucoseSnapshotIngestTests` checks the two agree on seeded inputs. The `research` branch's `GlucoseSnapshotMergeTests` were for a merge of whole current values with holds; their cases are restated in `GlucoseSnapshotTests` as points merged and read through the rules.

## Settings and service

- `GlucoseSettings` clamps in property observers and in its initialiser; `load` clamps again, since a decoded value bypasses both. Stored as JSON under `glucose.settings`. The `cgm` connection is `libreLinkUp` until the user chooses (decision Q22). The export gets three rows: `glucose.holdWindowMinutes`, `glucose.targetLower`, `glucose.targetUpper`.
- `GlucoseService` starts its `ValueObservation` with `.immediate`, so `recent` is filled and the snapshot written before `init` returns. `removeDuplicates` keeps a write that changes nothing observed (an Apple Health anchor) from republishing.
- The observed value's 3-hour window is measured from the clock at each fetch, not kept moving between writes.
- `current(at:in:)` runs off the main actor and reads the hold window from a `Mutex` the `settings` setter updates.
- A failed snapshot write is logged (`snapshot_write_failed`) and asks for no reload.
- Tests wait for the observation by polling the reload counter (`waitForReloads`), then sleep briefly to show no second reload came.

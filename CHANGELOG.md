# Changelog

## [Unreleased]

### Added

- `glucose` log lines for the phone checks, from the app and the widget extension, each holding only `count`, `ms`, `flag` and `code` fields: `ingest` with the source and duration, then `ingest_stored`, `ingest_refused` and `ingest_disputed` with one count each; `health_read` with the trigger and sample count; `gate_claim` with the caller (`app` or `widget`) and whether it was granted; `librelinkup_fetch` with the trigger and result; `sensor_connected`, `sensor_disconnected`, `sensor_restored`, and `sensor_delivery` with the time from the latest reading to the commit; `snapshot_published` with the time to write the snapshot and request the reload; `widget_timeline_built` with its duration (glucose 4.2, 4.3, 5.3, 5.4, 6.3, 6.4, 7.5, 11.2, 11.5).
- `ReadTrigger`, which names what set a read or fetch going (`launch`, `appOpen`, `backgroundTask`, `select`, `connect`, `foreground`, `observer`, `protectedData`, `widget`). `AppleHealthSource.start(_:)` and `LibreLinkUpSource.start(_:)` take it, and `GlucoseSources` passes the right one, so a launch for a background wake is not logged as an app open.
- `Log(category:observer:)`, which also hands each line to an observer so tests can read a component's lines. The glucose components, the fetcher and the widget's timeline builder take a `log:` parameter for it.
- Tests for each log line in the package and for the widget's lines in `MedataTests`.
- Glucose decisions Q27 (the `launch`, `select` and `connect` triggers) and Q28 (one count per log line).

- The glucose widgets in `MedataWidgets`: `GlucoseWidget` (`rtob.MeData.widget.glucose`; Lock Screen circular and rectangular, Home Screen small) and `GlucoseChartWidget` (`rtob.MeData.widget.glucose.chart`; Lock Screen rectangular with the `cgm` readings of the last 3 hours as a line). Every layout shows the value, its self-updating age, its provenance and the trend arrow, the value in its status token only in full colour, `—` alone with no reading, and one refresh control, `Button(intent: RefreshGlucoseIntent())` showing `arrow.clockwise` (in the circular layout the whole widget). The small layout adds `Carbs`, `Insulin` and `Capture` over the `Launchers` intents. `RefreshFallback` holds one constant per family for the `widgetURL(medata://graph)` fallback, all off (glucose 9.4, 9.5, 11.1, 11.3, 11.4, 11.6, 11.7).
- `GlucoseTimelineProvider` over `GlucoseTimelineBuilder`: reads `snapshot.json`; while LibreLinkUp is selected, fetches through the shared request gate reading only the stored session, adds the points to `widget-fetched.json` and shows the file's points merged by the ingestor's rule, so readings fetched earlier stay shown until the app stores them. Entries come from `TimelinePlan`; the reload is the gate's next opening while LibreLinkUp is selected, else the end of the timeline (glucose 11.2, 11.5).
- Home: the current glucose in its status colour with its trend arrow, self-updating age and provenance, redrawn each minute and opening the Graph when tapped, above a 2×2 grid of `Carbs`, `Insulin`, `Glucose` and `Activity` that opens each entry mode; `—` and the grid alone with no reading (glucose 10.1–10.7).
- `GlucoseValueText`, the glucose value in its status token, used by Home and by Records' glucose rows; `GlucoseDisplay.trendName`, the arrow's VoiceOver label (glucose 8.6, 9.4, 9.6; records 9.9).
- Glucose settings: the `cgm` connection picker; Apple Health, LibreLinkUp and the sensor, each with its state (and reason), last reading and one connect or disconnect action, LibreLinkUp adding its last successful fetch; the Apple Health writers with `cgm` or `bgl` for each; the hold window and target range steppers; the disputed count. The sensor's state is derived again every 10 seconds, so `Connected` becomes `No signal` with no event. The LibreLinkUp sign-in sheet passes its fields to `connect` and keeps neither, staying open with the failure's line; the pairing sheet lists sensors as they are found and confirms the one tapped (glucose 2.3, 3.2, 4.4, 4.5, 5.1, 5.2, 5.8, 6.1, 6.6, 8.2, 9.2, 12.1–12.4).
- `AppleHealthSource.writers()` and `setProvenance(_:forWriter:)`, `GlucoseIngestor.setHealthWriter(_:provenance:)`, and `GlucoseSources.sensorConditions`, refreshed on every status the sensor sends.
- The lines shown with `Cannot read sensor` and the source and sensor state lines in `SourceFailureLine.swift`, listed under task 17 for review.
- Debug fake sources under `MEDATA_FAKE_SOURCES`, with credentials in memory and the shared container under the data directory, and the Debug seeds `home` and `disputed`, for the UI tests.
- Unit tests for the timeline build and for the four layouts in full-colour, accented and vibrant modes (colour, the refresh control, and nothing drawn but value, age and provenance), with the widget folder compiled into `MedataTests`; UI tests for Home and Glucose settings.

- `GlucoseSources`, the three sources and the `cgm` connection, created in `MedataApp.init` over one `GlucoseIngestor` and the app's one `EventLog`, so the sources read on a background launch with no scene; with no database, no source is started. At launch and at every app open it starts Apple Health, which reads only while connected, and the selected one of LibreLinkUp and the sensor, each in its own task, so one waiting on the network or failing delays no other. `select(_:)` stops the other, which keeps its credentials or pairing, exempts the next delivery, starts the selected one, and stores the choice through `GlucoseService.settings`, so the snapshot's `libreLinkUpSelected` follows it. `status` gathers each source's statuses for Glucose settings (glucose 3.1, 3.5, 5.3, 5.8, 6.4, 7.2).
- `CentralSensorLink.createCentral()` and `SensorSource.isPaired(in:)`: the app creates the sensor's central at launch when a sensor is paired and selected, so a launch for the sensor finds its delegate (glucose 6.4).
- Package tests for `GlucoseSources` over the three sources and the fakes of their own tests.

- `AppleHealthSource`, Apple Health read whenever connected: connecting asks for read access to blood glucose and shares nothing, the first read takes the previous 90 days, and later reads run from the stored anchor on the observer query, at app open and when the phone is unlocked. Each read is one delivery carrying its anchor, so a sample is read once its reading is stored; a locked phone changes nothing, and a new writer is `cgm`. `HealthStore` is the seam; `HealthKitStore`, for iOS only, is the one file importing HealthKit (glucose 1.1, 1.2, 3.2–3.4, 4.1–4.6, 7.3).
- `LibreLinkUpClient` and `LibreLinkUpSession`: sign-in with one redirect to the account's regional host, the one person followed, and `graph` as `cgm` points from `FactoryTimestamp` and `ValueInMgPerDl`, with each response of the design's table mapped to `LibreLinkUpError`. Requests carry `product`, `version` and, when signed in, the token and the hashed account identifier only. The session is one JSON string in `Credentials`; `CredentialKey` gains `libreLinkUpEmail`, `libreLinkUpPassword` and `libreLinkUpSession` (glucose 1.2, 1.3, 3.3, 5.1, 5.2, 5.6, 5.7).
- `RequestGate`, the readings-request limit the app and the widgets share: `gate.json` changed only under an exclusive `flock` on `gate.lock`, one request in any 5 minutes, 15 after a rate signal or two forced sign-ins within an hour until `reset`. A test runs the `GateClaimer` helper twice at once to show two processes get one grant (glucose 5.4, 5.5, 11.5).
- `LibreLinkUpFetcher`, one readings request behind the gate for the app and the widgets, recording a 401 as a forced sign-in and a rate signal as slow mode; and `WidgetFetchedStore`, `widget-fetched.json`, which keeps only points after the delivered-through time, one a minute (glucose 5.3, 5.4, 11.5).
- `LibreLinkUpSource`: connecting stores the email, password and session only when sign-in and `connections` both succeed, clears slow mode and exempts the next delivery; while selected it drains the widget-fetched file and fetches at once if the gate is open, then at each opening of the gate, storing each fetch as one `libreLinkUp` delivery. A failed fetch keeps the readings and the last success; a 401 signs in again and waits for the next opening; a rejected sign-in deletes the session and stops fetching until the user connects again. `stop()` keeps the credentials; `disconnect()` deletes them, the widget-fetched file and slow mode (glucose 3.2, 3.4, 5.1–5.8, 7.2, 11.5).
- The background refresh task `rtob.MeData.glucose.refresh`, registered in `MedataApp.init` and requested for the gate's next opening through `RefreshScheduler`; it runs LibreLinkUp while it is the `cgm` connection (glucose 5.3).
- Glucose decisions Q25 (the app drains only widget-fetched points after the delivered-through time) and Q26 (connected with no session stored is `signInRejected`).

- The source protocol in `Glucose`: `GlucoseSource`, `SourceState` (with no case for connected without a verdict), `SourceStatus`, `SourceFailure` with its ten cases, and `SourceDefaults`, which keeps a source's connected flag and last status under `glucose.source.<id>.*`. Each failure's line of copy is in one table in the app, `SourceFailureLine.swift` (glucose 3.2).
- `SensorState` and `SensorState.derive`: the nine sensor states of glucose 6.6, derived from `SensorConditions`, the `cgm` connection and the instant by the design's order table. A reading read up to 3 minutes ago, to the millisecond, is `Connected` (glucose 5.8, 6.6).
- `SensorSource`, the FreeStyle Libre 3+ read directly: a pairing search; `confirm(_:)`, which stores the identifier under `glucose.sensor.peripheral`, replaces the earlier pairing and its credential, sets the exemption and connects while the sensor is selected; one session per connection from the last reading read; each batch ingested as it arrives as one `sensor` delivery of `cgm` readings; reconnection after every disconnect; `Cannot read sensor` when a session throws; `Sensor ended`, which stops reconnection until a new sensor is paired; `stop()` and `disconnect()` (glucose 1.2, 3.4, 6.1–6.9, 7.2).
- The sensor's seams: `SensorLink`, `SensorChannel`, `SensorDecoder`, `SensorPairing` and `SensorReadFailure`. `CentralSensorLink`, for iOS only, is the one file importing CoreBluetooth: a central with a restore identifier, a search with no service filter for names starting `ABBOTT`, pending connects, restored peripherals, and a channel by characteristic UUID string. `UnreadableSensorDecoder` stands in for the Libre 3+ decoder, which is not yet designed, so a paired sensor shows `Cannot read sensor` and stores nothing (glucose 6.1–6.4, 6.7).
- `CredentialKey.sensorPairing`, and `CredentialStore`, the protocol `Credentials` conforms to, so a module's tests can keep credentials in memory.
- Package tests for `SensorState.derive`, one per row and one per adjacent pair, and for `SensorSource` against a fake link and decoder.
- Glucose decision Q24: pairing a sensor while LibreLinkUp is the `cgm` connection does not connect it.

- The `LibreLinkUp` and `Glucose` package modules with their test targets; `MedataKit` depends on both, and the widget extension links `WidgetShared`, `LibreLinkUp` and `Platform`. The app has the HealthKit and HealthKit background delivery entitlements, the `fetch` and `bluetooth-central` background modes and the `rtob.MeData.glucose.refresh` background task identifier. A lint fixture shows `URLSession` in `Glucose` fails the network rule (glucose design, Modules and Capabilities).
- Glucose types and rules in `WidgetShared`: `GlucosePoint`, `Provenance`, `Trend`, `GlucoseStatus`, `TargetRange`, `CurrentGlucose`, and `GlucoseRules` for mg/dL to mmol/L, the minute a reading belongs to, current glucose with the hold window, the least-squares trend in seven states, status against the target range, and both together as `currentGlucose`. Times compare in whole milliseconds, and a slope equal to a threshold is in the state above it (glucose 1.3, 2.1, 8.1, 8.5, 8.6, 9.3).
- `GlucoseDisplay`, what Home and every widget layout draw: the value to one decimal place or `—`, the provenance as stored, the reading time, the trend's SF Symbol and the status. `TimelinePlan` gives a widget's entries: one wherever the display changes in the next 31 minutes, and for the chart one every 5 minutes for 3 hours (glucose 10.1, 10.3, 11.1, 11.4).
- `GlucoseSchema` (`glucose_reading`, `glucose_state`, `glucose_health_writer`) in `Schema.all` and `SchemaCatalogue`, and `GlucoseIngestor`: one transaction per delivery that refuses a second `cgm` reading for a minute, marks the stored one disputed when the refused one is more than 3 tenths away, stores an Apple Health `bgl` sample once, drops LibreLinkUp and sensor readings at or before the delivered-through time unless the delivery is exempt, and stores the health anchor and writers. One unrecognised value stores nothing (glucose 1.1–1.4, 2.1–2.5, 3.3, 7.1, 7.2, 7.4).
- `GlucoseSnapshot`, its `merged(with:)` by the ingestor's rule, and `SharedContainer`, the `glucose/` directory of the App Group with `snapshot.json`, `widget-fetched.json`, `gate.json` and `gate.lock`. The snapshot is written by an atomic replace, readable after the first unlock, and a file of another version reads as no reading (glucose 7.5, 11.2, 11.5).
- `GlucoseSettings`: the hold window (5 to 30 minutes in steps of 5, 15 by default), the target range (3.0 to 6.0 and 6.1 to 15.0, 3.9 to 10.0 by default) and the `cgm` connection, under `glucose.settings`, with the hold window and target range in the export archive (glucose 8.2, 9.1, 9.2; records 12.1).
- `GlucoseService`, created in `MedataApp.init`: one `ValueObservation` over the readings of the last 3 hours, the latest of each provenance, the disputed count and the delivered-through time; on every change, and every settings change, it writes the snapshot and asks the widgets to reload. `current(at:)` and `current(at:in:)` give current glucose for now and for any instant (glucose 2.3, 7.5, 8.3, 10.2, 11.2).
- Package tests for the rules, the display and timeline plan, the ingestor, the snapshot, the settings and the service, with property tests for current glucose, the trend, the ingest rules and the merge against the ingestor; a model test that a new target range rebuilds the Graph.
- Glucose decisions Q22 (the `cgm` connection is LibreLinkUp until the user chooses) and Q23 (a delivery with no reading leaves the exemption and the delivered-through time for the next).

- `ExportArchive` in `MedataKit`: one zip of a copy of the database as it stood at one moment, every meal's files and a manifest with the format version and build stamp. The copy leaves out developer and internal tables and anything deleted, empties `sqlite_sequence` so no trace of a deleted record's `seq` is left, holds the settings kept outside the database in `exported_setting`, and no write waits for it. Each build empties `tmp/export/` first and throws if `tmp/export/` is removed while it runs; a file it cannot remove is logged. The archive unpacks to one folder, `medata-export-<stamp>/` (records 12.1–12.5, 12.8).
- Settings' Export row: builds the archive, shows the progress indicator while it does, hands it to the share sheet, removes it when the share completes or is cancelled, and shows `Export failed` when the build throws. A leftover archive is removed at launch (records 12.6–12.8).
- `ArtefactStore.files(meal:)`.
- Log lines with the time taken, as `ms`, for the first Records rows, the `Delete by Date…` count, a deletion, a Graph load and an export (`timeline_loaded`, `dates_counted`, `records_deleted`, `graph_loaded`, `export_built`), and `LogField.ms(since:)`.
- Package tests for the archive, opened with `unzip` and `sqlite3`, and size tests against 1,000,000 readings and 20,000 other records built by `EventSeeder`, which time the calls the app makes; each run keeps the database at `$TMPDIR/MedataSizeTests/seeded/medata.sqlite` for the checks on the phone (records 9.8, 10.12, 11.14). A 5 GB zip test runs with `MEDATA_LARGE_EXPORT=1`.
- `Period` in `Records`: one day, week or month of a calendar, with `previous`, `next` and `isCurrent`. With `Calendar.medata` a week starts on Monday and a clock-change day is 23 or 25 hours (records 1.6, 11.10).
- `EventLog.graphData`, which reads a period's readings, meals, intakes, doses and activities in one snapshot, both glucose series from `reading_kind_time` alone, and an activity that ends up to 999 minutes after the period (records 11.1, 11.6, 11.14).
- `GraphSeries.build`: the `cgm` line as segments broken where readings are more than 15 minutes apart, the `bgl` markers and whether they are joined, a bar for each meal or intake with a total, the grams axis, insulin markers, activity spans cut at the period's edges, and the glucose axis as automatic or fixed, where a fixed axis plots a higher reading at its top (records 11.2–11.6, 11.9).
- The Graph page: the `Day` / `Week` / `Month` control, previous, next and `Today` with the last two disabled on the current period, the three series buttons, one chart with the target band, activity, carbohydrate bars against a grams axis, the `cgm` line as one path with an element for each reading, `bgl` markers and an insulin strip, `no glucose data`, and in the Day range the day's meals, intakes and doses with `No records` when there are none (records 11.1–11.13).
- The Graph's options sheet: the series switches, the target band, and the glucose axis as `Auto` or `Fixed` with a maximum from 8 to 25 mmol/L, kept under `graph.carbs`, `graph.glucose`, `graph.insulin`, `graph.targetBand` and `graph.glucoseAxisMax` (records 11.8).
- `GraphModel`, which reads and builds a period off the main actor once per change of period, glucose axis or data, and reads again only for a change that can reach the period (records 1.4, 11.14).
- `EventText.units` and `EventText.targetRange`.
- The `graph` seed for Debug builds, which writes today's records.
- Package tests for periods, the graph reads with their query plan, and the series; model tests for `GraphModel`; UI tests for the Graph page.
- Deletion in `Records`: `DeletionScope` (rows by `seq`, a date range, or all, each of the last two bounded by the `HighWater` read with the count), and `EventLog.highWater`, `count` and `delete`, which removes the scope's rows from both tables in the caller's transaction and announces one change (records 1.5, 10.7, 10.12).
- `RecordDeletion` in `MedataKit`, the one deletion in the app: one transaction, then in the background a checkpoint that empties the write-ahead log, the removal of each deleted meal's files and developer collections and of `tmp/export/`, and a closure for training's outbox (records 10.8, 10.9, 10.11).
- `FileSweep`, run at every launch, which removes the files of meals no longer in the database (records 10.9).
- `SchemaCatalogue` in `MedataKit`: every table as `records`, `settings`, `developer` or `internal`, checked against the schema by a test (records 10.10).
- Deleting from the Records page: a swipe that reveals `Delete` on a single record's row; `Select` with marks, `Select All`, `Deselect All` and `Delete (n)`; `Delete by Date…` with a count that follows its dates; `Delete All Records…`; a confirmation that holds only `Delete 1 Record` or `Delete 31 Records`; the progress indicator while a deletion runs and `Delete failed` when it throws (records 10.1–10.6, 10.11).
- `MEDATA_REFUSE_DELETES` for Debug builds, which makes every deletion throw for the UI test, and the `dates` seed.
- Package tests for each scope, the high water, dependents, rollback, the change a deletion sends, the count's query plans, file removal and the sweep; model tests for marks and the date count; UI tests for the swipe, marks, both bulk deletions and a failed deletion.
- Timeline day pages in `Records`: `Calendar.medata(zone:)`, `EventLog.latestListedTime`, `timelineDay` and `timelineDays` (the one paging loop), and `Timeline.rows`, which lists a local day newest first and collapses each stretch of two or more `cgm` readings into a run that stays open while any reading the user opened is in it (records 1.6, 9.1, 9.3, 9.4).
- `EventText.valueLine` for each record type, a reading and a run, and `EventText.dateTime` in `en_IE` (`25 Aug 2026, 14:32`).
- The Records page: every record newest first with its symbol, value line and date and time; a filter menu by type kept under `records.filterOff`; runs that open and close in place; the empty state `No records`; a meal row pushes meal detail, a placeholder until estimation, and an editable row opens its editor (records 8.1, 9.1–9.7).
- A record that arrives or changes shows on Records with no action, and the topmost visible row stays where it is while the list is scrolled away from its top. The list is a `UICollectionView` list, since a SwiftUI `List` moved the visible rows (records 1.4, 9.5).
- `RecordRow` in `Shared/Components`, for Records and the Graph's Day list.
- `MEDATA_SEED` for Debug builds, which writes a set of records at launch for the UI tests.
- Package tests for day pages, paging, runs and their query plans; model tests for `RecordsModel`; UI tests for the Records page, the editor and the scroll position.
- `HandEntry` in `Records`: the one place the ranges of hand entry are checked, each a named constant whose upper bound is the entry field's maximum. It builds the draft for a carbohydrate intake, an insulin dose, a glucose reading and an activity, and refuses a value outside its range or a time later than the present moment (records 2.2, 3.2, 5.1, 6.1, 7.1–7.4).
- `HandEntry.edit`, `isEditable` on events and readings, and `EventLog.lastManualActivityKind`: an edit keeps a record's identity, mark and other modules' `detail` keys, and an insulin dose keeps its product name unless its kind changes (records 7.2, 8.1–8.4).
- `NumberEntry` in `Records` and `NumberField` in `Shared/Components`: digits enter from the right against fixed decimal places, an empty field is not a typed `0`, the first key replaces a prefilled value and a digit past the maximum is discarded (records 2.3–2.5).
- `Presets` in `Records`: quick-add presets as one JSON array under `records.presets` in `UserDefaults`, in alphabetical order, with the three starting presets written once so a deleted one does not return; and the row that hands them to the export (records 4.1, 4.2, 4.6).
- `ExportSetting` in `Platform`, so each module can supply the settings it keeps outside the database to the export.
- The entry sheet: the preset list, the carbohydrate, insulin, glucose and activity forms and the menu that switches between them, each with the record's time and a save control labelled with what it writes (`Save 62 g`, `Save 12 U bolus`, `Save 6.2 mmol/L`, `Save Walk 45 min`) and disabled until the values can be stored (records 2.1, 2.6, 2.7, 3.1, 3.3, 5.3).
- A tap on a preset writes a `quick add` intake and closes the sheet; `Save 62 g and add preset` asks for a name and saves both; presets are added, changed and deleted from the list through the preset editor (records 3.4, 4.3, 4.4).
- The entry sheet's editor of a stored record, with no mode menu, preset list or preset action (records 8.1).
- Package tests for hand entry, editing, number entry (with a seeded property test) and presets; model tests and UI tests for the entry sheet.
- The `Records` module with the `event` and `reading` tables and their three indices, registered as the first schema in `MedataKit` (records 1.1, 1.2).
- `EventLog` in `Records`: inserts, updates and reads of events and readings inside the caller's transaction, with times floored to the millisecond, the device's time zone and offset kept from the write, identities stored as text, and `detail` keys it does not know kept through an update (records 1.3, 1.7).
- `EventLog.changes()`: one `EventChange` per committed transaction, naming the streams (`RecordStream`) and the span of times it touched; a rolled-back transaction sends none (records 1.4, 1.5).
- `MedataApp` creates the one `EventLog` at start-up.
- Package tests for the Records schema, `EventLog` and its changes.
- `docs/running-in-xcode.md`: how to open, run, test and compare the tagged builds of a spec (`<spec>-<model>`, `<spec>-merge`) in Xcode.
- The Capture and Log dose launchers, App Intents in `Launchers` that run in the app in the foreground and open their destination as the matching link does; and `LogCarbsIntent`, which opens the intake presets for the glucose widget's `Carbs` button and is not offered to Shortcuts or Spotlight (platform 7.1, 7.2).
- Capture and Log dose in Siri, Spotlight and Shortcuts, through an `AppShortcutsProvider`.
- App-icon quick actions for Capture and Log dose; `SceneDelegate` opens them from a cold start and with the app running.
- The `MedataWidgets` extension with Capture and Log dose controls for Control Centre and the Lock Screen. It has its own Info.plist with the build stamp, the lint phase, and the app's App Group and Keychain access group.
- Package tests for each launcher's destination, unit tests that every intent runs in the app in the foreground, and UI tests for each quick action from a cold and a warm start.
- The Settings list: Glucose, Capture, Insulin, Remote estimation, Export, About and Developer, with Estimation log and Benchmark while developer mode is on; the rows follow the switch without a relaunch. Export is disabled until records supplies it, and the pages other specs own are empty at their inventory paths (platform 8.1).
- The Developer page: the Developer mode switch, the size of what developer mode has collected and `Delete collected data` behind a confirmation, shown with the switch on or off, and an empty slot for training's and estimation's developer settings (platform 4.4–4.8).
- The About page: one attribution per data source, taken only from the licence records supplied and shown in full, with `Model — licence not recorded` or `Food database — licence not recorded` for a record without a licence; the method paragraph; `Not a medical device`; the processing line, on-device or naming the remote provider and model; and the build stamp (platform 8.2–8.4).
- `LicenceRecord` and `RemoteEstimationStatus` in `Platform`. `LicenceRecord` decodes the record training's tools write; About gets no records and remote estimation off until training and estimation supply them.
- `MEDATA_RESET_DEFAULTS`, which makes a Debug build start with no stored settings, as on a first launch, for the UI tests.
- UI tests for the Settings rows, the Developer page and About, unit tests for About's wording, and package tests for decoding licence records.
- The `Tokens` module, mirroring `visual/MASTER.md`: colour tokens, text styles by role, the 4–48 pt spacing scale and the motion durations; tokens built on UIKit system colours build for iOS only (platform 9.1).
- `SaveButton` in `Shared/Components`: prominent glass tinted with the accent, disabled from the press until the surface has closed, success feedback and then dismissal only once the write returns, and `Couldn't save` beneath it when the write throws (platform 6.14–6.16, 9.5).
- The shared `.wide` and `.wideProminent` button styles, whose width and hit shape are on the label so the whole visible button responds (platform 9.8).
- `PermissionState` in `Platform` and `PermissionNotice` in `Shared/Components`: a denied feature shows its line with `Open Settings`; undetermined with no data shows `No data received`; granted shows nothing; the notice never asks for access (platform 3.6, 3.7).
- Info.plist usage lines for camera, Health read, Bluetooth, speech, microphone and the local network; none for the photo library, which nothing asks for (platform 3.4).
- `EstimatingMark` in `Shared/Components`: the brand mark's three strokes drawn in turn in the accent and repeated, its motion awaiting review (platform 9.6).
- Tests for `SaveButton`, `PermissionNotice` and the usage lines, and a UI test that launching raises no permission request.
- `Storage` in `Platform`: the one SQLite database at `Application Support/Medata/medata.sqlite`, in WAL mode with foreign keys and `secure_delete` on for every connection, protected until first unlock on iOS. Every module's schema runs as one GRDB migration; when it changes, the database is erased and `meals/` and `developer/` are emptied. A database that cannot be opened throws and erases nothing (platform 1.1, 1.4, 1.5).
- `developer/` is created excluded from device backups (platform 2.6).
- `ArtefactStore` in `Platform`: a meal's files in `meals/<meal id>/`, written atomically; writing a name that exists throws and leaves the file as it was (platform 1.2, 1.3).
- `DeveloperMode` and `DeveloperCollector` in `Platform`: the switch, stored under `developerMode` and off by default, and the collected size and deletion, which reach every collector with the switch on or off (platform 4.4–4.8).
- `Credentials` and `CredentialKey` in `Platform`: Keychain generic passwords in the access group shared with the widgets, readable after first unlock and kept to this device (platform 3.1–3.3).
- `Log` and `LogField` in `Platform`: `event=<event> key=value` lines in the system log, from a closed set of fields, and the launch line with the build stamp, configuration, model source and developer mode (platform 2.5, 5.2, 5.3).
- App start-up: `MedataApp.init` logs the launch line and creates the storage, artefact store and developer mode; when the database cannot be opened the app shows only `Medata's data could not be opened.`
- `Schema.all` in `MedataKit`, the list of every module's schema, empty until records adds the first.
- Tests for each of these, including a Keychain round-trip and the start-up failure screen on the simulator.
- `Destination(url:)` in `Navigation`: the six `medata://` links for capture, carbohydrate, insulin, glucose and activity entry and the Graph; a carbohydrate link opens the preset list, any other scheme gives nil, and query items and further path components are ignored (platform 6.7–6.9).
- `AppRouter` in `Navigation`, the one record of the selected tab and of every sheet and cover. A link to another destination closes what is presented, top-down, and then opens; behind a surface that holds work, it waits until that surface closes, and the latest such link wins; the same link again changes nothing (platform 6.2–6.6, 6.10–6.12). It has unit tests for each row of the design's `open` table and a seeded property test.
- The app shell: a tab bar with Home, Graph, Records and Settings and Capture as the prominent tab; Capture opens a full-screen cover with `Close` and returns to the earlier tab; the app is dark whatever the device's appearance, with a neutral accent colour (platform 6.1–6.3, 9.4, 9.5).
- The `medata` URL scheme: links open their destination from a cold or warm start, entry links open the entry sheet in their mode, and unknown links are dropped.
- The `.pageSheet` modifier, through which a page presents its own sheets so the router can close them.
- Empty Home, Graph, Records, Settings, Capture and entry pages at their inventory paths, filled later by the specs that own them.
- UI tests for the tab bar, the capture cover, dark rendering and links.
- The `Medata` Xcode project with the app, unit-test and UI-test targets in synchronised folders, Debug and Release xcconfigs, Info.plists and entitlements in `Config/`, and an app that launches to an empty window.
- The `MedataKit` package for iOS 27 and macOS 27 with the `Platform` (GRDB), `Tokens`, `Navigation`, `Launchers`, `WidgetShared` and `MedataKit` modules and their test targets.
- A `Makefile` with `debug`, `debug-stub`, `release`, `test` and `lint`.
- The build stamp `<sha>[-dirty]-<YYYYMMDD-HHMMSS>` in the app's Info.plist and `BuildInfo` in `Platform` (platform 5.1).
- Release build checks: `MODEL_STUB` fails a Release build, and so does a model that `Config/bundled.json` lists but `Resources/` lacks (platform 4.2, 4.3).
- SwiftLint rules, run as a build phase, for colours outside `Tokens`, network use outside `LibreLinkUp` and `RemoteEstimation`, and device identifiers or location; `make lint` also scans the tracked files for secrets with gitleaks (platform 2.3, 2.4, 3.1, 9.2).
- Shell tests for the build scripts and lint fixtures, run by `make test`.
- A root `README.md` with the coloured logo and the app's name.
- Design drafts for records, glucose, dosing, estimation and training.
- The design of estimation's volume step: the shape-model contracts, the resting surface, the six methods as a depth image, a scale and a plane, the card, points placed from two photos, the estimate order, confidence, remote application and model sources (estimation Decision 7, Q42 to Q47).
- The rest of the training design: further datasets, the calibration fit, the benchmark by method and tier, shape-model tooling with the scale threshold, the estimate-order command and the model host (training Q41 to Q46).
- `Estimate order` on the Capture settings screen, which lets the user rearrange the methods (estimation 13.12).
- The step in progress on the estimating screen: `Finding food`, `Measuring`, `Working out` (estimation 2.5).
- Sources E14 to E16 in `docs/references.md`, with what was measured on the `research` captures.
- Task lists for records, glucose, dosing, estimation and training.
- The FreeStyle Libre 3+ as the only sensor, with its link and pairing types defined; trend symbols and the age format.
- Estimation methods `fused` and `stereo`, blends, and an estimate order per capture path decided by a paired test on weighed meals.
- A confidence tier taken from a bound measured on weighed meals.
- Remote answers applied whole or by name, held behind `Use <model tag>` until the order places them.
- Training rules for the pooled calibration fit, the measured bound, replay parity and the report of what estimates missed.
- A ledger of sources for estimation and training in `docs/references.md`.

### Changed

- The ingest's `delivery_ingested` log line is replaced by `ingest` and its three count lines.
- Records' glucose rows draw their value in its status colour and follow a change of the target range.
- `PermissionNotice` takes the line shown when nothing has been received, so Apple Health shows `No readings received`.
- The widget extension links `Tokens`.
- UI tests find Home by its container identifier and scope the entry mode menu's items, since Home's grid has buttons of the same names.

- The background refresh task runs `GlucoseSources.refreshInBackground()`, which waits for the launch's own fetch before LibreLinkUp's, so the task does not end while that fetch runs.
- `LibreLinkUpSource.start()` publishes its status before it fetches, so a selected source no longer reads `Not selected` until the fetch returns.

- `GlucoseRules.milliseconds` is public, so `LibreLinkUp` compares times by the same rule as the snapshot's merge.

- The Graph takes its target range from Glucose settings and rebuilds when it changes (glucose 9.1, 9.2).
- `Date(milliseconds:)` and `Date.milliseconds` in `Records` are public, so `Glucose` stores its own times by the same conversion as the records.
- The export archive holds `glucose_reading` beside `event` and `reading`.
- `docs/agent-notes/platform-build.md` records that a UI test stopped at the 180-second allowance has been seen not retried, which fails `make test`.

- `make test` gives each app test 180 seconds and runs a failed test once more, so a UI test that stops at XCTest's idle wait costs three minutes and a retry, not the run. `docs/agent-notes/platform-build.md` (Test limits) records the failure and where the limits depart from good practice.
- The specs and agent notes no longer point at `specs/tasks.md` or `specs/_source/`. The open question on dosing 15.3 (the best default time for carbohydrate entered after a low) is stated in the dosing design's Not yet designed table with what closes it, and task 17.2 and decision Q43 point there. The glucose design names the earlier Libre 3+ work on the `research` branch as the sensor work's starting point.
- `.gitignore` ignores `Medata.xcodeproj/project.xcworkspace`, the workspace Xcode regenerates, in place of two rules that matched nothing (`MeData/MeData.xcodeproj/project.xcworkspace/`) or repeated `xcuserdata/` (`*.xcworkspace/xcuserdata/`).
- `Delete by Date…` starts its first count when the page appears, not when its model is made: the sheet's content is rebuilt at each render of Records, and a model made then and thrown away still read the database and logged `dates_counted`.
- `GraphSeries.build` takes the target range as an optional, since the app has none to give until glucose is built; the automatic axis then follows the readings alone (records design, Graph).
- The UI tests' `close` waits for a sheet's Close button to stop moving before it taps it. A tap made while the sheet was still sliding in from a cold start left the sheet open.
- `MedataApp` holds the one router as a static, which `SceneDelegate` reads; the views and intents share the same router as before.
- Copy-phase stripping is off in both configurations, so embedding the signed widget extension builds without warnings.
- The link and quick-action UI tests share one set of helpers for checking and closing a destination.
- The shell and link UI tests find Settings by its list now that it is built.
- The platform design's Capture tab keeps its own selection: its empty tab view opens the cover, and the earlier tab is selected again as the cover starts to close. On the iOS 27.3 simulator, a selection setter that refused Capture showed Capture selected for about 130 ms at the tap.
- The first build's segmenter is retrained with the `research` R16 recipe; no checkpoint is carried and `lineage.py adopt` is gone (training Q47).
- Deleting a record removes every snapshot that names it, through one deletion entry point; glucose readings have their own table.
- Settings other specs keep, and the quick-add presets, live in `UserDefaults`; the starting presets are constants in the code.
- The Lock Screen refresh acts once the phone is unlocked.
- Record bounds are 1,000,000 glucose readings and 20,000 other events.
- Model size is reported, not limited; each shape model has 30 s, and no time is set for the whole wait.
- One estimate has no memory figure; it must complete without the system ending the app (estimation 14.4).
- The platform design names the `LibreLinkUp` module, the widget's `LogCarbsIntent`, three bundled models, and foreign keys and secure delete on the database.
- The dose rules carry no allowance, guard or prompt for incomplete records (dosing Q44).
- Estimation and training requirements are approved.
- Fixes from the review of the six designs as a set: one `EventLog` that also announces deletions, child tables keyed by their owner, identities bound as text, a checkpoint after each deletion, runs of `cgm` readings only, the food finder run before the volume step, a build that works with no reconstruction model, and one attempt record shared by estimation and training.
- Dosing's insulin settings and scheduled doses live in `UserDefaults`; its tables hold only what belongs to records.
- Depth Pro as published is the first bundled reconstruction model (estimation Q42).
- In 2-view a part of a food counts where it falls on any food or outside the oblique frame, and `scaled` is sized by distance (estimation 4.5, Q48).
- The six designs are approved as a set.
- The six task lists are approved.


### Removed

- `specs/_source/`, the domain files the six specs were written from, and `specs/tasks.md`, the ledger of that rewrite. Both remain in history at commit `16ca481`.

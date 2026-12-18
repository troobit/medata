# Changelog

## [Unreleased]

### Added

- The Records page: every meal, intake, insulin dose, glucose reading and activity, newest first, each row with its type's symbol, its value line (`47 g carbs · ≈ 214 g`, `17 g · 2.2 std · quick add`, `12 U · Bolus`, `6.2 mmol/L · cgm`, `Walk 45 min`) and its date and time in `en_IE` (records 9.1). Two or more `cgm` readings with no other listed record between them show as one row, `cgm · 31 readings` with the first and last times, which opens in place and stays open as readings join or split it (records 9.3, 9.4).
- The Records filter menu, `Meals`, `Carbs`, `Insulin`, `bgl`, `cgm` and `Activity`, kept under `records.filterOff`; its symbol is filled while any type is off (records 9.2). `No records` when nothing matches (records 9.7).
- A meal row pushes meal detail, an empty page until estimation fills it; an editable row opens its editor, with no mode menu, preset list or preset action (records 8.1, 9.6).
- Records follows every write to the event log, reading again only the days a change touches; while the list is scrolled away from its top, the topmost visible row keeps its place as records arrive above it (records 1.4, 9.5). The list is a `UICollectionView` list, since a SwiftUI `List` moves the visible rows down on an insert above them.
- Timeline day pages in `Records`: `Calendar.medata(zone:)`, `EventLog.latestListedTime`, `EventLog.timelineDay` and `Timeline.rows`. Paging seeks each listed stream's latest time, so a day with nothing listed is never read; each read is answered from `event_stream_time` or `reading_kind_time` with no table scan and no temporary b-tree (records 1.6, 9.1, 9.8).
- `RecordRow` in `Shared/Components`, which takes a reading's value through a closure for glucose's status colour; `EventText` value lines, dates and times, and run lines.
- `MEDATA_RECORDS`, which makes a Debug build start from an empty database holding the records a JSON array names, for the UI tests.
- Package tests for day pages, runs, order, open runs, paging, clock-change days and the query plans, and for the value lines; app tests for `RecordsModel`; UI tests for the rows, the filter across a relaunch, runs, the empty state, meal detail, the editor, and the scroll position when a record arrives above.

- The entry sheet's four modes, carbohydrate, insulin, glucose and activity, opened from their links and switched by a menu in the title. Carbohydrate opens on the quick-add presets: a tap writes the intake marked `quick add` and closes the sheet; `Enter amount` shows the amount form, with `Save 62 g` and `Save 62 g and add preset`, which asks only for the preset's name. Insulin and glucose open with the number pad showing; activity opens on the kind of the last activity entered by hand. Every form has a time that cannot be later than now, and a record whose time was not set is stored at the instant of saving (records 2.1–2.7, 3, 4.3, 5–7).
- Editing a stored record on its own form, with no mode menu, preset list or preset action; identity, mark and time are kept, and a dose keeps its product unless its kind changes (records 8). Nothing opens the editor until the Records page does.
- `HandEntry` in `Records`, the one place hand-entry ranges are checked: carbohydrate 1–999 g, or from 0 g with alcohol; protein and fat 0–999 g; alcohol 0.1–30.0 standard drinks; insulin 1–60 U, bolus or basal; glucose 1.0–30.0 mmol/L; activity minutes 1–999. An empty optional value is stored as absent and a typed `0` as zero; a time later than now is refused (records 2.2, 3.2, 5.1, 6.1, 7.1–7.3).
- `NumberEntry` in `Records` and `NumberField` in `Shared/Components`: digits typed from the right against fixed decimal places, delete to empty, a value the field opens with replaced by the first digit, and keystrokes past the maximum discarded (records 2.3–2.5).
- Quick-add presets in `UserDefaults` under `records.presets`, in alphabetical order, with `A pint`, `🥣 Weetbix` and `Chips` written once at first use; the preset list adds, renames, changes and deletes them (records 4). `ExportSetting` in `MedataKit`, with one row for the presets, for the export archive.
- `EventText` in `Records` for the save labels (`Save 12 U bolus`, `Save 6.2 mmol/L`, `Save Walk 45 min`).
- Package tests for `HandEntry`, `NumberEntry` (with a seeded property test), `Presets` and `EventText`; app tests for the forms, including the interaction counts of records 2.7; UI tests for the modes, the number pad, delete, a glucose save in four touches and a preset tap.
- The `Records` module with the `event` and `reading` tables and the `event_stream_time`, `event_time` and `reading_kind_time` indices, listed first in `Schema.all`. Event types, kinds, marks and `detail` keys are open text, so a build that adds an event type opens the stored database untouched (records 1.1, 1.2).
- `EventLog` in `Records`: inserts, updates and reads of events and glucose readings inside the caller's transaction. Times are stored in whole milliseconds UTC; each record keeps the device's zone name and offset at the write, which an update cannot change; an update changes only an event's time, value, kind and `detail`, or a reading's time and value; records at one instant read in insertion order. `changes()` sends one `EventChange`, with the streams and time span written, per committed transaction and none for a rollback (records 1.3–1.5, 1.7, 8.2).
- `MedataApp.init` creates the one `EventLog`.
- Package tests for the schema and `EventLog`, including a seeded round trip of whole milliseconds through insert, read and update.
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

- The records design names the filter-class type `RecordStream`, since `Stream` is ambiguous with Foundation's `Stream` (records Q21).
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


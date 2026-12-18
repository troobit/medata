# Changelog

## [Unreleased]

### Added

- The launchers Capture and Log dose as App Intents in the `Launchers` module, offered to Siri, Spotlight and Shortcuts and as app-icon quick actions; each opens its destination as a link does. `LogCarbsIntent` opens the preset list for the glucose widget's `Carbs` button (platform 7.1, 7.2).
- The `MedataWidgets` extension target with a Control Centre and Lock Screen control for each intent, its own Info.plist, the stamp and lint build phases, and the app's App Group and Keychain access group.

- The Settings tab: rows for Glucose, Capture, Insulin, Remote estimation, Export, About and Developer, with Estimation log and Benchmark while developer mode is on. Export is disabled until records supplies its action, and the pages other specs own are empty (platform 8.1).
- The Developer page: the Developer mode switch, the size of what developer mode has collected and `Delete collected data`, with the switch on or off (platform 4.4, 4.7, 4.8).
- The About page: an attribution for each source in the build's licence records, the method paragraph, `Not a medical device`, the processing line and the build stamp. `LicenceRecord` and `RemoteEstimationStatus` are in `Platform` (platform 8.2 to 8.4).

- The `Tokens` module: the colours, the 4 to 48 pt spacing scale, the motion animations and the text styles of `visual/MASTER.md`, with `onAccent` added for a label on the accent (platform 9.1).
- `SaveButton`, the one control that saves a record and the only one in the accent: disabled while its write runs, success feedback and dismissal only after the write returns, `Couldn't save` beneath it when the write throws (platform 6.14 to 6.16, 9.5).
- The `largeGlass` and `largeGlassProminent` button styles, whose whole visible area responds to touch (platform 9.8).
- `PermissionState` and `PermissionNotice`: a denied permission shown with `Open Settings`, and `No data received` where the system does not reveal a denial (platform 3.5 to 3.7).
- Usage strings for camera, photo-library add, Health read, Bluetooth, speech, microphone and the local network (platform 3.4).
- `EstimatingMark`, the brand mark drawn stroke by stroke while an estimate is computed (platform 9.6).

- `Storage`: one SQLite database at `Application Support/Medata/medata.sqlite`, opened in WAL mode with foreign keys and `secure_delete` on. A build whose schema differs from the stored one starts empty, and empties `meals/` and `developer/` with it (platform 1.1, 1.4, 1.5).
- `ArtefactStore`: a meal's files at `meals/<meal id>/`, each written once and never replaced (platform 1.2, 1.3).
- `DeveloperMode` and `DeveloperCollector`: the developer switch, off by default and kept under `developerMode`, with the size and deletion of what collectors hold available whether it is on or off. `developer/` is excluded from device backups (platform 2.6, 4.4, 4.7, 4.8).
- `Credentials`: Keychain generic passwords in the access group shared with the widgets, readable after the first unlock, on this device only (platform 3.1 to 3.3).
- `Log` and `LogField`: diagnostic lines of `event=<name>` and `key=value` fields from a closed set, and a launch line with the stamp, configuration, model source and developer mode (platform 2.5, 5.2, 5.3).
- App start-up creates the storage, the artefact store and developer mode and logs the launch line; a database that cannot be opened shows `Medata's data could not be opened.` and nothing else.

- The navigation shell: a tab bar with Home, Graph, Records and Settings and Capture as the prominent tab, the capture cover, the entry sheet, and the `.pageSheet` modifier for a page's own sheets, all driven by one `AppRouter` in the `Navigation` module (platform 6.1 to 6.6, 6.10 to 6.12).
- The links `medata://capture`, `medata://entry/carbohydrate`, `medata://entry/insulin`, `medata://entry/glucose`, `medata://entry/activity` and `medata://graph` (platform 6.7 to 6.9).
- The app renders dark whatever the device's appearance, with a neutral global tint (platform 9.4, 9.5).

- The app skeleton: `Medata.xcodeproj` with the `Medata`, `MedataTests` and `MedataUITests` targets, the `MedataKit` package with its `Platform`, `Tokens`, `Navigation`, `Launchers`, `WidgetShared` and `MedataKit` modules, and a `Makefile` with `debug`, `debug-stub`, `release`, `test` and `lint`.
- The build stamp `<short sha>[-dirty]-<YYYYMMDD-HHMMSS>` in the app's Info.plist, read as `BuildInfo.stamp` (platform 5.1).
- Release build checks: a build with `MODEL_STUB` defined fails, and so does one missing a model that `Config/bundled.json` lists (platform 4.2, 4.3).
- SwiftLint rules for colours outside `Tokens`, network use outside `LibreLinkUp` and `RemoteEstimation`, and device identifiers or location, with a gitleaks secret scan in `make lint` (platform 2.3, 2.4, 9.2).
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


# Platform Settings: the Settings list, Developer and About

How `specs/platform/tasks.md` tasks 19–20 are built, and what is not obvious from the code. Pages are in `Medata/Pages/Settings/`; tests in `MedataUITests/SettingsTests` and `MedataTests/AboutPageTests`.

## Settings list (`SettingsPage.swift`)

- `SettingsPage.Row` is the one table of rows: its `CaseIterable` order is the order shown, `Row.shown(developerMode:)` drops Estimation log and Benchmark while developer mode is off, and `Row.page` maps each row to the page it pushes. `SettingsPage` has its own `NavigationStack`, whose path `RootTabs` keeps so that Home can open a page of it, and the `List` carries the accessibility identifier `SettingsPage`, so in UI tests the page is `app.collectionViews["SettingsPage"]`, not a static text. Each row carries `Row.identifier`, `SettingsRow.<case>` from the enum's raw value, so the UI tests find rows by identifier and adding a row means one enum case and one entry in the tests' lists.
- `DeveloperMode` reaches the pages through the environment (`MedataApp` puts it on `RootTabs`). The list re-reads `isOn` on every render, so the developer rows come and go without a relaunch.
- Export is `Pages/Settings/ExportRow.swift`, which carries its own identifier (`records-export.md`). `SettingsPage` takes the `ExportArchive` from `RootTabs`.
- Glucose settings (`glucose-surfaces.md`), Insulin settings (`dosing-insulin-settings.md`) and Capture settings (`estimation-meal-pages.md`) are built. The pages owned by later tasks (`RemoteEstimation/RemoteEstimationSettingsPage`, `EstimationLog/EstimationLogPage`, `Benchmark/BenchmarkPage`) are empty: each shows its name with its type name as the accessibility identifier. Type names carry `Settings` where the bare name would clash with another page (`CapturePage`).

## Developer (`Developer/DeveloperPage.swift`)

- The switch binds straight to `DeveloperMode.isOn` (`@Bindable` in `body`). Turning it off calls nothing.
- Identifiers: the `List` is `DeveloperPage`, the switch `DeveloperModeSwitch`, the size `CollectedData`, the delete button `DeleteCollectedData`. About's `List` is `AboutPage`.
- `Collected data` shows `collectedBytes()` formatted with `.byteCount(style: .file)` (`Zero KB` with no collectors). The value is read on appear and after a delete, not observed: collectors are not observable.
- `Delete collected data` asks through a `.confirmationDialog` (the task and `components.md` name it). A throw is logged as `event=delete_collected_failed code=<domain>.<code>`, and the size is read again, so what a failed collector kept stays visible.
- `developerSettings` is the slot for the other specs' developer rows. It holds estimation's `Oblique tilt unlocked` and `Depth sensor off` while developer mode is on (`estimation-meal-pages.md`); training's `TrainingRows` join it.

## About (`About/AboutPage.swift`)

- Inputs: `modelLicences`, `foodDatabaseLicences` (both `[LicenceRecord]`) and `remoteEstimation` (`RemoteEstimationStatus`). Two lists rather than one so that a record with `note` gives `Model — licence not recorded` or `Food database — licence not recorded` (`visual/pages/about.md`): the record's JSON does not say what carries it. `SettingsPage` passes `[]`, `[]`, `.off` until training and estimation supply them.
- `attributions` gives one line per source, the source's `attribution` as recorded, in the order supplied. A line repeated across records (a dataset behind both a model and the calibration in the food database) shows once. A source with an empty `attribution` shows `<name> — <licence>`, which is about.md's rule for a licence outside its list.
- `legalLines` and `method` are static, so `AboutPageTests` checks the wording without a UI test. The processing line is requirement 8.3's and about.md's: `All processing is on-device where possible.`
- The method paragraph is prose written from the Method line of about.md. While remote estimation is on, one sentence naming the provider and model tag is appended.

## Platform types

- `LicenceRecord` (`Platform/LicenceRecord.swift`) is `Codable` and matches the JSON training's tools write: `sources` (each `name`, `kind`, `version`, `licence`, `attribution`), `strictest`, and optional `note`. `LicenceRecordTests` decodes both forms. Estimation's design gives `FoodDatabase.licence` as `[LicenceRecord]`, while training's says the database holds one record; About takes a list either way.
- `RemoteEstimationStatus` is `.off` or `.on(provider:modelTag:)`, which is what About's copy needs. Estimation's design (13.8) also gives the Settings row a display name; that is estimation's to add when it supplies the status.

## UI tests

- `MEDATA_RESET_DEFAULTS` in the launch environment makes a Debug build remove its `UserDefaults` persistent domain before anything reads it, so a test starts as a first launch. Launch arguments (`-developerMode NO`) cannot do this: the argument domain overrides the value the switch then writes.
- A `Toggle` in a list row is toggled with `app.switches["DeveloperModeSwitch"].switches.firstMatch.tap()`, the switch itself rather than the middle of the row.
- Elements are found by identifier. About's legal lines and method are found by their text, because that copy is what the test checks.
- `LabeledContent("Build", value: stamp)` reaches XCUITest as one static text labelled `Build, <stamp>`.
- Rows are read in order by sorting the `SettingsRow.` buttons of `collectionViews["SettingsPage"]` by `frame.minY`. `testEachRowOpensItsPage` taps every row but Export with developer mode on and waits for the page's identifier. A `List` builds only the rows on screen, so this works while every row fits.

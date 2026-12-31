# Platform Settings: the Settings list, Developer and About

The Settings tab is a list of rows, each opening a page. This note covers the list itself, the Developer page and About, in `Medata/Pages/Settings/`; tests are `MedataUITests/SettingsTests` and `MedataTests/AboutPageTests`. The rules are [platform, Settings and About](../../specs/platform/requirements.md#8-settings-and-about).

The other pages have their own notes: Glucose ([glucose-surfaces.md](glucose-surfaces.md)), Capture ([estimation-review-detail.md](estimation-review-detail.md)), Insulin ([dosing-insulin-settings.md](dosing-insulin-settings.md)), Remote estimation ([estimation-remote.md](estimation-remote.md)), Food lookup ([lookup.md](lookup.md)), Export ([records-export.md](records-export.md)), Voice ([voice-settings.md](voice-settings.md)), the Estimation log ([training-record.md](training-record.md)) and the Benchmark ([training-benchmark.md](training-benchmark.md)).

Numbers such as 8.3 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/platform/decision_log.md).

## Settings list (`SettingsPage.swift`)

- `SettingsPage.Row` is the one table of rows: its `CaseIterable` order is the order shown, `Row.shown(developerMode:)` drops Estimation log and Benchmark while developer mode is off, and `Row.page` maps each row to the page it pushes. `SettingsPage` has its own `NavigationStack`, whose path `RootTabs` keeps so that Home can open a page of it, and the `List` carries the accessibility identifier `SettingsPage`, so in UI tests the page is `app.collectionViews["SettingsPage"]`, not a static text. Each row carries `Row.identifier`, `SettingsRow.<case>` from the enum's raw value, so the UI tests find rows by identifier and adding a row means one enum case and one entry in the tests' lists.
- `DeveloperMode` reaches the pages through the environment (`MedataApp` puts it on `RootTabs`). The list re-reads `isOn` on every render, so the developer rows come and go without a relaunch.
- Food lookup follows Remote estimation and opens `FoodLookup/FoodLookupSettingsPage.swift`, below.
- Export is `Pages/Settings/ExportRow.swift`, which carries its own identifier. `SettingsPage` takes the `ExportArchive` from `RootTabs`.
- The Remote estimation row also shows the selected model's name while its switch is on. Page types carry `Settings` where the bare name would clash with another page (`CapturePage`).

## Food lookup (`FoodLookup/FoodLookupSettingsPage.swift`)

- One `LookupSettings` value is bound to both switches and to `Online wait`, and written at each change. The wait's picker offers `LookupSettings.waits`; a stored value that is none of them reads as 8. `Use my location` is disabled while `Online lookup` is off and keeps its value; the service ignores it then.
- Turning `Use my location` on calls `AppModels.places.requestPermission()`, which the system answers with a question once and at once afterwards. `PermissionNotice` shows whenever access is denied, whatever the switch says, and is read again when the app comes to the front.
- The key's field is `KeyField` (`Shared/Components/`), the Remote estimation page's too. It commits by return, by leaving the field and by leaving the page, through `CredentialStore.setTypedKey`, which trims the text and deletes the key where there is none.
- The model's line reads `AppModels.remote.atTap()`, so it says `No remote model set up` while remote estimation is off or its model has no key.
- Identifiers: `FoodLookupPage`, `OnlineLookupSwitch`, `UseLocationSwitch`, `FoodDataCentralKey`, `LookupModel`. A UI test that types a key sets `MEDATA_CAPTURE`, which keeps keys in memory; without it the key goes into the simulator's Keychain and stays for the next test. The permission too is the simulator's, so the test resets it before it launches.

## Developer (`Developer/DeveloperPage.swift`)

- The switch binds straight to `DeveloperMode.isOn` (`@Bindable` in `body`). Turning it off calls nothing.
- Identifiers: the `List` is `DeveloperPage`, the switch `DeveloperModeSwitch`, the size `CollectedData`, the delete button `DeleteCollectedData`. About's `List` is `AboutPage`.
- `Collected data` shows `collectedBytes()` formatted with `.byteCount(style: .file)` (`Zero KB` with nothing collected). The value is read on appear and after a delete, not observed: collectors are not observable.
- `Delete collected data` asks through a `.confirmationDialog`. A throw is logged as `event=delete_collected_failed code=<domain>.<code>`, and the size is read again, so what a failed collector kept stays visible.
- `developerSettings` holds the `Capture bundles` switch, estimation's developer switches, the `Model wait` picker (`ModelWait`, a button whose label ends in the value chosen) and the model host's rows. The model host's are the page's last and can be below the screen: a UI test scrolls to them.
- `TrainingRows` is beside `Collected data`, one row for each kind (`Collected.<kind>`, as `Notes, 3 · 1.2 MB`), with the switch on or off ([training-notes.md](training-notes.md)).

## About (`About/AboutPage.swift`)

- Inputs: `modelLicences`, `foodDatabaseLicences` (both `[LicenceRecord]`) and `remoteEstimation` (`RemoteEstimationStatus`). Two lists rather than one so that a record with `note` gives `Model — licence not recorded` or `Food database — licence not recorded` (`visual/pages/about.md`): the record's JSON does not say what carries it. `SettingsPage` passes the model licences `CaptureServices` read at its load checks (from `RootTabs`, through `SettingsPage.modelLicences`), the food database's own, and `AppModels.remote.status`.
- `attributions` gives one line per source, the source's `attribution` as recorded, in the order supplied. A line repeated across records (a dataset behind both a model and the calibration in the food database) shows once. A source with an empty `attribution` shows `<name> — <licence>`, which is about.md's rule for a licence outside its list.
- `legalLines` and `method` are static, so `AboutPageTests` checks the wording without a UI test. The processing line is requirement 8.3's and about.md's: `All processing is on-device where possible.`
- The method paragraph is prose written from the Method line of about.md. While remote estimation is on, one sentence naming the provider and model tag is appended.

## Platform types

- `LicenceRecord` (`Platform/LicenceRecord.swift`) is `Codable` and matches the JSON training's tools write: `sources` (each `name`, `kind`, `version`, `licence`, `attribution`), `strictest`, and optional `note`. `LicenceRecordTests` decodes both forms. `FoodDatabase.licence` is a list of them.
- `RemoteEstimationStatus` is `.off` or `.on(provider:modelTag:modelName:)`. About's copy uses the provider and the tag; the name is the one the Settings row shows.

## UI tests

- `MEDATA_RESET_DEFAULTS` in the launch environment makes a Debug build remove its `UserDefaults` persistent domain before anything reads it, so a test starts as a first launch. Launch arguments (`-developerMode NO`) cannot do this: the argument domain overrides the value the switch then writes.
- A `Toggle` in a list row is toggled with `app.switches["DeveloperModeSwitch"].switches.firstMatch.tap()`, the switch itself rather than the middle of the row.
- Elements are found by identifier. About's legal lines and method are found by their text, because that copy is what the test checks.
- `LabeledContent("Build", value: stamp)` reaches XCUITest as one static text labelled `Build, <stamp>`.
- Rows are read in order by sorting the `SettingsRow.` buttons of `collectionViews["SettingsPage"]` by `frame.minY`. `testEachRowOpensItsPage` taps every row but Export with developer mode on and waits for the page's identifier. A `List` builds only the rows on screen, so this works while every row fits.

# Platform services: storage, artefacts, developer mode, credentials, logging, start-up

The parts every other module stands on: the database file, the folders of photos and other files, the developer mode switch, secrets in the Keychain, the log, and what happens at launch. Sources are in `Packages/MedataKit/Sources/Platform/` and `Medata/App/` (`MedataApp.swift`, `AppData.swift`); tests in `Tests/PlatformTests/`, `MedataTests/CredentialsTests` and `MedataUITests/StartupTests`. The rules are [platform 1 to 5](../../specs/platform/requirements.md#1-storage).

Numbers such as 1.3 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/platform/decision_log.md).

## Files on disk

- `URL.medataDirectory` is `Application Support/Medata/`. `Storage`, `ArtefactStore` and the app all take this directory; the names inside it (`medata.sqlite`, `meals/`, `developer/`) are in the internal `Layout` enum.
- `Storage.init` does all the filesystem set-up, in this order: create `Medata/` (iOS file protection `completeUntilFirstUserAuthentication`), open the `DatabasePool`, migrate, empty `meals/` and `developer/` if the schema changed, then create `developer/` and set `isExcludedFromBackup`. Everything after the open runs only if the open succeeded, so a throw (device locked since restart, damaged file) erases nothing.
- `developer/` is created by `Storage`, not `DeveloperMode`, so the one initialiser that can throw does all the file work and `DeveloperMode` needs no directory. Emptying removes the contents and keeps the folder, so the backup flag survives.
- New files in a directory take its protection class, so the WAL and SHM files are covered by the class on `Medata/`; the database file also gets it explicitly when first created.

## Storage

- One GRDB migration named `schema` that runs every function in `Schema.all` (`MedataKit/Schema.swift`; the first is `EventLog.schema`, see [records-event-log.md](records-event-log.md)). `eraseDatabaseOnSchemaChange` is on. GRDB does not report whether it erased, so `Storage` calls `migrator.hasSchemaChanges` first (the same check GRDB repeats inside `migrate`) and empties the folders when it was true.
- `hasSchemaChanges` is false for a fresh file (no migration applied yet), so a first launch empties nothing.
- `secure_delete` is set in `prepareDatabase`, which runs on every connection, readers included; foreign keys are GRDB's default and are set explicitly too. Both are tested on a reader and the writer.
- A file of garbage bytes makes `DatabasePool.init` throw (SQLITE_NOTADB when it sets WAL). The test uses that to stand in for "cannot be opened".
- Tests close the pool (`database.close()`) before reopening, as a relaunch would.
- `#expect(try …)` inside a trailing closure passed to a `throws` parameter does not compile ("errors thrown from here are not handled"): the macro's `try` does not make the closure throwing. Tests open `Storage` directly instead of through a closure helper.

## ArtefactStore

- `write` writes the bytes to a hidden name (`.<uuid>`) in `meals/<id>/`, then `FileManager.linkItem` (link(2)) gives them the real name, and a `defer` removes the hidden name. link(2) fails with EEXIST and never replaces a file, so "throws and leaves the first file" (1.3) and "a reader sees all or nothing" hold in one atomic step. Staging in the same folder keeps the file on one volume with the folder's protection class.
- `FileManager.moveItem` does not serve: it checks that the destination exists before the rename, which is two steps, and rename(2) itself replaces. `Data.write(options: [.atomic, .withoutOverwriting])` cannot be used: Foundation traps with `withoutOverwriting is not supported with atomic`.
- A crash between the write and the `defer` can leave a hidden `.<uuid>` file in a meal folder; `deleteAll(meal:)` removes it with the folder.
- Folder names are `UUID.uuidString` (upper case). `mealsWithFiles` ignores names that are not UUIDs. `deleteAll` of a meal with no folder succeeds.

## DeveloperMode

- `@MainActor @Observable`, but `isOn` is a computed property over `UserDefaults` (key `developerMode`) with manual `access(keyPath:)` / `withMutation(keyPath:)`, so views still observe it and nothing caches it. A change made straight to `UserDefaults` is read on the next access but does not notify observers.
- `deleteCollected` and `deleteCollected(meal:)` call every collector even when one throws, then throw the first error.
- Collectors keep their files under `Storage.developer`. The app registers training's stores in `AppData.init` ([training-notes.md](training-notes.md)).
- `reader` is a `@Sendable` closure that reads the same key, for a store asked off the main actor. `defaults` is `nonisolated(unsafe)` for it: `UserDefaults` is thread-safe and not declared `Sendable`.
- `MedataApp` puts the one `DeveloperMode` in the environment on `RootTabs`; pages read it with `@Environment(DeveloperMode.self)`.

## Credentials

- Generic passwords, service `rtob.MeData`, access group `6G974YC4Z2.rtob.MeData.shared` (what `$(AppIdentifierPrefix)$(MEDATA_BUNDLE_ID).shared` in `Config/Medata.entitlements` resolves to; check with `plutil -p` on `Medata.app-Simulated.xcent` in DerivedData), `afterFirstUnlockThisDeviceOnly`, not synchronisable, `kSecUseDataProtectionKeychain`. Every call uses the same base query; `set` adds and falls back to update on `errSecDuplicateItem`.
- `CredentialKey` has a case for each secret: the sensor's pairing and LibreLinkUp's three (glucose), one key for each remote provider (estimation), and one for USDA FoodData Central (lookup). Code that keeps a secret takes `any CredentialStore`, the protocol `Credentials` conforms to, so package tests can pass a store in memory; the Keychain itself is tested in `MedataTests/CredentialsTests` by account name.
- The package test checks the query only: on macOS the data-protection keychain needs entitlements a `swift test` binary lacks. Set, get, overwrite and delete run in `MedataTests`, hosted by the app, through the internal account-name methods (`@testable import Platform` works for the package in Debug).

## Log

- Lines are `event=<event> key=value …`, logged with `privacy: .public` under subsystem `rtob.MeData`. `LogField` renders as `id=`, `count=`, `ms=`, `flag=true|false`, `code=`; `.named("pending", .count(14))` renders one of them under another key, `pending=14`. The key is a `StaticString`, so no value can be put in it.
- The launch line has named keys (`stamp=`, `configuration=`, `model_source=stub|model`, `developer_mode=`, then a role and version for each model there is, as `segmenter=a1b2c3d4e5f6`), so it has its own method, `Log.launch(stubModels:developerMode:models:)`. The app gives it `ModelProvider.identities`, which reads each model file's description and no weights, and leaves out a model that is not in the build or fails its load checks.
- `LogLine` is a line as a value, an event and `LogField`s, with `rendered`; `Log.info(_ line:)` writes one. A module that wants its lines tested builds them as `LogLine`s, as glucose does ([glucose-logging.md](glucose-logging.md)).
- Glucose puts several counts in one line and tells them apart by position; dosing names them.

## Start-up (`Medata/App/MedataApp.swift`)

- `Medata/App/AppData.swift` holds `AppData`, the `Storage` and everything made over it (the `EventLog`, the glucose service and sources, the scheduled doses and reminders, the export, the deletion, the meals, training's stores, the capture model), and `DataAccess`, which opens it. What needs the database is made in `AppData.init` and is not optional there; what has to exist without it (the router, `DeveloperMode`, the notification delegate, the background task's handler) is made in `MedataApp.init`.
- `MedataApp.init` logs the launch line and calls `DataAccess.open()`, so all of it exists on a background launch with no scene. If `Storage` throws, `data` is nil, the error's domain and code are logged as `event=storage_open_failed`, and the window shows only `Medata's data could not be opened.`
- `DataAccess.open()` gives the open data, or tries again where it is not open (Q17). It is called at launch, at `protectedDataDidBecomeAvailable`, when the scene becomes active, by the background task's handler and for each answer to a reminder. Each failed try logs its own `storage_open_failed`.
- `.onOpenURL` and `.onAppIntentExecution` are on the root group, not on `RootTabs`, so a link that brings a process with no data to the foreground still reaches the router; `RootTabs` reads the router as it appears.
- `UserDefaults` cannot be read before the first unlock either. The settings `AppData` is made with are read as it is made, so they are read after the database opened.
- The simulator has no file protection. `StartupTests` puts a file where the data directory goes, and takes it away for the unlock. Whether iOS starts the app before the first unlock at all has not been seen on the phone; what Apple says of it is in Q17.
- In a Debug build `MEDATA_RESET_DEFAULTS` in the launch environment removes the app's `UserDefaults` persistent domain before `DeveloperMode` is made, as on a first launch.
- In a Debug build `MEDATA_DIRECTORY` in the launch environment replaces the data directory; `StartupTests` sets it to `/dev/null/Medata`, under which nothing can be created.
- Model source is `stub` when the app is compiled with `MODEL_STUB` (`make debug-stub`, and the app the tests build).

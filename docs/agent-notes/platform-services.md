# Platform services: storage, artefacts, developer mode, credentials, logging, start-up

How `specs/platform/tasks.md` tasks 9–14 are built, and what is not obvious from the code. Sources are in `Packages/MedataKit/Sources/Platform/`; tests in `Tests/PlatformTests/`, plus `MedataTests/CredentialsTests` and `MedataUITests/StartupTests` in the app.

## Files on disk

- `URL.medataDirectory` is `Application Support/Medata/`. `Storage`, `ArtefactStore` and the app all take this directory; the names inside it (`medata.sqlite`, `meals/`, `developer/`) are in the internal `Layout` enum.
- `Storage.init` does all the filesystem set-up, in this order: create `Medata/` (iOS file protection `completeUntilFirstUserAuthentication`), open the `DatabasePool`, migrate, empty `meals/` and `developer/` if the schema changed, then create `developer/` and set `isExcludedFromBackup`. Everything after the open runs only if the open succeeded, so a throw (device locked since restart, damaged file) erases nothing.
- `developer/` is created by `Storage`, not `DeveloperMode`, so the one initialiser that can throw does all the file work and `DeveloperMode` needs no directory. Emptying removes the contents and keeps the folder, so the backup flag survives.
- New files in a directory take its protection class, so the WAL and SHM files are covered by the class on `Medata/`; the database file also gets it explicitly when first created.

## Storage

- One GRDB migration named `schema` that runs every function in `Schema.all` (`MedataKit/Schema.swift`; the first is `EventLog.schema`, see `records-event-log.md`). `eraseDatabaseOnSchemaChange` is on. GRDB does not report whether it erased, so `Storage` calls `migrator.hasSchemaChanges` first (the same check GRDB repeats inside `migrate`) and empties the folders when it was true.
- `hasSchemaChanges` is false for a fresh file (no migration applied yet), so a first launch empties nothing.
- `secure_delete` is set in `prepareDatabase`, which runs on every connection, readers included; foreign keys are GRDB's default and are set explicitly too. Both are tested on a reader and the writer.
- A file of garbage bytes makes `DatabasePool.init` throw (SQLITE_NOTADB when it sets WAL). The test uses that to stand in for "cannot be opened".
- Tests close the pool (`database.close()`) before reopening, as a relaunch would.
- `#expect(try …)` inside a trailing closure passed to a `throws` parameter did not compile ("errors thrown from here are not handled"): the macro's `try` does not make the closure throwing. Tests open `Storage` directly instead of through a closure helper.

## ArtefactStore

- `write` writes the bytes to a hidden name (`.<uuid>`) in `meals/<id>/`, then `FileManager.linkItem` (link(2)) gives them the real name, and a `defer` removes the hidden name. link(2) fails with EEXIST and never replaces a file, so "throws and leaves the first file" (1.3) and "a reader sees all or nothing" hold in one atomic step. Staging in the same folder keeps the file on one volume with the folder's protection class.
- `FileManager.moveItem` was not used: it checks that the destination exists before the rename, which is two steps, and rename(2) itself replaces. `Data.write(options: [.atomic, .withoutOverwriting])` cannot be used: Foundation traps with `withoutOverwriting is not supported with atomic`.
- A crash between the write and the `defer` can leave a hidden `.<uuid>` file in a meal folder; `deleteAll(meal:)` removes it with the folder.
- Folder names are `UUID.uuidString` (upper case). `mealsWithFiles` ignores names that are not UUIDs. `deleteAll` of a meal with no folder succeeds.

## DeveloperMode

- `@MainActor @Observable`, but `isOn` is a computed property over `UserDefaults` (key `developerMode`) with manual `access(keyPath:)` / `withMutation(keyPath:)`, so views still observe it and nothing caches it. A change made straight to `UserDefaults` is read on the next access but does not notify observers.
- `deleteCollected` and `deleteCollected(meal:)` call every collector even when one throws, then throw the first error.
- Collectors need the `developer/` location; nothing exposes it yet. Training adds that when it writes the first collector.
- `MedataApp` puts the one `DeveloperMode` in the environment on `RootTabs`; pages read it with `@Environment(DeveloperMode.self)`.

## Credentials

- Generic passwords, service `rtob.MeData`, access group `6G974YC4Z2.rtob.MeData.shared` (what `$(AppIdentifierPrefix)rtob.MeData.shared` in `Config/Medata.entitlements` resolves to; check with `plutil -p` on `Medata.app-Simulated.xcent` in DerivedData), `afterFirstUnlockThisDeviceOnly`, not synchronisable, `kSecUseDataProtectionKeychain`. Every call uses the same base query; `set` adds and falls back to update on `errSecDuplicateItem`.
- `CredentialKey` has one case, `sensorPairing` (glucose). Code that keeps a secret takes `any CredentialStore`, the protocol `Credentials` conforms to, so package tests can pass a store in memory; the Keychain itself is tested in `MedataTests/CredentialsTests` by account name.
- The package test checks the query only: on macOS the data-protection keychain needs entitlements a `swift test` binary lacks. Set, get, overwrite and delete run in `MedataTests`, hosted by the app, through the internal account-name methods (`@testable import Platform` works for the package in Debug).

## Log

- Lines are `event=<event> key=value …`, logged with `privacy: .public` under subsystem `rtob.MeData`. `LogField` renders as `id=`, `count=`, `ms=`, `flag=true|false`, `code=`.
- The launch line has named keys (`stamp=`, `configuration=`, `model_source=stub|model`, `developer_mode=`), so it has its own method, `Log.launch(stubModels:developerMode:)`, rather than four unlabelled `code=`/`flag=` fields. `LogField` has no case for a named string.
- `LogLine` is a line as a value, an event and `LogField`s, with `rendered`; `Log.info(_ line:)` writes one. A module that wants its lines tested builds them as `LogLine`s, as glucose does (`glucose-logging.md`).
- `LogField.labelled("pending", .count(3))` renders as `pending=3`: the label is a `StaticString` and the value is one of the other fields, so it adds a key and no new kind of value. Dosing uses it (`dosing-logging-export.md`). Glucose puts several counts in one line and tells them apart by position.
- `Log.error(_ line:)` writes a `LogLine` at error level.

## Start-up (`Medata/App/MedataApp.swift`)

- `init` logs the launch line, opens `Storage` with `Schema.all`, and creates the one `EventLog` (nil when `storage` is), `ArtefactStore`, `DeveloperMode` and the `GlucoseService` (`glucose-rules-ingestion.md`), so all exist on a background launch with no scene. If `Storage` throws, `storage` is nil, the error's domain and code are logged as `event=storage_open_failed`, and the window shows only `Medata's data could not be opened.`
- `Storage` is opened once per process; nothing tries again. A process launched in the background before the first unlock after a restart keeps `storage` nil, and if the user then brings that same process to the foreground, it shows the failure screen until the app is relaunched. No background launch exists yet. The spec that adds the first one (glucose) needs to decide whether to open `Storage` again later.
- In a Debug build `MEDATA_RESET_DEFAULTS` in the launch environment removes the app's `UserDefaults` persistent domain before `DeveloperMode` is made, as on a first launch.
- In a Debug build `MEDATA_DIRECTORY` in the launch environment replaces the data directory; `StartupTests` sets it to `/dev/null/Medata`, under which nothing can be created.
- Model source is `stub` when the app is compiled with `MODEL_STUB` (`make debug-stub`).

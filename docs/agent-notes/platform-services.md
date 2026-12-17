# Platform services

Storage, the artefact store, developer mode, credentials and logging in `Packages/MedataKit/Sources/Platform`, and how the app starts them. The rules are in `specs/platform/design.md` (Platform module, Error Handling).

## Directory layout

- One directory, `Application Support/Medata/`, is given to both `Storage(directory:schema:)` and `ArtefactStore(directory:)`. Tests give a temporary one.
- `Storage.init` creates the directory, `medata.sqlite` and `developer/` (with the backup-exclusion flag). `meals/` appears with the first artefact write.
- File protection is set only on iOS, on the directory when it is created and on the database file when it is new. The `-wal` and `-shm` files inherit the directory's class.

## Storage

- The schema list is one GRDB migration named `schema` with `eraseDatabaseOnSchemaChange`. GRDB compares the SQL in `sqlite_master` with what the functions create in a temporary database.
- `Storage` asks `migrator.hasSchemaChanges` itself before migrating, and empties `meals/` and `developer/` first when it is true. The contents are removed, not the directories, so `developer/` keeps its flag.
- Everything that erases comes after the pool has opened, so a database that cannot be opened loses nothing.
- `secure_delete` is set in `prepareDatabase`, so it holds for the writer and every reader.
- `MedataKit.moduleSchemas` is the list the app passes. It is empty until records adds the first function.

## ArtefactStore

- `Data.write` traps when `.atomic` and `.withoutOverwriting` are combined. A write goes to a hidden temporary name in the meal's folder and is hard-linked to the real name: the link fails if the name exists.
- Meal folders are named by `UUID.uuidString`. `mealsWithFiles()` ignores any folder whose name is not a UUID.

## DeveloperMode

- `isOn` is a computed property over `UserDefaults` that calls `access` and `withMutation` by hand, so views still observe it. A change written to the defaults by anything else is read, but not announced to views.
- `deleteCollected` and `deleteCollected(meal:)` call every collector even when one throws, then throw the first error.
- `init(defaults:)` touches no file. The app creates one even when storage failed, for the launch line.

## Credentials

- The access group is the constant `6G974YC4Z2.rtob.MeData.shared`: the team prefix followed by the group in `Config/Medata.entitlements`. The simulator accepts it with the app's entitlements.
- `CredentialKey` has no case, so the three public calls are unreachable and the compiler warns `will never be executed` on each. The warnings go when a spec adds the first case, which also adds its account name to `CredentialKey.account`.
- Tests use the internal `set(_:account:)`, `get(account:)` and `delete(account:)`. The Keychain calls run only in `MedataTests` on the simulator; the package tests check the dictionaries.

## Log

- A line is `event=<name>` followed by each field as `key=value`, the key being the case name. The launch line is `event=launch code=<stamp> code=<configuration> code=<model|stub> flag=<developer mode>`: the order tells the three codes apart.
- Lines are logged as public. `info` lines are not kept by `log show` unless it is given `--info`.
- SwiftLint warns about the name `ms`; the case name is the design's.

## App start-up (`Medata/App/MedataApp.swift`)

- `init` creates the router, `Storage`, `ArtefactStore` and `DeveloperMode`, then logs the launch line. A `Storage` that threw is held as nil and the scene shows `Medata's data could not be opened.` in place of `RootTabs`.
- `DeveloperMode` is in the environment of `RootTabs`. `Storage` and `ArtefactStore` are held by the app; nothing reads them yet.
- In Debug builds the launch argument `-freshDefaults YES` removes the stored defaults before anything reads them (see `settings-about.md`).
- In Debug builds the launch argument `-storageDirectory <path>` replaces the directory. `StartUpTests` passes `/dev/null/Medata`, which cannot be created, to see the failure screen.

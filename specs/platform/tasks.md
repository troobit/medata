---
references:
    - specs/platform/requirements.md
    - specs/platform/design.md
    - specs/platform/decision_log.md
---
# Platform — Tasks

## Skeleton and build checks

- [x] 1. Create the Xcode project, the MedataKit package and the Makefile <!-- id:5wh8xs5 -->
  - `Medata.xcodeproj` with file-system-synchronised groups. Targets: `Medata` (SwiftUI app), `MedataTests`, `MedataUITests`. `MedataWidgets` is added in task 21.3.
  - `Medata/` holds `App/`, `Pages/`, `Shared/Components/`, `Shared/Formatters/` and `Resources/`. `Pages/` holds page folders and nothing else.
  - `Packages/MedataKit/Package.swift` for iOS and macOS. Targets: `Platform` (GRDB), `Tokens`, `Navigation`, `Launchers` (depends on `Navigation`), `WidgetShared`, `MedataKit` (depends on all), each with `Tests/<module>Tests`. Modules owned by later specs are not created.
  - `Config/Debug.xcconfig` and `Config/Release.xcconfig`, no other configuration. Both set `ENABLE_USER_SCRIPT_SANDBOXING = NO`. One Info.plist per target in `Config/`, outside the synchronised folders. Team, identifiers and entitlements (App Group, Keychain access group) as the design's Build table gives them.
  - Tools version, Swift language mode and deployment target are the newest Xcode 27.2 offers, in the app and the package alike. Complete strict-concurrency checking; the app target defaults to `MainActor` isolation.
  - The app's Info.plist allows portrait and both landscape orientations.
  - `Makefile` with `debug`, `release` and `test` (`swift test` on the package, then the app's tests on a simulator). `debug-stub` and `lint` arrive with tasks 3 and 4.
  - Done when the app launches to an empty window and `make debug` and `make test` pass.
  - From here on, every numbered task ends with `make debug`, `make test` and, once it exists, `make lint` passing. A test subtask may leave tests failing until the subtask after it.
  - Stream: 1
  - Requirements: [4.1](requirements.md#4.1), [6.13](requirements.md#6.13), [10.4](requirements.md#10.4)

- [x] 2. Build stamp <!-- id:5wh8xs6 -->
  - Blocked-by: 5wh8xs5 (Create the Xcode project, the MedataKit package and the Makefile)
  - Stream: 1
  - Requirements: [5.1](requirements.md#5.1)
  - [x] 2.1. Write tests for the stamp script <!-- id:5wh8xs7 -->
    - Shell tests under `Config/scripts/tests/`, run by `make test`. Build scripts take their inputs from the environment variables Xcode sets, so tests call them directly.
    - In a temporary git repository: a clean tree gives `<short sha>-<YYYYMMDD-HHMMSS>`; a changed tracked file adds `-dirty`; an untracked file does not; `git status` is unchanged after the script runs.
    - App test: `BuildInfo.stamp` matches the format in a simulator build.
    - Blocked-by: 5wh8xs5 (Create the Xcode project, the MedataKit package and the Makefile)
    - Stream: 1
    - Requirements: [5.1](requirements.md#5.1)
  - [x] 2.2. Implement the stamp script, its build phase and `BuildInfo` <!-- id:5wh8xs8 -->
    - `Config/scripts/stamp.sh` writes `Stamp.h` to the derived-files directory as a declared output. Info.plist preprocessing is on with that header as its prefix and fills `MedataBuildStamp`. No tracked file changes.
    - `BuildInfo` in `Platform`: `stamp` from the Info.plist key, `configuration` as `Debug` or `Release`.
    - Blocked-by: 5wh8xs7 (Write tests for the stamp script)
    - Stream: 1
    - Requirements: [5.1](requirements.md#5.1)

- [x] 3. Release build guards <!-- id:5wh8xs9 -->
  - Blocked-by: 5wh8xs6 (Build stamp)
  - Stream: 1
  - Requirements: [4.2](requirements.md#4.2), [4.3](requirements.md#4.3)
  - [x] 3.1. Write tests for the stub and model checks <!-- id:5wh8xsa -->
    - Shell tests beside the stamp tests.
    - Release with a model that `Config/bundled.json` lists absent from `Resources/` exits non-zero and prints `error: bundled model <name> missing`; a model the file does not list is not looked for.
    - Release with `MODEL_STUB` among the compilation conditions exits non-zero. Debug passes both checks, with and without `MODEL_STUB`.
    - Blocked-by: 5wh8xs6 (Build stamp)
    - Stream: 1
    - Requirements: [4.2](requirements.md#4.2), [4.3](requirements.md#4.3)
  - [x] 3.2. Implement the two checks as build phases and add `make debug-stub` <!-- id:5wh8xsb -->
    - `MODEL_STUB` is defined only by `make debug-stub`.
    - The check reads the models from `Config/bundled.json`, which training's bundling command writes; with no such file, `make release` fails naming it. That is the required behaviour, not a defect.
    - Blocked-by: 5wh8xsa (Write tests for the stub and model checks)
    - Stream: 1
    - Requirements: [4.2](requirements.md#4.2), [4.3](requirements.md#4.3)

- [x] 4. Lint <!-- id:5wh8xsc -->
  - Blocked-by: 5wh8xs5 (Create the Xcode project, the MedataKit package and the Makefile)
  - Stream: 1
  - Requirements: [2.3](requirements.md#2.3), [2.4](requirements.md#2.4), [3.1](requirements.md#3.1), [9.2](requirements.md#9.2)
  - [x] 4.1. Write lint fixtures and their test <!-- id:5wh8xsd -->
    - Fixtures sit outside the linted folders, at paths that mirror them, and are linted with the project configuration by a script `make test` runs.
    - Each fails on its own rule: a colour literal in an app view; `URLSession` in a package module other than `LibreLinkUp` and `RemoteEstimation`; `identifierForVendor`. A clean fixture passes.
    - Blocked-by: 5wh8xs5 (Create the Xcode project, the MedataKit package and the Makefile)
    - Stream: 1
    - Requirements: [2.3](requirements.md#2.3), [2.4](requirements.md#2.4), [9.2](requirements.md#9.2)
  - [x] 4.2. Implement the SwiftLint rules, the lint build phase and `make lint` <!-- id:5wh8xse -->
    - SwiftLint runs as a build phase over `Medata/`, `MedataWidgets/` and `Packages/MedataKit/Sources/`; errors fail the build.
    - Custom rules: no colour literal or system colour outside `Tokens`; no `URLSession`, `Network`, `Data(contentsOf:)` with a remote URL, `AsyncImage` or WebKit outside `LibreLinkUp` and `RemoteEstimation` (`LibreLinkUp` is created by the glucose task list); no `identifierForVendor`, advertising identifier or `CoreLocation` anywhere.
    - `make lint` runs SwiftLint and a secret scan over tracked files. The design names no scanner: pick one, and record it in the Makefile.
    - Blocked-by: 5wh8xsd (Write lint fixtures and their test)
    - Stream: 1
    - Requirements: [2.3](requirements.md#2.3), [2.4](requirements.md#2.4), [3.1](requirements.md#3.1), [9.2](requirements.md#9.2)

## Navigation and shell

- [x] 5. Destinations and link parsing <!-- id:5wh8xsf -->
  - Blocked-by: 5wh8xs5 (Create the Xcode project, the MedataKit package and the Makefile)
  - Stream: 1
  - Requirements: [6.7](requirements.md#6.7), [6.8](requirements.md#6.8), [6.9](requirements.md#6.9)
  - [x] 5.1. Write tests for `Destination(url:)` <!-- id:5wh8xsg -->
    - `medata://capture`, `medata://entry/carbohydrate`, `medata://entry/insulin`, `medata://entry/glucose`, `medata://entry/activity` and `medata://graph` parse to their destinations; `entry/carbohydrate` gives `.entry(.intake)`, the preset list.
    - `entry/intake`, a bare `entry` and unknown hosts give nil. Extra path components and query items change nothing.
    - Blocked-by: 5wh8xs5 (Create the Xcode project, the MedataKit package and the Makefile)
    - Stream: 1
    - Requirements: [6.7](requirements.md#6.7), [6.8](requirements.md#6.8), [6.9](requirements.md#6.9)
  - [x] 5.2. Implement `AppTab`, `EntryMode`, `Destination` and `Surface` in `Navigation` <!-- id:5wh8xsh -->
    - Signatures as in the design. No SwiftUI import. `Destination(url:)` reads only the host and first path component.
    - Blocked-by: 5wh8xsg (Write tests for `Destinationurl:`)
    - Stream: 1
    - Requirements: [6.7](requirements.md#6.7), [6.8](requirements.md#6.8), [6.9](requirements.md#6.9)

- [x] 6. AppRouter <!-- id:5wh8xsi -->
  - Blocked-by: 5wh8xsf (Destinations and link parsing)
  - Stream: 1
  - Requirements: [6.2](requirements.md#6.2), [6.3](requirements.md#6.3), [6.4](requirements.md#6.4), [6.5](requirements.md#6.5), [6.6](requirements.md#6.6), [6.10](requirements.md#6.10), [6.11](requirements.md#6.11), [6.12](requirements.md#6.12)
  - [x] 6.1. Write unit tests for `AppRouter` <!-- id:5wh8xsj -->
    - One test per row of the design's `open` table.
    - Also: `tab` starts at Home and is never Capture; `open(.graph)` selects Graph and presents nothing; `didDismiss` is the only call that removes a surface; surfaces close top-down, one per `didDismiss`; removing a surface clears its holds-work flag; `setEntryMode` changes the mode that 6.12 compares against.
    - Blocked-by: 5wh8xsf (Destinations and link parsing)
    - Stream: 1
    - Requirements: [6.2](requirements.md#6.2), [6.3](requirements.md#6.3), [6.5](requirements.md#6.5), [6.6](requirements.md#6.6), [6.10](requirements.md#6.10), [6.11](requirements.md#6.11), [6.12](requirements.md#6.12)
  - [x] 6.2. Write the property test for `AppRouter` <!-- id:5wh8xsk -->
    - A seeded generator and a parameterised Swift Testing test; no library. Random sequences of `open`, `select`, `present(pageSheet:)`, `setHoldsWork` and `didDismiss`.
    - After every step: `tab` is never Capture; `surfaces` never holds both capture and entry; `open` never removes a surface that holds work; a destination deferred behind such a surface opens when it closes, and it is the most recently deferred one.
    - Blocked-by: 5wh8xsj (Write unit tests for `AppRouter`)
    - Stream: 1
    - Requirements: [6.5](requirements.md#6.5), [6.10](requirements.md#6.10), [6.11](requirements.md#6.11)
  - [x] 6.3. Implement `AppRouter` in `Navigation` <!-- id:5wh8xsl -->
    - `@MainActor @Observable`, signatures as in the design. `open` is a pure state transition; the first matching row of the table applies.
    - Blocked-by: 5wh8xsk (Write the property test for `AppRouter`)
    - Stream: 1
    - Requirements: [6.2](requirements.md#6.2), [6.3](requirements.md#6.3), [6.4](requirements.md#6.4), [6.5](requirements.md#6.5), [6.6](requirements.md#6.6), [6.10](requirements.md#6.10), [6.11](requirements.md#6.11), [6.12](requirements.md#6.12)

- [x] 7. Shell: tabs and the capture cover <!-- id:5wh8xsm -->
  - Blocked-by: 5wh8xsi (AppRouter)
  - Stream: 1
  - Requirements: [6.1](requirements.md#6.1), [6.2](requirements.md#6.2), [6.3](requirements.md#6.3), [6.6](requirements.md#6.6), [9.3](requirements.md#9.3), [9.4](requirements.md#9.4), [10.1](requirements.md#10.1)
  - [x] 7.1. Write UI tests for the tab bar and capture cover <!-- id:5wh8xsn -->
    - The app launches to Home. The tab bar shows Home, Graph, Records and Settings, and Capture as the prominent tab.
    - Choosing Capture from each tab shows the cover with the tab bar hidden; `Close` returns to the tab that was showing, and the tab bar never shows Capture selected afterwards.
    - The app renders dark with the simulator set to light appearance.
    - Blocked-by: 5wh8xsi (AppRouter)
    - Stream: 1
    - Requirements: [6.1](requirements.md#6.1), [6.2](requirements.md#6.2), [6.3](requirements.md#6.3), [9.4](requirements.md#9.4)
  - [x] 7.2. Implement `MedataApp`, `RootTabs` and empty pages <!-- id:5wh8xso -->
    - `App/MedataApp` creates the one `AppRouter` and registers it with `AppDependencyManager`. `.preferredColorScheme(.dark)` on the root scene. The asset catalogue's accent colour is neutral.
    - `App/RootTabs`: `TabView` with `Tab`, selection type `tab(AppTab)` or `capture`; the setter calls `open(.capture)` or `select`. One `fullScreenCover` bound to the capture element of `surfaces`, with `Close` as `.cancellationAction`, calling `didDismiss` when closed.
    - Empty pages at the inventory paths `Pages/Home/`, `Pages/Graph/`, `Pages/Records/`, `Pages/Settings/` and `Pages/Capture/`. Their contents belong to the specs that own them.
    - This task verifies the design's first risk on the iOS 27 simulator. If the tab bar shows Capture selected, use the fallback in the design's Risks section and say so under this task.
    - The fallback is used. On the iOS 27.3 simulator a setter that refuses Capture left the tab bar showing Capture selected, with no pill on the earlier tab, for about 130 ms at the tap (eight frames of a screen recording). `RootTabs` keeps its own selection: Capture's tab content opens the cover on appear, and the earlier tab is selected again as the cover starts to close. Restoring it after the close animation showed no tab selected for about half a second, so the restore happens at the start of the close.
    - Blocked-by: 5wh8xsn (Write UI tests for the tab bar and capture cover)
    - Stream: 1
    - Requirements: [6.1](requirements.md#6.1), [6.2](requirements.md#6.2), [6.3](requirements.md#6.3), [6.6](requirements.md#6.6), [9.3](requirements.md#9.3), [9.4](requirements.md#9.4), [10.1](requirements.md#10.1)

- [x] 8. Links, the entry sheet and page sheets <!-- id:5wh8xsp -->
  - Blocked-by: 5wh8xsm (Shell: tabs and the capture cover)
  - Stream: 1
  - Requirements: [6.4](requirements.md#6.4), [6.5](requirements.md#6.5), [6.7](requirements.md#6.7), [6.8](requirements.md#6.8), [6.9](requirements.md#6.9), [6.11](requirements.md#6.11), [6.12](requirements.md#6.12)
  - [x] 8.1. Write UI tests for links <!-- id:5wh8xsq -->
    - Each of the six links opens its destination from a cold start and a warm start, with no screen in between. A cold-start link presents over Home.
    - An entry link opens the sheet in its mode; the empty entry page shows the mode's name so the test can read it. Closing the sheet leaves the tab as it was.
    - An unknown URL changes nothing. A link to another destination while the cover or sheet is open replaces it; the same link again changes nothing.
    - Blocked-by: 5wh8xsm (Shell: tabs and the capture cover)
    - Stream: 1
    - Requirements: [6.4](requirements.md#6.4), [6.5](requirements.md#6.5), [6.6](requirements.md#6.6), [6.7](requirements.md#6.7), [6.8](requirements.md#6.8), [6.11](requirements.md#6.11), [6.12](requirements.md#6.12)
  - [x] 8.2. Implement link handling, the entry sheet and `.pageSheet` <!-- id:5wh8xsr -->
    - Register the `medata` URL scheme. `onOpenURL` → `Destination(url:)` → `router.open`; unknown URLs are dropped. Handling a link writes nothing.
    - `RootTabs` binds one `sheet` to the entry element of `surfaces`. `Pages/Entry/` is an empty page; its contents belong to records.
    - `Shared/Components/PageSheet`: the `.pageSheet` modifier every page uses for its own sheets. It calls `present(pageSheet:)` and `didDismiss`, and closes when the router names its surface in `dismissing`.
    - Blocked-by: 5wh8xsq (Write UI tests for links)
    - Stream: 1
    - Requirements: [6.4](requirements.md#6.4), [6.5](requirements.md#6.5), [6.7](requirements.md#6.7), [6.8](requirements.md#6.8), [6.9](requirements.md#6.9), [6.11](requirements.md#6.11), [6.12](requirements.md#6.12)

## Platform module

- [x] 9. Storage <!-- id:5wh8xss -->
  - Blocked-by: 5wh8xs5 (Create the Xcode project, the MedataKit package and the Makefile)
  - Stream: 1
  - Requirements: [1.1](requirements.md#1.1), [1.4](requirements.md#1.4), [1.5](requirements.md#1.5), [2.1](requirements.md#2.1), [2.2](requirements.md#2.2)
  - [x] 9.1. Write tests for `Storage` <!-- id:5wh8xst -->
    - Against temporary directories: a fresh create; a reopen keeps rows; a changed schema gives an empty database and empty `meals/` and `developer/`; an unchanged schema leaves both directories alone.
    - The file opens and reads with the `sqlite3` command-line tool.
    - Blocked-by: 5wh8xs5 (Create the Xcode project, the MedataKit package and the Makefile)
    - Stream: 1
    - Requirements: [1.1](requirements.md#1.1), [1.4](requirements.md#1.4)
  - [x] 9.2. Implement `Storage` in `Platform` <!-- id:5wh8xsu -->
    - `Application Support/Medata/medata.sqlite`, WAL through `DatabasePool` with foreign keys on and `secure_delete` on for every connection, no encryption. The schema list is one GRDB migration with `eraseDatabaseOnSchemaChange` on; no incremental migrations.
    - File protection `completeUntilFirstUserAuthentication` is set on the `Medata/` directory and on the database file at creation (iOS only).
    - `init` throws when the database cannot be opened, and erases nothing in that case.
    - Blocked-by: 5wh8xst (Write tests for `Storage`)
    - Stream: 1
    - Requirements: [1.1](requirements.md#1.1), [1.4](requirements.md#1.4), [1.5](requirements.md#1.5), [2.1](requirements.md#2.1), [2.2](requirements.md#2.2)

- [x] 10. Artefact store <!-- id:5wh8xsv -->
  - Blocked-by: 5wh8xss (Storage)
  - Stream: 1
  - Requirements: [1.2](requirements.md#1.2), [1.3](requirements.md#1.3), [2.1](requirements.md#2.1)
  - [x] 10.1. Write tests for `ArtefactStore` <!-- id:5wh8xsw -->
    - A second write to the same name throws and leaves the first file's bytes unchanged. `url` is nil for a missing file. `deleteAll(meal:)` removes that meal's folder and no other. `mealsWithFiles()` lists the meals that have a folder.
    - Blocked-by: 5wh8xss (Storage)
    - Stream: 1
    - Requirements: [1.2](requirements.md#1.2), [1.3](requirements.md#1.3)
  - [x] 10.2. Implement `ArtefactStore` in `Platform` <!-- id:5wh8xsx -->
    - Files at `Application Support/Medata/meals/<meal id>/`, written atomically. No overwrite or append call.
    - Blocked-by: 5wh8xsw (Write tests for `ArtefactStore`)
    - Stream: 1
    - Requirements: [1.2](requirements.md#1.2), [1.3](requirements.md#1.3), [2.1](requirements.md#2.1)

- [x] 11. Developer mode <!-- id:5wh8xsy -->
  - Blocked-by: 5wh8xss (Storage)
  - Stream: 1
  - Requirements: [2.6](requirements.md#2.6), [4.4](requirements.md#4.4), [4.5](requirements.md#4.5), [4.6](requirements.md#4.6), [4.7](requirements.md#4.7), [4.8](requirements.md#4.8), [4.9](requirements.md#4.9)
  - [x] 11.1. Write tests for `DeveloperMode` <!-- id:5wh8xsz -->
    - Off by default; the value persists under the `developerMode` key.
    - `collectedBytes`, `deleteCollected` and `deleteCollected(meal:)` reach every registered collector with the switch on and off. Turning the switch off calls no collector.
    - The `developer/` directory carries the backup-exclusion flag once created.
    - Blocked-by: 5wh8xss (Storage)
    - Stream: 1
    - Requirements: [2.6](requirements.md#2.6), [4.4](requirements.md#4.4), [4.7](requirements.md#4.7), [4.8](requirements.md#4.8)
  - [x] 11.2. Implement `DeveloperMode` and `DeveloperCollector` in `Platform` <!-- id:5wh8xt0 -->
    - Signatures as in the design. `isOn` is read from `UserDefaults` each time; nothing caches it.
    - `Platform` creates `Application Support/Medata/developer/` and marks it excluded from backup. Collectors are owned by training and estimation; none is written here.
    - `DeveloperCollector` gives a collector no way to hand a value back to the code it observes.
    - Blocked-by: 5wh8xsz (Write tests for `DeveloperMode`)
    - Stream: 1
    - Requirements: [2.6](requirements.md#2.6), [4.4](requirements.md#4.4), [4.5](requirements.md#4.5), [4.6](requirements.md#4.6), [4.7](requirements.md#4.7), [4.8](requirements.md#4.8), [4.9](requirements.md#4.9)

- [x] 12. Credentials <!-- id:5wh8xt1 -->
  - Blocked-by: 5wh8xs5 (Create the Xcode project, the MedataKit package and the Makefile)
  - Stream: 1
  - Requirements: [3.1](requirements.md#3.1), [3.2](requirements.md#3.2), [3.3](requirements.md#3.3)
  - [x] 12.1. Write tests for `Credentials` <!-- id:5wh8xt2 -->
    - Package test: the Keychain query carries the shared access group, `afterFirstUnlockThisDeviceOnly` and not synchronisable.
    - App test on the simulator: set, get, overwrite and delete; get of a missing key gives nil.
    - `CredentialKey` has no case until a later spec adds one, so the tests reach the store through an internal entry point that takes the account name.
    - Blocked-by: 5wh8xs5 (Create the Xcode project, the MedataKit package and the Makefile)
    - Stream: 1
    - Requirements: [3.1](requirements.md#3.1), [3.2](requirements.md#3.2), [3.3](requirements.md#3.3)
  - [x] 12.2. Implement `Credentials` and `CredentialKey` in `Platform` <!-- id:5wh8xt3 -->
    - Keychain generic passwords, signatures as in the design. `CredentialKey` is a closed enum with no cases yet.
    - No other type in `Platform` has a field for a secret.
    - Blocked-by: 5wh8xt2 (Write tests for `Credentials`)
    - Stream: 1
    - Requirements: [3.1](requirements.md#3.1), [3.2](requirements.md#3.2), [3.3](requirements.md#3.3)

- [x] 13. Logging <!-- id:5wh8xt4 -->
  - Blocked-by: 5wh8xs6 (Build stamp)
  - Stream: 1
  - Requirements: [2.5](requirements.md#2.5), [5.2](requirements.md#5.2), [5.3](requirements.md#5.3)
  - [x] 13.1. Write tests for `Log` <!-- id:5wh8xt5 -->
    - The launch line is `event=launch` with the stamp, configuration, model source and developer mode.
    - Each `LogField` case renders as `key=value`. Test the rendered line, not the system log.
    - Blocked-by: 5wh8xs6 (Build stamp)
    - Stream: 1
    - Requirements: [5.2](requirements.md#5.2)
  - [x] 13.2. Implement `Log` and `LogField` in `Platform` <!-- id:5wh8xt6 -->
    - `Log` wraps `os.Logger`. `LogField` is `id`, `count`, `ms`, `flag`, `code` and nothing else.
    - `debug` is the level for anything emitted more than once a second.
    - Blocked-by: 5wh8xt5 (Write tests for `Log`)
    - Stream: 1
    - Requirements: [2.5](requirements.md#2.5), [5.2](requirements.md#5.2), [5.3](requirements.md#5.3)

- [x] 14. App start-up <!-- id:5wh8xt7 -->
  - Blocked-by: 5wh8xsm (Shell: tabs and the capture cover), 5wh8xss (Storage), 5wh8xsy (Developer mode), 5wh8xt4 (Logging)
  - Stream: 1
  - Requirements: [1.1](requirements.md#1.1), [1.4](requirements.md#1.4), [5.2](requirements.md#5.2)
  - [x] 14.1. Write tests for start-up <!-- id:5wh8xt8 -->
    - App test: with a `Storage` that failed to open, the root shows `Medata's data could not be opened.` and nothing else.
    - Package test: `MedataKit`'s schema list opens a `Storage`.
    - Blocked-by: 5wh8xsm (Shell: tabs and the capture cover), 5wh8xss (Storage), 5wh8xsy (Developer mode), 5wh8xt4 (Logging)
    - Stream: 1
    - Requirements: [1.1](requirements.md#1.1), [1.4](requirements.md#1.4)
  - [x] 14.2. Create storage, developer mode and the launch log line in `MedataApp.init` <!-- id:5wh8xt9 -->
    - `MedataKit` holds the list of every module's schema function; it is empty until records adds the first. Operations that span modules, such as meal deletion, belong to the specs that own them.
    - `MedataApp.init` creates the one `Storage`, `ArtefactStore` and `DeveloperMode`, so they exist for background launches with no scene. If `Storage.init` throws in the background, nothing is written.
    - Log the launch line once per launch. The app target supplies the model source: `stub` when built with `MODEL_STUB`, otherwise `model`.
    - Blocked-by: 5wh8xt8 (Write tests for start-up)
    - Stream: 1
    - Requirements: [1.1](requirements.md#1.1), [1.4](requirements.md#1.4), [5.2](requirements.md#5.2)

## Design system and shared elements

- [x] 15. Add the `Tokens` module mirroring `visual/MASTER.md` <!-- id:5wh8xta -->
  - Colour tokens as MASTER.md lists them, the 4 / 8 / 16 / 24 / 32 / 48 pt spacing scale, the motion table's durations and springs, and the text-style map.
  - MASTER.md's colour code uses `UIColor`, which macOS lacks, and the package must build on macOS: guard those definitions with `#if canImport(UIKit)`.
  - Skip MASTER.md's Dynamic Type, Reduce Motion, Reduce Transparency, contrast and hit-region lines; they are non-goals.
  - Constants only, so no test task. `make lint` passes with the colour rule exempting this module alone.
  - Blocked-by: 5wh8xsc (Lint)
  - Stream: 1
  - Requirements: [9.1](requirements.md#9.1)

- [x] 16. Save button and shared button styles <!-- id:5wh8xtb -->
  - Blocked-by: 5wh8xsm (Shell: tabs and the capture cover), 5wh8xta (Add the `Tokens` module mirroring `visual/MASTER.md`)
  - Stream: 1
  - Requirements: [6.14](requirements.md#6.14), [6.15](requirements.md#6.15), [6.16](requirements.md#6.16), [9.5](requirements.md#9.5), [9.7](requirements.md#9.7), [9.8](requirements.md#9.8), [10.3](requirements.md#10.3)
  - [x] 16.1. Write tests for `SaveButton` <!-- id:5wh8xtc -->
    - App tests on the simulator. While the write runs the button is disabled. A write that returns gives success feedback and dismisses, in that order, and neither happens before it returns.
    - A throwing write leaves the surface open with its values and shows `Couldn't save` beneath the button.
    - Blocked-by: 5wh8xsm (Shell: tabs and the capture cover), 5wh8xta (Add the `Tokens` module mirroring `visual/MASTER.md`)
    - Stream: 1
    - Requirements: [6.15](requirements.md#6.15), [6.16](requirements.md#6.16)
  - [x] 16.2. Implement `SaveButton` and the shared button styles in `Shared/Components` <!-- id:5wh8xtd -->
    - `SaveButton` takes a label and an `async throws` write; `.glassProminent`, tinted `Color.medataAccent`. The accent is used nowhere else but the brand mark.
    - Shared button styles put padding, background and `contentShape` inside the label, so the whole visible area responds.
    - Blocked-by: 5wh8xtc (Write tests for `SaveButton`)
    - Stream: 1
    - Requirements: [6.14](requirements.md#6.14), [6.15](requirements.md#6.15), [6.16](requirements.md#6.16), [9.5](requirements.md#9.5), [9.7](requirements.md#9.7), [9.8](requirements.md#9.8), [10.3](requirements.md#10.3)

- [x] 17. Permission notice and usage strings <!-- id:5wh8xte -->
  - Blocked-by: 5wh8xsm (Shell: tabs and the capture cover), 5wh8xta (Add the `Tokens` module mirroring `visual/MASTER.md`)
  - Stream: 1
  - Requirements: [3.4](requirements.md#3.4), [3.5](requirements.md#3.5), [3.6](requirements.md#3.6), [3.7](requirements.md#3.7), [9.7](requirements.md#9.7)
  - [x] 17.1. Write tests for `PermissionNotice` <!-- id:5wh8xtf -->
    - Denied: the notice shows with `Open Settings`. Undetermined with no data: `No data received`, with no claim that access was granted or denied. Granted: nothing shows.
    - UI test: launching the app raises no permission request.
    - Blocked-by: 5wh8xsm (Shell: tabs and the capture cover), 5wh8xta (Add the `Tokens` module mirroring `visual/MASTER.md`)
    - Stream: 1
    - Requirements: [3.4](requirements.md#3.4), [3.5](requirements.md#3.5), [3.6](requirements.md#3.6), [3.7](requirements.md#3.7)
  - [x] 17.2. Implement `PermissionNotice`, the permission state type and the usage strings <!-- id:5wh8xtg -->
    - A three-case state (`granted`, `denied`, `undetermined`) in `Platform`, so every owning module can report it. `Shared/Components/PermissionNotice` renders it; `Open Settings` opens the app's page in system settings. The notice never re-requests.
    - Info.plist usage strings, one line each, for camera, photo-library add, Health read, Bluetooth, speech and microphone. The specs give no wording: write the shortest line that says what the access is used for, and list the six lines under this task for review.
    - Requests themselves belong to the modules that own each feature; none is made here.
    - Usage lines, for review: camera `Photographs meals to estimate their carbohydrate.`; Health read `Reads glucose from Apple Health.`; Bluetooth `Reads glucose from your Libre sensor.`; speech `Turns dictated notes into text.`; microphone `Listens while you dictate a note.`; local network (model host, as the design's Permissions row lists it) `Sends captures to the model host on your Mac.`
    - Photo-library add has no line: no feature asks for it ([estimation Decision 2](../estimation/decision_log.md)). The lines hold no apostrophe, which Info.plist preprocessing warns on (`missing terminating ' character`), and no `//`, which it cuts the value at.
    - Blocked-by: 5wh8xtf (Write tests for `PermissionNotice`)
    - Stream: 1
    - Requirements: [3.4](requirements.md#3.4), [3.5](requirements.md#3.5), [3.6](requirements.md#3.6), [3.7](requirements.md#3.7), [9.7](requirements.md#9.7)

- [x] 18. Add `EstimatingMark` to `Shared/Components` <!-- id:5wh8xth -->
  - The brand's three-stroke mark from `visual/brand/icon.svg`, animated, in `Color.medataAccent`. Every other wait uses `ProgressView`.
  - The specs do not describe the animation. Build a plain repeating draw of the three strokes with the motion tokens, and note under this task that the motion awaits review.
  - Drawing only, so no test task.
  - The motion awaits review: the bowl, the stem and the dot appear in turn with `Motion.presentEnter` (the dot fades in, having no length to draw), then all three clear with `Motion.presentExit`, and the cycle repeats.
  - Blocked-by: 5wh8xta (Add the `Tokens` module mirroring `visual/MASTER.md`)
  - Stream: 1
  - Requirements: [9.6](requirements.md#9.6), [9.7](requirements.md#9.7)

## Settings and About

- [x] 19. Settings and Developer pages <!-- id:5wh8xti -->
  - Blocked-by: 5wh8xsp (Links, the entry sheet and page sheets), 5wh8xt7 (App start-up), 5wh8xtb (Save button and shared button styles)
  - Stream: 1
  - Requirements: [4.4](requirements.md#4.4), [4.5](requirements.md#4.5), [4.6](requirements.md#4.6), [4.7](requirements.md#4.7), [4.8](requirements.md#4.8), [8.1](requirements.md#8.1), [9.3](requirements.md#9.3), [10.1](requirements.md#10.1), [10.2](requirements.md#10.2)
  - [x] 19.1. Write UI tests for Settings and Developer <!-- id:5wh8xtj -->
    - Developer mode off: the rows are Glucose, Capture, Insulin, Remote estimation, Export, About, Developer, in that order. On: Estimation log and Benchmark are added, and go again when it is turned off, with no relaunch.
    - The Developer page shows the switch (off on first launch), the collected size and `Delete collected data`, with the switch on and off.
    - Blocked-by: 5wh8xsp (Links, the entry sheet and page sheets), 5wh8xt7 (App start-up), 5wh8xtb (Save button and shared button styles)
    - Stream: 1
    - Requirements: [4.4](requirements.md#4.4), [4.6](requirements.md#4.6), [4.8](requirements.md#4.8), [8.1](requirements.md#8.1)
  - [x] 19.2. Implement `SettingsPage` and the Developer page <!-- id:5wh8xtk -->
    - `Pages/Settings/SettingsPage` builds a `List` from one static table of rows; the two developer rows are included while `DeveloperMode.isOn`.
    - Rows whose page belongs to a later spec (Glucose, Capture, Insulin, Remote estimation, Estimation log, Benchmark) push an empty page at its inventory path under `Pages/Settings/`. Export is a row with an action records supplies; until then it is disabled.
    - `Pages/Settings/Developer`: the switch, the size from `collectedBytes()`, `Delete collected data` behind a `.confirmationDialog`, and an empty slot for the developer settings of training and estimation. Turning the switch off deletes nothing.
    - Blocked-by: 5wh8xtj (Write UI tests for Settings and Developer)
    - Stream: 1
    - Requirements: [4.4](requirements.md#4.4), [4.5](requirements.md#4.5), [4.6](requirements.md#4.6), [4.7](requirements.md#4.7), [4.8](requirements.md#4.8), [8.1](requirements.md#8.1), [9.3](requirements.md#9.3), [10.1](requirements.md#10.1), [10.2](requirements.md#10.2)

- [x] 20. About page <!-- id:5wh8xtl -->
  - Blocked-by: 5wh8xti (Settings and Developer pages)
  - Stream: 1
  - Requirements: [8.2](requirements.md#8.2), [8.3](requirements.md#8.3), [8.4](requirements.md#8.4), [9.3](requirements.md#9.3), [10.1](requirements.md#10.1)
  - [x] 20.1. Write tests for About <!-- id:5wh8xtm -->
    - Given licence records, About shows one attribution per record, in full, and none that was not supplied.
    - Remote estimation off: `All processing is on-device where possible.` On: `Meal photos are sent to <provider> (<model tag>) when estimating.` and the on-device line is absent.
    - `Not a medical device`, the method paragraph and `BuildInfo.stamp` are shown.
    - Blocked-by: 5wh8xti (Settings and Developer pages)
    - Stream: 1
    - Requirements: [8.2](requirements.md#8.2), [8.3](requirements.md#8.3), [8.4](requirements.md#8.4)
  - [x] 20.2. Implement `Pages/Settings/About` <!-- id:5wh8xtn -->
    - Copy from `visual/pages/about.md`. Attributions come only from `[LicenceRecord]`; none is written in the view. The list is empty until the model and food database supply their records.
    - `LicenceRecord` and `RemoteEstimationStatus` are value types in `Platform`; training and estimation supply the values. Until then the status is off.
    - The method paragraph is written from the Method line of `about.md`; the remote sentence shows only while the status is on.
    - Blocked-by: 5wh8xtm (Write tests for About)
    - Stream: 1
    - Requirements: [8.2](requirements.md#8.2), [8.3](requirements.md#8.3), [8.4](requirements.md#8.4), [9.3](requirements.md#9.3), [10.1](requirements.md#10.1)

## Launchers

- [x] 21. Launchers <!-- id:5wh8xto -->
  - Blocked-by: 5wh8xsp (Links, the entry sheet and page sheets)
  - Stream: 1
  - Requirements: [7.1](requirements.md#7.1), [7.2](requirements.md#7.2)
  - [x] 21.1. Write tests for the launchers <!-- id:5wh8xtp -->
    - Package test: Capture maps to `.capture`, Log dose to `.entry(.insulin)`.
    - UI test: each app-icon quick action opens its destination from a cold start and a warm start.
    - Blocked-by: 5wh8xsp (Links, the entry sheet and page sheets)
    - Stream: 1
    - Requirements: [7.1](requirements.md#7.1), [7.2](requirements.md#7.2)
  - [x] 21.2. Implement the three intents, the shortcuts provider and the quick actions <!-- id:5wh8xtq -->
    - `CaptureIntent` and `LogDoseIntent` in `Launchers`, with `LogCarbsIntent`, which opens the preset list and is used only by the glucose widget's `Carbs` button, so it is not discoverable. Each sets `allowedExecutionTargets = .main` and `supportedModes = .foreground`, takes the router as an `@Dependency` and calls `router.open`. The `Launcher` enum gives each launcher's destination. No `AppIntentsPackage` (Q14).
    - An `AppShortcutsProvider` in the app exposes them to Siri, Spotlight and Shortcuts.
    - Quick actions are static Info.plist items. An app delegate adaptor names `App/SceneDelegate`, which maps the chosen item to its `Destination` from the connection options and from `performActionFor`.
    - Blocked-by: 5wh8xtp (Write tests for the launchers)
    - Stream: 1
    - Requirements: [7.1](requirements.md#7.1), [7.2](requirements.md#7.2)
  - [x] 21.3. Add the `MedataWidgets` target with the two launcher controls <!-- id:5wh8xtr -->
    - Widget extension target with its own Info.plist in `Config/`, the stamp and lint build phases, and the App Group and Keychain access group entitlements the design's Build table gives. It links `Launchers`.
    - One `ControlWidget` per launcher intent (Capture, Log dose), for Control Centre and the Lock Screen. Glucose widgets belong to the glucose spec.
    - Target and wiring only; no device check is part of this ledger.
    - Blocked-by: 5wh8xtq (Implement the three intents, the shortcuts provider and the quick actions)
    - Stream: 1
    - Requirements: [7.1](requirements.md#7.1), [7.2](requirements.md#7.2)

## Destination URLs and launch intents in the scene

- [x] 22. `Destination.url`, the link back to a destination <!-- id:5wh8xts -->
  - Starts from the built platform tasks 1 to 21: `Destination(url:)` in `Packages/MedataKit/Sources/Navigation/Destination.swift`, the launcher intents in `Packages/MedataKit/Sources/Launchers/Intents.swift` and the root view in `Medata/App/MedataApp.swift`.
  - Every numbered task ends with `make debug`, `make test` and `make lint` passing. A test subtask may leave tests failing until the subtask after it.
  - Blocked-by: 5wh8xsf (Destinations and link parsing)
  - Stream: 1
  - Requirements: [6.7](requirements.md#6.7), [6.8](requirements.md#6.8)
  - [x] 22.1. Write tests for `Destination.url` <!-- id:5wh8xtt -->
    - In `Packages/MedataKit/Tests/NavigationTests/DestinationTests.swift`, over the six destinations `.capture`, `.entry(.intake)`, `.entry(.insulin)`, `.entry(.glucose)`, `.entry(.activity)` and `.graph`: `Destination(url: d.url) == d`.
    - Each `url` is exactly the link of 6.7, with no further path component, no query and no fragment: `medata://capture`, `medata://entry/carbohydrate` for `.entry(.intake)`, `medata://entry/insulin`, `medata://entry/glucose`, `medata://entry/activity` and `medata://graph`. The pairs `linkParses` already takes serve both directions.
    - `.entry(.carbohydrate).url` is `medata://entry/carbohydrate`, carbohydrate mode's link, which opens `.entry(.intake)`. No link opens the amount form, so this is the one destination with no round trip.
    - Blocked-by: 5wh8xsf (Destinations and link parsing)
    - Stream: 1
    - Requirements: [6.7](requirements.md#6.7), [6.8](requirements.md#6.8)
  - [x] 22.2. Implement `Destination.url` in `Navigation` <!-- id:5wh8xtu -->
    - `public var url: URL` on `Destination`, beside `init?(url:)`, as the design's Navigation signatures give it: the inverse of `init?(url:)`, built from the same scheme, hosts and path names. No SwiftUI import.
    - Nothing in the app or the widgets uses it in this task. The glucose widget's `Link`s that use it belong to the glucose task list.
    - Blocked-by: 5wh8xtt (Write tests for `Destination.url`)
    - Stream: 1
    - Requirements: [6.7](requirements.md#6.7), [6.8](requirements.md#6.8)

- [x] 23. Launch intents in the scene <!-- id:5wh8xtv -->
  - Decision Q15 and the design's Launchers row. The third risk's fallback (`AppIntentSceneDelegate` on `SceneDelegate`, `UISceneAppIntent`) is not built: the phone check in the design's Testing Strategy decides whether it is needed.
  - Blocked-by: 5wh8xto (Launchers)
  - Stream: 1
  - Requirements: [6.12](requirements.md#6.12), [7.1](requirements.md#7.1), [7.2](requirements.md#7.2)
  - [x] 23.1. Write tests for the launcher intents in the scene <!-- id:5wh8xtw -->
    - In `MedataTests/LauncherIntentTests.swift`: `CaptureIntent` and `LogDoseIntent` each conform to `TargetContentProvidingIntent` (`intent is any TargetContentProvidingIntent.Type` over the two types).
    - The mapping the scene handler and `perform()` share gives each launcher's destination: `CaptureIntent.launcher.destination == .capture` and `LogDoseIntent.launcher.destination == .entry(.insulin)`.
    - `runsInTheAppInTheForeground` keeps all three intents, `LogCarbsIntent` included.
    - Simulator tests, as the intents compile for iOS only (`docs/agent-notes/platform-launchers.md`). No test calls `perform()` or reads an intent's `@Dependency`, which traps outside a running intent.
    - Blocked-by: 5wh8xto (Launchers)
    - Stream: 1
    - Requirements: [7.1](requirements.md#7.1), [7.2](requirements.md#7.2)
  - [x] 23.2. Adopt `TargetContentProvidingIntent` and handle the launchers in the root view <!-- id:5wh8xtx -->
    - In `Packages/MedataKit/Sources/Launchers/Intents.swift`, `CaptureIntent` and `LogDoseIntent` adopt `TargetContentProvidingIntent` and each declares `public static let launcher: Launcher` (`.capture`, `.logDose`), the one place that names its launcher. Both keep `allowedExecutionTargets = .main`, `supportedModes = .foreground` and the `@Dependency` router. `perform()` calls `router.open(Self.launcher.destination)`; where the scene handler has already opened it, that second open changes nothing (6.12).
    - In `Medata/App/MedataApp.swift`, beside `.onOpenURL` on `RootTabs`: `.onAppIntentExecution(CaptureIntent.self)` and `.onAppIntentExecution(LogDoseIntent.self)`, each calling `Self.router.open` with its intent type's `launcher.destination`. The handler reads `MedataApp.router`, never the intent's `@Dependency`, which resolves only while the system runs the intent.
    - `LogCarbsIntent` stays as it is, without `TargetContentProvidingIntent`. The glucose widget's `Carbs` button runs it until the glucose task list's next phase makes the widget's buttons links and deletes it.
    - Blocked-by: 5wh8xtw (Write tests for the launcher intents in the scene)
    - Stream: 1
    - Requirements: [6.12](requirements.md#6.12), [7.1](requirements.md#7.1), [7.2](requirements.md#7.2)

## Newest toolchain

- [x] 24. Newest iOS and warnings as errors <!-- id:5wh8xty -->
  - The design's Toolchain row and decision Q16. Xcode 27.3 (27C47), Swift 6.4.4 and iOS 27.3 are the newest on 2026-12-23.
  - `Config/Debug.xcconfig` and `Config/Release.xcconfig`: `IPHONEOS_DEPLOYMENT_TARGET = 27.3` and `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES`, in the shared settings both files repeat. `SWIFT_VERSION` stays `6.0`: 6 is the newest language mode this compiler accepts.
  - `Packages/MedataKit/Package.swift`: `platforms: [.iOS("27.3"), .macOS(.v27)]`, and every target, test targets included, gets `swiftSettings: [.treatAllWarnings(as: .error)]`, set once for all targets rather than repeated in each.
  - Fix every warning this turns into an error with the current API, never by silencing it. No `#available` or `@available` in `Medata`, `MedataWidgets` or `Packages`.
  - The Lint row's SceneKit rule is not part of this task: estimation task 32 adds it as it removes the last use.
  - Ends with `make debug`, `make debug-stub`, `make test` and `make lint` passing from a clean `.build`, as an incremental build hides warnings in files it does not compile.
  - Stream: 1
  - Requirements: [4.1](requirements.md#4.1)

## Make targets

- [ ] 25. Make targets for the checked-out code, and faster app tests
  - Decisions Q18 and Q19 and the design's Commands row.
  - make dev builds the checkout and installs it; no target takes a tag.
  - make test leaves out the UI tests and make test-ui runs them on four copies of the simulator.
  - Config/scripts/dev.sh and its test are deleted.
  - Ends with make test and make test-ui and make lint passing.

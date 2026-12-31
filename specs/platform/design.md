# Platform — Design

## Overview

The platform is the project skeleton and the shared services every other spec builds on: the Xcode project and package layout, storage, credentials, developer mode, build identity, the navigation shell with links and launchers, the Settings and About shells, and the design tokens. Requirement numbers refer to [requirements.md](requirements.md).

## Architecture

### Project layout

```text
Medata.xcodeproj                 file-system-synchronised groups: folders are the navigator
Medata/                          app target (SwiftUI)
  App/                           MedataApp, AppData, SceneDelegate, RootTabs
  Pages/                         one folder or file per page, nothing else (10.4)
  Shared/
    Components/                  interface elements used by more than one page (9.7, 10.3)
    Dictation/                   hearing speech as text, for the note sheet and the entry sheet (voice 6.1)
    Formatters/                  number and date formatting used by more than one page (10.3)
  Resources/                     assets, bundled model and food database
MedataWidgets/                   widgets and Control Centre controls
Packages/MedataKit/              local Swift package; builds for iOS and macOS, so Tools/ can link it
  Sources/<module>/
  Tests/<module>Tests/
Tools/                           Mac-side training and harness, and the phone runner's own project (training spec)
Config/                          Debug.xcconfig, Release.xcconfig, Info.plist files, build scripts
Makefile
```

Interface code is in the app target (10.2). Everything else is in `MedataKit`, where the compiler enforces the dependency table below and tests run with `swift test`, without a simulator.

### Package modules

| Module | Holds | May depend on |
| --- | --- | --- |
| `Platform` | Storage, artefact store, credentials, developer mode, build info, logging, the memory left to the app | GRDB |
| `Tokens` | Colour, spacing, motion and text-style tokens | — |
| `Navigation` | `AppRouter`, `Destination` (no SwiftUI) | — |
| `Launchers` | The three launcher App Intents | `Navigation` |
| `WidgetShared` | Types shared with widgets | — |
| `Records` | Event log and hand-entered records | `Platform` |
| `LibreLinkUp` | The LibreLinkUp client and its request limit, linked by the app and by the widgets | `Platform`, `WidgetShared` |
| `Glucose` | Sources, ingestion, current glucose; writes the widget snapshot | `Platform`, `Records`, `WidgetShared`, `LibreLinkUp` |
| `Dosing` | Calculation, schedules | `Platform`, `Records` |
| `Estimation` | Estimation pipeline, food database, meal record | `Platform`, `Records` |
| `FoodLookup` | The [food lookup](../lookup/design.md): its sources on the phone, their order, its settings | `Platform`, `Records`, `Estimation` |
| `RemoteEstimation` | Provider clients, the developer model host client, the food lookup's online sources and its place search | `Platform`, `Estimation`, `FoodLookup` |
| `Training` | Developer collectors, estimation log, benchmark | `Platform`, `Records`, `Estimation` |
| `Voice` | What can be said, the reading of a dictated sentence, and the resolving of a spoken request ([voice design](../voice/design.md#module)) | `Platform`, `Records`, `FoodLookup` |
| `MedataKit` | The list of every module's schema, and operations that span modules, such as deleting a meal with everything derived from it | all of the above |
| `PhoneRun` | One model run on one capture, for the [phone runner](../training/design.md#phone-runner) and the Mac's tool; no part of Medata | `Platform`, `Estimation`, `Training` |

Rules the table encodes:

- `Estimation` cannot reach `Glucose`, `Dosing` or `RemoteEstimation`.
- Only `LibreLinkUp` and `RemoteEstimation` may make network requests, and only `RemoteEstimation/PlaceSearch/` may read location; lint rules fail any other use (2.3, 2.4).
- `Estimation` compiles for macOS, so it imports no ARKit. Whether the AR session lives in the app target or an iOS-only module is the estimation design's choice.
- The app and widgets take tokens from `Tokens` and intents from `Launchers`, so both targets use one definition of each.
- Any module that defines tables or queries may also depend on GRDB.
- Where one module needs another's data without being allowed to depend on it (Dosing needs current glucose; the export needs meals), `MedataKit` fetches it and passes it in as a value.
- A further kind of input (another device, another data source) is a new module, or a new source inside an existing one, added as a row of this table. It stores its data as events through `Records` and needs no change to the modules already here.
- A spec's own design may split its module further but may not add a dependency this table does not allow without changing this table.

### Page inventory

`Pages/` holds exactly these. A page reached from one parent sits inside its parent's folder; a page reached from several sits at the top level. Each spec's design adds its pages here. Each page builds its elements from the SwiftUI control that [visual/components.md](visual/components.md) names for them (9.3).

| Path under `Pages/` | Page | Kind | Spec |
| --- | --- | --- | --- |
| `Home/` | Home | tab | glucose |
| `Graph/` | Graph | tab | records |
| `Graph/GraphOptions` | Graph options | sheet | records |
| `Records/` | Records | tab | records |
| `Records/DeleteByDate` | Delete by date | sheet | records |
| `Settings/` | Settings | tab | platform |
| `Settings/Glucose` | Glucose settings | pushed | glucose |
| `Settings/Capture` | Capture settings | pushed | estimation |
| `Settings/Insulin` | Insulin settings | pushed | dosing |
| `Settings/RemoteEstimation` | Remote estimation settings | pushed | estimation |
| `Settings/FoodLookup` | Food lookup settings | pushed | lookup |
| `Settings/Voice` | Voice settings | pushed | voice |
| `Settings/About` | About | pushed | platform |
| `Settings/Developer` | Developer | pushed | platform |
| `Settings/EstimationLog` | Estimation log | pushed | training |
| `Settings/Benchmark` | Benchmark | pushed | training |
| `Capture/` | Capture | full-screen cover | estimation |
| `Capture/MealReview` | Meal review | pushed inside the capture cover | estimation |
| `MealDetail/` | Meal detail | pushed from Records and Graph | estimation |
| `ChangeFood/` | Change food | sheet from review and detail | estimation |
| `Entry/` | Entry (carbohydrate, insulin, glucose, activity) | sheet | records |
| `Entry/Intake` | Intake presets | mode of the entry sheet | records |
| `DoseWorking/` | Working | sheet from review, detail and entry | dosing |
| `Note/` | Note | sheet, developer mode | training |
| `WeighedMass/` | Weighed mass | sheet from review and detail, developer mode | training |

Export is a Settings row that performs an action and has no page. Widget and control views are in `MedataWidgets/`; they are not pages.

Departures from 10.1–10.4: none.

## Components and Interfaces

### Platform module

```swift
public final class Storage: Sendable {
    public init(directory: URL, schema: [@Sendable (Database) throws -> Void]) throws
    public let database: DatabasePool
}
```

- **Location.** `Application Support/Medata/medata.sqlite` in the app's own container, with file protection `completeUntilFirstUserAuthentication` set explicitly on the `Medata/` directory and on the database file when it is created (1.5). Widgets never open it (Decision 6): they read the snapshot in the shared container, and readings a widget fetched itself are added to that snapshot and stored as records by the app when it next runs.
- **One database (1.1).** WAL mode through `DatabasePool`, with foreign keys on and `secure_delete` on for every connection ([set-wide Decision 4](../decision_log.md)). No encryption and no custom SQLite build.
- **Schema (1.4).** Each module provides one function that creates its tables. `MedataKit` lists them, and `Storage` registers the list as a single GRDB migration with `eraseDatabaseOnSchemaChange` on. When the schema a build would create differs from the stored one, GRDB erases the database and recreates it; `Storage` then empties `meals/` and `developer/`, since they refer to records that no longer exist. There are no incremental migrations.
- **Ownership.** `MedataApp.init` opens the one `Storage` through `DataAccess`, so it exists for background launches that have no scene. `AppData` holds it and everything made over it, and exists only while the database is open.
- **Background launches.** If the database cannot be opened because the device has not been unlocked since it restarted, `Storage.init` throws, the background task ends without writing, and nothing is erased. The process does not keep the failure (Q17): `DataAccess.open` tries again at an unlock (`protectedDataDidBecomeAvailable`), when the scene becomes active, for a background refresh and for an answer to a reminder. Once the database is open, everything made over it is made as at a launch.

```swift
public struct ArtefactStore: Sendable {
    public func write(_ data: Data, meal: UUID, name: String) throws   // throws if the file exists (1.3)
    public func url(meal: UUID, name: String) -> URL?
    public func deleteAll(meal: UUID) throws
    public func mealsWithFiles() -> [UUID]      // for the launch sweep (records design)
}
```

Files are at `Application Support/Medata/meals/<meal id>/`, written atomically. There is no overwrite or append call.

```swift
public struct Credentials: Sendable {
    public func set(_ secret: String, for key: CredentialKey) throws
    public func get(_ key: CredentialKey) throws -> String?
    public func delete(_ key: CredentialKey) throws
}
```

Keychain generic passwords in the access group shared with `MedataWidgets`, accessibility `afterFirstUnlockThisDeviceOnly`, not synchronisable (3.2, 3.3). `CredentialKey` is a closed enum; each owning spec adds its cases. `Credentials` is the only place a secret is persisted: no record, setting, export, note or bundle type has a field for one, and secrets enter only at run time from the user (3.1).

```swift
@MainActor @Observable public final class DeveloperMode {
    public var isOn: Bool                       // UserDefaults "developerMode", default false (4.4)
    public func register(_ c: any DeveloperCollector)
    public func collectedBytes() -> Int64       // sum over collectors (4.8)
    public func deleteCollected() throws        // every collector (4.8)
    public func deleteCollected(meal: UUID) throws   // every collector; product rule 15
}

public protocol DeveloperCollector: Sendable {
    func collectedBytes() -> Int64
    func delete(meal: UUID) throws              // called when a meal is deleted
    func deleteAll() throws
}
```

- Every item in 4.5 checks `isOn` at the moment it would show or record; nothing caches the value (4.6).
- Turning the switch off calls nothing (4.7).
- `MedataKit`'s meal deletion calls `ArtefactStore.deleteAll(meal:)` and `deleteCollected(meal:)` whether the switch is on or off, so nothing kept about a meal outlives it.
- Collectors store under `Application Support/Medata/developer/`, a directory marked excluded from backup (2.6).
- Collectors only read pipeline outputs; no estimation code reads `isOn` (4.9).

```swift
public enum BuildInfo {
    public static let stamp: String             // Info.plist "MedataBuildStamp"
    public static let configuration: String     // "Debug" | "Release"
}

public struct Log: Sendable {
    public init(category: String)
    public func info(_ event: StaticString, _ fields: LogField...)
    public func debug(_ event: StaticString, _ fields: LogField...)
    public func error(_ event: StaticString, _ fields: LogField...)
    public func launch(stubModels: Bool, developerMode: Bool, models: [(role: String, version: String)])   // the launch line (5.2)
}
public indirect enum LogField { case id(UUID), count(Int), ms(Int), flag(Bool), code(String), named(StaticString, LogField) }
```

`Log` wraps `os.Logger`. A line is `event=<event>` followed by each field as `id=`, `count=`, `ms=`, `flag=` or `code=`, or, for a `named` one, under a key written in the source, as `pending=14`. `LogField` has no case for a measured quantity, a free string or data, so logging a health value, image or credential needs a deliberate change to this type (2.5). Anything emitted more than once a second uses `debug` (5.3). The launch line is `event=launch stamp=<stamp> configuration=<Debug|Release> model_source=<model|stub> developer_mode=<true|false>` (5.2), then `<role>=<version>` for each model the build has, where the role is `segmenter`, `reconstruction` or `depth_completion` and the version the one in the model's metadata; its keys are not `LogField` cases, so `launch` writes it.

### Build

| Item | Design |
| --- | --- |
| Toolchain | The newest released Xcode and the Swift compiler it ships, at every build (Xcode 27.3, Swift 6.4.4 and iOS 27.3 on 2026-12-23). `swift-tools-version`, the Swift language mode and the deployment target are set to the newest that toolchain offers, in the app, the widgets and the package alike. Complete strict-concurrency checking is on; the app target defaults to `MainActor` isolation. A new toolchain is adopted in one change that raises all of these together. Warnings are errors in the app, the widgets and the package, so a deprecated API fails the build, and no code is written for an older iOS: no `#available`, no `@available`. |
| Configurations (4.1) | `Config/Debug.xcconfig`, `Config/Release.xcconfig`; no others. Distribution archives use Release. Both set `ENABLE_USER_SCRIPT_SANDBOXING = NO`, because the lint and stamp scripts read the source tree and `.git`. |
| Stub models (4.2) | Compilation condition `MODEL_STUB`, defined only by `make debug-stub` and by the app build of `make test` and `make test-ui`, whose capture tests run on the stubs. A build script fails a Release build in which it is defined. |
| Model check (4.3) | A Release build phase fails with `error: bundled model <name> missing` when a model that `Config/bundled.json` lists ([training design](../training/design.md)) is absent from `Resources/`. |
| Signing and identifiers | Team `6G974YC4Z2`, automatic signing. Bundle identifiers `rtob.MeData` (app) and `rtob.MeData.MeDataWidgets` (widgets). App Group `group.rtob.MeData`. Keychain access group `$(AppIdentifierPrefix)rtob.MeData.shared`. All follow from `MEDATA_BUNDLE_ID` and are set in `Config/` and each target's entitlements file; the app and the widgets carry the same App Group and Keychain access group. Each capability spec adds the entitlements it needs. |
| Info.plist | One per target, in `Config/`, outside the synchronised folders so it is processed once and not also copied as a resource. |
| Stamp (5.1) | A build phase in both targets writes `Stamp.h` to the derived-files directory as a declared output. Info.plist preprocessing is on with that header as its prefix, so `MedataBuildStamp` is filled in without any tracked file changing. |
| Lint (2.3, 2.4, 3.1, 9.2) | SwiftLint runs as a build phase over `Medata/`, `MedataWidgets/`, `Packages/MedataKit/Sources/`, `Tools/medata/Sources/` and `Tools/PhoneRunner/`; errors fail the build. Custom rules: no colour literal or system colour outside `Tokens`; no `URLSession`, `Network`, `Data(contentsOf:)` with a remote URL, `AsyncImage` or WebKit outside `LibreLinkUp` and `RemoteEstimation`; no `identifierForVendor` or advertising identifier anywhere; no `CoreLocation`, `MapKit` or map search outside `RemoteEstimation/PlaceSearch/`; no SceneKit, which is deprecated without a compiler warning on iOS. `make lint` also runs a secret scan over tracked files. |
| Commands | `make debug`, `make debug-stub`, `make release`, `make dev`, `make test`, `make test-ui`, `make lint`, `make phone-runner`, `make test-phone`. Each works on the code that is checked out; none of them changes what that is (Q18). `make test` runs the build scripts' tests, `swift test` on `Packages/MedataKit` and `Tools/medata`, the Python tools' tests, and the app's unit tests on a simulator. `make test-ui` runs the app's UI tests on several copies of the simulator at once, four by default (Q19). `make dev` makes a Debug build signed for the phone named by `DEVICE` (default `you`) and installs it; `make phone-runner` makes and installs a Release build of the [phone runner](../training/design.md#phone-runner), an app and a project of its own, with no model in it; `make test-phone` tests a [second copy of the app](../training/design.md#trial-copy) on the phone; `make debug`, `make release` and `make dev` first put the bundled models in place ([training design](../training/design.md)); the `Estimation` module is optimised in Debug as well, or the live view would not keep up. |

### Navigation module

```swift
public enum AppTab: Sendable { case home, graph, records, settings }
public enum EntryMode: Sendable { case intake, carbohydrate, insulin, glucose, activity }
public enum Destination: Equatable, Sendable {
    case capture, entry(EntryMode), graph
    case speak               // the entry sheet, listening (voice 10.3)
    public init?(url: URL)   // medata://capture, medata://entry/carbohydrate|insulin|glucose|activity, medata://graph, medata://speak; carbohydrate opens .intake, the preset list (records 3.1)
    public var url: URL      // the link back: init(url: d.url) == d for every destination a link reaches
}
public enum Surface: Equatable, Sendable {
    case capture, entry(EntryMode)      // presented by RootTabs
    case pageSheet(String)              // presented by a page, named by the page
}

@MainActor @Observable public final class AppRouter {
    public private(set) var tab: AppTab = .home
    public private(set) var surfaces: [Surface] = []   // bottom to top; at most one of capture or entry
    public private(set) var dismissing: Surface?        // the surface the router has asked to close
    public private(set) var pending: Destination?       // waits for a surface to close (6.10, 6.11)
    public private(set) var listens = false             // set by open(.speak) as its sheet is presented

    public func select(_ tab: AppTab)
    public func open(_ destination: Destination)        // links, launchers, in-app buttons
    public func present(pageSheet name: String)         // called by .pageSheet
    public func setHoldsWork(_ holds: Bool, for surface: Surface)
    public func holdsWork(_ surface: Surface) -> Bool   // false for a surface not presented
    public func setEntryMode(_ mode: EntryMode)         // the entry sheet's own mode menu
    public func takeListens() -> Bool                   // read once by the entry page, which then listens; clears it
    public func didDismiss(_ surface: Surface)          // called when that surface has closed
}
```

Every sheet and cover in the app is in `surfaces`: `RootTabs` binds one `fullScreenCover` and one `sheet` to the capture or entry element, and each page presents its own sheets with the shared `.pageSheet` modifier, which binds to its element. `open` is a pure state transition; the first matching row applies:

| State when `open(d)` is called | Result | Criterion |
| --- | --- | --- |
| `surfaces` is empty | Present `d`, or select Graph | 6.7, 6.8 |
| `d` is the capture or entry surface already in `surfaces`, in the same mode | No change | 6.12 |
| Any surface holds work | `d` replaces any pending destination; `open(pending)` is run again each time a surface closes | 6.10 |
| No surface holds work | The top surface becomes `dismissing`; each `didDismiss` removes it and asks the next to close; `d` is opened when `surfaces` is empty | 6.11 |

- **One at a time (6.5).** `surfaces` can hold `capture` or one `entry`, never both, and a `pageSheet` only above the page that presents it.
- **Top-down dismissal.** A surface leaves `surfaces` only in its `didDismiss`. Surfaces close one at a time, so a presentation is never requested while another is still closing.
- **Graph.** `open(.graph)` selects the Graph tab and leaves its navigation stack as it is.
- **Capture tab (6.1, 6.3).** `RootTabs` keeps its own selection, `tab(AppTab)` or `capture`, because every `Tab` needs a selection value. Only `tab` values reach the router, through `select`, so `router.tab` never becomes Capture. Capture's tab content is an empty view that calls `open(.capture)` on appear. As the cover starts to close, `RootTabs` selects `router.tab` again, so the earlier tab is showing when the tab bar is uncovered.
- **Cold start (6.2, 6.6).** `tab` starts at Home; a pending destination presents over it.
- **Holding work.** A surface calls `setHoldsWork(true, …)` while it has unsaved input or an estimate in progress. The flag is cleared when the surface is removed.
- **Speak.** `open(.speak)` is `open(.entry(.intake))` through every row of the table, and sets `listens` as that sheet is presented or where it is already showing ([voice design](../voice/design.md#dictation-on-the-entry-sheet)).
- **Links carry nothing (6.9).** `Destination(url:)` reads only the host and first path component, and returns nil for anything but the seven links of 6.7. Query items and further path components are ignored.

### App target

| Piece | Design |
| --- | --- |
| Router | `MedataApp` holds the one `AppRouter` as a static; `init` registers it with `AppDependencyManager` and the root view puts it in the environment, so views, intents and `SceneDelegate` share it. An intent's dependency resolves only while the system runs that intent, so `SceneDelegate`, which UIKit creates, reads the static. |
| Links | `onOpenURL` → `Destination(url:)` → `router.open`. Unknown URLs are dropped. |
| Launchers (7.1, 7.2) | Three launcher App Intents (`CaptureIntent`, `LogDoseIntent`, `SpeakIntent`) in the `Launchers` module. All three are tools, `@AppIntent(.tool)` with a description each, so Siri opens them while the app has tools that record ([voice 8.1](../voice/requirements.md#8.1)). The module's `Launcher` enum gives each launcher's `Destination`; the intents and the quick actions both use it. The app and `MedataWidgets` link `Launchers` statically, which puts its intents in each target's App Intents metadata with no `AppIntentsPackage` (Q14). Every intent sets `allowedExecutionTargets = .main` and `supportedModes = .foreground`, so it always runs in the app process, and adopts `TargetContentProvidingIntent`, so the system hands it to the app's scene before it runs (Q15). The root view handles each with `.onAppIntentExecution(_:perform:)`, which calls `router.open` with the launcher's destination; SwiftUI runs that before the app comes to the foreground and before `perform()`, so the destination is set when the scene first shows. `perform()` takes the router as an `@Dependency` and calls `router.open` with the same destination, which changes nothing where the handler has already run (6.12) and opens it where the system ran the intent without the scene. The glucose widget's buttons are links ([glucose design](../glucose/design.md)), not intents. `MedataWidgets` declares a `ControlWidget` over each launcher intent for Control Centre and the Lock Screen. An `AppShortcutsProvider` in the app exposes the three launchers to Spotlight, Shortcuts and the Action button. App-icon quick actions are static Info.plist items whose type is the `Launcher`'s raw value; an app delegate adaptor names `App/SceneDelegate` as the scene delegate class, and it maps the chosen item to its `Destination` at cold start (connection options) and warm start (`performActionFor`). |
| Orientation (6.13) | Info.plist allows portrait and both landscape orientations. Capture and the Graph are laid out for landscape; every other page reflows with system behaviour. |
| Saving (6.14–6.16) | One shared `SaveButton` in `Shared/Components`. It takes a label and an `async throws` write, disables itself from the press until the surface has closed, gives success feedback and then dismisses only when the write returns, and on a throw enables itself again, stays open and shows `Couldn't save` beneath itself. Every surface that saves a record uses it. |
| Permissions (3.4–3.7) | Each owning module requests at first use and reports `granted`, `denied` or `undetermined`. `Shared/Components/PermissionNotice` shows the denied state with `Open Settings`, and for `undetermined` with no data shows `No data received` (3.7). Info.plist carries usage strings for camera, Health read, Bluetooth, speech, microphone, the local network (model host) and location while in use ([food lookup](../lookup/design.md#online)); nothing asks for photo-library access ([estimation Decision 2](../estimation/decision_log.md)). No request is made at launch. |
| Settings (8.1) | `Pages/Settings/SettingsPage` builds its list from one static table of rows; the two developer rows are included while `DeveloperMode.isOn`. |
| Developer (4.4, 4.8) | `Pages/Settings/Developer` holds the switch, the collected size, and `Delete collected data`, plus a slot the training and estimation specs fill with their developer settings. The size and delete rows show whether the switch is on or off. |
| About (8.2–8.4) | Attributions come from `[LicenceRecord]` supplied by each bundled model's metadata and the food database's metadata. The processing line reads a `RemoteEstimationStatus` value supplied by the estimation spec. The stamp is `BuildInfo.stamp`. |
| Dark (9.4) | `.preferredColorScheme(.dark)` on the root scene. |
| Accent (9.5) | The asset catalogue's accent colour is neutral. `Color.medataAccent` is applied only inside `SaveButton` and the brand mark. |
| Tokens (9.1, 9.2) | The `Tokens` module mirrors [visual/MASTER.md](visual/MASTER.md) and is imported by the app and the widgets. The lint rule in the Build table fails on a colour written anywhere else. |
| Shared elements (9.7) | [visual/components.md](visual/components.md) lists the shared elements; each is one file in `Shared/Components` and no page defines its own version. |
| Estimating mark (9.6) | `Shared/Components/EstimatingMark`. |
| App icon | None is set. Its place is `Resources/AppIcon.icon`, an Icon Composer file made from an SVG in [visual/brand/](visual/brand/); the steps are in [UI_CONFIGURATION.md](../../docs/UI_CONFIGURATION.md#app-icon). |
| Touch area (9.8) | Shared button styles put padding, background and `contentShape` inside the label. |

## Data Models

| Store | Contents | Backup |
| --- | --- | --- |
| `Application Support/Medata/medata.sqlite` | All records | yes |
| `Application Support/Medata/meals/<id>/` | Meal artefacts | yes |
| `Application Support/Medata/developer/` | What developer mode collects | excluded |
| `UserDefaults.standard` | Settings the app alone reads, including `developerMode` | yes |
| App Group `UserDefaults` and container | What widgets read (glucose spec) | yes |
| Keychain, shared access group | Credentials | this device only |

This table is every place Medata writes (2.1); anything else that leaves the device goes by a path in requirement 2.2, through the module that owns the path. Platform itself creates no tables.

## Error Handling

| Condition | Behaviour |
| --- | --- |
| `Storage.init` throws | In the background, the task ends without writing. In the foreground, the app shows `Medata's data could not be opened.` and nothing else. It is tried again as Background launches says, and at each return to the foreground; a link opened meanwhile opens its page once the database does. |
| Keychain read fails | `Credentials.get` throws; the caller shows its not-connected state. |
| Artefact write to an existing name | Throws; the caller treats it as a programming error. |

## Risks and Assumptions

- Risk: the Capture tab's selection cannot be intercepted without the tab bar briefly showing Capture as selected | Verify: the first shell task builds `RootTabs` on the iOS 27 simulator; a setter that refuses Capture shows Capture selected for about 130 ms at the tap | If wrong: Capture's tab content is an empty view that calls `open(.capture)` on appear, and `RootTabs` restores its own selection as the cover starts to close; `router.tab` is not touched. `RootTabs` is built this way (Capture tab, above).
- Risk: a Control Centre control used while the app is not running runs its intent before `MedataApp.init` has registered the router | Verify: device test in the launcher task | If wrong: the intent writes its destination to the App Group defaults and `MedataApp` reads it once at launch.
- Risk: with `SceneDelegate` named as the scene's delegate class, the system does not hand a launcher intent to SwiftUI's `onAppIntentExecution` | Verify: the device check below, with the console open | If wrong: `SceneDelegate` adopts `AppIntentSceneDelegate`, the intents adopt `UISceneAppIntent`, and `scene(_:willPerformAppIntent:)` calls `router.open`.

## Testing Strategy

Package tests use Swift Testing and run on macOS with `swift test`.

| Area | Tests |
| --- | --- |
| `Storage` | Against temporary directories: fresh create; reopen keeps rows; a changed schema gives an empty database and empty `meals/` and `developer/`; the file opens with the `sqlite3` command-line tool. |
| `ArtefactStore` | A second write to the same name throws and leaves the first file's bytes unchanged. |
| `DeveloperMode` | Default off; `collectedBytes`, `deleteCollected` and `deleteCollected(meal:)` reach every registered collector with the switch on and off. |
| `AppRouter` | One test per row of the `open` table. A property test drives the router with seeded random sequences of `open`, `select`, `present(pageSheet:)`, `setHoldsWork` and `didDismiss`, and checks after every step: `tab` is never Capture; `surfaces` never holds both capture and entry; a surface holding work is never removed by `open`; a destination deferred behind such a surface opens when it closes, and it is the most recently deferred one. No library is needed: a seeded generator and a parameterised Swift Testing test. |
| `Destination(url:)` | The seven links of 6.7 parse, `entry/carbohydrate` to `.entry(.intake)`; `entry/intake` and unknown hosts give nil; extra path components and query items change nothing; `Destination(url: d.url) == d` for each of the seven. |
| `Log` | The launch line contains the four fields of 5.2 and the version of each model given. |

App tests run on the simulator with a Debug stub build.

| Area | Tests |
| --- | --- |
| Shell (UI test) | Tab bar shows four tabs and Capture; choosing Capture shows the cover and closing returns to the earlier tab; each link and each quick action opens its destination from a cold start and a warm start. |
| Start-up (UI test) | A database that cannot be opened shows the message and nothing else; one that can be opened by the time the app next comes to the foreground, on its own or for a link, shows the app. |
| Settings (UI test) | Rows with developer mode off and on; the Developer screen shows size and delete in both states. |
| `SaveButton` | A throwing write leaves the surface open with its values and the failure text; success feedback follows the write. |
| Build scripts | A Release build without a model that `Config/bundled.json` lists fails with the model's name; a Release build with `MODEL_STUB` fails; the stamp matches the format and the tree stays clean. |
| Lint | Fixture files fail for an inline colour, for `URLSession` in a package module outside `LibreLinkUp` and `RemoteEstimation`, and for `identifierForVendor`. |

Checked on the phone once the app is built: the second and third risks above; controls on the Lock Screen and in Control Centre; each launcher, from its control, Siri and its quick action, opens its destination from a cold start and from the background with no `[Scene:…] delegate not invoked, but no scene captured` or `Throwing unknown NSError` line in the console; a record arriving while the phone is locked is stored (1.5); the `developer/` directory carries the backup-exclusion flag.

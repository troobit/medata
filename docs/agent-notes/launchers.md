# Launchers and the widget extension

The intents in `Packages/MedataKit/Sources/Launchers`, the shortcuts and quick actions in `Medata/App`, and the `MedataWidgets` target. The rules are in `specs/platform/design.md` (App target, Build).

## Intents

- `CaptureIntent`, `LogDoseIntent` and `LogCarbsIntent` each open one `Destination` on the app's router and write nothing. `Launcher` (`capture`, `logDose`) holds the two launchers' destinations; `LogCarbsIntent` opens `.entry(.intake)` and has `isDiscoverable = false`, so Shortcuts does not offer it.
- `supportedModes = .foreground` and `allowedExecutionTargets = .main` make an intent run in the app's process, where `MedataApp.init` has registered the router with `AppDependencyManager`.
- `allowedExecutionTargets` needs iOS 27 and macOS 27. The package builds for macOS 26, so it is a computed static with `@available`, not a stored one.
- `@Dependency` resolves only inside the system's perform flow. Calling `perform()` from a test traps with `AppDependency … was not initialized prior to access`, so the package tests check each intent's destination, mode and target and never perform one.
- The three `perform` bodies are written out in each type: the metadata extractor reads each intent's own declaration.

## Intents metadata

- The build writes `Metadata.appintents/extract.actionsdata` into the app and into `PlugIns/MedataWidgets.appex`. Both list the three intents; the app's also lists the two shortcuts. Reading that file is the quickest check that an intent is exposed.
- The app lists `LaunchersPackage` in `MedataIntents.includedPackages` (`Medata/App/Shortcuts.swift`). The widget extension lists nothing: it links the `Launchers` product directly, and the build warns that listing a statically linked module's package is redundant.

## Shortcuts and quick actions

- `MedataShortcuts` is the `AppShortcutsProvider`. Every phrase contains `\(.applicationName)`, which the system requires.
- Quick actions are `UIApplicationShortcutItems` in `Config/Medata-Info.plist`. An item's type is a `Launcher` raw value.
- `AppDelegate` exists only to name `SceneDelegate` in the scene configuration. `SceneDelegate` reads the item from the connection options (cold start) and from `windowScene(_:performActionFor:)` (warm start).
- `SceneDelegate.router` is a static that `MedataApp.init` sets. `init` runs before any scene connects, so it is set by the time either call arrives.

## MedataWidgets target

- A widget extension (`com.apple.product-type.app-extension`) with the synchronised folder `MedataWidgets/`, `Config/MedataWidgets-Info.plist` and `Config/MedataWidgets.entitlements`. The app target depends on it and embeds it with an `Embed Foundation Extensions` phase (`0731`).
- It links the package product `Launchers` (`Launchers` and `Navigation` only), not `MedataKit`, so the extension carries no storage code. The glucose spec adds the products its widgets need.
- Its build phases are Lint and Stamp, then the usual three. Lint therefore runs twice in a build, once per target.
- It does not default to `MainActor` isolation; only the app target does.
- The bundle type is `MedataWidgetBundle`, because a type named like its module (`MedataWidgets`) makes qualified names ambiguous.
- One `ControlWidget` per intent, with kinds `rtob.MeData.control.<name>`.

## Not checked here

Controls in Control Centre and on the Lock Screen, Siri and Spotlight, and a control used while the app is not running (the design's second risk) need the phone. `QuickActionTests` covers the quick actions on the simulator by holding the app's icon on the Home Screen.

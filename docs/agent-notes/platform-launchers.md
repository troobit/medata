# Platform launchers: intents, quick actions, controls

How `specs/platform/tasks.md` task 21 is built, and what is not obvious from the code.

## Where things are

- `Packages/MedataKit/Sources/Launchers/Launchers.swift`: `Launcher` (`capture`, `logDose`) and its `destination`. Platform-neutral, so the package test runs on macOS.
- `Packages/MedataKit/Sources/Launchers/Intents.swift`: `CaptureIntent` and `LogDoseIntent`, inside `#if os(iOS)`.
- `Medata/App/MedataShortcuts.swift`: the `AppShortcutsProvider` (Capture, Log dose).
- `Medata/App/SceneDelegate.swift`: `AppDelegate` (named by `@UIApplicationDelegateAdaptor` in `MedataApp`) returns a scene configuration whose `delegateClass` is `SceneDelegate`, which opens quick actions.
- `Config/Medata-Info.plist`: `UIApplicationShortcutItems`; each item's type is a `Launcher` raw value.
- `MedataWidgets/`: `MedataWidgetsBundle` (`@main`) and `LauncherControls.swift` (`CaptureControl`, `LogDoseControl`), and the glucose widgets (`glucose-surfaces.md`).

## Intents

- iOS only because an `AppIntent` conformance built with a macOS 27 deployment target strongly references `AppIntent.allowedExecutionTargets` (new in macOS 27). On a macOS 26 Mac every test bundle that links `Launchers` (including `MedataKitTests`) then fails to load with `Symbol not found: …allowedExecutionTargets…`. Leaving the property out does not help; the conformance itself references it. Hence the `Launcher` enum for the package test, and `MedataTests/LauncherIntentTests` (iOS simulator) for `allowedExecutionTargets == .main` and `supportedModes == .foreground`.
- The glucose widget's buttons are links, not intents (`glucose-surfaces.md`).
- No `AppIntentsPackage` (decision Q14). Both targets link `Launchers` statically and get its intents in their metadata; Xcode warns "Remove 'Launchers.LaunchersPackage' from 'includedPackages'" if one is listed. Check what a target exposes in `<bundle>/Metadata.appintents/extract.actionsdata` (JSON: `actions`, `autoShortcuts`, each action's `allowedTargets`, `isDiscoverable`, `supportedModes`).

## From a launcher to its page

- The launchers are `TargetContentProvidingIntent`s, so the system hands them to the app's scene, and the root view's `.onAppIntentExecution` (beside `.onOpenURL` in `MedataApp`) opens the destination before the app comes to the foreground. `perform()` runs after it and opens the same destination; `AppRouter.open` then changes nothing (platform 6.12). It is what opens the destination when the system runs the intent without the scene.
- Seen on the iOS 27.3 simulator with both controls in Control Centre, from a cold start and from the background: the scene's handler runs first, then `perform()` 0.2 to 2 seconds later. So the router is registered by then, and naming `SceneDelegate` does not keep the intent from SwiftUI. Neither of the two lines the design's phone check looks for was logged.
- Each run logs two errors from `com.apple.appintents` that change nothing: `didFailHandling … nonConformingDelegate`, because `SceneDelegate` does not adopt `AppIntentSceneDelegate`, and `AsyncSignal already completed`.
- [Apple's article](https://developer.apple.com/documentation/appintents/directing-app-intents-to-your-apps-scenes) asks for `UIApplicationSupportsMultipleScenes` to be `YES` for an intent to reach a scene at launch. The app has it `NO`, and the handler is called at launch all the same. With `YES` the handler was called twice at a cold start.
- Each intent's static `launcher` is the one place that names its destination, read by the handler and by `perform()`.
- `TargetContentProvidingIntent` and `onAppIntentExecution` are unavailable on macOS, one more reason the intents are iOS only.

## The router outside views

- `@Dependency` / `@AppDependency` resolve only while the system runs an intent. Reading one anywhere else traps inside AppIntents, even with the router registered: a test calling `perform()`, and a `SceneDelegate` property, both crash. So `MedataApp.router` is a static: `init` registers it with `AppDependencyManager`, the root view puts it in the environment, and `SceneDelegate` reads it directly.
- Registering takes a `@Sendable` autoclosure, which cannot read the main-actor static; `init` copies it to a local first.

## Quick actions

- Cold start: `scene(_:willConnectTo:options:)` reads `connectionOptions.shortcutItem` before `RootTabs` exists; `router.open` is pure state and `RootTabs` presents it on appear, as for a cold-start link.
- Warm start: `windowScene(_:performActionFor:) async -> Bool`.
- `onOpenURL` keeps working with the custom scene delegate, because `SceneDelegate` does not implement `scene(_:openURLContexts:)`.
- `MedataUITests/QuickActionTests` drives SpringBoard: Home button, hold `icons["Medata"]`, tap the action's title. `MedataUITests/Destinations.swift` holds the `expect`/`close` helpers shared with `LinkTests`.

## MedataWidgets target

- Links the `Launchers`, `WidgetShared`, `LibreLinkUp`, `Platform` and `Tokens` products, and nothing that reaches `Storage`.
- Hand-written in `project.pbxproj` with the same fixed IDs: target `…0104`, product `…0204`, synchronised group `…0404`, phases `…0514` Sources, `…0524` Frameworks, `…0534` Resources, `…0545` Stamp, `…0546` Lint, app's embed phase `…0551`, `Launchers` product `…0602`, dependency `…0703`/`…0713`, configurations `…0805`/`…0851`/`…0852`.
- Phases: Stamp then Lint, then Sources, Frameworks, Resources. Info.plist preprocessing with the stamp header, as in the app; `MedataBuildStamp` is in `Config/MedataWidgets-Info.plist`. Lint runs the same whole-tree SwiftLint as the app's phase.
- Default actor isolation is `MainActor`, as in the app. Entitlements in `Config/MedataWidgets.entitlements` are the app's (App Group, Keychain access group); check with `plutil -p` on `MedataWidgets.appex-Simulated.xcent` in DerivedData.
- The app embeds it with a copy-files phase to `PlugIns` (`dstSubfolderSpec = 13`). `COPY_PHASE_STRIP = NO` in both xcconfigs: with the default YES, each build warns "not stripping binary because it is signed" for the extension.
- The simulator shows the controls working (above). The phone checks in the platform design's Testing Strategy are still to be made.

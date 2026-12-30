# Platform launchers: intents, quick actions, controls

A launcher opens Capture, Log dose or Speak from outside the app: a control on the Lock Screen or in Control Centre, Siri or Shortcuts, or a long press on the app's icon. The rules are [platform, Launchers](../../specs/platform/requirements.md#7-launchers).

Numbers such as 6.12 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/platform/decision_log.md).

## Where things are

- `Packages/MedataKit/Sources/Launchers/Launchers.swift`: `Launcher` (`capture`, `logDose`, `speak`) and its `destination`. Platform-neutral, so the package test runs on macOS.
- `Packages/MedataKit/Sources/Launchers/Intents.swift`: `CaptureIntent`, `LogDoseIntent` and `SpeakIntent`, inside `#if os(iOS)`.
- `Medata/App/MedataShortcuts.swift`: the `AppShortcutsProvider` (Capture, Log dose, Speak).
- `Medata/App/SceneDelegate.swift`: `AppDelegate` (named by `@UIApplicationDelegateAdaptor` in `MedataApp`) returns a scene configuration whose `delegateClass` is `SceneDelegate`, which opens quick actions.
- `Config/Medata-Info.plist`: `UIApplicationShortcutItems`; each item's type is a `Launcher` raw value.
- `MedataWidgets/`: `MedataWidgetsBundle` (`@main`) and `LauncherControls.swift` (`CaptureControl`, `LogDoseControl`, `SpeakControl`), and the glucose widgets ([glucose-surfaces.md](glucose-surfaces.md)).

## Intents

- iOS only because an `AppIntent` conformance built with a macOS 27 deployment target strongly references `AppIntent.allowedExecutionTargets` (new in macOS 27). On a macOS 26 Mac every test bundle that links `Launchers` (including `MedataKitTests`) then fails to load with `Symbol not found: …allowedExecutionTargets…`. Leaving the property out does not help; the conformance itself references it. Hence the `Launcher` enum for the package test, and `MedataTests/LauncherIntentTests` (iOS simulator) for `allowedExecutionTargets == .main` and `supportedModes == .foreground`.
- Each launcher is a tool: `@AppIntent(.tool)` and a `description`, so Siri still opens its page once the app has tools that record, when it runs no App Shortcut's phrase ([voice 8.1](../../specs/voice/requirements.md#8.1)). The App Shortcuts stay for Spotlight, Shortcuts and the Action button.
- `description` is declared as `IntentDescription?`. Declared without the `?` it does not witness the protocol's requirement: the metadata still holds the text, and `(any AppIntent.Type).description` is nil.
- The trait builds in `Launchers`, and both the app's and the widget extension's `extract.actionsdata` list the three launchers with `systemProtocols: ["com.apple.link.systemProtocol.ToolIntent"]`. Whether Siri then offers each twice is a phone check of the [voice design](../../specs/voice/design.md#risks-and-assumptions).
- Speak ([voice 10.3](../../specs/voice/requirements.md#10.3)) opens `Destination.speak`: the entry sheet on its preset list, with the microphone already listening ([platform-navigation.md](platform-navigation.md), [voice-dictation.md](voice-dictation.md)).
- The glucose widget's buttons are links, not intents ([glucose-surfaces.md](glucose-surfaces.md)).
- No `AppIntentsPackage` (Q14). Both targets link `Launchers` statically and get its intents in their metadata; Xcode warns "Remove 'Launchers.LaunchersPackage' from 'includedPackages'" if one is listed. Check what a target exposes in `<bundle>/Metadata.appintents/extract.actionsdata` (JSON: `actions`, `autoShortcuts`, each action's `allowedTargets`, `isDiscoverable`, `supportedModes`).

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
- `MedataUITests/QuickActionTests` drives SpringBoard through `QuickAction.choose`: Home button, hold `icons["Medata"]`, tap the action's title. `SpeakTests` chooses Speak the same way.
- A UI test runs an intent in the app with `AppIntentsTesting`: `IntentDefinitions(bundleIdentifier: "rtob.MeData").intents["SpeakIntent"].makeIntent().run()`. It works on the simulator, with the app running or not, and the scene's `onAppIntentExecution` handler is what opens the destination. `MedataUITests/Destinations.swift` holds the `expect`/`close` helpers shared with `LinkTests`.

## MedataWidgets target

- Links the `Launchers`, `WidgetShared`, `LibreLinkUp`, `Platform` and `Tokens` products, and nothing that reaches `Storage`.
- Its Info.plist is preprocessed with the stamp header, as the app's is; `MedataBuildStamp` is in `Config/MedataWidgets-Info.plist`. Lint runs the same whole-tree SwiftLint as the app's phase.
- Default actor isolation is `MainActor`, as in the app. `Config/MedataWidgets.entitlements` holds the App Group and the Keychain access group; check with `plutil -p` on `MedataWidgets.appex-Simulated.xcent` in DerivedData.
- The app embeds it with a copy-files phase to `PlugIns` (`dstSubfolderSpec = 13`).
- The controls have been seen working on the simulator only. The phone checks are in the platform design's [Testing Strategy](../../specs/platform/design.md#testing-strategy); [specs/README.md](../../specs/README.md#closing-a-spec) says whether they have been made.

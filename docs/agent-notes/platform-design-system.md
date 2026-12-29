# Platform design system: tokens and shared elements

The app's colours, fonts, spacing and motion are named values ("tokens") in one file, `Packages/MedataKit/Sources/Tokens/Tokens.swift`, and the elements several pages share (save button, close button, permission notice, the estimating mark) are in `Medata/Shared/Components/`. The rules are [platform, Design system](../../specs/platform/requirements.md#9-design-system); the values are in [MASTER.md](../../specs/platform/visual/MASTER.md) and the elements in [components.md](../../specs/platform/visual/components.md).

Numbers such as 9.8 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/platform/decision_log.md).

## Tokens (`Packages/MedataKit/Sources/Tokens/Tokens.swift`)

- Mirrors `specs/platform/visual/MASTER.md`: `Color` tokens, `Font` roles (`largeNumber`, `row`, `metadata` …), `Spacing` (4 / 8 / 16 / 24 / 32 / 48) and `Motion` (`press`, `shutterPulse`, `presentEnter`, `presentExit`). MASTER.md's `system` motion rows have no token; they use the control's own animation.
- Tokens built on `UIColor` system colours are inside `#if canImport(UIKit)`, so the package still builds for macOS. On the Mac only `medataAccent`, the capture colours, `confidenceVeryLow` and `placeholderFG` exist.
- This is the only file the `colour_outside_tokens` lint rule exempts. A new or changed token also goes into MASTER.md.

## SaveButton and the shared button styles (`Medata/Shared/Components/`)

- `SaveButton(label, write:)` runs a `SaveAction`, an `@Observable` class kept apart from the view so `MedataTests/SaveButtonTests` can drive it without a UI test: `isSaving` disables the button from the press; when the write returns, the injected `feedback` closure (`UINotificationFeedbackGenerator` `.success`) runs and then `dismiss`; a throw sets `failed`, clears `isSaving` and `Couldn't save` shows beneath the button.
- `isSaving` stays true after a write that returns, because the surface is still on screen during the dismiss animation; clearing it there would let a quick second press write the same record twice. Feedback and dismiss are closures rather than `.sensoryFeedback(trigger:)` so their order is explicit and the tests check it.
- `CloseButton` (`Shared/Components`) is the Close of the capture cover and the entry sheet: `Button(role: .close)` calling `@Environment(\.dismiss)`, placed in `ToolbarItem(placement: .cancellationAction)`. `dismiss` sets the presentation's binding to false, as a swipe does, so `RootTabs`' `onChange` and `onDismiss` run the same way. Callers set the identifier (`CaptureClose`, `EntryClose`). The entry sheet is wrapped in a `NavigationStack` so its toolbar shows.
- `WideButtonStyle` (`.wide`, `.wideProminent`) is a `PrimitiveButtonStyle` that rebuilds the button with the label at `frame(maxWidth: .infinity)` and `contentShape(.rect)`, inside the system `.glass` / `.glassProminent` style, so the whole visible button responds (9.8). `SaveButton` uses `.wideProminent` tinted `Color.medataAccent`; nothing else may use the accent.

## PermissionNotice

- `PermissionState` (`granted`, `denied`, `undetermined`) is in `Platform`, so every owning module reports the same type.
- `PermissionNotice(state, receivedData:, deniedLine:, noDataLine:)`. The denied line comes from the caller because each feature words it differently (`Camera access denied`, Bluetooth access denied …); `No data received` and `Open Settings` are fixed. Undetermined with data, and granted, show nothing.
- Built from `ContentUnavailableView` with an `Open Settings` `.glass` button. `Open Settings` opens `UIApplication.openSettingsURLString`. The notice never requests access.
- Tests check the pure `PermissionNotice.notice(for:receivedData:deniedLine:)`. `MedataUITests/PermissionTests` resets camera, microphone, photos, Bluetooth, Health and local-network access, launches, and fails on a SpringBoard alert or anything covering Home. A temporary microphone request on Home made it fail, so it does catch a request at launch.
- `noDataLine` lets a feature word what it has not received: Apple Health passes `No readings received` (glucose 4.4). The default is `No data received`.

## Usage strings (`Config/Medata-Info.plist`)

- Camera, Health read, Bluetooth (always), speech, microphone and local network. `MedataTests/InfoPlistTests` checks each is present and ends with a full stop.
- No photo-library string: [estimation Decision 2](../../specs/estimation/decision_log.md) says Medata saves nothing to the photo library and asks for no photo-library permission.
- Info.plist preprocessing runs the C preprocessor: an apostrophe in a value survives but gives `warning: missing terminating ' character`, and `//` cuts the value. Write usage lines without either.

## App icon

The developer makes it by eye; the steps are in [UI_CONFIGURATION.md](../UI_CONFIGURATION.md#app-icon).

- The build uses the file only where `ASSETCATALOG_COMPILER_APPICON_NAME` names it. Without the setting it succeeds with no icon and no warning; with the setting and no file it fails.
- An `.icon` file is a folder: `icon.json`, and the SVGs or PNGs in `Assets/`. Xcode makes the PNG sizes from it. An asset catalogue's `AppIcon.appiconset` takes no SVG.
- An SVG with no `width` and `height` is drawn at its `viewBox` size, 128 points of 1024 for the brand mark.

## EstimatingMark

- The three subpaths of `specs/platform/visual/brand/icon.svg` (bowl, stem, dot) in its 128-unit square, scaled to fit and stroked at 24 units with round caps. `PhaseAnimator` draws bowl, then stem, then dot with `Motion.presentEnter` and clears them with `Motion.presentExit`, repeating.
- The dot is a zero-length line. `trimmedPath(from: 0, to: t)` of it strokes to the whole dot for any `t > 0` and to nothing at 0, so trimming makes it pop; it fades in with opacity instead.
- `MarkStroke` is declared `nonisolated` because `Shape.path(in:)` is a nonisolated requirement and the app target defaults to `MainActor`.

# Design system and shared elements

The tokens in `Packages/MedataKit/Sources/Tokens` and the shared elements in `Medata/Shared/Components`. The rules are in `specs/platform/visual/MASTER.md`, `visual/components.md` and `specs/platform/design.md` (App target).

## Tokens

- One file, `Tokens.swift`: `Color` and `Font` extensions, and the `Spacing` and `Motion` enums. A view imports `Tokens`; `MedataKit` re-exports it too.
- Every colour built from a `UIColor` is inside `#if canImport(UIKit)`, so it does not exist on macOS. The package still builds there, but package code that must run on macOS cannot name those tokens.
- `Spacing` names the six steps `xxSmall` (4) to `xLarge` (48). `Motion` holds ready `Animation` values, one per row of the motion table that the system does not animate itself.
- `Font` tokens are named by role (`total`, `rowValue`, `metadata`, and so on), not by the kit style they map to.
- `onAccent` (black) is the label colour on the accent. `.glassProminent` draws a white label whatever the tint, which cannot be read on `#63FF00`.
- No lint rule covers fonts, spacing or motion; only colour is checked.

## SaveButton

- `SaveButton(label:write:)` dismisses with the environment's `dismiss`, so it closes whichever sheet or cover it sits in.
- Its state is `SaveRun`, in the same file. The tests in `MedataTests/SaveButtonTests.swift` drive `SaveRun` with recording closures for feedback and dismissal; nothing taps the view. No page uses the button yet, so there is no UI test of it.
- `isRunning` stays true after a write that returned, so a second tap while the surface closes writes nothing. A throw sets it back to false.
- Success feedback is `UINotificationFeedbackGenerator`, called before `dismiss`. `.sensoryFeedback` was not used because it fires on a view update, which gives no order against the dismissal.
- The failure text uses `textPrimary`; there is no error colour token.

## Button styles

- `.largeGlass` and `.largeGlassProminent` are `PrimitiveButtonStyle`s that rebuild the button with the system `.glass` or `.glassProminent` style and give the label the full width. The system style supplies the padding and the glass, so the widened label is inside them and the whole capsule responds.
- Regular and small buttons use the system styles directly.

## PermissionNotice

- `PermissionNotice(state:hasData:denied:)`. The owner passes the denied wording (`Camera access denied`, `Bluetooth access denied`). `content` is nil when nothing shows, and is what the tests read.
- Denied shows whether or not data was received. `No data received` shows only for `undetermined` without data.
- `PermissionState` is in `Platform`. Nothing in the platform requests a permission.
- The usage strings are in `Config/Medata-Info.plist`, one per access the design's Permissions row names: camera, photo-library add, Health read, Bluetooth, speech, microphone and the local network (the model host).
- `MedataUITests/PermissionTests` checks that no alert is up on SpringBoard after launch.

## EstimatingMark

- The three strokes are `Path`s in the SVG's 128-unit square. `MarkStroke` trims, strokes with a 24-unit round line and scales to the frame, so the caller only gives a frame.
- The dot is a line of no length whose round cap draws it. It cannot be trimmed, so it fades in.
- `MarkStroke` is `nonisolated`: the app target defaults to `MainActor`, and a `Shape` conformance isolated to it does not compile.
- `PhaseAnimator` steps through 0 to 3 strokes drawn and starts again.

## Looking at an element

No page shows these yet. To see one, put it in `HomePage` for a build, install on a simulator and take `xcrun simctl io <device> screenshot`; then put the page back.

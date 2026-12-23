# Platform navigation: router, shell, links

How `specs/platform/tasks.md` tasks 5–8 fit together, and what is not obvious from the code.

## Where things are

- `Packages/MedataKit/Sources/Navigation/`: `Destination.swift` (`AppTab`, `EntryMode`, `Destination(url:)` and its inverse `url`, `Surface`) and `AppRouter.swift`. No SwiftUI.
- `Destination(url:)` checks the scheme as well as the host, so `https://capture` is nil. Only `medata` URLs reach `onOpenURL` today (no associated domains), but the parser does not rely on that.
- `.entry(.carbohydrate)`, the amount form, has no link of its own: its `url` is carbohydrate mode's, which opens `.entry(.intake)`. It is the one destination whose link does not lead back to it.
- `Medata/App/MedataApp.swift`: holds the one `AppRouter` as the static `MedataApp.router`, registers it with `AppDependencyManager`, puts it in the environment, handles `onOpenURL`. Quick actions and intents: `platform-launchers.md`.
- `Medata/App/RootTabs.swift`: the tab bar, the capture cover and the entry sheet.
- `Medata/Shared/Components/PageSheet.swift`: `.pageSheet(_:isPresented:content:)`, for a page's own sheets.
- `Medata/Pages/<Name>/<Name>Page.swift`: one page per tab or surface. Each empty page shows its name with accessibility identifier `<Name>Page`. Home is built (`glucose-surfaces.md`); its identifier is on a container. The entry sheet is built (`records-entry.md`); its form's `List` carries `EntryPage.<mode>` (`intake`, `insulin` …). Settings is built (`platform-settings.md`); its identifier is on its `List`, a collection view. The UI tests rely on these identifiers and find a page with `app.descendants(matching: .any)["<Name>Page"]` where it may not be a static text.

## AppRouter

- `surfaces` is computed from a private `[Presented]` that pairs each surface with its holds-work flag, so removing a surface drops its flag and `setEntryMode` keeps it. `setEntryMode` also rewrites `dismissing` when it names the entry surface: `RootTabs.entryPresented` compares `dismissing` with the current mode, so a stale mode would show the sheet again and leave `dismissing` set after the close.
- A destination that cannot open yet is kept in `pending`. `didDismiss` removes the surface, then runs `open(pending)` again; that single re-run gives both "deferred until the work-holding surface closes" (6.10) and "close top-down, then open" (6.11).
- A link to the surface already showing (row 2) leaves `pending` as it is: 6.10's "most recent such link" counts only links to a different destination.
- `pending` and `holdsWork(_:)` are public for `RootTabs`, which keeps what an in-app open carries in step with them (`dosing-insulin-sheet.md`).
- `present(pageSheet:)` ignores a name already in `surfaces`; `didDismiss` of a surface not presented changes nothing.
- The property test (`AppRouterPropertyTests`) uses a SplitMix64 generator and replays from the seed in the failure message. It was checked against three deliberate bugs (no deferral, first link kept instead of the latest, flag not cleared on removal); it caught all three only after the "owed destination and nothing holds work ⇒ the top surface is dismissing" check was added.

## Views mirror the router

- `RootTabs` and `PageSheet` keep a local `Bool` per presentation (`showsCapture`, `showsEntry`, the page's own binding) and set it from router state with `onChange`. Binding a presentation straight to router state does not work: `Close` and a swipe set the binding to false, and the router has no "please close" call.
- `onDismiss`, which runs after the close animation, is the only place `didDismiss` is called. So the next presentation (a pending destination) never starts while one is still closing.
- `entryDidDismiss` also sets `showsEntry = entryPresented` itself. When an entry mode closes and another was pending, `didDismiss` removes one and adds the other in one step, so `entryPresented` stays true and its `onChange` does not run. Without that line the pending mode is in `surfaces` and no sheet shows. `DosePillTests` covers it.
- A surface counts as presented while it is in `surfaces` and is not `dismissing`. When `dismissing` names it, the local `Bool` goes false and SwiftUI closes it.

## The Capture tab (iOS 27, `TabRole.prominent`)

- `RootTabs` keeps its own selection (`tab(AppTab)` or `capture`). Capture's tab content is `Color.clear` that calls `open(.capture)` on appear. When `showsCapture` goes false, the selection is set back to `router.tab`.
- Why: with a setter that refused Capture, a screen recording showed the earlier tab's selection pill gone and Capture highlighted for about 130 ms at the tap. Restoring the selection in `onDismiss` showed no tab selected for about half a second as the cover slid away. Restoring it at the start of the close shows the earlier tab as soon as the bar is uncovered.
- The accessibility tree reports the earlier tab selected through all of this, so XCUITest cannot see the flash. Check it with a recording: `xcrun simctl io <udid> recordVideo --codec h264 out.mp4` while a UI test taps, then `ffmpeg -i out.mp4 -vf "select='between(t,A,B)',crop=iw:330:0:ih-330,scale=240:-1,tile=4x12" -fps_mode passthrough -frames:v 1 frames.png`. The recording has a variable frame rate; list frame times with `ffprobe -show_entries frame=pts_time` to find the bursts of activity.
- Tab bar buttons in XCUITest have the SF Symbol name as identifier and the tab title as label, so `tabBars.buttons["Records"]` matches by label.

## UI tests

- `XCUIApplication.open(url)` relaunches the app with the URL: it is a cold start every time. To hand a link to the running app, use `XCUIDevice.shared.system.open(url)`; it shows no confirmation for the `medata` scheme. `LinkTests` checks the app kept its tab across a chain of such links.
- A swipe on a small label inside a sheet does not dismiss it. Drag from 15 % to 98 % of the screen height with `press(forDuration:thenDragTo:)`.
- The dark test sets `XCUIDevice.shared.appearance = .light` and checks the screenshot's mean brightness is below 0.3 (about 0.99 without `.preferredColorScheme(.dark)`).
- `.pageSheet` is exercised by the Records editor and by Glucose settings' two sheets.
- `MedataUITests/Destinations.swift` has `Shown` and `XCUIApplication.expect(_:after:)` / `close(_:)`, shared by `LinkTests` and `QuickActionTests`.

## Simulators shared between worktrees

- Several worktrees (for example the orbit implementations under `specs/platform/.orbit/worktrees/`) build the same bundle identifier. When two run UI tests on the same simulator at once, one session's app replaces the other's mid-test, and failures show screens from the other branch. Run `make test SIMULATOR='<a device only this worktree uses>'` (create one with `xcrun simctl create "<name>" "iPhone 18 Pro" com.apple.CoreSimulator.SimRuntime.iOS-27-3`).
- Look for the worktree's simulator before creating one (`xcrun simctl list devices | grep -i impl`; `Medata impl-2` and `Medata orbit-impl-2` exist). Two devices with the same name make `name=<name>` match nothing, and xcodebuild reports it cannot find a device.

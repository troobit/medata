# Navigation and shell

How the router, the tab bar, the surfaces and links fit together. The rules are in `specs/platform/design.md` (Navigation module, App target).

## Router (`Packages/MedataKit/Sources/Navigation`)

- `AppRouter` holds `tab`, `surfaces` (bottom to top) and `dismissing`. It imports no SwiftUI, so `swift test` covers it.
- `open` only ever adds a surface when `surfaces` is empty. With surfaces presented it stores the destination in `pending` (internal, read by tests through `@testable`) and, when nothing holds work, names the top surface in `dismissing`.
- `didDismiss` is the only call that removes a surface. It then runs `open(pending)` again, which either presents, asks the next surface to close, or keeps waiting behind a surface that holds work.
- Clearing a holds-work flag does not by itself start the waiting destination; it is tried again when a surface closes.
- `setEntryMode` rewrites the entry element in `surfaces`, its holds-work flag and `dismissing` together.
- The property test (`AppRouterPropertyTests`) keeps its own account of which surfaces hold work and which destination was deferred last, and compares after every step. Its generator leaves out `setEntryMode`.

## Shell (`Medata/App`)

- `MedataApp.init` creates the router, registers it with `AppDependencyManager` and puts it in the environment. `onOpenURL` passes `Destination(url:)` to `open`.
- `RootTabs` has its own selection type, `tab(AppTab)` or `capture`. The binding's getter is always `.tab(router.tab)`; the setter calls `open(.capture)` or `select`. On the iOS 27.3 simulator the tab bar does not show Capture selected after the cover closes, so the fallback in the design's Risks section is not used.
- Capture is `Tab(…, role: .prominent)`, which draws it apart from the other four.
- The cover and the entry sheet are presented while the router holds their surface, `dismissing` does not name it, and the user has not closed it. The last is a `@State` flag per surface: the router has no close call, so the user's close is local until `onDismiss` reports it with `didDismiss`. Reporting at `onDismiss` keeps to one presentation change at a time.
- `.pageSheet(name, isPresented:)` in `Shared/Components/PageSheet` is for a page's own sheets. The page's `isPresented` state plays the part of that flag. No page uses it yet.
- `CloseButton` calls the environment's `dismiss`, so it works in any sheet or cover.
- The asset catalogue's `AccentColor` is white: the neutral global tint. `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME` in the project file names it.
- The empty pages show their name as text with an identifier `page.<name>`; `EntryPage` shows its mode's name under `page.entry`. Settings is a list with that identifier, so a test that looks for any tab's page matches any element type.

## UI tests

- Tabs are found by identifier (`tab.home` and so on). The identifiers reach the tab bar's buttons a moment after the page appears, so wait for the button before using it.
- `XCUIApplication.open(_:)` starts the app afresh with the link: that is the cold start. `XCUIDevice.shared.system.open(_:)` delivers a link to the running app: the warm start. It shows no confirmation for the `medata` scheme.
- `XCUIDevice.shared.appearance` accepts `.light` and `.dark`; `.unspecified` fails.
- `xcodebuild -quiet` prints nothing about a failing test. Read the exit status, or run without `-quiet` and search for `Test Case`.
- With a cover or sheet presented, the tab bar's buttons are still in the hierarchy but not hittable.
- Every worktree's `make test` installs the same bundle identifier on the simulator named by `SIMULATOR`. Two runs at once on one simulator replace each other's build mid-test: tabs lose their identifiers, or a screen from the other build shows. Give a run its own device: `xcrun simctl create <name> "iPhone 18 Pro" <runtime>`, then `make test SIMULATOR=<name>`.

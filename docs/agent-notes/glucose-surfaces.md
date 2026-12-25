# Glucose: Home, Glucose settings and the widgets

Where glucose is seen: the header of Home, the Glucose settings page and the widgets. App: `Medata/Pages/Home/`, `Medata/Pages/Settings/Glucose/` (the page, `LibreLinkUpSignIn/`, `SensorPairing/`, the copy files), `Medata/Shared/Components/GlucoseValueText.swift`, `Medata/App/DebugSources.swift`. Widgets: `MedataWidgets/GlucoseTimeline.swift`, `GlucoseWidgets.swift`, `GlucoseWidgetViews.swift`. The rules are [glucose 9 to 12](../../specs/glucose/requirements.md#9-target-range); the copy is in [home.md](../../specs/platform/visual/pages/home.md), [glucose-settings.md](../../specs/platform/visual/pages/glucose-settings.md) and [glucose-widget.md](../../specs/platform/visual/pages/glucose-widget.md).

Numbers such as 11.6 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/glucose/decision_log.md).

## The glucose value and the age

- `GlucoseValueText` is built from a `GlucoseDisplay` (Home) or from a text and a status (a Records row, which words its own value with the unit). Its `colour` is the status token, or `textPrimary` with no status.
- A Records row is a hosted cell with no environment, so `TimelineRowView` is handed the `GlucoseService` and reads `settings.target` in its body; a changed range recolours the rows through observation.
- The age on Home and on every widget is `Text(.currentDate, format: .offset(to: time, allowedFields: [.minute, .hour, .day], maxFieldCount: 1, sign: .never))`: `5 minutes`, `2 hours`, `1 day`, and `0 minutes` in the first minute. It updates itself. `SystemFormatStyle.DateReference` gives `2 minutes ago` and `yesterday` instead.
- `GlucoseDisplay` carries the `Trend`; `trendSymbol` and `trendName` come from it. `trendName` (`Rising slowly` …) is the arrow's accessibility label on Home and the widgets. An `Image(systemName:)` inside a `Button` adds nothing to the button's label without one, so VoiceOver and the UI tests would not know the arrow is there.

## Home

- `TimelineView(.everyMinute)` gives a tick dated at the start of its minute. A reading stored since then would be "after the instant" and not current, so the header evaluates `current(at: max(context.date, .now))`. The `home` debug seed ends five seconds before launch to hold this.
- The header is one `Button`; its parts reach XCUITest as the button's label, `4.0, Rising slowly, cgm, 0 minutes`, and also as static texts under `HomePage`.
- `HomePage` is a container (`accessibilityElement(children: .contain)`), so tests find it with `descendants(matching: .any)["HomePage"]`, not as a static text.
- What dosing adds between the header and the grid is in [dosing-home.md](dosing-home.md). The developer-mode slot is an `EmptyView` until a spec supplies it.

## Glucose settings

- The picker has its own `@State` mirrored from `sources.cgmConnection`, and calls `select` from `onChange`: `select` is asynchronous, and a binding straight to it would show the old segment for a moment.
- The sensor's state is derived in a `TimelineView(.periodic(from:by: 10))` from `SensorSource.inputs`, which is an actor property. The view keeps the inputs in `@State` and asks for them again at each tick and each change of the sensor's status (`.task(id:)`).
- `PermissionNotice` takes a `noDataLine`, so Apple Health's `noReadingsReceived` shows `No readings received`. Bluetooth access denied is the notice's denied form.
- A source's action is `Disconnect` whenever its state is not `notConnected` (for the sensor, whenever a sensor is paired), so a rejected LibreLinkUp sign-in is put right by disconnecting and connecting again.
- Writers are read through `GlucoseSources.healthWriters()` and set through `setProvenance`; the list is read again whenever Apple Health's status changes.
- Stepper buttons reach XCUITest as `<identifier>-Increment` and `<identifier>-Decrement`, labelled `<title>, <value>, Increment`.
- After a successful sign-in the system shows `Save Password?` over the app a few seconds after the sheet closes. Taps then go to that prompt while the app's own elements still read as present. The UI tests tap `Not Now`, in SpringBoard or the app, once it is hittable, and tap it again until the prompt has gone: a tap that lands while the prompt is still coming in is lost.
- `LibreLinkUpSource.start()` publishes its status before fetching. Selected again inside the request interval it cannot fetch, and it would otherwise keep saying `Not selected` until the gate opened.

## Debug fakes for the UI tests

- `MEDATA_FAKE_SOURCES` (Debug only) replaces the HealthKit store, the LibreLinkUp transport, the Bluetooth link, the decoder and the credentials with `DebugSources`. Options, comma-separated: `health-empty`, `bluetooth-denied`. What each fake answers is in the header of `MedataUITests/GlucoseSettingsTests.swift`.
- `MEDATA_GLUCOSE_SETTINGS` holds `GlucoseSettings` as JSON, stored before the service reads them, so a test starts at a bound.
- A launch given `MEDATA_DIRECTORY` keeps `snapshot.json` and the request gate under that directory, not in the App Group container. Otherwise one test's LibreLinkUp request closes the gate for the next for five minutes.
- Debug seeds: `home` (a rising `cgm` run ending at 4.0 five seconds ago, three older single readings at 3.2, 12.0 and 6.0, and an intake after the 3.2) and `disputed` (three readings, two marked).
- `MedataUITests/StatusColour.swift` reads a text's colour from a screenshot of its element; for a Records row it skips the leading 60 points, where the symbol has its series colour.

## Widgets

- `GlucoseTimelineBuilder` does the work and is what the tests drive; `GlucoseTimelineProvider` only adapts it to WidgetKit. Placeholder and snapshot use `current(chart:)`, which reads the files and sends nothing.
- While LibreLinkUp is selected the builder always merges `widget-fetched.json`, whether or not this build fetched, so points fetched earlier stay on the widget until the app has stored them.
- Reload: `.atEnd` when LibreLinkUp is not selected. When it is, `.after(gate.nextOpening)`, except that an open gate (no session, so no slot spent) gives `now + 300 s`; `.after(now)` would have the system ask again at once.
- With `.atEnd` and a display that will not change in the next 31 minutes the timeline has one entry dated now, so the system asks for a new timeline as soon as its budget allows. That is what the design specifies.
- After a 401 the widget sends nothing more until the app has signed in again: the fetcher returns nil while the gate's `needsSignIn` is set ([glucose-health-librelinkup.md](glucose-health-librelinkup.md)).
- `RefreshGlucoseIntent.perform` returns `.result()` and nothing else; the system reloads the widget's timeline after a button intent.
- `GlucoseLayout` holds what a layout carries: its refresh control, the small layout's launchers and the chart. The three `…OpensGraph` constants are the per-family fallback of 11.6 and are false until the phone check says otherwise.
- `GlucoseWidgetView` reads the family and the rendering mode from the environment and hands them to `GlucoseWidgetContent`, which the tests render directly.
- The small layout's three buttons are `Link`s to `Destination.url`, so the app opens them through `onOpenURL` like any link and no App Intent is involved. `systemSmall` takes `Link`s ([Linking to specific app scenes from your widget](https://developer.apple.com/documentation/widgetkit/linking-to-specific-app-scenes-from-your-widget-or-live-activity)). A tap outside the links and the refresh button opens the app where it was: the layout sets no `widgetURL`.
- Each link's label is its emoji in a font larger than the capsule, scaled down by `minimumScaleFactor`, so the capsule's width decides the emoji's size. The words are only accessibility labels.
- The colour lint matches `.systemSmall` as a system colour; write `WidgetFamily.systemSmall`.

## Widget tests

- `MedataTests` compiles the `MedataWidgets` folder as well as its own (the group is in both targets' `fileSystemSynchronizedGroups`), with `MedataWidgetsBundle.swift` left out by the exception set `…0412`, since a test bundle cannot hold a second `@main`. An extension cannot be imported by a test bundle.
- `MedataTests` has no default actor isolation and the widget target defaults to `MainActor`, so widget types that are not views are declared `nonisolated` and compile the same in both.
- There is no snapshot library and no reference image. `GlucoseWidgetViewTests` renders `GlucoseWidgetContent` with `ImageRenderer` on a black ground and reads pixels: which status hue is present, and how much is drawn. The emoji keep their own colours in `ImageRenderer` in every mode, so status hues are read only above the small layout's button row. It does not check which texts a layout holds; that rests on `GlucoseLayout` and on `GlucoseDisplay`'s own tests.
- `ImageRenderer` draws `Button(intent:)`, `Link` and the self-updating age as static content.
- The real widget can be driven on the simulator from a UI test through SpringBoard: hold the Home Screen, `Edit`, `Add Widget`, search, `Add Widget`. Its links and refresh button are then SpringBoard buttons with their accessibility labels. No such test is kept. Remove the widget afterwards: `icons["Medata"]` matches it before the app's icon, which the quick-action tests hold.
- Seen that way with all three links, tapped near the capsule's top edge: each opened its page with the app not running, on another tab in the background, with an entry sheet up and with the export share sheet up.
- Not checked on a device: the widgets in the gallery, a button on a locked phone, and the age shortening in a narrow layout.

# Records: periods and the Graph

How `specs/records/tasks.md` tasks 10–12 are built, and what is not obvious from the code. Package sources: `Packages/MedataKit/Sources/Records/Period.swift`, `Graph.swift` (`GraphPoint`, `GraphData`, `GlucoseAxis`, `GraphSeries`, `EventLog.graphData`) and the Graph's words in `EventText.swift` (`units`, `glucoseRange`, `title`). App sources: `Medata/Pages/Graph/` (`GraphPage`, `GraphModel`, `GraphChart`, `GraphOptions/GraphOptionsPage`).

## Period

- The interval is `calendar.dateInterval(of:)` for `.day`, `.weekOfYear` or `.month`. `previous` is the period holding the millisecond before the start, `next` the one holding the end, so both are inverses across clock changes and the year end (a seeded property test checks 1,500 instants per seed).
- `isCurrent(at:)` is `start <= date < end`: the end belongs to the next period.
- Monday-first weeks come from `Calendar.medata`, which never reads the device's region. A test cannot change `Locale.current`, so it shows that an `en_US` calendar starts on Sunday and that `Period` with `Calendar.medata` starts on Monday.

## graphData and GraphSeries.build

- Glucose reads go through `Row.fetchCursor` with column indices, so a month's 45,000 readings are not copied into `Row`s first. `kind = ? … ORDER BY time, seq` is answered from `reading_kind_time` as a covering index; the test looks for `COVERING INDEX reading_kind_time` in the plan.
- Meals and intakes are one `type IN ('meal', 'intake')` statement. It sorts with a temporary b-tree, which is cheap for a few hundred rows a month.
- Activities are read with `time` in `[start, end + 999 min)`: one that began inside the period and ends after it is found. `build` cuts spans at the period's edges and drops a span or marker with nothing inside.
- The Day list is read only in the Day range, newest first by `(time, seq)`.
- Gaps: a new segment starts where the gap is over 15 minutes (`>`, so exactly 15 joins). A segment of one reading is a point.
- Automatic axis: the greater of the highest `cgm` or `bgl` value and the target's upper bound, rounded up to an even whole number (10.0 stays 10). With neither, 10: the upper bound of glucose's default range, so the chart looks the same before glucose passes a range as after. `target` is nil until glucose exists. A fixed axis clamps both `cgm` and `bgl` values.
- Grams axis: the tallest bar rounded up to tens, 50 at least.
- A dose's `units` is optional; an insulin event without a value plots with no label.

## GraphModel

- `Shown` holds the period, series, Day list, `cgm` path and lone points as one value, so the chart never draws one period's path against another period's axis while a load runs. The toolbar title reads `model.period`, which changes at once.
- Loads are not queued: each increments `generation`, and a load overtaken by a later one is dropped. `builds` counts the builds shown, for the 11.14 tests.
- A build follows a change of period, axis or data only. The series switches and the target band change only what is drawn.
- `setAxisMaximum` changes the value synchronously and returns the reload `Task`, as `RecordsModel.setListed` does, so the segmented control does not flick back. `setFixedAxis(true)` starts at the automatic maximum showing, clamped to 8–25.
- A change reloads when its span meets `[start, end + 999 min)` or is nil. Every stream is charted, so there is no stream filter.
- `followsNow` is set each time a period is chosen. A range change keeps the present moment when it is true, else the start of the period showing. `recalendar` (new day or zone) moves a current period on to the new current one, and keeps any other at its middle, so a zone a few hours away keeps the same day.
- `GraphLoader` (nonisolated) builds the `Path` on the pool reader. `Path` is `Sendable` and single precision: a y of 6.2 reads back as 6.1999998.

## Chart

- The `cgm` path is drawn in `.chartOverlay` through one `CGAffineTransform` made from `proxy.position` of `(start, 0)` and `(end, top)` plus the origin of `geometry[proxy.plotFrame]`. Lone readings are Swift Charts `PointMark`s.
- The insulin strip is the y domain extended 15 % above the glucose maximum, with markers in its middle: a circle for bolus and a square for basal, labelled with units in the Day range. A second `Chart` above would not share the plot width.
- Bars are scaled to the glucose axis. The trailing axis labels 0, half and the grams maximum, and is shown only while carbs are on.
- Activity spans are `RectangleMark`s from 0 to the glucose maximum, first in the chart; a marker is a triangle at 0.
- The chart's environment carries the Medata calendar, its zone and `en_IE`, so day and week strides and the axis labels follow them.

## Page

- The period title is the principal toolbar item with `minimumScaleFactor(0.6)`. The Options button sits at the end of the series-button row: with it in the toolbar, `Fri 18 Dec 2026` truncated.
- Landscape (`verticalSizeClass == .compact`): the range control and series buttons share one row, and the chart takes 0.65 of the container's height (0.5 in portrait). Stacked, the buttons fell under the tab bar.
- Series buttons use `.glassProminent` while on. Under the app's white tint its label is white on white, so the label takes `labelOnNeutralProminent` (black), a token added to `Tokens` and `MASTER.md`.
- An `accessibilityIdentifier` on the `Chart` replaces the identifiers of views inside it. The `no glucose data` overlay is applied after the chart's identifier, in `GraphPage`.
- The Day list's meal rows are plain-style buttons that append `MealDetailLink`. Other rows have no action, and no row has a swipe (11.13).

## UI tests

- Identifiers: `GraphPage` (the scroll view), `GraphChart` (present once loaded), `GraphPeriod`, `GraphPrevious`, `GraphNext`, `GraphToday`, `GraphOptions`, `GraphRange` (segments `Day`, `Week`, `Month`), `GraphSeries.carbs|glucose|insulin` (selected while on), `GraphNoGlucose`, `GraphDayRow.<seq>`, `GraphDayListEmpty`, and in the sheet `GraphOptionsPage`, `GraphAxis` (`Auto`, `Fixed`), `GraphAxisMax` and `GraphOptionsClose`.
- A SwiftUI `Stepper` reaches XCUITest as two buttons, `<identifier>-Increment` and `<identifier>-Decrement`.
- `Destinations.expect(.graph)` finds `GraphPage` on any element; it was a static text while the page was empty.
- To see the chart with a full day of data, a throwaway UI test can read a seed JSON from the Mac's `/tmp`, step back a day and write `XCUIScreen.main.screenshot().pngRepresentation` to `/tmp`; the simulator's test runner reads and writes host paths.

## Not yet checked

- The phone checks of 11.14 (300 ms for a month of 45,000 readings) have not run. The design's fallback, if the overlay path is too slow, is a `Canvas` with `drawingGroup`. Task 14 times `graphData` and `build` on the Mac.

# Records: periods, graph series and the Graph page

The Graph tab draws a day, a week or a month: the glucose line, carbohydrate, insulin and activity over one time axis, with a list of the day's records on request. Package sources are in `Packages/MedataKit/Sources/Records/` (`Period.swift`, `Graph.swift`); the page is in `Medata/Pages/Graph/` (`GraphPage`, `GraphChart`, `GraphModel`, `GraphOptions/`). The rules are [records, Graph](../../specs/records/requirements.md#11-graph).

`cgm` is a reading from a sensor, `bgl` one from a meter or typed by hand.

Numbers such as 11.6 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/records/decision_log.md).

## Period

- A `Period` keeps its range and calendar. Its interval is `calendar.dateInterval(of:for:)` for `.day`, `.weekOfYear` or `.month`, so with `Calendar.medata` a week starts on Monday and a clock-change day is 23 or 25 hours.
- `previous` is the period holding the instant one second before this one's start; `next` is the period holding this one's end. Neither adds a fixed length.
- `Period` takes any calendar. Monday weeks come from `Calendar.medata`, the only one the app passes.

## graphData and GraphSeries (`Graph.swift`)

- `graphData` runs one statement per series on the caller's snapshot. Both glucose reads are `graphReadingsSQL`, which names only `kind`, `time`, `seq` and `value` and so is answered from `reading_kind_time` with no table lookup. The four event reads share `graphEventsSQL`, one type each; meals and intakes are merged in Swift.
- Activities are read with `time` in `[start, end + 999 min)`: an activity's time is its end. `EventLog.longestActivity` is that 999, taken from `HandEntry.minutes`, and `GraphModel` uses it too.
- `GraphData.Dose.units` is optional. A dose another module stores with no value is plotted as a marker with no units label, not as 0 U.
- The day list is `events(in:from:to:)` reversed, which is `time DESC, seq DESC`.
- `GraphSeries.build` takes the target as an optional. The automatic axis is the greater of the highest reading and the target's upper bound, rounded up to an even number, and 2 with neither.
- A fixed axis clamps the plotted values of `cgm` and `bgl`; the automatic axis changes no value.
- An activity with a duration is a span clipped to the period and dropped when nothing is left; one with no duration is a marker only when its time is inside the period.
- `GraphData` and `GraphSeries.Output` members have internal memberwise initialisers. Package tests build them directly; app tests go through the database. `Output()` is public, for the model's state before its first read.

## GraphModel

- State: `period`, `isCurrent`, `series`, `cgmPath`, `dayList`, `options`. `reload()` reads and builds inside one `database.read`, off the main actor, and stores the result. `builds` counts stored results; the tests read it.
- Each `reload` takes a generation number and a result is dropped when a later reload has started, so fast stepping shows only the last period.
- A change of period, of the glucose axis or of the target range (`setTarget`, which `GraphPage` calls when glucose's settings change) starts a reload in a task; `settled()` waits for it. The four switches change only what `GraphChart` draws, so they build nothing.
- `apply(_:)` reloads when the change's span meets `[start, end + 999 min)`, or is nil.
- `isCurrent` is stored, not computed, so the toolbar follows it. `refresh()` (new day, new zone) rebuilds the calendar and takes the period again around the start of the one showing; after midnight yesterday stays showing and `Today` becomes enabled.
- `stepNext()` does nothing on the current period.
- `cgmPath` is in data coordinates: x in seconds from the period's start, y in mmol/L. Each segment is a move and a line per later reading; a segment of one reading is a move and a line to itself, which the round line cap draws as a dot.
- A SwiftUI `Path` keeps single precision. Whole seconds of a month are exact and a value is within 0.000001 mmol/L, but a test must not compare `boundingRect` with a `Double` exactly.
- Options are `graph.carbs`, `graph.glucose`, `graph.insulin`, `graph.targetBand` (absent means on) and `graph.glucoseAxisMax` (absent means automatic; a stored value outside 8–25 is brought inside).

## The chart and the page

- One `Chart`. Its y domain runs to 1.16 × the glucose maximum; the insulin markers sit at 1.08 × in that strip, and the glucose axis marks stop at the maximum. A second chart for the strip would not line up, since only the main chart has axis labels beside its plot.
- Carbohydrate bars are scaled to the glucose axis (`grams / gramsMaximum × top`). One leading `AxisMarks` carries both scales: the glucose values, and half and all of `gramsMaximum` in `seriesCarbs`; a value on both gets the two labels stacked. There is no trailing axis, so the plot keeps the width.
- The latest `cgm` reading is marked in `chartOverlay` with a dot and a bubble (`6.9 · 00:19`). A `DragGesture` on the dot or the bubble sets `scrubbed`, the mark moves to the reading nearest that time (a linear scan of `series.cgm`), and the end of the drag or a change of period clears it. The gesture is on the mark only, so the page still scrolls from anywhere else. The plotted value is the clamped one, so at the top of a fixed axis the bubble reads `≥`. No test drags the mark.
- The chart's `GraphChart` identifier replaces any identifier set inside `chartOverlay`: the bubble reaches XCUITest as a static text with identifier `GraphChart`, and the chart itself is `otherElements["GraphChart"]`. The UI test finds the bubble by its text.
- The Day list shows only while `Records` (`GraphSeries.Records`, view state, off at launch) is on; the chart is 0.75 of the height without it and 0.55 with it. An empty day lists nothing.
- The `cgm` line is drawn in `chartOverlay`: `proxy.position(forX:)` and `position(forY:)` for the period's ends and for 0 and the maximum give one `CGAffineTransform`, offset by the plot frame.
- `Fixed` in the options starts from the maximum the automatic axis shows, brought within 8–25.
- The target range is a parameter of `GraphPage`, which `RootTabs` fills from the glucose settings. With nil no band is drawn and the options sheet shows `Target band` with no range.
- A series button is `.glassProminent` while on. The app's tint is white, so the label's colour is set to `surfacePrimary` then, since the default label would be white on white.
- Identifiers: `GraphPage` (the scroll view), `GraphRange`, `GraphPeriod`, `GraphPrevious`, `GraphNext`, `GraphToday`, `GraphOptions`, `GraphSeries.<Carbs|Glucose|Insulin>` with the value `On` or `Off`, `GraphChart`, `GraphNoGlucose`, `GraphSeries.Records`, `GraphDayRow.<type>`; in the sheet `GraphOptionsPage`, `GraphOption.<carbs|glucose|insulin|targetBand|axis|max>`, `GraphOptionsClose`.
- `MedataUITests/Destinations.swift` finds the Graph by `descendants(matching: .any)["GraphPage"]`.

## UI tests

- `MEDATA_SEED=graph` writes today's records: a meal at 00:10, a dose at 00:07, an intake at 00:05, an activity, twenty `cgm` readings and one `bgl`. The Graph opens on today, and the seeds dated 25 August 2026 are months of steps away.
- Row labels hold today's date, so the tests match their prefix.
- `XCUIApplication.close(_:)` waits for the Close button to stop moving before it taps. From a cold start XCUITest tapped `EntryClose` about 0.25 s after the sheet appeared, while it was sliding in, and a sheet tapped then stays open.

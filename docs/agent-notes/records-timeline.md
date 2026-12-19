# Records: timeline and the Records page

How `specs/records/tasks.md` tasks 6 and 7 are built, and what is not obvious from the code. Package sources: `Packages/MedataKit/Sources/Records/Timeline.swift` (`Calendar.medata`, `TimelineDay`, `Run`, `TimelineRow`, `Timeline.rows`, `latestListedTime`, `timelineDay`, `timelineDays`) and the row text in `EventText.swift`. App sources: `Medata/Pages/Records/` (`RecordsPage`, `RecordsModel`, `TimelineList`), `Medata/Shared/Components/RecordRow.swift`, the meal-detail placeholder in `Medata/Pages/MealDetail/`, and `Medata/App/SeedRecords.swift`.

## Day pages and runs

- Every read is one statement per listed stream: `type = ?` on `event_stream_time`, `kind = ?` on `reading_kind_time`, each `ORDER BY time, seq`. A single `type IN (…)` statement needs a temporary b-tree for the order; `TimelineTests` checks the plans.
- A day's readings are read with every column, not from the covering index alone, because a `bgl` row needs its `mark` to decide whether it opens the editor. That is at most 1,440 lookups by `seq` a day.
- `RecordStream.isReading` (`bgl`, `cgm`) decides which table a stream is in; every other stream is an event type.
- Order within a day is `(time, table, seq)` descending: at one instant every event lists above every reading. Readings and events have separate `seq` spaces, so the table has to be in the key.
- A run's id is `.run(<oldest reading's seq>)`; an open run lists its readings under it as `.reading(_, inRun: true)`. Row ids never repeat: each is a table and a `seq`, and day pages never overlap.
- `Calendar.day(containing:)` force-unwraps `dateInterval(of: .day, for:)`, which a Gregorian calendar always answers.

## RecordsModel

- Marks, `Select` and deletion are in `records-deletion.md`.

- `@MainActor @Observable`. Operations that read (`load`, `loadMore`, `apply`, `reload`) go through `serially`, which chains each on the previous one's `Task`, so a change arriving during a load is applied after it.
- `start()` subscribes to `EventLog.changes()` before the first load and keeps one task following changes for the model's life, not the view's: a tab's `.task` is cancelled when the tab is left, and an `AsyncStream` cannot be iterated again after its consumer was cancelled. `RecordsPage.init` builds throwaway models on every `RootTabs` render; they never call `start()`, so they never subscribe.
- `apply(change)` reads again every day in `[day of span.lower, day after span.upper)`, clamped below to the oldest loaded day unless history has been read to its end. One snapshot seeks down through that window, then the loaded days in it are replaced. That one path covers reloading a touched day, adding a day between loaded days or newer than all of them, and dropping a day that is now empty. A nil span (everything) uses the whole loaded range.
- After a refresh the model tops the rows back up to 50 when history continues, so a deletion does not leave a short list with nothing to trigger a later load.
- `setListed` changes `filterOff` and writes `records.filterOff` synchronously and returns the reload task; a toggle whose state changes later makes the menu misbehave (swift guide, Toggles in a Menu). Tests `await model.setListed(…).value`.
- Day and zone changes (`NSCalendarDayChanged`, `NSSystemTimeZoneDidChange`) reach the model through `.onReceive` on the page and run `reload()` with a new `Calendar.medata(zone: .current)`.
- Paging is `EventLog.timelineDays` in the package, so the size test times the same loop the page runs (`records-size-tests.md`). `RecordsModel.read` copies the filter, calendar and open runs into locals before the `@Sendable` read closure.
- The app target has `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, so `RecordRow.plainGlucose`, a default argument, is declared `nonisolated`.

## The list

- The swipe action and the redraw on a change of marks are in `records-deletion.md`.

- `TimelineList` is a `UICollectionView` list in a representable, not a SwiftUI `List`: on iOS 27 a `List` moves the rows on screen down when rows are inserted above them (the design's risk, recorded in the swift guide). Before each snapshot it notes the topmost visible row's distance below the content offset, applies with no animation, lays out and restores that distance; at the top of the list it does nothing, so a new record shows at the top.
- Hosted cells get no SwiftUI environment, so rows act through the page's `action(row)` closure: a meal appends `MealDetailLink` to the stack's path, an editable record or reading opens the editor, a run calls `model.toggle`. A row with no action does not highlight.
- `nearEnd` fires from `willDisplay` for the last ten rows; `loadMore` ignores calls while one is running.
- `.ignoresSafeArea()` on the representable keeps the large title collapsing with the scroll.
- The editor is `EntryPage(configuration: EntryConfiguration(editing:))` in the page sheet `RecordEditor`, closed by `CloseButton` with the identifier `EntryClose`, as the entry sheet's is.

## Rows and text

- `RecordRow(symbol:valueLine:time:)`, with initialisers for an event, a reading (taking `glucoseValue: (Reading) -> Text`, which glucose will fill with its status colour) and a run. Symbols: meal `fork.knife`, intake `takeoutbag.and.cup.and.straw`, insulin `syringe.fill` in its kind's series colour, glucose `drop.fill` in `seriesGlucose` or `seriesGlucoseBgl`, activity `figure.run` in `seriesActivity`. The page adds a trailing chevron for meals and runs.
- `EventText.valueLine` joins the parts it has with ` · `; a meal with no total and no plate mass has an empty line rather than a figure (estimation 5.7). Estimation's markers (`corrected`, the model tag) are not drawn yet.
- `EventText.dateTime` is the `en_IE` abbreviated date, `, `, then the `en_IE` short time. `Date.FormatStyle(date:time:)` with both would write `25 Aug 2026 at 14:32`. The `en_IE` short time does not pad the hour (`1:05`).
- The filter's toolbar `Menu` passes its label's title to the bar button but not an `.accessibilityValue`, so the label's title is `Filter` while every type is on and `Filtered` otherwise; the title is not drawn.

## UI tests

- `MEDATA_RECORDS` (Debug only, `SeedRecords`): a JSON array of `{type, ago, value, kind, mark, detail}`, `ago` in minutes before launch; `type` is an event type or `cgm`/`bgl`. The app then uses `tmp/MedataSeeded/`, emptied at that launch, as its data directory and writes the records through the one `EventLog`. Without it nothing changes.
- Rows carry the identifier `RecordRow.<event|reading|run>.<seq>` and one combined label: symbol name, value line, date and time. `app.recordsPage` finds the collection view by its identifier `RecordsPage`, with rows or without.
- The scroll test scrolls the seeded list, notes the first row below the navigation bar, saves a reading through `medata://entry/glucose`, and compares that row's frame (found again by its identifier) before and after.
- A run of seeded readings `ago` 40 to 42 minutes splits if midnight falls inside those two minutes; the rows test would then fail once.

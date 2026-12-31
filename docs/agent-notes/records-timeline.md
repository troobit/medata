# Records: the timeline and the Records page

The Records tab lists every record, newest first, under its day. Consecutive `cgm` (sensor) readings collapse into one row, a *run*, that opens on tap. Package source: `Packages/MedataKit/Sources/Records/Timeline.swift` and `EventText.swift`; the page is in `Medata/Pages/Records/` (`RecordsPage`, `RecordsModel`, `TimelineList`), with `RecordRow` in `Medata/Shared/Components/`. The rules are [records, Records timeline](../../specs/records/requirements.md#9-records-timeline).

Numbers such as 9.8 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/records/decision_log.md).

## Day pages and runs (`Timeline.swift`)

- `Calendar.medata(zone:)` is the only calendar Records uses. A day's end is `date(byAdding: .day)` from its start, so a clock-change day is 23 or 25 hours.
- `timelineDay` reads each listed stream with its own statement (`WHERE type = ? … ORDER BY time DESC, seq DESC`) and merges the streams in Swift. One statement with `type IN (…)` and `ORDER BY time` needs a temporary b-tree, which the query-plan test forbids. `EventLog.events(in:from:to:)` is that shape and is not used by the timeline.
- The day read is `SELECT *`, not a covering read of `(seq, time, value)`, because a row needs the reading's `mark` to know whether it is editable. The plan is still a search of `reading_kind_time` with no scan. The 9.8 size test builds the first 50 rows in about 30 ms on the Mac with these row lookups.
- `RecordStream.isReading` (`bgl`, `cgm`) says which table a stream is in; every other stream, known or not, is an event type.
- `Timeline.rows` puts events before readings at one instant. `TimelineRow.ID` carries the table (`event`, `reading`, `run`), because an event, a reading and a run can share a `seq`. A run's id is its oldest reading's `seq`.
- `TimelineDay.records` and `readings` are newest first, unlike `EventLog.events` and `readings`, which are oldest first.
- `timelineDays(before:stop:rows:streams:calendar:opened:in:)` is the one paging loop. With `rows` it reads days until their rows (built with `opened`, to count them) reach that number; with `stop` it reads every day holding a record at or after `stop`. `ended` is true once no older listed record exists. `RecordsModel` and the 9.8 size test both call it, so the size test times the app's own loop. The model builds the rows of the days it returns a second time, which keeps the package function free of the model's `Day` type.

## EventText

- `valueLine` gives `ValueLine(value:note:)`: the note is the word beside the value (`manual`, `Bolus`, `cgm`). A meal's line is `47 g carbs · ≈ 214 g` from `value` and the `plate_g` detail key; its markers (`corrected`, the model tag) are drawn by `RecordRow` ([estimation-review-detail.md](estimation-review-detail.md)).
- `dateTime` joins a date and a time formatted separately. `Date.FormatStyle().hour().minute()` prints `14:0` for 14:00; the minute needs `.twoDigits`.

## RecordsModel

- `days` (newest first) is the state; `rows` is rebuilt from it in `didSet`.
- Every read goes through `read(_:then:)`, which waits for the read before it, takes the model's state as a `Reader`, runs in one database snapshot off the main actor, and applies the result on the main actor. So `load`, `loadMore` and `apply` never interleave. Each reads its days with `Reader.pages`, which calls `timelineDays`: `load` and `loadMore` with `rows: pageRows`, `apply` with `stop`.
- `apply(_:)` reloads the days from the start of the span's first day to the end of its last, bounded below by the oldest loaded day while older days are still to be paged. Once history has ended (`reachedEnd`) there is no lower bound, since nothing would page the older day in. Within the range it seeks day by day with `latestListedTime`, so a day that lost its last record drops out.
- After a change is applied, the model loads afresh if no day is left and pages on if fewer than `pageRows` rows are left. A deletion can empty the loaded days while older records exist, and an empty list never asks for more.
- A change whose streams are all switched off is ignored. A nil span, or a change while no day is loaded, is a first load.
- `setListed` changes `filterOff` and writes `records.filterOff` at once and returns the task that reloads. With the change made inside a `Task`, the menu's `Toggle` reads back the old value and the menu sometimes closes after one tap.
- `observe()` subscribes to `changes()` before the first load. The page also reloads on `NSCalendarDayChanged` and `NSSystemTimeZoneDidChange`.
- Tests check "only the touched days" by changing every stored value with SQL that bypasses the log, then applying one announced change: the touched day shows new values and the others stay stale.

## TimelineList

- A `UICollectionView` plain list in a representable, with a diffable data source over `TimelineRow.ID` and `UIHostingConfiguration` cells. A SwiftUI `List` fails the scroll-position test: a record inserted above moves the top row down by one row height.
- `show` notes the topmost visible row and its distance below the content offset, applies the snapshot without animation, lays out, and sets the content offset so the row is where it was. At the top of the list (`contentOffset.y + adjustedContentInset.top <= 0`) nothing is noted, so a new record shows as the first row.
- A row whose content changed under the same id (an edited value, a run's count or open state) is passed to `reconfigureItems`.
- Hosted cells do not inherit the SwiftUI environment: `NavigationLink(value:)` and `@Environment` do not work in a row. A meal row is a `Button` that appends the meal's id to the page's navigation path.
- `.ignoresSafeArea()` on the representable lets the collection view run under the bars; the large title collapses and the tab bar insets work as for a `List`.
- The swipe is the list configuration's `trailingSwipeActionsConfigurationProvider`, not `.swipeActions`; see [records-deletion.md](records-deletion.md).
- `leadingSwipeActionsConfigurationProvider` gives `Save as quick-add` (voice 9.1) on the row of a meal or an intake for which `QuickAddName.allows` holds: its figures are ones a preset may have. `TimelineList.quickAdd` is nil in `Select`, as `delete` is, and the action never runs on a full swipe.

## The page

- The editor is `EntryPage` in `.pageSheet("RecordEditor")`, with its own `NavigationStack` and `CloseButton` (`EntryClose`). The form reports unsaved input to the router for `.pageSheet("RecordEditor")`.
- `Save as quick-add` sets the record, fills the name with `QuickAddName.name(of:)` or leaves it empty, and presents `quickAddAlert` (`Medata/Shared/Components/QuickAddAlert.swift`), the alert the meal review uses. Its `Save` stores `QuickAddName.preset(from:name:)` through `EntryServices.presets`, and is disabled while that throws. How the preset is made: [voice-services.md](voice-services.md#a-quick-add-from-a-record).
- `MealDetailPage(meal:)` in `Medata/Pages/MealDetail/` is estimation's ([estimation-review-detail.md](estimation-review-detail.md)).
- A reading's value is `GlucoseValueText` in its status colour, given to `RecordRow`'s `value` closure in `TimelineRowView`, which is handed the `GlucoseService` for the target range.
- `RecordsModel.hiddenLine` names the types switched off, in the filter's order; the page gives it to `.navigationSubtitle` (9.2). A `safeAreaInset` above the list does not work: the collection view ignores the safe area, so the line covers the first rows and the large title goes.
- The filter's `Label` title is `Filter` or `Filter, on`; only its symbol shows. The UI test reads the title, since XCUITest cannot see which symbol is drawn; `accessibilityValue` on a toolbar `Menu` did not reach the button.
- Identifiers: the list (or the empty state) is `RecordsPage`; rows are `RecordRow.<meal|intake|insulin|activity|bgl|cgm|run>` with the label `<value>, <note>, <date and time>`; a run's value is `Open` or `Collapsed`; `RecordsFilter`; `MealDetailPage`.

## UI tests and the debug seed

- A Debug build given `MEDATA_SEED` (`timeline` or `long`) writes `DebugSeed`'s records at launch when nothing is stored. `RecordsTests` gives each test its own `MEDATA_DIRECTORY` under `/tmp`, which the simulator's app can write to.
- The `timeline` set's meal lists the foods `White rice, boiled` and `Chicken`, and its manual intake is named `Muffin`, for `Save as quick-add`; its quick-add intake has no name.
- `swipeRight()` on a row with no leading action ends as a tap, as `swipeLeft()` does: it opens an editable row's editor.
- A relaunch that must keep the filter passes neither `MEDATA_SEED` nor `MEDATA_RESET_DEFAULTS`.
- The scroll test finds rows by their own label, takes the frames of two rows in the middle of the screen, writes an intake through the entry link and a preset tap, and compares the frames. It then scrolls to the top to show the record did arrive.
- A menu item tapped while the menu is still opening can land on another item; the filter helper waits for the item's frame to stop changing.
- The editor also opens on a record `EntryPrefill.edit` carries, set by `Adjust` on a spoken record's card: the page takes it once nothing is presented over it, reads the record with `EntryServices.stored(_:)`, and opens nothing where it is no longer stored ([voice-siri.md](voice-siri.md#the-card)).

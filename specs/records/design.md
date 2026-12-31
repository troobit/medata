# Records — Design

## Overview

Records is the table of events, the narrow table of glucose readings beside it ([set-wide Decision 4](../decision_log.md)), the package module that reads and writes them, and the surfaces that use it by hand: the entry sheet, the preset list, the Records timeline, the Graph, deletion and the export archive. Every other module stores what it records as rows of those two tables through the `Records` module, so listing, charting, deleting and exporting work the same way for every record. Requirement numbers refer to [requirements.md](requirements.md); the module layout, storage, `SaveButton`, logging and test conventions are those of the [platform design](../platform/design.md).

## Architecture

### Where the code lives

| Piece | Location | Criteria |
| --- | --- | --- |
| Schema, `EventLog`, `Presets`, hand-entry rules, `NumberEntry`, timeline paging and run building, `Period`, `GraphSeries`, `EventText` | `Packages/MedataKit/Sources/Records/` | 1–11 |
| `RecordDeletion`, `FileSweep`, `ExportArchive`, `SchemaCatalogue` (operations and lists that span modules) | `Packages/MedataKit/Sources/MedataKit/` | 10, 12 |
| Entry sheet and its four forms | `Medata/Pages/Entry/` | 2, 3, 5–8 |
| Preset list | `Medata/Pages/Entry/Intake` | 3.1, 4 |
| Preset editor (sheet from the preset list) | `Medata/Pages/Entry/PresetEditor` | 4.4 |
| Records timeline | `Medata/Pages/Records/` | 9, 10 |
| Delete by date | `Medata/Pages/Records/DeleteByDate` | 10.4 |
| Graph and its options | `Medata/Pages/Graph/`, `Medata/Pages/Graph/GraphOptions` | 11 |
| Export row | `Medata/Pages/Settings/ExportRow.swift` | 12.6–12.8 |
| `NumberField`, `CarbohydrateAmountForm`, `RecordRow` | `Medata/Shared/Components/` | 2.3–2.5, 3.2, 9.1, 11.12 |

`RecordRow` draws one record's symbol, value line, date and time. Records and the Graph's Day list both use it, so it is shared.

Departures from [platform 10.1–10.4](../platform/requirements.md#10.1): none. The editor of 8.1 is the `Entry/` page presented by Records as its own page sheet, not a second page.

### Data flow

| Step | Mechanism | Criteria |
| --- | --- | --- |
| Write | Every insert, update and delete of an event or a reading goes through the one `EventLog` that `AppData.init` creates and gives to every writer (the entry sheet, glucose's ingestor, dosing's savers, `recordMeal`, `RecordDeletion`), inside a GRDB write transaction the caller supplies. A caller that writes several things (a meal with its estimate, an insulin dose with dosing's own rows) does so in that one transaction. | 1.5 |
| Announce | `EventLog` collects what a transaction touched (streams and the span of event times) and, from `Database.afterNextTransaction(onCommit:)`, sends one `EventChange` to every subscriber of `changes()`. A rolled-back transaction sends nothing. | 1.4, 1.5 |
| Read | Each surface holds a model that subscribes to `changes()` and re-reads only what the change's span and streams touch. Reads run on a pool reader, off the main actor. | 1.4 |
| Day and zone | The models also listen for `NSCalendarDayChanged` and `NSSystemTimeZoneDidChange` and rebuild their periods and day boundaries. | 1.3, 1.6 |

Rules that follow:

- Foreign keys are on. A table that holds something belonging to a record names its owner with `REFERENCES event(id) ON DELETE CASCADE` or `REFERENCES reading(seq) ON DELETE CASCADE`, so deleting the record removes it (set-wide Decision 4). No module removes another's rows.
- Identities are stored as text: every `UUID` is bound as its `uuidString`, in every module, so a foreign key and a lookup always compare like with like.
- Any module may observe `event` and `reading` with a GRDB `ValueObservation`. Records' own surfaces use `changes()`, because it carries the span that tells them which days to reload.
- A module that changes what a row shows about an event without changing the event's own columns calls `EventLog.touch(_:in:)` in the same transaction, so the change is announced.
- `Records` never calls another module. Where a surface needs another module's value (a product name, the target range, a meal's markers), the app target reads it from its owner and passes it in.

### Size bounds

The bounded surfaces never read a whole table. The bounds are stated for 1,000,000 readings and 20,000 other events.

| Criterion | Operation | Query shape | Rows read |
| --- | --- | --- | --- |
| 9.8 | First Records rows | Day pages: one seek per listed stream for the latest day holding a record, then that day's events from `event_stream_time` and its readings from `reading_kind_time`; repeated until 50 rows are built | At most 1,440 readings, found through the index, and that day's events, per day page |
| 10.12 | Count in `Delete by Date…` | `SELECT COUNT(*) … WHERE time >= ? AND time < ? AND seq <= ?` on `event`, answered from `event_time`, and the same on `reading` with `kind IN ('cgm', 'bgl')`, answered from `reading_kind_time` | The index entries in the date range |
| 10.12 | `Delete All Records…` | `DELETE FROM reading WHERE seq <= ?` and `DELETE FROM event WHERE seq <= ?`; the cascades remove what belongs to each row | Every row and its dependents |
| 11.14 | Graph period | `SELECT time, value FROM reading WHERE kind = 'cgm' AND time >= ? AND time < ? ORDER BY time`, answered from `reading_kind_time` alone; the other series from `event_stream_time` | 45,000 index entries for the month, plus the month's other records |

[dosing 6.6](../dosing/requirements.md#6.6) reads events by type and time from `event_stream_time` (a stream is the event's type), and glucose's per-minute lookups ([glucose 2.1](../glucose/requirements.md#2.1)) are served by `reading_kind_time`.

## Components and Interfaces

### Event log

```swift
public struct EventType: RawRepresentable, Hashable, Sendable {      // stored as text
    public static let meal, intake, insulin, activity: EventType       // a glucose reading is a `Reading`, not an `Event`
}
public struct RecordStream: RawRepresentable, Hashable, Sendable {   // the filter classes of 9.2; not `Stream`, which Foundation names (Q22)
    public static let meal, intake, insulin, bgl, cgm, activity: RecordStream
}

public struct Event: Identifiable, Equatable, Sendable {
    public let seq: Int64              // insertion order; never reused
    public let id: UUID                // identity (1.1)
    public let type: EventType
    public var time: Date              // whole milliseconds (1.3)
    public let zone: String            // IANA name at the write (1.7)
    public let zoneOffset: Int         // minutes east of UTC at the write (1.7)
    public var value: Double?
    public var kind: String?
    public let mark: String?
    public var detail: Detail          // JSON object; unknown keys are kept on update
}

public struct Reading: Identifiable, Equatable, Sendable {           // one glucose reading (1.1)
    public let seq: Int64              // its identity; never reused
    public var time: Date
    public var value: Double           // mmol/L
    public let kind: String            // cgm | bgl
    public let mark: String            // manual, or the source's name
    public let zone: String, zoneOffset: Int
}
public struct ReadingDraft: Sendable { public var time: Date, value: Double, kind: String, mark: String }

public struct EventDraft: Sendable {   // what a writer supplies; EventLog adds seq and zone
    public var id = UUID()
    public var type: EventType, time: Date, value: Double?, kind: String?, mark: String?, detail: Detail
}

public struct EventChange: Sendable {
    public let streams: Set<RecordStream>
    public let span: ClosedRange<Date>?          // nil: everything
}

public struct EventLog: Sendable {
    public init(storage: Storage, zone: @escaping @Sendable () -> TimeZone = { .current })

    @discardableResult public func insert(_ draft: EventDraft, in db: Database) throws -> Event
    public func insert(_ drafts: [EventDraft], in db: Database) throws
    public func update(_ event: Event, in db: Database) throws       // time, value, kind, detail only
    public func touch(_ id: UUID, in db: Database) throws
    @discardableResult public func delete(_ scope: DeletionScope, in db: Database) throws -> Int   // both tables; announced like any write
    @discardableResult public func insert(_ readings: [ReadingDraft], in db: Database) throws -> [Reading]
    public func update(_ reading: Reading, in db: Database) throws   // time and value only
    public func readings(kind: String?, from: Date, to: Date, in db: Database) throws -> [Reading]
    public func latestReading(kind: String?, before: Date, in db: Database) throws -> Reading?

    public func event(_ id: UUID, in db: Database) throws -> Event?
    public func events(in streams: Set<RecordStream>, from: Date, to: Date, in db: Database) throws -> [Event]
    public func latest(in stream: RecordStream, before: Date, in db: Database) throws -> Event?
    /// The newest intake whose stored `detail` holds the text and that the closure takes (lookup 3.4).
    public func newestIntake(holding text: String, in db: Database, where isWanted: (Event) throws -> Bool = { _ in true }) throws -> Event?
    public func changes() -> AsyncStream<EventChange>
}
```

- **Two shapes (1.1).** A reading has the fields every record has (an identity, a time, a time zone) and a value, a provenance and a mark; it has no `detail`. Its identity is its `seq`. Everything below about instants, zones, order and changes holds for both tables.
- **Types are open (1.1, 1.2).** `type`, `kind`, `mark` and `stream` are text with no `CHECK`, and a type's own fields are keys of `detail`. A build that adds an event type which fits these columns creates the same schema, so the stored database opens untouched. A type that needs a table of its own changes the schema, and [platform 1.4](../platform/requirements.md#1.4) applies.
- **Instants (1.3).** `time` is an integer count of milliseconds since 1970 UTC; `EventLog` floors a `Date` to the millisecond on the way in. Every surface formats with `en_IE` and `TimeZone.current`.
- **Zone (1.7).** `insert` reads `zone()` and writes its identifier and its offset at the instant of the write. `update` has no way to change either column, and neither is on `EventText` or any view.
- **What an update may change (8.2).** `update` writes `time`, `value`, `kind` and `detail` for the row with the event's `id`. `seq`, `id`, `type`, `mark` and the zone columns are constants of `Event`.
- **Detail is merged.** A typed accessor (`event.intake`, `event.insulin`) reads and sets only its own keys, so an edit from the entry sheet keeps keys another module wrote on the same event ([dosing 9.5](../dosing/requirements.md#9.5)).
- **Order (9.1).** Every ordered read is `ORDER BY time DESC, seq DESC` or its reverse. Two events at one instant are always in `seq` order.
- **Changes (1.4).** One pending `EventChange` is kept under a lock while the writer's transaction is open, widened by each call, sent on commit and dropped on rollback. A bulk write or delete is one transaction and so one message.

### Hand entry

`HandEntry` builds the `EventDraft` for each mode and is the one place ranges are checked. Each range is a named constant of `HandEntry` (`carbs`, `macro`, `alcoholTenths`, `units`, `glucoseTenths`, `minutes`; a one-decimal value in tenths, as `NumberEntry` holds it), and each form's `NumberEntry.maximum` is that range's upper bound, so a field cannot accept what the save refuses. Each function throws `EntryError.outOfRange` for a value outside its range or a time later than the present moment, so no caller can store one (2.2, 8.3). Each takes a last argument `now`, which is the clock unless a caller gives its own.

| Mode | Function | Required | Optional | Draft written | Criteria |
| --- | --- | --- | --- | --- | --- |
| Carbohydrate | `intake(carbs:protein:fat:alcohol:mark:time:)` | carbohydrate 1–999 g, or 0–999 g where protein or fat above 0 g, or alcohol, is given | protein, fat 0–999 g; alcohol 0.1–30.0 | type `intake`, `value` grams, `mark` `manual` or `quick add`, `detail` `protein_g`, `fat_g`, `alcohol_std` | 3.2, 3.3, 4.3 |
| Insulin | `insulin(units:kind:product:time:)` | units 1–60; kind `bolus` or `basal` | — | type `insulin`, `value` units, `kind`, `mark` `manual`, `detail` `product` | 5.1, 5.2 |
| Glucose | `glucose(value:time:)` | 1.0–30.0 mmol/L | — | a `ReadingDraft`: `value`, `kind` `bgl`, `mark` `manual` | 6.1, 6.2 |
| Activity | `activity(kind:minutes:time:)` | kind | minutes 1–999 | type `activity`, `value` minutes or NULL, `kind`, `mark` `manual` | 7.1, 7.3, 7.4 |

- An optional field left empty is no key in `detail` (or NULL in `value`); an entered `0` is stored as `0` (3.2, 7.3, [product rule 10](../README.md#product-rules)).
- `Event.isEditable` is true for every intake and insulin event and for an activity event whose `mark` is `manual`; `Reading.isEditable` is true where its `mark` is `manual` (8.1).
- `ActivityKind` is `swim`, `water polo`, `cycle`, `run`, `walk`, `gym`, `other`, stored as those strings. `EventLog.lastManualActivityKind(in:)` reads the newest `activity` row with `mark = 'manual'`, and gives `walk` when there is none (7.2).
- The product name is passed in by the insulin form, which reads it from the insulin settings for the kind ([dosing 10.2](../dosing/requirements.md#10.2)). On an edit the form passes the name for the kind it holds, and `HandEntry.edit(_:to:)`, which puts a draft's values on the stored record for `update`, takes it only when the kind differs from the stored one (8.4).

```swift
public struct NumberEntry: Equatable, Sendable {
    public init(decimals: Int, maximum: Int, prefilled: Int? = nil)   // maximum and values in the smallest unit
    public private(set) var scaled: Int?      // nil: empty
    public mutating func type(_ digit: Int)   // 0...9
    public mutating func delete()
    public var text: String                   // "12.1", "0", ""
}
```

| Rule | Mechanism | Criteria |
| --- | --- | --- |
| Digits enter from the right | `type(d)` sets `scaled` to `(scaled ?? 0) × 10 + d`; `text` places the point `decimals` digits from the right | 2.3 |
| Empty is not zero | `scaled` is nil until a digit is typed; typing `0` gives 0 | 2.3, 3.2 |
| Delete | Drops the last digit; a one-digit value becomes nil | 2.3 |
| A prefilled value is replaced | While `prefilled` is untouched, `type(d)` sets `scaled` to `d` and `delete()` sets it to nil | 2.4 |
| Maximum | A `type` whose result exceeds `maximum` changes nothing | 2.5 |

`Shared/Components/NumberField` shows `text` over a hidden number-pad `TextField` bound to the raw digits, and forwards each keystroke to `NumberEntry`. Minimums are checked by `HandEntry`, not by the field, so the save control and not the keystroke reflects them (2.6).

### Entry sheet

```swift
struct EntryConfiguration {
    var mode: EntryMode            // platform's five cases
    var time: Date? = nil          // a time set by the opener (4.3)
    var editing: Record? = nil     // .event(Event) | .reading(Reading) (8.1)
}
```

| Topic | Design | Criteria |
| --- | --- | --- |
| Modes | The four modes are carbohydrate, insulin, glucose and activity. `EntryMode.intake` is carbohydrate mode showing the preset list and `EntryMode.carbohydrate` is carbohydrate mode showing the amount form; `Enter amount` moves from the first to the second. The mode menu lists four items and its carbohydrate item selects `.intake`. | 2.1, 3.1 |
| Presentation | `RootTabs` presents `EntryPage` for the router's entry surface, with the mode bound to `router.setEntryMode`. Its `EntryConfiguration` is built from dosing's `EntryPrefill` ([dosing design](../dosing/design.md)) where one is set: a time for the low line's carbohydrate entry, and for insulin the scheduled dose, or the meal with its time, that the form was opened for. That is the one route by which an opener sets a time. Records presents the same `EntryPage` through `.pageSheet` only to edit a record. | 2.1, 8.1 |
| Editing | Records presents `EntryPage` with `editing` set. The page shows that record's form filled from the event, and omits the mode menu, the preset list and the preset action. | 8.1, 8.3 |
| Time | A compact `DatePicker` with range `...Date.now`. The form keeps `timeTouched`. A new record saves at `Date.now` read inside the save action unless `timeTouched` or `configuration.time` is set; an edit saves the stored time unless `timeTouched`. | 2.2, 8.2 |
| Number pad | The insulin and glucose forms focus their `NumberField` as they appear. | 2.3 |
| Save control | The shared `SaveButton`, disabled until `HandEntry` accepts the form's values. Its label comes from `EventText.saveLabel`. | 2.6, 3.3, 5.3, [platform 6.14–6.16](../platform/requirements.md#6.14) |
| Unsaved input | The form calls `router.setHoldsWork(true, for:)` once any field differs from its opening state. Closing the sheet discards the form and writes nothing. | 8.5, [platform 6.10](../platform/requirements.md#6.10) |
| Save and add preset | The amount form's second action asks for a name in an alert, then writes the intake in its transaction and, once that has committed, saves the preset. A failed intake saves no preset. | 3.4 |
| After a carbohydrate save | The form hands the written event to dosing, which decides whether to call `router.open(.entry(.insulin))` ([dosing 8.6](../dosing/requirements.md#8.6)). The entry surface holds no work by then, so the router closes it and opens the insulin mode. | 3.3, 3.4, 4.3 |
| Insulin opening value | The insulin form takes its opening units and source line from dosing ([dosing 8.2](../dosing/requirements.md#8.2)) and hands them to `NumberEntry` as `prefilled`. | 2.4, 2.7 |
| Insulin save | The form's write is one transaction: `EventLog.insert` or `update`, then dosing's own writes for that dose ([dosing 9.1](../dosing/requirements.md#9.1), [dosing 11.9](../dosing/requirements.md#11.9)). | 5.2, 1.5 |

Save labels and the interaction count of 2.7:

| Job | Label | Interactions | How |
| --- | --- | --- | --- |
| Carbohydrate from a preset | — | 1 | The sheet opens on the preset list; one tap writes (4.3) |
| Carbohydrate typed | `Save 62 g`, `Save 17 g · 2.2 std`; second action `Save 62 g and add preset` | digits + 1 | — |
| Insulin at the opening value | `Save 12 U bolus` | 1 | The field is prefilled and the kind is set (2.4) |
| Glucose | `Save 6.2 mmol/L` | at most 4 | Any value from 1.0 to 30.0 is three digits or fewer, then save |
| Activity of the last kind | `Save Walk`, `Save Walk 45 min` | 1 | The kind opens selected (7.2) and duration is optional |

### Presets

```swift
public struct Preset: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var carbs: Int, protein: Int?, fat: Int?, alcohol: Double?
}
public struct Presets: Sendable {
    public init(defaults: UserDefaults = .standard)
    public func all() -> [Preset]
    public func save(_ preset: Preset) throws                       // insert or replace by id
    public func delete(_ id: UUID)
    public func changes() -> AsyncStream<Void>
    public static let starting: [Preset]                            // the three presets of 4.6
}
```

| Topic | Design | Criteria |
| --- | --- | --- |
| Validation | `save` throws unless the name, trimmed of surrounding white space, has 1 to 40 `Character`s (so one emoji counts as one) and the amounts pass the carbohydrate row of the `HandEntry` table. Names are not unique. | 4.1 |
| Order | `all` sorts in Swift with `compare(_:options: [.caseInsensitive, .numeric], locale: en_IE)`, ties by `id`. | 4.2 |
| Tap | The row calls `HandEntry.intake(…, mark: "quick add", time:)` with the preset's values and `Date.now`, or `configuration.time` where set, and inserts it. The row is disabled while the write runs; the sheet closes when it returns, and on a throw stays open with `Couldn't save` under the list. | 4.3, [platform 6.15](../platform/requirements.md#6.15), [platform 6.16](../platform/requirements.md#6.16) |
| Time row | The preset list shows the time picker only where `configuration.time` is set. | 4.3 |
| Editing | `Edit` on the preset list turns a tap into opening `Entry/PresetEditor`, which is `CarbohydrateAmountForm` with a name field; `+` opens it empty; swipe deletes. | 4.4 |
| No link to events or meals | An intake holds a copy of the preset's values and no preset id. A stored preset has no field for a meal. | 4.5, 4.7 |
| From a meal | Estimation calls `Presets.save` with a new id, the name and the meal's displayed total ([estimation 10.14](../estimation/requirements.md#10.14)). | 4.7 |
| Storage | The presets are one JSON array under the `UserDefaults` key `records.presets`, not a database table. | 4.1 |
| Starting presets | `Presets.starting` holds the three presets of 4.6 as constants. `all()` writes them to `records.presets` when the key is absent, and never otherwise, so a deleted one stays deleted and deleting all three leaves an empty array. | 4.6 |

### Timeline

The timeline is built from day pages. A day page is one local day (1.6): the listed events, the day's `bgl` readings, and the day's `cgm` readings as `(seq, time, value)`.

```swift
public struct TimelineDay: Sendable {
    public let interval: DateInterval
    public let records: [Event]
    public let readings: [Reading]
}
public enum TimelineRow: Identifiable, Sendable {
    case record(Event)
    case reading(Reading, inRun: Bool)      // a lone cgm reading, or one listed under an open run
    case run(Run)                           // count, first and last time, its readings' seqs, isOpen
}
extension EventLog {
    public func latestListedTime(before: Date, streams: Set<RecordStream>, in db: Database) throws -> Date?
    public func timelineDay(containing: Date, streams: Set<RecordStream>, calendar: Calendar, in db: Database) throws -> TimelineDay
    public func timelineDays(before: Date, stop: Date?, rows: Int?, streams: Set<RecordStream>, calendar: Calendar,
                             opened: Set<Int64>, in db: Database) throws -> (days: [TimelineDay], ended: Bool)
}
public enum Timeline {
    public static func rows(_ day: TimelineDay, opened: Set<Int64>) -> [TimelineRow]
}
```

| Topic | Design | Criteria |
| --- | --- | --- |
| Paging | `RecordsModel` holds loaded days, newest first. Every read of days is `timelineDays`, the one paging loop, which the 9.8 size test also times: it calls `latestListedTime(before:)` with the start of the oldest day read so far, which runs `SELECT time … WHERE stream = ? AND time < ? ORDER BY time DESC LIMIT 1` once per listed stream, and loads the day holding the latest result. Days with nothing listed are never loaded. With `rows` it stops once the days hold that many rows; with `stop` (a change's span) it reads every day down to `stop`; `ended` says no older day holds a listed record. The first load asks for 50 rows; later loads run as the list nears its end. | 9.1, 9.8 |
| Day read | Two reads in one snapshot: the day's events for the listed streams from `event`, and the day's readings, one statement per listed stream of `bgl` and `cgm`, each found through `reading_kind_time` and read whole, since a row needs the reading's `mark` to know whether it is editable. | 9.1, 9.8 |
| Runs | `Timeline.rows` merges the lists by `(time, seq)` descending. Each maximal stretch of two or more consecutive `cgm` readings becomes a `run`; a lone `cgm` reading is a `reading` row, and a `bgl` reading is always its own row and ends a run like any other record. A day page never spans midnight, so no run does. | 9.3 |
| Open runs | `RecordsModel.opened` is a set of reading `seq`s, in memory only. Opening a run inserts every reading in it; closing removes every reading in it. A run is open when any of its readings is in the set, so it stays open as readings join it and each part stays open when it splits. | 9.4 |
| Row identity | A row is identified by its table and `seq`; a run by the `seq` of its oldest reading, which does not change as newer readings join. | 9.4, 9.5 |
| Changes | On an `EventChange`, the model reloads each loaded day the span touches, and loads a touched day that lies between its newest and oldest loaded days or is newer than all of them. Rows are rebuilt for those days only. | 1.4, 9.5 |
| Scroll position | The list is `Records/TimelineList`, a `UICollectionView` list in a representable whose cells host the SwiftUI rows; a SwiftUI `List` moves its visible rows down by the height of rows inserted above them. Before it applies new rows, the list notes the topmost visible row and how far it is below the content offset; after applying them without animation it sets the content offset so that row is where it was. At the top of the list, and where the top row was removed, nothing is restored. The cells do not inherit the SwiftUI environment, so a row acts through closures. | 9.5 |
| Filter | `UserDefaults` key `records.filterOff` holds the streams switched off, so the first use has all six on. A change rebuilds every day page. The filter control uses the filled variant of its symbol while the set is not empty. | 9.2 |
| Rows | `RecordRow` takes `EventText.valueLine(event)` and the date and time. A meal's carbohydrate total is the event's `value`; its plate mass and markers are the `detail` keys estimation writes. A reading's value uses glucose's shared status-colour element; a run row uses none. | 9.1, 9.9 |
| Taps | By row case: a meal appends its id to the page's navigation path, which pushes `MealDetail/`; an event or reading with `isEditable` opens the editor; a run toggles; anything else has no action. | 9.6 |
| Empty | `ContentUnavailableView` titled `No records` when the first load builds no row. | 9.7 |

### Deletion

```swift
public enum DeletionScope: Sendable {
    case rows(events: Set<Int64>, readings: Set<Int64>)       // seq values: one row, or the marked rows
    case dates(from: Date, to: Date, upTo: HighWater)        // instants in [from, to), seq ≤ upTo in each table
    case all(upTo: HighWater)                                // seq ≤ upTo in each table
}
public struct HighWater: Sendable { public let event: Int64, reading: Int64 }   // the greatest seq issued in each table
extension EventLog {
    public func highWater(in db: Database) throws -> HighWater
    public func count(_ scope: DeletionScope, in db: Database) throws -> Int
}

// MedataKit
public struct RecordDeletion: Sendable {
    public func delete(_ scope: DeletionScope) async throws -> Int   // one transaction
}
public struct FileSweep: Sendable { public func run() async }         // called at every launch
```

Every deletion in the app, of one record or of all, is `RecordDeletion.delete`; no module has a delete of its own. It runs in one write transaction:

| Step | Action |
| --- | --- |
| 1 | Read the ids of the events in scope that own files (meals), and count the rows in scope. |
| 2 | `EventLog.delete(scope, in:)`, which runs `DELETE FROM event WHERE …` and `DELETE FROM reading WHERE …` for the scope and announces the change. Every row that belongs to a deleted record goes by cascade, as its owner declared ([estimation 8.8](../estimation/requirements.md#8.8), [dosing 13.1](../dosing/requirements.md#13.1), [dosing 13.4](../dosing/requirements.md#13.4), [dosing 15.4](../dosing/requirements.md#15.4), [glucose 7.4](../glucose/requirements.md#7.4), [training 9.5](../training/requirements.md#9.5)). |

`delete` returns when the transaction has committed, which is what the 3 seconds of 10.12 measure. It then, in the background: runs `PRAGMA wal_checkpoint(TRUNCATE)`, so the deleted content is gone from the write-ahead log as well as the freed pages; removes each deleted meal's files with `ArtefactStore.deleteAll(meal:)` and `DeveloperMode.deleteCollected(meal:)`; removes `tmp/export/`; and has training's outbox drop its snapshot, so no copy made for sharing or for a pull outlives the record. `FileSweep.run` takes `ArtefactStore.mealsWithFiles()` and removes the files of every meal that is no longer in the database; it covers an app that stopped between the commit and the removal. What developer mode collected is cleaned up by its own rows ([training design](../training/design.md)).

| Topic | Design | Criteria |
| --- | --- | --- |
| Swipe | The list configuration's trailing swipe actions, with `performsFirstActionWithFullSwipe` false: a destructive `Delete` on `record` and `reading` rows; none on `run` rows. The tap deletes `.rows` holding that one `seq`. | 10.1 |
| Marks | `RecordsModel.marks` is `[RecordStream: Set<Int64>]`; the stream says which table a `seq` is in. Marking a run inserts the `seq`s it holds at that moment. `Select All` reads the `seq`s of each listed stream from its index. Switching a stream off removes its entry. `Delete (n)` shows the total and deletes `.rows` of the union. | 10.2, 10.3 |
| Date count | `DeleteByDate` turns the two dates into `[start of the first day, start of the day after the last)` with the Medata calendar, reads `highWater`, and shows `count(.dates(from:to:upTo:))`. Each date change cancels the count in flight. | 10.4, 10.12 |
| All | `Delete All Records…` reads `highWater` and shows `count(.all(upTo:))`. | 10.5 |
| What a bulk delete removes | The scope shown in the confirmation is the scope deleted. `.rows` names rows by `seq`, bound as one JSON array (`seq IN (SELECT value FROM json_each(?))`), so a statement takes one argument however many rows `Select All` marks; a row already gone is skipped. For the other two, `seq` only grows (`AUTOINCREMENT`), so a record written after the count is above `upTo` and outside the scope; nothing is set aside and put back. The confirmation is modal and background writers only insert ([glucose 1.4](../glucose/requirements.md#1.4), [dosing 11.5](../dosing/requirements.md#11.5)), so no counted row's time moves before the delete runs. | 10.7 |
| Filter | `.dates` and `.all` carry no stream. | 10.6 |
| Confirmation copy | `EventText.deleteLabel(count:)` gives `Delete 1 Record` or `Delete 31 Records`; the dialog holds that action and `Cancel`. | 10.3–10.6 |
| Dependents | Step 2's cascades, in the same transaction as the rows themselves. | 10.8, 1.5 |
| Files | The after-commit removal and `FileSweep`. A meal's files are reachable only through its event, which is gone at commit, so nothing shows or sends them. | 10.9 |
| Presets and settings | Presets are in `UserDefaults`, which no step touches. `SchemaCatalogue` marks each table as `records`, `settings`, `developer` or `internal`; a test fails if a `settings` table has a foreign key to `event` or `reading`. | 10.10 |
| Failure | A throw rolls the transaction back. Records shows `Delete failed` in an alert and its rows are unchanged. A file that cannot be removed is not a failed deletion; the sweep removes it later. | 10.11 |
| Deleted content | `PRAGMA secure_delete = ON` on every connection, so freed pages are overwritten, and the checkpoint above empties the write-ahead log (set-wide Decision 4). | 10.8 |
| Progress | While `delete` runs, Records shows the system progress indicator over the list. | [platform 9.6](../platform/requirements.md#9.6) |

### Graph

```swift
public struct Period: Equatable, Sendable {
    public enum Range: Sendable { case day, week, month }
    public init(_ range: Range, containing: Date, calendar: Calendar)
    public let interval: DateInterval
    public var previous: Period { get }
    public var next: Period { get }
    public func isCurrent(at: Date) -> Bool
}
extension Calendar {
    public static func medata(zone: TimeZone) -> Calendar   // Gregorian, en_IE, firstWeekday = 2
}
extension EventLog {
    public func graphData(for period: Period, withDayList: Bool, in db: Database) throws -> GraphData
}
public enum GraphSeries {
    public static func build(_ data: GraphData, period: Period, axis: GlucoseAxis, target: ClosedRange<Double>?, fall: (InsulinKind) -> InsulinFall) -> GraphSeries.Output
}
```

`Calendar.medata` is the only calendar Records uses, so a device's region cannot move the first day of the week, and a clock-change day is 23 or 25 hours long (1.6).

| Topic | Design | Criteria |
| --- | --- | --- |
| Fetch | `graphData` reads, in one snapshot: `cgm` and `bgl` as `(time, value)` from `reading`; meals and intakes as `(id, time, value)`; insulin as `(time, value, kind)`; activities with `time` in `[start, end + 999 min)`, so one that ends after the period and began inside it is found. With `withDayList`, the day's meal, intake and insulin `Event`s. Every reading is returned; no query aggregates or samples. | 11.1, 11.6, 11.12 |
| Series | `GraphModel` calls `graphData` and `GraphSeries.build` off the main actor once per change of period, options or data, and stores the output. The view reads stored arrays only. | 11.14 |
| `cgm` line | `build` walks the readings in time order and starts a new segment where the gap to the previous reading exceeds 15 minutes. A segment of one reading is a point. `GraphModel` turns the segments into one `Path` in data coordinates, one line element per reading. | 11.2 |
| `bgl` | Markers, and one dashed segment through them in time order when there are two or more. Never part of the `cgm` path. | 11.3 |
| Carbohydrate | One bar per meal or intake with a non-NULL `value`. The grams axis maximum is the tallest bar rounded up to the next 10 g, and 50 g at least. | 11.4 |
| Insulin | One marker per dose with its colour by kind, in a strip above the top of the glucose axis, in the same chart and so on the same time axis; in the Day range and shorter each carries `EventText` units as an annotation, above and below the marker in turn. A dose stored with no value has its marker and no units: `GraphData.Dose.units` is optional, never read as 0. | 11.5 |
| Insulin on board | One Swift Charts area per dose, unstacked, in its kind's colour at a fixed low opacity, drawn behind the glucose line and the bars, so overlapping areas deepen. Its height is units × fraction remaining, on a scale where the greatest dose drawn, or 10 U if that is more, reaches half the glucose axis. The fraction comes from `Dosing.InsulinCurve`, passed in by the app target, since `Records` calls no other module. Doses are read from 24 hours before the period, the longest any lasts; those before it have no marker. A dose with no value has no area. The areas follow the `Insulin` button. | 11.5 |
| Activity | A span from `time − minutes` to `time`, clipped to the period, drawn first; an activity with NULL `value` is a marker at `time`. A span with nothing inside the period after clipping is dropped. | 11.6 |
| Target range | The app passes glucose's target range to `build`, or nil while it has none to give; it is one rectangle in `bandTarget`, shown while its option is on. | 11.7, 11.8 |
| Glucose axis | Automatic: the greater of the highest reading and the target's upper bound, rounded up to the next even whole number, and 2 with neither. Fixed: the stored maximum; `build` sets each plotted value to `min(value, maximum)`. | 11.8, 11.9 |
| Drawing | Swift Charts draws the axes, the target rectangle, activity, bars, `bgl` and insulin. The `cgm` path is drawn in the chart's overlay, mapped to the plot area with one affine transform from `ChartProxy`. Bars are scaled to the glucose axis; the leading axis carries both scales in one column, glucose in the label colour and half and all of the grams maximum in `seriesCarbs`, so no trailing axis takes width from the plot. | 11.1–11.6, 11.14 |
| Options | `UserDefaults` keys `graph.carbs`, `graph.glucose`, `graph.insulin`, `graph.targetBand` (all true at first use) and `graph.glucoseAxisMax` (absent for automatic, else 8–25). The three buttons and `Graph/GraphOptions` bind to the same keys. | 11.8 |
| Ranges | `Period.Range` has `threeHours`, `sixHours`, `twelveHours`, `day`, `week` and `month`. A period of hours that contains a moment ends at the next whole 5 minutes after it, so that the latest reading is inside and one window follows another without overlap; its length is in elapsed hours, whatever the clocks do. | 11.1, 11.15 |
| Range menu | The title above the chart is a `Menu` with an inline `Picker`, the hours in one section and the calendar ranges in the next; the label is the title in `textPrimary` and a small `chevron.down`, 44 pt high. VoiceOver hears `Range` with the value `3 hours, 30 Dec 2026, 15:35 – 18:35`. A title of hours has the date and both times, with both dates over midnight. The chart takes the height the title and the series buttons leave. | 11.12, 11.15 |
| Hours moving | `GraphModel` takes the current period of hours again at `now` before each read, and reads once the present passes its end, so it moves with a new reading and without one. The mark is cleared by a step, not by this; where its reading has left the period the latest is marked. | 11.2, 11.15 |
| Stepping | `period.previous`, `period.next` and `Period(range, containing: .now, …)`; next and `Now` are disabled while the current period shows. A next window of hours that would reach past the present is the current one. | 11.10, 11.15 |
| Time axis | Marks every 30 minutes for 3 hours, 1 hour for 6 and 2 hours for 12, at whole steps of the clock from local midnight (`Period.marks(every:)`); every 6 hours of a day; each day of a week; every seventh day of a month. | 11.1 |
| Marked reading | A dot on the latest `cgm` reading of the period and a bubble above it with its value and time (and the date in the Week and Month ranges), in the chart's overlay and kept inside the plot. A drag that starts on either sets a time from `ChartProxy`, and the mark shows the reading nearest it; ending the drag leaves it there; a step returns it to the latest. At the latest reading the bubble lies over the readings before it, so where they are higher it goes below the dot. Under a fixed axis a reading drawn at the maximum reads `≥` that value. | 11.2, 11.9 |
| No glucose | The label `no glucose data` over the plot while both glucose arrays are empty; the other series draw as usual. | 11.11 |
| Day list | In the Day range a `Records` button beside the series buttons, off at every launch, shows `RecordRow`s for the day's meals, intakes and doses, newest first, below the chart; a meal row pushes `MealDetail/`; no row has a swipe or another action. With none it shows nothing. | 11.12, 11.13 |
| Changes | `GraphModel` reloads on an `EventChange` whose span meets the period's interval extended by 24 hours before it, for insulin on board, and by 999 minutes after it, or whose span is nil. | 1.4, 11.14 |
| Landscape | The chart takes the full width in landscape with every control present ([platform 6.13](../platform/requirements.md#6.13)). | — |

### Export

```swift
// MedataKit
public struct ExportArchive: Sendable {
    public func build() async throws -> URL      // …/tmp/export/medata-export-<YYYYMMDD-HHMMSS>.zip
    public func remove(_ archive: URL)
    public func sweep()                          // called at every launch
}
public struct ExportSetting: Sendable { public let owner: String, key: String, value: String }   // in Platform, so every module can supply its own
```

`build` works in `FileManager.default.temporaryDirectory/export/`, in the app's own container, and empties it first. Its staging folder is `export/medata-export-<stamp>/`, written `stage/` below, and is the only folder made with its parent: every folder inside it is made without, so a deletion that removes `export/` during the build makes the build throw rather than fill a new folder.

| Step | Action | Criteria |
| --- | --- | --- |
| 1 | Open a separate read-only connection to `medata.sqlite` and, outside any transaction, run `VACUUM INTO 'stage/medata.sqlite'`. The copy is the database at one read snapshot, holds no free pages and no write-ahead log, and is made without the writer connection. | 12.1, 12.4, 12.5 |
| 2 | On the copy: drop every table `SchemaCatalogue` marks `developer` or `internal`, and empty `sqlite_sequence`, which SQLite does not let be dropped. Its greatest `seq` ever issued would show that records were deleted. | 12.4 |
| 3 | On the copy: create `exported_setting(owner, key, value)` and insert each module's `ExportSetting`s. A module that keeps the settings 12.1 names in a `settings` table supplies none, since the table is already in the copy; one that keeps them in `UserDefaults` supplies them here. `Records` supplies the presets this way, one row for `records.presets`. No module has a credential to supply ([platform 3.1](../platform/requirements.md#3.1)). | 12.1 |
| 4 | For each meal event in the copy, hard-link the files of `meals/<id>/` into `stage/meals/<id>/`, then read the live database: if the event is gone, or a link failed, delete the meal's event from the copy, where the same cascades run, and remove its staged folder. Files never change once written ([platform 1.3](../platform/requirements.md#1.3)) and a deletion removes the event before the files, so a meal that still exists after its files are linked has all of them. | 12.1, 12.5 |
| 5 | On the copy: `PRAGMA journal_mode = DELETE`, then `VACUUM`, so content dropped in steps 2 and 4 is not in the file. | 12.2, 12.4 |
| 6 | Write `stage/manifest.json`: `{"format": 1, "build": "<BuildInfo.stamp>", "created": "<ISO 8601 UTC>"}`. | 12.3 |
| 7 | Zip `stage/` with `NSFileCoordinator` (`.forUploading`), move the result to `export/medata-export-<stamp>.zip`, delete `stage/`. The system's zip holds a folder under its name, so the archive unpacks to one folder, `medata-export-<stamp>/`. | 12.2 |

Archive layout:

```text
medata-export-<stamp>/
    manifest.json
    medata.sqlite
    meals/<meal id>/<artefact files>
```

| Topic | Design | Criteria |
| --- | --- | --- |
| Row | `ExportRow` runs `build` in a task. While it runs the row shows the system progress indicator and is disabled. | 12.6 |
| Share | The archive's URL is given to `UIActivityViewController`; its completion handler, called for both completion and cancellation, calls `remove`. | 12.1, 12.7 |
| Leftovers | `sweep` deletes `tmp/export/` whole. A file `sweep` or `remove` cannot delete is logged as `export_not_removed` with its error code; the next launch sweeps again. | 12.7 |
| A deletion during sharing | `RecordDeletion` removes `tmp/export/` after its commit, so an archive made before a record was deleted is gone from the app's storage; a share already handed to another app is outside Medata's reach. | 10.9 |
| Failure | Any throw deletes `tmp/export/` and the row shows `Export failed` beneath itself. `ExportAction` logs `export_failed` with the error code, and `export_built` with its `ms` when a build returns. | 12.8 |
| Writes during a build | Step 1 is a reader in write-ahead-log mode and steps 2 to 7 touch only the copy. | 12.5 |

## Data Models

### Tables

```sql
CREATE TABLE event (
    seq         INTEGER PRIMARY KEY AUTOINCREMENT,
    id          TEXT    NOT NULL UNIQUE,          -- UUID; the target of other modules' foreign keys
    type        TEXT    NOT NULL,                 -- meal | intake | insulin | activity
    time        INTEGER NOT NULL,                 -- milliseconds since 1970-01-01 UTC
    zone        TEXT    NOT NULL,                 -- IANA name, e.g. Europe/Dublin
    zone_offset INTEGER NOT NULL,                 -- minutes east of UTC at the write
    value       REAL,
    kind        TEXT,
    mark        TEXT,
    detail      TEXT                              -- JSON object, or NULL
);
CREATE INDEX event_stream_time ON event (type, time, seq, value);
CREATE INDEX event_time        ON event (time, seq);

CREATE TABLE reading (
    seq         INTEGER PRIMARY KEY AUTOINCREMENT, -- the reading's identity; the target of foreign keys
    time        INTEGER NOT NULL,
    value       REAL    NOT NULL,                 -- mmol/L
    kind        TEXT    NOT NULL,                 -- cgm | bgl
    mark        TEXT    NOT NULL,                 -- manual, or the source's name
    zone        TEXT    NOT NULL,
    zone_offset INTEGER NOT NULL
);
CREATE INDEX reading_kind_time ON reading (kind, time, seq, value);
```

| Type | `value` | `kind` | `mark` | `detail` keys | Written by |
| --- | --- | --- | --- | --- | --- |
| `meal` | displayed carbohydrate total, g; NULL when the meal has none | — | — | estimation's row summary: `plate_g`, `foods`, `corrected`, `tag`, `tier` | estimation, through `EventLog.insert` and `update` |
| `intake` | carbohydrate, g | — | `manual`, `quick add` | `protein_g`, `fat_g`, `alcohol_std` | records |
| `insulin` | units | `bolus`, `basal` | `manual`, or dosing's for a dose it writes | `product`; dosing's | records, dosing |
| `activity` | duration, minutes; NULL when not recorded | an `ActivityKind` | `manual` | — | records |

A reading's stream is its `kind`; an event's stream is its `type`. `reading` holds only what every reader needs, which keeps a million of them small; what one source needs to know about some readings is in that module's own table, keyed by `seq` ([glucose design](../glucose/design.md)).

| Index | Serves | Criteria |
| --- | --- | --- |
| `event_stream_time` | Timeline days and paging seeks, `Select All`, the Graph's bars and markers, dosing's reads by type and time | 9.8, 10.2, 11.14 |
| `reading_kind_time` | Timeline days, `Select All`, both glucose series of the Graph without touching the table, glucose's windowed reads | 9.8, 10.2, 11.14 |
| `event_time` | The date-range count and delete of events; readings use `reading_kind_time` | 10.4, 10.12 |
| `event.id` (unique) | Lookup by identity; foreign keys | 1.1 |

The schema function creates the two tables and three indices. Presets are not in the database (see Presets).

### Other stores

| Store | Contents | Criteria |
| --- | --- | --- |
| `UserDefaults.standard` | `records.presets` (a JSON array of `Preset`), `records.filterOff`, `graph.carbs`, `graph.glucose`, `graph.insulin`, `graph.targetBand`, `graph.glucoseAxisMax` | 4.1, 9.2, 11.8 |
| `tmp/export/` | The staging folder and the archive, for the length of one export | 12.7 |
| Memory only | Open runs, marks, loaded day pages, the Graph's range and period | 9.4, 10.2 |

## Error Handling

| Condition | Behaviour | Criteria |
| --- | --- | --- |
| A form's write throws | `SaveButton` keeps the sheet open with its values and shows `Couldn't save` | [platform 6.16](../platform/requirements.md#6.16) |
| A preset tap's write throws | The sheet stays open and shows `Couldn't save`; nothing is written | 4.3 |
| `HandEntry` rejects a value | Unreachable from the forms, whose save control is disabled; another caller gets `EntryError.outOfRange` and nothing is written | 2.6 |
| A deletion transaction throws | Rolled back whole; Records shows `Delete failed` | 10.11 |
| A deleted meal's files cannot be removed | Logged with `Log.error` and the meal's id; `FileSweep` removes them at the next launch | 10.9 |
| A timeline or Graph read throws | The surface keeps what it shows and reads again at the next `EventChange`; logged | 1.4 |
| The export throws at any step, including no free space | `tmp/export/` is deleted and Settings shows `Export failed` | 12.8 |
| A meal is deleted while the export stages it | The meal is taken out of the copy and the staging folder | 12.5 |

## Risks and Assumptions

- Risk: deleting 1,000,000 readings and 20,000 events through their cascades, with freed pages overwritten, takes more than 3 seconds on the phone. A model of this schema took 1.5 to 1.65 s on two Macs, about 1.0 s of it the readings | Verify: the delete-all device check below | If wrong: the bound of 10.12 is put to the owner with the measured time; no second delete path is added.
- Risk: drawing a 45,000-element `Path` and the chart beneath it exceeds 300 ms on the phone | Verify: the Graph device check below | If wrong: the path is rendered once per data change into a `Canvas` with `drawingGroup`, still one element per reading.
- Risk: `NSFileCoordinator` cannot produce an archive above 4 GB, or takes minutes for a large `meals/` | Verify: a package test zips a 5 GB staging folder on the Mac and opens it with `unzip` | If wrong: the archive is written by a zip library added to `MedataKit` in the platform design's module table.
- Risk: `VACUUM INTO` cannot run inside a transaction, and GRDB's `read` opens one | Verify: the first export test | If wrong: step 1 uses the SQLite backup API, as training's outbox does; step 5 already vacuums the copy.
- Assumption: estimation writes every artefact file of a meal before the transaction that inserts its event commits, and adds none afterwards. Export step 4 depends on it.
- Assumption: no writer other than the entry sheet's editor changes a stored record's `time`. Deletion's date scope depends on it.

## Testing Strategy

Package tests use Swift Testing and run on macOS with `swift test`, against databases in temporary directories.

| Area | Tests |
| --- | --- |
| Schema | The two tables and three indices exist; foreign keys and secure delete are on for every connection; inserting an event with an unknown type, kind and `detail` key succeeds and reopening keeps it (1.2). |
| `EventLog` | Time is stored floored to the millisecond; the zone and offset come from the injected zone and survive `update`; `update` cannot change `mark`; `detail` keys it does not know survive an update; same-instant events read in `seq` order; a transaction of several writes yields one `EventChange` and a rollback none (1.3–1.5, 1.7, 8.2, 9.1). |
| `HandEntry` | One parameterised test per row of its table at each boundary, inside and outside; carbohydrate 0 accepted only with protein or fat above 0 g, or alcohol; empty and `0` macros stored differently; a time one millisecond after the present moment is refused (2.2, 3.2, 5.1, 6.1, 7.1, 7.3). |
| `NumberEntry` | `1`,`2`,`1` at one decimal reads `12.1`; delete to empty; `0` is not empty; a prefilled value is replaced by the first digit and emptied by the first delete; a digit past the maximum is discarded. A property test types seeded random keys and checks the value never exceeds the maximum and always equals a replay of the accepted keys (2.3–2.5). |
| Entry counts | For each row of 2.7, a model-level test drives the form with the listed interactions and finds the save enabled or the write made (2.7). |
| `Presets` | Name bounds including one emoji and 41 characters; duplicate names kept; order with mixed case, digits and emoji; changing or deleting a preset leaves an intake written from it equal to its earlier state; the three starting presets are present at first use; deleting one, or all three, and making a new `Presets` leaves them deleted; a failed intake write in `Save and add preset` saves no preset (3.4, 4.1, 4.2, 4.5, 4.6). |
| Editing | Each editable type round-trips through `update` with identity and mark kept; time kept unless set; an insulin edit changes `product` only when the kind changes; `isEditable` for every type and mark (8.1–8.4). |
| `Timeline` | Runs break at another listed record and at midnight; the same data with that record's stream off gives one run; a lone reading is not a run; same-instant ordering; open state follows readings through a join and a split; days with nothing listed are skipped by paging; a clock-change day (9.1, 9.3, 9.4). |
| `Period` | Day, week and month intervals in `Europe/Dublin` across both clock changes and a year end; weeks start on Monday with a device region of `en_US`; `previous` and `next` are inverses (1.6, 11.10). |
| `GraphSeries` | Gap of exactly 15 minutes joins and 15 minutes 1 millisecond breaks; an isolated reading is a point; output holds as many `cgm` elements as input readings; `bgl` dashed line only with two or more; a meal with NULL `value` gives no bar; activity clipped at both edges and found when it ends after the period; fixed axis clamps; automatic axis rule (11.1–11.6, 11.9). |
| Deletion | Each scope deletes exactly its rows in both tables; a row inserted after `highWater` survives `.dates` and `.all`, with its dependents; a row already gone is skipped; a failing statement leaves every table unchanged; the presets and every `settings` table are unchanged, and none has a foreign key to `event` or `reading`; after `.all` every `records` table in `SchemaCatalogue` is empty, which proves each names its owner; `SchemaCatalogue` lists exactly the tables in `sqlite_master`; a deleted record's distinctive text is absent from the database file's bytes; a file removal that fails is completed by `FileSweep`, which also removes a folder written for a record already deleted; `tmp/export/` is gone after a deletion (10.2–10.11). |
| Export | The archive opens with `/usr/bin/unzip` and its database with `/usr/bin/sqlite3`; the manifest holds the format and stamp; a deleted event's distinctive text is found nowhere in the archive's bytes; `developer` and `internal` tables are absent and `sqlite_sequence` is empty; a leftover in `tmp/export/` is gone after a build; a build whose `tmp/export/` is removed mid-build throws and leaves nothing; each of the settings 12.1 names is present; a meal deleted between steps 1 and 4 is absent with its files; an event inserted during the build is whole or absent; a write issued during step 1 returns before step 1 ends; a forced failure leaves `tmp/export/` empty; `sweep` clears a leftover (12.1–12.8). |

Size tests run in the same suite against one database built once by `EventSeeder` (test support): 1,000,000 `cgm` readings, one a minute back from the present moment, 20,000 other records spread across the same span, and one calendar month padded to 45,000 readings. It has the app's schema and nothing else, so the app opens it without erasing it. Each run keeps a copy, with its write-ahead log moved into it, at `$TMPDIR/MedataSizeTests/seeded/medata.sqlite` until the next run: the file the phone checks below use. The delete-all test adds to its own copy a dependent table for events and one for readings, each with a cascading key on its owner, in place of the tables other modules will add. Each test times the operation as the app calls it: `timelineDays` and `Timeline.rows`, `count`, `RecordDeletion.delete`, `graphData` with `GraphSeries.build`.

| Criterion | Test on the Mac |
| --- | --- |
| 9.8 | `EXPLAIN QUERY PLAN` for the paging seek and both day reads names `event_stream_time` and `reading_kind_time` and holds no table scan and no temporary b-tree; the first 50 rows are built within 500 ms, with all streams on and with only `Meals` on. |
| 10.12 count | The plans name `event_time` and `reading_kind_time` as covering indices; the count for the whole span returns within 150 ms. |
| 10.12 delete all | With three rows above `upTo`, `RecordDeletion.delete(.all)` returns within 2 s (it took 1.5 to 1.65 s on a model of this schema), the three rows remain with their `seq` and dependents, and the first timeline load afterwards builds them. |
| 11.14 | The plan for both glucose reads names `reading_kind_time` as a covering index; `graphData` and `GraphSeries.build` for the padded month return within 150 ms together. |

App tests run on the simulator with a Debug stub build.

| Area | Tests |
| --- | --- |
| Entry (UI test) | Each mode opens from its link; the mode menu switches; insulin and glucose show the number pad; glucose saves in four interactions; the editor shows no menu, preset list or preset action; closing an edit changes nothing (2.1, 2.3, 2.7, 8.1, 8.5). |
| Records (UI test) | Rows and value lines per type; filter persists across relaunch and changes the control; run opens and closes; swipe shows `Delete` and a full swipe deletes nothing; `Select`, `Select All`, `Delete (n)` and both menu items with their confirmation copy for one and for several; empty state (9.1–9.7, 10.1–10.6). |
| Scroll position | With the list scrolled, a record inserted above leaves the top row's frame unchanged (9.5). |
| Graph (UI test) | The range menu, stepping and disabled states; options persist across relaunch; `no glucose data`; the Day list and its empty state; no delete or entry control exists (11.8, 11.10–11.13). |

Checked on the phone once the app is built, with the size-test database copied into the app's container while the app is not running: `xcrun devicectl device copy to --device <id> --domain-type appDataContainer --domain-identifier rtob.MeData --source $TMPDIR/MedataSizeTests/seeded/medata.sqlite --destination 'Library/Application Support/Medata/medata.sqlite'`. Each timed check reads the interval in Instruments from the touch to the first frame showing the new state. The app logs the operation inside it with `Log.info` as `ms`: `timeline_loaded` (category `records`, with the row count), `dates_counted` (`records`), `records_deleted` (`records`, to the commit), `graph_loaded` (`graph`) and `export_built` (`export`).

- Records shows its first rows within 1 second of the tab being selected, from a cold launch and from another tab (9.8).
- The `Delete by Date…` count follows a date change within 300 ms across the whole span (10.12).
- Records shows its empty state within 3 seconds of confirming `Delete All Records…` (10.12).
- The Graph shows the padded month within 300 ms of choosing `Month`, of stepping to it, and of a reading being stored while it shows (11.14).
- The number pad is showing when the insulin and glucose modes appear, with no extra tap (2.3).
- A reading stored in the background while Records and the Graph are open appears on both without a touch (1.4).
- The scroll position holds while readings arrive each minute (9.5).
- An export of the developer's own data opens on the Mac with Archive Utility and `sqlite3`, and `tmp/export/` is empty after the share sheet closes and after a cancelled share (12.2, 12.7).
- The archive is whole when the app is used to record during the build (12.5).

## Criteria coverage

| Criteria | Designed in |
| --- | --- |
| 1.1–1.3, 1.7 | Event log; Data Models |
| 1.4, 1.5 | Data flow; Event log |
| 1.6 | Graph (`Calendar.medata`, `Period`); Timeline (day pages) |
| 2.1–2.7 | Entry sheet; Hand entry (`NumberEntry`) |
| 3.1–3.4 | Entry sheet; Hand entry; Presets |
| 4.1–4.7 | Presets; Data Models |
| 5.1–5.3, 6.1, 6.2, 7.1–7.4 | Hand entry; Entry sheet |
| 8.1–8.5 | Entry sheet; Event log (`update`); Hand entry |
| 9.1–9.9 | Timeline; Size bounds |
| 10.1–10.12 | Deletion; Size bounds |
| 11.1–11.14 | Graph; Size bounds |
| 12.1–12.8 | Export |

## Not yet designed

None. No criterion waits on a decision from the user.

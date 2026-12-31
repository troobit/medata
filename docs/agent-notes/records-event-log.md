# Records: schema and the event log

Every record is a row in one of two tables: `event` for meals, intakes, insulin and activity, and the narrow `reading` for glucose, which is about 99 % of all rows. `EventLog` is the one way in and out: it writes rows inside the caller's transaction and tells the pages what changed. Sources are in `Packages/MedataKit/Sources/Records/` (`Event.swift`, `Detail.swift`, `EventLog.swift`); tests in `Tests/RecordsTests/`. The rules are [records, Event log](../../specs/records/requirements.md#1-event-log).

Numbers such as 1.2 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/records/decision_log.md).

## Module and schema

- `Records` depends on `Platform` and GRDB. `MedataKit` depends on it and lists `EventLog.schema` in `Schema.all`. The app imports `Records` without a package dependency of its own, as it does `Platform`.
- `EventLog.schema` is a static function holding the SQL of the design's Data Models. No column has a `CHECK`, so a new event type or reading kind needs no schema change (1.2).
- The filter class is `RecordStream`, not `Stream`: Foundation has a `Stream`, and every file that imports both would have to write `Records.Stream` (Q22).

## Time

- `time` is stored as whole milliseconds since 1970. `Date.milliseconds` and `Date(milliseconds:)` (public, `Event.swift`; dosing uses them too) are the only conversions.
- A `Date` holds seconds as a `Double`, exact to about 0.0001 ms near the present, so `floor(seconds × 1000)` gives one millisecond less for some whole-millisecond dates. `Date.milliseconds` adds 0.001 ms before flooring. Without it a record moved back a millisecond each time it was updated; `everyWholeMillisecondIsStoredAsItself` fails if the allowance is removed.
- In tests, `base + 0.123` is not always the `Date` the log reads back for that millisecond. Whole-second offsets from `base` are exact; a time with a fraction is written `ms(123)` (`RecordsDatabase.swift`).
- The zone offset is the injected zone's offset at the moment of the write (`Date.now`), not at the event's time.

## EventLog

- A `Sendable` struct. Its subscribers and pending change are in a private `Announcer` class, so every copy of a log shares them; a second `EventLog(storage:)` would not.
- Every function takes the caller's `Database`. A writing function traps outside a transaction (`precondition`), because the change is sent from `afterNextTransaction(onCommit:)` and GRDB would hold that until some later transaction.
- One pending change is kept under a `Mutex`: the first write of a transaction registers the commit and rollback hooks, later writes widen it. The database has one writer, so one slot is enough. A rolled-back savepoint inside a committed transaction still counts in that transaction's change.
- `update` and `touch` read the stored row first: the stream announced is the stored type or kind, and an update's span runs from the stored time to the new one, so the day a record left is reloaded too. Both throw `EventLogError.notFound` for a row that is gone.
- `update(_ event:)` writes `time`, `value`, `kind`, `detail` by `id`; `update(_ reading:)` writes `time`, `value` by `seq`. The other fields of the value passed in are ignored.
- `events(in:from:to:in:)` and `readings` are half-open (`from <= time < to`) and oldest first, `ORDER BY time, seq`. `latest` and `latestReading` take `time < before`.
- `newestIntake(holding:in:where:)` is the food lookup's: a `LIKE` over the stored JSON of intakes, newest first, read a row at a time until one is taken. With none it reads every intake.
- `kind: nil` on the reading functions means every stored kind. The kinds are found by one index seek each (`SELECT min(kind) … WHERE kind > ?`) and named in the query, because `reading_kind_time` starts with `kind` and a query without it scans the table.

## Detail

- `Detail` wraps `[String: Detail.Value]`, where `Value` is any JSON value, so keys this build does not know are kept whole through a read and an update. An empty object is stored as NULL; keys are written sorted.
- Numbers are `Double`. The typed readers for hand entry's keys (`event.protein`, `event.product` …) are in `HandEntry.swift`; see [records-entry.md](records-entry.md).

## Tests

- `RecordsDatabase` opens a `Storage` with only `EventLog.schema` in a temporary directory and fixes the zone to `Asia/Kolkata` (no clock changes, always 330).
- GRDB's asynchronous `write` takes a `@Sendable` closure, which cannot capture a test suite's `self`. Asynchronous tests call the synchronous one through `RecordsDatabase.write` and `read`.
- A subscriber's messages are buffered. To show nothing more was sent, a test writes once more and finds that write is the next message.
- `Event` and `Reading` have no public initialiser; tests build altered copies with the internal memberwise one to show what `update` ignores.

# Records: schema and event log

How `specs/records/tasks.md` task 1 is built, and what is not obvious from the code. Sources are in `Packages/MedataKit/Sources/Records/` (`RecordsSchema.swift`, `Event.swift`, `EventLog.swift`); tests in `Tests/RecordsTests/`.

## Module

- `Records` is its own library product and target, depending on `Platform` and GRDB. `MedataKit` depends on it and lists `RecordsSchema.create` first in `Schema.all`; the app imports `Records` through the `MedataKit` product, as it does `Platform`.
- `MedataApp.init` makes the one `EventLog` from the opened `Storage` and keeps it as `eventLog` (nil when `Storage` failed). The body builds `RootTabs` only when it exists and hands it to the entry sheet inside `EntryContext` (`records-entry.md`).
- The filter-class type is `RecordStream` (records Q21). A `public struct Stream` would be ambiguous with Foundation's `Stream` in every client that imports both; inside `Records` itself it compiles, so the clash shows only in another module.

## Instants

- `time` is integer milliseconds since 1970 UTC. `Date.milliseconds` floors with a one-microsecond allowance and `Date(milliseconds:)` builds from the reference date (both internal to `Records`). Without the allowance, `Date(milliseconds:)` followed by a plain floor loses a millisecond for many values, and a time read and updated drifts back each time; the seeded property test fails for every seed without it.
- Tests build expected dates with `Date(milliseconds:)`, not `Date(timeIntervalSince1970: x.123)`, which can differ in the last bit. Whole-second dates are exact either way.
- The zone is read from the injected closure at each insert: `identifier`, and `secondsFromGMT(for: Date())/60`, the offset at the instant of the write, not at the event's time. `update` has no column for either.

## Rows

- Every `UUID` is bound as `uuidString`; GRDB would otherwise bind a `UUID` as a 16-byte blob, and a text foreign key would never match it.
- `Detail` is `[String: DetailValue]`, a JSON object stored with sorted keys and unescaped slashes, and `NULL` when empty. `update` writes the whole object. Keys written by another module survive because an editor sets only its own keys on the event it read. A stale copy, read before another module added a key, would remove that key on update.
- `update` (both kinds) and `touch` throw GRDB's `RecordError.recordNotFound` when the row is not stored, so a save of a deleted record fails visibly instead of closing as saved.
- Range reads are `[from, to)`, oldest first by `(time, seq)`; `latest`/`latestReading` take `time < before`, newest by `(time DESC, seq DESC)`. A nil `kind` reads every kind. The kind clause is added only when a kind is given, because `? IS NULL OR kind = ?` would stop `reading_kind_time` serving it.
- Statements go through `db.cachedStatement`, so a batch of readings compiles its insert once.

## Changes

- `Announcer` (private class, `Mutex`) holds one pending `EventChange` and the subscribers' continuations. The first write of a transaction registers `afterNextTransaction`; later writes widen the pending change. Commit sends it to every subscriber and clears it; rollback clears it.
- One pending slot is enough because a `DatabasePool` has one writer, so one transaction is open at a time.
- Registration happens before the write statement runs. A statement run outside an explicit transaction commits as it runs, and a handler registered after it would wait for some later transaction.
- `EventLog` is a struct; its copies share the announcer. Two separately made `EventLog`s on one database announce separately, so a subscriber of one does not hear the other's writes. Only the one from `MedataApp` should exist in the app.
- A savepoint rolled back inside a committed transaction still leaves its streams in the change: the change covers too much, never too little.

## Tests

- In an `async` test, `storage.database.write { … }` resolves to GRDB's async overload, which needs a `@Sendable` closure and so cannot capture the test instance. `EventLogTests` calls GRDB through small synchronous `write`/`read` helpers instead.
- "No change after a rollback" is tested without a timeout: after the rollback, one more transaction commits, and the next change received must be that one alone.
- `SplitMix64` is copied into `RecordsTests` from `NavigationTests`; test targets cannot share a helper without a support target.

# Records: deletion

Deleting a record removes its row, everything that belongs to it in other tables, and its files, and keeps no copy. The user deletes one record by a swipe, several by selecting them, a span of dates, or everything. Package sources: `Sources/Records/Deletion.swift`, `Sources/MedataKit/RecordDeletion.swift` (with `FileSweep`) and `SchemaCatalogue.swift`; app: `Medata/Pages/Records/` (`RecordsModel`, `RecordsPage`, `TimelineList`, `DeleteByDate/`). The rules are [records, Deletion](../../specs/records/requirements.md#10-deletion).

A `seq` is a row's number in its table, never issued twice. A *stream* is one kind of record the Records filter can switch off, and a *run* is a group of consecutive `cgm` readings shown as one row.

Numbers such as 10.9 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/records/decision_log.md).

## Scopes and the event log

- A `DeletionScope` becomes a list of `Filter`s (table, `WHERE` condition, arguments). `count`, `delete` and `ids(of:in:)` all read through the same filters, so what is counted is what is deleted.
- `.rows` is one filter per table, `seq IN (SELECT value FROM json_each(?))` with the `seq`s bound as one JSON array, so `Select All` over every `cgm` reading is one statement with one argument and never reaches SQLite's limit on bound arguments. `.dates` names every stored reading kind (`kind IN (…)`), because `reading_kind_time` starts with `kind`; without it the count scans the table. `.dates` with no reading stored has an event filter only.
- `highWater` reads `sqlite_sequence`, the greatest `seq` ever issued, not `max(seq)`. It is 0 for a table never written to.
- `delete` reads the streams and the span of what it is about to delete (one grouped query per filter) before deleting, and announces them as one change. A deletion of nothing announces nothing.
- `seqs(in:)` is what `Select All` marks. `RecordStream.isReading` is public so the app can tell which table a mark's `seq` is in.

## RecordDeletion and FileSweep

- `delete` returns once the transaction has committed. The checkpoint, the file removals, the removal of `tmp/export/` and the outbox closure run afterwards on a private serial `Background`; `settled()` (internal) lets a test wait for them.
- The outbox closure is the last of them. The app's also runs `SpokenRequestStore.cleanUp`, which removes what developer mode kept of a deleted spoken record ([voice-kept-requests.md](voice-kept-requests.md)).
- `wal_checkpoint(TRUNCATE)` fails with `SQLITE_BUSY` while a reader still reads from the log, which a page does just after the change is announced. It retries every 100 ms for 5 s.
- A file that cannot be removed is logged, not thrown. `FileSweep.run` removes the folder of every meal in `ArtefactStore.mealsWithFiles()` that has no event. `AppData.init` runs it in a detached task at every launch.
- `SchemaCatalogue.tables` must list every table. `theCatalogueListsExactlyTheTablesOfTheSchema` fails when a module adds a table without listing it; `grdb_migrations` is `internal`.

## Tests

- A failing deletion is made with `CREATE TEMP TRIGGER … BEFORE DELETE … RAISE(ABORT)` on the writer's connection. A temporary trigger is in no file and lasts as long as the connection.
- A test class isolated to the main actor that calls `storage.database.read { … }` gets GRDB's asynchronous overload and a compile error without `await`. The suites wrap the synchronous one in a helper (`read`, `EntryFixture.refuseDeletes`).
- `#expect(try …)` inside a closure passed to such a helper does not compile (`errors thrown from here are not handled`); the value is read first and expected outside.
- The file-removal failure is made by taking write permission from `meals/`.

## The page

- `RecordsModel.marks` is `[RecordStream: Set<Int64>]`. A run is marked while every reading in it is; marking it takes the `seq`s it holds then, so a reading that joins later leaves the run unmarked. Switching a stream off drops its entry. `setSelecting` clears the marks either way.
- A row reads `model.isSelecting` and `model.isMarked` in its own `body`, so `Select` and marks redraw rows through Observation without the list applying a snapshot. In `Select` every row is a button that marks; its accessibility value is `Marked` or `Not marked` (after `Open` or `Collapsed` on a run).
- The swipe is offered only outside `Select` (`TimelineList.delete` is nil in it), with `performsFirstActionWithFullSwipe` false, and not on a run. It deletes `.rows` of the one `seq` with no confirmation.
- `Select All` is in the top bar while selecting; `Deselect All` and `Delete (n)` are in the bottom bar, with the tab bar hidden. Three buttons in the bottom bar put the third in the system's overflow menu.
- `.confirmationDialog` on this system is a popover holding the one action. Its `Cancel` button is not shown; a tap outside cancels. The accessibility tree holds the action twice, so the UI tests take `firstMatch`.
- `Delete by Date…` is `.pageSheet("DeleteByDate")`. The sheet confirms, hands the counted scope to the page and closes; the page runs the deletion, so the progress indicator and `Delete failed` are the page's. An alert on the page cannot show above a sheet.
- `DeleteByDateModel` cancels the count in flight at each date change and holds the scope with its count, so the scope confirmed is the one counted. `counting` is readable so a test can await it. Its first count is started by the page's `onAppear`, not by its initialiser: the sheet's content is rebuilt at each render of Records (each arriving reading), and a model made then and thrown away would still read the database and log `dates_counted`.
- `Delete All Records…` reads `highWater` and the count in one read (`RecordsModel.everyRecord`) and puts both in the confirmation.

## UI tests and debug hooks

- `MEDATA_REFUSE_DELETES` installs the refusing triggers at launch (Debug only).
- The `dates` seed is relative to today: one intake today, an intake and a `bgl` reading on the 16th of last month, an intake on its 14th. The test taps `Previous Month` and day 15 in the compact picker's calendar, then the navigation bar to close it.
- `swipeLeft()` on a row with no swipe actions ends inside the row's button and counts as a tap, so it opens a run. The run's check is last in its test.
- While a row's swipe is open, the count of `RecordRow.` elements is higher than the number of rows; counts are taken after the swipe closes.

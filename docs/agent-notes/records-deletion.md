# Records: deletion

How `specs/records/tasks.md` tasks 8 and 9 are built, and what is not obvious from the code. Package sources: `Packages/MedataKit/Sources/Records/Deletion.swift` (`DeletionScope`, `HighWater`, `EventLog.highWater`, `count`, `delete`, `seqs`, `ids`), `Sources/MedataKit/RecordDeletion.swift` (`RecordDeletion`, `FileSweep`, `URL.exportDirectory`) and `SchemaCatalogue` in `Sources/MedataKit/Schema.swift`. App sources: `Medata/Pages/Records/` (`RecordsModel`, `RecordsPage`, `TimelineList`, `DeleteByDate/DeleteByDatePage.swift`) and `SeedRecords.refuseDeletionIfAsked`.

## Scopes and statements

- Each scope gives one `WHERE` clause per table (`eventFilter`, `readingFilter`); `count`, `delete`, `ids` and the change all use the same clause, so what was counted is what is deleted.
- `.rows` passes its `seq`s as one JSON array through `json_each(?)`. `Select All` can mark a million readings, far more than a statement takes arguments (32,766). A test deletes 40,000 this way.
- `.dates` on `reading` names `kind IN ('bgl', 'cgm')`, so `reading_kind_time` answers the range as a covering index; on `time` alone SQLite scans the table. `.all` uses `seq <= ?` only. A reading of another kind would be deleted by `.all` and not by `.dates`; glucose defines only those two.
- `HighWater` is `MAX(seq)` per table, not `sqlite_sequence`: either bounds the same rows at the moment of the count.
- `delete` returns `db.changesCount` summed over the two statements. SQLite does not count rows removed by `ON DELETE CASCADE`, so the result is the number of records, as the confirmation counted them.
- The announced `EventChange` comes from one `GROUP BY` per table over the scope before the delete: exact streams and span, for every scope including `.all`. An empty scope deletes and announces nothing. The `GROUP BY` reads every index entry of a large scope once more; task 14 times `.all` with it included.
- `EventLog.announce(_:in:)` is the internal hook other files of `Records` use; `Announcer` stays private to `EventLog.swift`.
- `DeletionScope.days(from:through:calendar:upTo:)` turns the two picked dates into `[start of the first day, end of the last day)` with `Calendar.medata`, so a clock-change day is 23 or 25 hours.

## RecordDeletion and FileSweep

- `delete` is one `database.write`: the meal ids in the scope, then `EventLog.delete`. It returns at the commit. `commit(_:)` (internal) also returns the background clean-up `Task`, so tests can await it; the app uses `delete`.
- The clean-up: `checkpoint(.truncate)`, each deleted meal's `ArtefactStore.deleteAll` and `DeveloperMode.deleteCollected(meal:)`, removal of `tmp/export/`, then `dropOutboxSnapshot` (empty until training supplies it). A failure is logged with the meal's id and is not a failed deletion.
- Without the checkpoint, a deleted record's text stays in `medata.sqlite-wal` (secure delete only overwrites the database's own pages); the test reads both files' bytes. A checkpoint while a reader holds a snapshot returns busy and is only logged.
- `FileSweep.run` runs at every launch from `MedataApp.init`: every `meals/<id>` folder whose event is not stored is removed. It runs before a meal can be captured; a capture writes its files before its event commits, so a sweep during a capture would remove them.
- The tests make a removal fail by setting a meal folder to `0o555`, then restore it and run the sweep.

## SchemaCatalogue

- Lists every table in `sqlite_master`, including `sqlite_sequence` and `grdb_migrations` as `internal`; a test compares it with the database `Schema.all` creates. A module that adds tables adds them to both lists.
- `sqlite_sequence` cannot be dropped (`DROP TABLE` refuses it); the export empties it instead (`records-export.md`).
- The `.all` test fills `event` and `reading` only; a module adding a `records` table should seed a row in it there.

## The page

- `RecordsModel.marks` is `[RecordStream: Set<Int64>]`; `markedScope` splits by `RecordStream.isReading` (now public, with `Event.stream` and `Reading.stream`). A run is shown marked while every reading it holds is marked; a reading that joins a marked run leaves it unmarked.
- `markAll` reads `EventLog.seqs(in:)` for each listed stream, loaded or not, and drops empty sets.
- Any successful deletion while `Select` is on ends `Select`: the only deletion reachable then is `Delete (n)`.
- Toolbar outside `Select`: `Select`, the filter, the `⋯` menu (`RecordsMore`) with `Delete by Date…` and `Delete All Records…`. In `Select`: `Select All` while nothing is marked, `Deselect All` otherwise; the filter (10.2 needs it); `Done`; `Delete (n)` alone in the bottom bar, with the tab bar hidden.
- Confirmations are `confirmationDialog` with a hidden title, holding `EventText.deleteLabel(count:)` and `Cancel`. On iOS 27 the dialog is a popover and `Cancel` is not drawn. The Delete by Date dialog is attached to its `Delete…` button; attached to the sheet's `NavigationStack` it did not present.
- `TimelineList` takes `marked` (nil outside `Select`): a change reconfigures every row, and while it is set the swipe provider returns nil. The swipe is `trailingSwipeActionsConfigurationProvider` with `performsFirstActionWithFullSwipe = false`.
- `ProgressView` overlays the list while `isDeleting`; a swipe delete shows it briefly too.
- `Delete failed` is an alert bound to `model.deleteFailed`. A failure after `Delete All Records…`'s confirmation or after the Delete by Date sheet closes still shows it: SwiftUI presents the alert once the dismissal ends. Only the swipe path has a UI test; the other two were checked once with UI tests under `MEDATA_REFUSE_DELETE` that were not kept.

## UI tests

- `MEDATA_REFUSE_DELETE` (Debug, `SeedRecords`) creates `TEMP` triggers on the pool's writer connection that abort any delete on `event` and `reading`; the stored schema is unchanged.
- A swipe on a run row (no swipe action) lands as a tap and opens the run, so the swipe test checks the run last.
- The compact date picker's calendar stays open after a day is picked and covers the sheet's top. `pick(daysAgo:)` taps `Previous Month` when needed, finds the day by month name and day number in its label, and closes the calendar with a tap on the count row.

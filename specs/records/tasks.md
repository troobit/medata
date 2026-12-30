---
references:
    - specs/records/requirements.md
    - specs/records/design.md
    - specs/records/decision_log.md
---
# Records — Tasks

## Event log

- [x] 1. Schema and the event log <!-- id:j3fc19i -->
  - Starts after the platform task list: it needs `Storage`, `ArtefactStore`, `DeveloperMode`, `SaveButton` and the router.
  - Every numbered task ends with `make debug`, `make test` and `make lint` passing. A test subtask may leave tests failing until the subtask after it.
  - Stream: 1
  - Requirements: [1.1](requirements.md#1.1), [1.2](requirements.md#1.2), [1.3](requirements.md#1.3), [1.4](requirements.md#1.4), [1.5](requirements.md#1.5), [1.7](requirements.md#1.7)
  - [x] 1.1. Write tests for the schema and `EventLog` <!-- id:j3fc19j -->
    - `Packages/MedataKit/Tests/RecordsTests/`, Swift Testing, against a database in a temporary directory.
    - The tables `event` and `reading` and the indices `event_stream_time`, `event_time` and `reading_kind_time` exist; foreign keys and secure delete are on for every connection.
    - An event with an unknown type, kind and `detail` key is stored and survives reopening (1.2).
    - Time is floored to the millisecond; zone and offset come from the injected zone and survive `update`; `update` cannot change `mark`; unknown `detail` keys survive an update; same-instant rows read in `seq` order.
    - Every `UUID` is stored as its `uuidString` text.
    - A transaction of several writes yields one `EventChange` covering their streams and span; a rollback yields none.
    - Stream: 1
    - Requirements: [1.1](requirements.md#1.1), [1.2](requirements.md#1.2), [1.3](requirements.md#1.3), [1.4](requirements.md#1.4), [1.5](requirements.md#1.5), [1.7](requirements.md#1.7)
  - [x] 1.2. Implement the Records schema, `Event`, `Reading` and `EventLog` <!-- id:j3fc19k -->
    - `Packages/MedataKit/Sources/Records/`: the schema function with the SQL of the design's Data Models, registered in `MedataKit`'s schema list.
    - `EventLog`: `insert`, `update`, `touch`, `event`, `events(in:from:to:in:)`, `latest`, the reading functions `insert`, `update`, `readings`, `latestReading`, and `changes()` sent from `afterNextTransaction(onCommit:)`.
    - `MedataApp.init` creates the one `EventLog` and keeps it for every writer.
    - Blocked-by: j3fc19j (Write tests for the schema and `EventLog`)
    - Stream: 1
    - Requirements: [1.1](requirements.md#1.1), [1.2](requirements.md#1.2), [1.3](requirements.md#1.3), [1.4](requirements.md#1.4), [1.5](requirements.md#1.5), [1.7](requirements.md#1.7)

## Hand entry

- [x] 2. Hand entry rules <!-- id:j3fc19l -->
  - Blocked-by: j3fc19i (Schema and the event log)
  - Stream: 1
  - Requirements: [2.2](requirements.md#2.2), [3.2](requirements.md#3.2), [3.3](requirements.md#3.3), [5.1](requirements.md#5.1), [5.2](requirements.md#5.2), [6.1](requirements.md#6.1), [6.2](requirements.md#6.2), [7.1](requirements.md#7.1), [7.2](requirements.md#7.2), [7.3](requirements.md#7.3), [7.4](requirements.md#7.4), [8.1](requirements.md#8.1), [8.2](requirements.md#8.2), [8.3](requirements.md#8.3), [8.4](requirements.md#8.4)
  - [x] 2.1. Write tests for `HandEntry` <!-- id:j3fc19m -->
    - One parameterised test per row of the design's Hand entry table at each boundary, inside and outside.
    - Carbohydrate 0 is accepted only with alcohol; an empty macro and a typed `0` are stored differently; a time one millisecond after the present moment is refused.
    - Glucose gives a `ReadingDraft` with kind `bgl` and mark `manual`.
    - `isEditable` for every type and mark; each editable type round-trips through `update` with identity and mark kept, and time kept unless set; an insulin edit changes `product` only when the kind changes.
    - `lastManualActivityKind` gives the newest manual activity's kind, and `walk` with none.
    - Blocked-by: j3fc19i (Schema and the event log)
    - Stream: 1
    - Requirements: [2.2](requirements.md#2.2), [3.2](requirements.md#3.2), [3.3](requirements.md#3.3), [5.1](requirements.md#5.1), [5.2](requirements.md#5.2), [6.1](requirements.md#6.1), [6.2](requirements.md#6.2), [7.1](requirements.md#7.1), [7.2](requirements.md#7.2), [7.3](requirements.md#7.3), [7.4](requirements.md#7.4), [8.1](requirements.md#8.1), [8.2](requirements.md#8.2), [8.3](requirements.md#8.3), [8.4](requirements.md#8.4)
  - [x] 2.2. Implement `HandEntry`, `EntryError` and `ActivityKind` <!-- id:j3fc19n -->
    - `Sources/Records/HandEntry.swift`. It is the one place ranges are checked.
    - Blocked-by: j3fc19m (Write tests for `HandEntry`)
    - Stream: 1
    - Requirements: [2.2](requirements.md#2.2), [3.2](requirements.md#3.2), [3.3](requirements.md#3.3), [5.1](requirements.md#5.1), [5.2](requirements.md#5.2), [6.1](requirements.md#6.1), [6.2](requirements.md#6.2), [7.1](requirements.md#7.1), [7.2](requirements.md#7.2), [7.3](requirements.md#7.3), [7.4](requirements.md#7.4), [8.1](requirements.md#8.1), [8.2](requirements.md#8.2), [8.3](requirements.md#8.3), [8.4](requirements.md#8.4)

- [x] 3. Number entry <!-- id:j3fc19o -->
  - Blocked-by: j3fc19i (Schema and the event log)
  - Stream: 1
  - Requirements: [2.3](requirements.md#2.3), [2.4](requirements.md#2.4), [2.5](requirements.md#2.5), [2.6](requirements.md#2.6)
  - [x] 3.1. Write tests for `NumberEntry`, including a property test <!-- id:j3fc19p -->
    - `1`, `2`, `1` at one decimal reads `12.1`; delete to empty; `0` is not empty; a prefilled value is replaced by the first digit and emptied by the first delete; a digit past the maximum is discarded.
    - Property test with seeded random keys: the value never exceeds the maximum and always equals a replay of the accepted keys.
    - Blocked-by: j3fc19i (Schema and the event log)
    - Stream: 1
    - Requirements: [2.3](requirements.md#2.3), [2.4](requirements.md#2.4), [2.5](requirements.md#2.5), [2.6](requirements.md#2.6)
  - [x] 3.2. Implement `NumberEntry` and `NumberField` <!-- id:j3fc19q -->
    - `NumberEntry` in `Sources/Records/`; `NumberField` in `Medata/Shared/Components/`, a hidden number-pad `TextField` that forwards each keystroke.
    - Blocked-by: j3fc19p (Write tests for `NumberEntry`, including a property test)
    - Stream: 1
    - Requirements: [2.3](requirements.md#2.3), [2.4](requirements.md#2.4), [2.5](requirements.md#2.5), [2.6](requirements.md#2.6)

- [x] 4. Presets <!-- id:j3fc19r -->
  - Blocked-by: j3fc19l (Hand entry rules)
  - Stream: 1
  - Requirements: [3.4](requirements.md#3.4), [4.1](requirements.md#4.1), [4.2](requirements.md#4.2), [4.3](requirements.md#4.3), [4.4](requirements.md#4.4), [4.5](requirements.md#4.5), [4.6](requirements.md#4.6), [4.7](requirements.md#4.7)
  - [x] 4.1. Write tests for `Presets` <!-- id:j3fc19s -->
    - Name bounds including one emoji and 41 characters; duplicate names kept; order with mixed case, digits and emoji.
    - Changing or deleting a preset leaves an intake written from it unchanged.
    - The three starting presets are present at first use; deleting one, or all three, and making a new `Presets` leaves them deleted.
    - `save` throws on an invalid preset and stores nothing.
    - Blocked-by: j3fc19l (Hand entry rules)
    - Stream: 1
    - Requirements: [3.4](requirements.md#3.4), [4.1](requirements.md#4.1), [4.2](requirements.md#4.2), [4.3](requirements.md#4.3), [4.4](requirements.md#4.4), [4.5](requirements.md#4.5), [4.6](requirements.md#4.6), [4.7](requirements.md#4.7)
  - [x] 4.2. Implement `Presets` over `UserDefaults` <!-- id:j3fc19t -->
    - Key `records.presets`, one JSON array; `Presets.starting` written only when the key is absent.
    - `ExportSetting` rows for the presets, for the export task.
    - Blocked-by: j3fc19s (Write tests for `Presets`)
    - Stream: 1
    - Requirements: [3.4](requirements.md#3.4), [4.1](requirements.md#4.1), [4.2](requirements.md#4.2), [4.3](requirements.md#4.3), [4.4](requirements.md#4.4), [4.5](requirements.md#4.5), [4.6](requirements.md#4.6), [4.7](requirements.md#4.7)

- [x] 5. Entry sheet <!-- id:j3fc19u -->
  - Blocked-by: j3fc19l (Hand entry rules), j3fc19o (Number entry), j3fc19r (Presets)
  - Stream: 1
  - Requirements: [2.1](requirements.md#2.1), [2.7](requirements.md#2.7), [3.1](requirements.md#3.1), [3.3](requirements.md#3.3), [3.4](requirements.md#3.4), [4.3](requirements.md#4.3), [4.4](requirements.md#4.4), [5.3](requirements.md#5.3), [8.1](requirements.md#8.1), [8.5](requirements.md#8.5)
  - [x] 5.1. Write model and UI tests for the entry sheet <!-- id:j3fc19v -->
    - Model tests: for each row of the save-label table, the listed interactions leave the save enabled or the write made (2.7); `Save and add preset` with a failing intake write saves no preset; a new record with an untouched time is stamped inside the save action.
    - UI tests on the stub build: each mode opens from its link; the mode menu switches; insulin and glucose show the number pad; glucose saves in four interactions; a preset tap writes and closes. The editor is opened from Records, so its UI tests are in 7.1; here the model tests cover it: the editor's configuration shows no menu, preset list or preset action, and an edit that is not saved changes nothing.
    - Blocked-by: j3fc19l (Hand entry rules), j3fc19o (Number entry), j3fc19r (Presets)
    - Stream: 1
    - Requirements: [2.1](requirements.md#2.1), [2.7](requirements.md#2.7), [3.1](requirements.md#3.1), [3.3](requirements.md#3.3), [3.4](requirements.md#3.4), [4.3](requirements.md#4.3), [4.4](requirements.md#4.4), [5.3](requirements.md#5.3), [8.1](requirements.md#8.1), [8.5](requirements.md#8.5)
  - [x] 5.2. Implement `Entry/`, `Entry/Intake` and `Entry/PresetEditor` <!-- id:j3fc19w -->
    - `EntryConfiguration` built by `RootTabs` from the router's entry mode and from dosing's `EntryPrefill` where one is set; until dosing exists the prefill is absent.
    - The four forms, `CarbohydrateAmountForm` shared with the preset editor, `EventText.saveLabel`, `SaveButton`, and `router.setHoldsWork` once a field differs from its opening state.
    - After a carbohydrate save the form hands the written event to a closure the app shell supplies; dosing fills it later.
    - Blocked-by: j3fc19v (Write model and UI tests for the entry sheet)
    - Stream: 1
    - Requirements: [2.1](requirements.md#2.1), [2.7](requirements.md#2.7), [3.1](requirements.md#3.1), [3.3](requirements.md#3.3), [3.4](requirements.md#3.4), [4.3](requirements.md#4.3), [4.4](requirements.md#4.4), [5.3](requirements.md#5.3), [8.1](requirements.md#8.1), [8.5](requirements.md#8.5)

## Timeline

- [x] 6. Timeline days and runs <!-- id:j3fc19x -->
  - Blocked-by: j3fc19i (Schema and the event log)
  - Stream: 1
  - Requirements: [1.6](requirements.md#1.6), [9.1](requirements.md#9.1), [9.3](requirements.md#9.3), [9.4](requirements.md#9.4), [9.8](requirements.md#9.8)
  - [x] 6.1. Write tests for day pages and `Timeline.rows` <!-- id:j3fc19y -->
    - Runs are `cgm` only: they break at any other listed record, at a `bgl` reading and at midnight; the same data with that record's stream off gives one run; a lone reading is not a run.
    - Same-instant ordering; open state follows readings through a join and a split; paging skips days with nothing listed; a clock-change day.
    - `EXPLAIN QUERY PLAN` for the paging seek and both day reads names `event_stream_time` and `reading_kind_time`, with no table scan and no temporary b-tree.
    - Blocked-by: j3fc19i (Schema and the event log)
    - Stream: 1
    - Requirements: [1.6](requirements.md#1.6), [9.1](requirements.md#9.1), [9.3](requirements.md#9.3), [9.4](requirements.md#9.4), [9.8](requirements.md#9.8)
  - [x] 6.2. Implement `latestListedTime`, `timelineDay` and `Timeline.rows` <!-- id:j3fc19z -->
    - `Calendar.medata(zone:)` is added here, as the only calendar Records uses.
    - Blocked-by: j3fc19y (Write tests for day pages and `Timeline.rows`)
    - Stream: 1
    - Requirements: [1.6](requirements.md#1.6), [9.1](requirements.md#9.1), [9.3](requirements.md#9.3), [9.4](requirements.md#9.4), [9.8](requirements.md#9.8)

- [x] 7. Records page <!-- id:j3fc1a0 -->
  - Resolves the design's risk that `List` does not hold the topmost visible row: the scroll-position test below is written first, and a `UICollectionView` list in a representable replaces `List` if it fails.
  - Blocked-by: j3fc19u (Entry sheet), j3fc19x (Timeline days and runs)
  - Stream: 1
  - Requirements: [1.4](requirements.md#1.4), [9.2](requirements.md#9.2), [9.5](requirements.md#9.5), [9.6](requirements.md#9.6), [9.7](requirements.md#9.7), [9.9](requirements.md#9.9)
  - [x] 7.1. Write tests for `RecordsModel` and the Records page <!-- id:j3fc1a1 -->
    - Model: an `EventChange` reloads only the loaded days its span touches; the filter persists under `records.filterOff` and rebuilds every day page.
    - UI: rows and value lines per type; the filter survives a relaunch and changes the control's symbol; a run opens and closes; the empty state `No records`; a meal row pushes meal detail (a placeholder until estimation); an editable row opens the editor, which shows no mode menu, preset list or preset action; closing it changes nothing.
    - Scroll position: with the list scrolled, a record inserted above leaves the top row's frame unchanged.
    - Blocked-by: j3fc19u (Entry sheet), j3fc19x (Timeline days and runs)
    - Stream: 1
    - Requirements: [1.4](requirements.md#1.4), [9.2](requirements.md#9.2), [9.5](requirements.md#9.5), [9.6](requirements.md#9.6), [9.7](requirements.md#9.7), [9.9](requirements.md#9.9)
  - [x] 7.2. Implement `Records/`, `RecordsModel` and `RecordRow` <!-- id:j3fc1a2 -->
    - `RecordRow` in `Shared/Components/`, taking `EventText.valueLine` and the date and time; a reading's value takes glucose's status-colour element through a closure, uncoloured until glucose exists.
    - Blocked-by: j3fc1a1 (Write tests for `RecordsModel` and the Records page)
    - Stream: 1
    - Requirements: [1.4](requirements.md#1.4), [9.2](requirements.md#9.2), [9.5](requirements.md#9.5), [9.6](requirements.md#9.6), [9.7](requirements.md#9.7), [9.9](requirements.md#9.9)

## Deletion

- [x] 8. Deleting records <!-- id:j3fc1a3 -->
  - Blocked-by: j3fc19i (Schema and the event log)
  - Stream: 1
  - Requirements: [1.5](requirements.md#1.5), [10.7](requirements.md#10.7), [10.8](requirements.md#10.8), [10.9](requirements.md#10.9), [10.10](requirements.md#10.10), [10.11](requirements.md#10.11), [10.12](requirements.md#10.12)
  - [x] 8.1. Write tests for `EventLog.delete`, `RecordDeletion` and `FileSweep` <!-- id:j3fc1a4 -->
    - Each `DeletionScope` deletes exactly its rows in both tables; a row inserted after `highWater` survives `.dates` and `.all` with its dependents; a row already gone is skipped; a failing statement leaves every table unchanged.
    - A deletion yields one `EventChange`.
    - Presets and every `settings` table are unchanged, and none has a foreign key to `event` or `reading`; after `.all` every `records` table in `SchemaCatalogue` is empty; `SchemaCatalogue` lists exactly the tables in `sqlite_master`.
    - After the checkpoint, a deleted record's distinctive text is absent from the database file and its `-wal`.
    - A file removal that fails is completed by `FileSweep`; `tmp/export/` is gone after a deletion.
    - The plans for both counts name `event_time` and `reading_kind_time` as covering indices.
    - Blocked-by: j3fc19i (Schema and the event log)
    - Stream: 1
    - Requirements: [1.5](requirements.md#1.5), [10.7](requirements.md#10.7), [10.8](requirements.md#10.8), [10.9](requirements.md#10.9), [10.10](requirements.md#10.10), [10.11](requirements.md#10.11), [10.12](requirements.md#10.12)
  - [x] 8.2. Implement `DeletionScope`, `EventLog.delete` and `count`, `RecordDeletion`, `FileSweep` and `SchemaCatalogue` <!-- id:j3fc1a5 -->
    - `RecordDeletion` and `FileSweep` in `Sources/MedataKit/`. After the commit, in the background: `wal_checkpoint(TRUNCATE)`, `ArtefactStore.deleteAll(meal:)`, `DeveloperMode.deleteCollected(meal:)`, removal of `tmp/export/`, and a closure through which training later drops its outbox snapshot.
    - `FileSweep.run` at every launch.
    - Blocked-by: j3fc1a4 (Write tests for `EventLog.delete`, `RecordDeletion` and `FileSweep`)
    - Stream: 1
    - Requirements: [1.5](requirements.md#1.5), [10.7](requirements.md#10.7), [10.8](requirements.md#10.8), [10.9](requirements.md#10.9), [10.10](requirements.md#10.10), [10.11](requirements.md#10.11), [10.12](requirements.md#10.12)

- [x] 9. Deletion controls <!-- id:j3fc1a6 -->
  - Blocked-by: j3fc1a0 (Records page), j3fc1a3 (Deleting records)
  - Stream: 1
  - Requirements: [10.1](requirements.md#10.1), [10.2](requirements.md#10.2), [10.3](requirements.md#10.3), [10.4](requirements.md#10.4), [10.5](requirements.md#10.5), [10.6](requirements.md#10.6)
  - [x] 9.1. Write UI tests for swipe, marks and the two bulk deletes <!-- id:j3fc1a7 -->
    - Swipe shows `Delete` and a full swipe deletes nothing; `Select`, `Select All` and `Delete (n)`; marking a run takes the readings it holds at that moment; switching a stream off drops its marks.
    - `Delete by Date…` shows a count that follows a date change; `Delete All Records…`; the confirmation copy for one and for several; `Delete failed` on a throw with the rows unchanged.
    - Blocked-by: j3fc1a0 (Records page), j3fc1a3 (Deleting records)
    - Stream: 1
    - Requirements: [10.1](requirements.md#10.1), [10.2](requirements.md#10.2), [10.3](requirements.md#10.3), [10.4](requirements.md#10.4), [10.5](requirements.md#10.5), [10.6](requirements.md#10.6)
  - [x] 9.2. Implement the swipe action, marks, `Records/DeleteByDate` and the menu items <!-- id:j3fc1a8 -->
    - `EventText.deleteLabel(count:)`; the system progress indicator over the list while `delete` runs.
    - Blocked-by: j3fc1a7 (Write UI tests for swipe, marks and the two bulk deletes)
    - Stream: 1
    - Requirements: [10.1](requirements.md#10.1), [10.2](requirements.md#10.2), [10.3](requirements.md#10.3), [10.4](requirements.md#10.4), [10.5](requirements.md#10.5), [10.6](requirements.md#10.6)

## Graph

- [x] 10. Periods <!-- id:j3fc1a9 -->
  - Blocked-by: j3fc19x (Timeline days and runs)
  - Stream: 1
  - Requirements: [1.6](requirements.md#1.6), [11.10](requirements.md#11.10)
  - [x] 10.1. Write tests for `Period` <!-- id:j3fc1aa -->
    - Day, week and month intervals in `Europe/Dublin` across both clock changes and a year end; weeks start on Monday with a device region of `en_US`; `previous` and `next` are inverses; `isCurrent`.
    - Blocked-by: j3fc19x (Timeline days and runs)
    - Stream: 1
    - Requirements: [1.6](requirements.md#1.6), [11.10](requirements.md#11.10)
  - [x] 10.2. Implement `Period` <!-- id:j3fc1ab -->
    - `Sources/Records/Period.swift`.
    - Blocked-by: j3fc1aa (Write tests for `Period`)
    - Stream: 1
    - Requirements: [1.6](requirements.md#1.6), [11.10](requirements.md#11.10)

- [x] 11. Graph data and series <!-- id:j3fc1ac -->
  - Blocked-by: j3fc1a9 (Periods)
  - Stream: 1
  - Requirements: [11.1](requirements.md#11.1), [11.2](requirements.md#11.2), [11.3](requirements.md#11.3), [11.4](requirements.md#11.4), [11.5](requirements.md#11.5), [11.6](requirements.md#11.6), [11.7](requirements.md#11.7), [11.9](requirements.md#11.9)
  - [x] 11.1. Write tests for `graphData` and `GraphSeries.build` <!-- id:j3fc1ad -->
    - A gap of exactly 15 minutes joins and 15 minutes 1 millisecond breaks; an isolated reading is a point; the output holds as many `cgm` elements as input readings.
    - `bgl` dashed line only with two or more; a meal with NULL `value` gives no bar; activity clipped at both edges and found when it ends after the period; fixed axis clamps; the automatic axis rule.
    - The plan for both glucose reads names `reading_kind_time` as a covering index.
    - Blocked-by: j3fc1a9 (Periods)
    - Stream: 1
    - Requirements: [11.1](requirements.md#11.1), [11.2](requirements.md#11.2), [11.3](requirements.md#11.3), [11.4](requirements.md#11.4), [11.5](requirements.md#11.5), [11.6](requirements.md#11.6), [11.7](requirements.md#11.7), [11.9](requirements.md#11.9)
  - [x] 11.2. Implement `EventLog.graphData` and `GraphSeries` <!-- id:j3fc1ae -->
    - Every reading is returned; no query aggregates or samples.
    - Blocked-by: j3fc1ad (Write tests for `graphData` and `GraphSeries.build`)
    - Stream: 1
    - Requirements: [11.1](requirements.md#11.1), [11.2](requirements.md#11.2), [11.3](requirements.md#11.3), [11.4](requirements.md#11.4), [11.5](requirements.md#11.5), [11.6](requirements.md#11.6), [11.7](requirements.md#11.7), [11.9](requirements.md#11.9)

- [x] 12. Graph page <!-- id:j3fc1af -->
  - Blocked-by: j3fc1a0 (Records page), j3fc1ac (Graph data and series)
  - Stream: 1
  - Requirements: [1.4](requirements.md#1.4), [11.8](requirements.md#11.8), [11.10](requirements.md#11.10), [11.11](requirements.md#11.11), [11.12](requirements.md#11.12), [11.13](requirements.md#11.13), [11.14](requirements.md#11.14)
  - [x] 12.1. Write tests for `GraphModel` and the Graph page <!-- id:j3fc1ag -->
    - Model: series are built once per change of period, options or data; a change whose span misses the period (extended by 999 minutes) reloads nothing.
    - UI: range control, stepping and disabled states; options persist across a relaunch; `no glucose data`; the Day list and its empty state; no delete or entry control exists.
    - Blocked-by: j3fc1a0 (Records page), j3fc1ac (Graph data and series)
    - Stream: 1
    - Requirements: [1.4](requirements.md#1.4), [11.8](requirements.md#11.8), [11.10](requirements.md#11.10), [11.11](requirements.md#11.11), [11.12](requirements.md#11.12), [11.13](requirements.md#11.13), [11.14](requirements.md#11.14)
  - [x] 12.2. Implement `Graph/` and `Graph/GraphOptions` <!-- id:j3fc1ah -->
    - Swift Charts for axes, target rectangle, activity, bars, `bgl` and insulin; the `cgm` path drawn in the chart overlay through one affine transform; the target range passed in by the app, absent until glucose exists.
    - If the 45,000-element path misses 300 ms on the phone, it is rendered once per data change into a `Canvas` with `drawingGroup` (design risk).
    - Blocked-by: j3fc1ag (Write tests for `GraphModel` and the Graph page)
    - Stream: 1
    - Requirements: [1.4](requirements.md#1.4), [11.8](requirements.md#11.8), [11.10](requirements.md#11.10), [11.11](requirements.md#11.11), [11.12](requirements.md#11.12), [11.13](requirements.md#11.13), [11.14](requirements.md#11.14)

## Export and size

- [x] 13. Export archive <!-- id:j3fc1ai -->
  - Resolves two design risks first: `VACUUM INTO` outside a transaction on a read-only connection (else the backup API), and `NSFileCoordinator` above 4 GB (else a zip library in `MedataKit`).
  - Blocked-by: j3fc19r (Presets), j3fc1a3 (Deleting records)
  - Stream: 1
  - Requirements: [12.1](requirements.md#12.1), [12.2](requirements.md#12.2), [12.3](requirements.md#12.3), [12.4](requirements.md#12.4), [12.5](requirements.md#12.5), [12.6](requirements.md#12.6), [12.7](requirements.md#12.7), [12.8](requirements.md#12.8)
  - [x] 13.1. Write tests for `ExportArchive` <!-- id:j3fc1aj -->
    - The archive opens with `/usr/bin/unzip` and its database with `/usr/bin/sqlite3`; the manifest holds the format and stamp.
    - A deleted event's distinctive text is found nowhere in the archive's bytes; `developer` and `internal` tables are absent; each setting 12.1 names is present in `exported_setting`.
    - A meal deleted between steps 1 and 4 is absent with its files; an event inserted during the build is whole or absent; a write issued during step 1 returns before step 1 ends.
    - A forced failure leaves `tmp/export/` empty; `sweep` clears a leftover.
    - A 5 GB staging folder zips and opens with `unzip` (run on the Mac only).
    - Blocked-by: j3fc19r (Presets), j3fc1a3 (Deleting records)
    - Stream: 1
    - Requirements: [12.1](requirements.md#12.1), [12.2](requirements.md#12.2), [12.3](requirements.md#12.3), [12.4](requirements.md#12.4), [12.5](requirements.md#12.5), [12.6](requirements.md#12.6), [12.7](requirements.md#12.7), [12.8](requirements.md#12.8)
  - [x] 13.2. Implement `ExportArchive`, `ExportSetting` and the Settings export row <!-- id:j3fc1ak -->
    - Steps 1 to 7 of the design; `ExportRow` shows the progress indicator while building and `Export failed` on a throw; `sweep` at launch.
    - Blocked-by: j3fc1aj (Write tests for `ExportArchive`)
    - Stream: 1
    - Requirements: [12.1](requirements.md#12.1), [12.2](requirements.md#12.2), [12.3](requirements.md#12.3), [12.4](requirements.md#12.4), [12.5](requirements.md#12.5), [12.6](requirements.md#12.6), [12.7](requirements.md#12.7), [12.8](requirements.md#12.8)

- [x] 14. Size tests <!-- id:j3fc1al -->
  - Blocked-by: j3fc1a0 (Records page), j3fc1a3 (Deleting records), j3fc1af (Graph page)
  - Stream: 1
  - Requirements: [9.8](requirements.md#9.8), [10.12](requirements.md#10.12), [11.14](requirements.md#11.14)
  - [x] 14.1. Write `EventSeeder` and the size tests <!-- id:j3fc1am -->
    - Test support: 1,000,000 `cgm` readings, one a minute back from now, 20,000 other records with the dependents each module's schema gives them, and one month padded to 45,000 readings.
    - First 50 timeline rows within 500 ms with all streams on and with only `Meals` on; the whole-span count within 150 ms; `delete(.all)` with three rows above `upTo` within 2 s, the three remaining with their `seq` and dependents; `graphData` and `GraphSeries.build` for the padded month within 150 ms together.
    - Blocked-by: j3fc1a0 (Records page), j3fc1a3 (Deleting records), j3fc1af (Graph page)
    - Stream: 1
    - Requirements: [9.8](requirements.md#9.8), [10.12](requirements.md#10.12), [11.14](requirements.md#11.14)
  - [x] 14.2. Make the size tests pass, and log each timed interval <!-- id:j3fc1an -->
    - Each timed operation logs its duration with `Log.info` as `ms`, for the phone checks in the design's Testing Strategy.
    - Blocked-by: j3fc1am (Write `EventSeeder` and the size tests)
    - Stream: 1
    - Requirements: [9.8](requirements.md#9.8), [10.12](requirements.md#10.12), [11.14](requirements.md#11.14)

## Graph: the mark and insulin on board

- [x] 15. The marked reading stays where it is dropped
  - Letting go keeps the mark on the reading nearest the finger; a new reading does not move it; a change of period returns it to the latest.
  - A UI test drags the mark, lets go and finds the bubble with the dragged reading's text.
  - Requirements: [11.2](requirements.md#11.2)

- [x] 16. Each dose shades its insulin on board
  - [x] 16.1. Write tests for the areas in `GraphSeries` and the basal curve
    - A bolus starts at its units and reaches 0 at 360 minutes; a basal dose is at half after 12 hours and 0 at 24.
    - A dose from before the period gives an area cut at the period's start and no marker; one with no value gives neither area nor units label.
    - Two overlapping doses give two areas, each with its own heights. The scale's rule of the design holds.
    - A dose stored in the 24 hours before the period reloads the Graph.
    - Requirements: [11.5](requirements.md#11.5)
  - [x] 16.2. Draw the areas with Swift Charts
    - The month of the size test still builds within its limit (11.14).
    - Requirements: [11.5](requirements.md#11.5), [11.14](requirements.md#11.14)

## Hours on the Graph

- [x] 17. The Graph shows 3, 6 and 12 hours, chosen from the period's title
  - [x] 17.1. Write tests for the periods of hours
    - `PeriodTests`: the end at the next whole 5 minutes, neighbours that meet, the length across a clock change, and the marks of the time axis from local midnight.
    - `GraphModelTests`: the titles; the current window moving with the present and keeping a dragged mark; a choice of range from the current period, from an earlier one and with a dragged mark; stepping to the current window; the window moving on with no reading.
    - Requirements: [11.1](requirements.md#11.1), [11.2](requirements.md#11.2), [11.10](requirements.md#11.10), [11.15](requirements.md#11.15)
  - [x] 17.2. Build the periods, the model and the axis
    - `Period.Range`, `GraphModel` and `GraphChart`.
    - Requirements: [11.1](requirements.md#11.1), [11.2](requirements.md#11.2), [11.5](requirements.md#11.5), [11.10](requirements.md#11.10), [11.15](requirements.md#11.15)
  - [x] 17.3. Put the menu on the title and take the segmented control away, with its UI tests
    - The six choices with one ticked, each range stepping and returning, and no segmented control on the page.
    - Requirements: [11.10](requirements.md#11.10), [11.15](requirements.md#11.15)

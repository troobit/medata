# Records: the export archive and the size tests

Settings has an `Export` row that builds a zip of the user's records (a copy of the database, each meal's files and a manifest) and hands it to the share sheet. This note covers that, and the tests that hold the database's size and time bounds. Package sources: `Sources/MedataKit/ExportArchive.swift`, `Sources/Platform/ExportSetting.swift`; tests in `Tests/MedataKitTests/` (`ExportArchiveTests`, `EventSeeder`, `SizeTests`); app: `Medata/Pages/Settings/ExportRow.swift`. The rules are [records, Export](../../specs/records/requirements.md#12-export) and the design's [Size bounds](../../specs/records/design.md#size-bounds).

Numbers such as 12.1 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/records/decision_log.md).

## ExportArchive

- `build` first empties `tmp/export/` (`sweep`), stages in `tmp/export/medata-export-<YYYYMMDD-HHMMSS>/` (the device's local time) and returns `tmp/export/medata-export-<same>.zip`. Any throw removes `tmp/export/` whole.
- Only the staging folder is made with `withIntermediateDirectories: true`. `meals/` (made before the first meal with files, so an archive with none has no `meals/`) and each `meals/<id>/` are made without, so a removal of `tmp/export/` mid-build is an error, not a new partial tree.
- `sweep` and `remove` skip a path that is not there and log `export_not_removed` with the error code for one they cannot delete; they never throw.
- The copy is `VACUUM INTO` on a `DatabaseQueue` opened with `Configuration.readonly`, through `writeWithoutTransaction`, which opens no transaction. The path is bound as an argument. The writer is not used, and a write issued while it runs returns first.
- The copy is then opened as an ordinary `DatabaseQueue` (foreign keys on, GRDB's default), so deleting a meal's event from it cascades as in the live database. Tables marked `developer` or `internal` are dropped, `grdb_migrations` among them; `exported_setting(owner, key, value)` is added. `sqlite_sequence` is emptied, since SQLite refuses to drop it and its greatest `seq` ever issued would show that records were deleted (12.4). `SchemaCatalogue` leaves out `sqlite_*` tables, so this is its own statement.
- Files are hard links (`ArtefactStore.files(meal:)`, which skips the hidden name of a file still being written). All meals are linked first, then one read of the live database says which meals are still stored; a meal that is gone, or one with a link that failed, is deleted from the copy and its staged folder removed.
- `PRAGMA journal_mode = DELETE` and `VACUUM` run outside a transaction, and the queue is closed before the zip, so the folder holds `medata.sqlite` alone.
- The zip is `NSFileCoordinator` with `.forUploading`. It hands over a temporary zip that is removed when the accessor returns, so the accessor moves it. The archive holds the folder under the folder's name: it unpacks to `medata-export-<stamp>/` with `manifest.json`, `medata.sqlite` and `meals/` inside. Files cannot be put at the archive's root this way.
- It zipped 5 GB of data that does not compress in 69 to 87 s on the Mac, and `unzip -t` passed. That test runs only with `MEDATA_LARGE_EXPORT=1` (`swift test --filter aStagingFolderOfFiveGigabytes`).
- `BuildInfo.stamp` is empty in package tests, so the stamp is an initialiser argument.
- `ExportArchive.hooks` (internal) are three points a test steps in at: before the copy, after it, and after the links.
- `RecordDeletion` removes `tmp/export/` after every deletion's commit. A deletion made through it while an archive is being built therefore removes the staging folder, and the build throws (`Export failed`). `aBuildWhoseExportDirectoryIsRemovedMidBuildThrows` removes the folder from the `copyDidEnd` hook; there the reopening of the copy is what throws. The tests of a meal deleted while its files are linked delete through `EventLog.delete` instead.
- That removal runs in the background, after `delete` has returned, and can wait up to 5 seconds for the write-ahead log. An export started in that time loses its staging folder in the same way. A test that exports after a deletion first awaits `RecordDeletion.settled()`.
- The settings of 12.1 are in `UserDefaults`, not the database. Each store that keeps one has an `exportSettings()`, and the closure in `AppData.init` joins them: presets, glucose settings, insulin settings, scheduled doses, the food lookup's switches, the voice switch. A new one is added there.

## Export row

- `ExportAction` holds the row's state (`isBuilding`, `failed`, `archive`) so `MedataTests/ExportRowTests` drives it without the view. It logs `export_built` with `ms` and `export_failed` with the error code; the package logs only files it could not remove.
- The share sheet is `UIActivityViewController` in a representable inside `.sheet`. Its completion handler and the sheet's dismissal both call `shareEnded`, which removes the archive once.
- The row carries `SettingsRow.export` on its button, not on the row, so the UI tests' ordered list of row buttons still finds it. In XCUITest the share sheet is `otherElements["ActivityListView"]`.
- `AppData.init` calls `ExportArchive.sweep()` directly, not in the detached task, so it cannot remove an archive asked for just after launch.

## Size tests

- `EventSeeder.seeded` builds the database once per test process, with recursive SQL (under a second), in `tmp/MedataSizeTests-<pid>/`, removed by `atexit`, so a run beside this one (another worktree) cannot remove it. Each test opens a copy of that directory; on APFS the copy shares the bytes.
- The seeded database has `Schema.all` and nothing else. A test-only table in it would make `Storage` on the phone see a schema change and erase the file.
- Each run also copies it to `$TMPDIR/MedataSizeTests/seeded/` (`EventSeeder.kept`), replacing the last run's, and folds the write-ahead log into that copy, so `medata.sqlite` there is whole alone. That is the file for the phone checks (below).
- The tests' own copies keep the write-ahead log, about 90 MB. Opening a copy reads the log and leaves the pages the timed reads use in memory. With the log folded in, the count of 10.12 read from disk and took about 350 ms on the Mac instead of 50 ms, over its 150 ms bound. The Mac times are therefore warm-cache times.
- The seeded database holds dosing's rows: 1,000 doses with a snapshot that names four events and a reading, and a schedule link, and 1,000 `noeat` choices. `EventSeeder.addDependents` makes two tables of the tests' own, `note` and `reading_note`, stand for further dependents: one per event and one per hundredth reading. Each has its owner as primary key; a dependent table with no index on its owner makes every cascaded delete scan it. Only the delete-all test adds them, to its own copy after `Storage` has opened it. When a module adds a real table with an owner, the seeder fills it (`addDosing`).
- The padded month is the calendar month before the present one in `Europe/Dublin`; the padding readings are half a minute off the others.
- The suite is `.serialized` and `@MainActor` (`DeveloperMode` is). Measured on the Mac in a Debug build: first rows about 30 ms, the count about 50 ms, delete all about 1 s, the month about 80 ms.
- The 9.8 test times `EventLog.timelineDays` and `Timeline.rows`, the calls `RecordsModel` makes, not a copy of them.

## Timed log lines

`LogField.ms(since:)` gives the time since a `ContinuousClock.Instant`. Lines, all `info`: `timeline_loaded` (category `records`, `RecordsModel.load`, with the row count), `dates_counted` (`records`, `DeleteByDateModel`), `records_deleted` (`records`, `RecordsModel.delete`, to the commit), `graph_loaded` (`graph`, `GraphModel.reload`, with the `cgm` element count), `export_built` (`export`, `ExportAction.run`). Each covers the read or write, not the frame that shows it.

## The checks on the phone

Run the size tests, then, with the app not running, copy the kept file into the app's container:

```sh
xcrun devicectl device copy to --device <id> --domain-type appDataContainer --domain-identifier rtob.MeData \
    --source "$TMPDIR/MedataSizeTests/seeded/medata.sqlite" --destination "Library/Application Support/Medata/medata.sqlite"
```

The checks and their bounds are listed at the end of the design's Testing Strategy; the times are in the log lines above.

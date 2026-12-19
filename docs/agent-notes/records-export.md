# Records: the export archive and the size tests

How `specs/records/tasks.md` tasks 13–14 are built, and what is not obvious from the code. Package sources: `Sources/MedataKit/ExportArchive.swift`, `Sources/Platform/ExportSetting.swift`; tests in `Tests/MedataKitTests/` (`ExportArchiveTests`, `EventSeeder`, `SizeTests`). App: `Medata/Pages/Settings/ExportRow.swift`.

## ExportArchive

- `build` stages in `tmp/export/medata-export-<YYYYMMDD-HHMMSS>/` (the device's local time) and returns `tmp/export/medata-export-<same>.zip`. Any throw removes `tmp/export/` whole.
- The copy is `VACUUM INTO` on a `DatabaseQueue` opened with `Configuration.readonly`, through `writeWithoutTransaction`, which opens no transaction. The path is bound as an argument. The writer is not used, and a write issued while it runs returns first.
- The copy is then opened as an ordinary `DatabaseQueue` (foreign keys on, GRDB's default), so deleting a meal's event from it cascades as in the live database. Tables marked `developer` or `internal` are dropped, `grdb_migrations` among them; `exported_setting(owner, key, value)` is added.
- Files are hard links (`ArtefactStore.files(meal:)`, which skips the hidden name of a file still being written). All meals are linked first, then one read of the live database says which meals are still stored; a meal that is gone, or one with a link that failed, is deleted from the copy and its staged folder removed.
- `PRAGMA journal_mode = DELETE` and `VACUUM` run outside a transaction, and the queue is closed before the zip, so the folder holds `medata.sqlite` alone.
- The zip is `NSFileCoordinator` with `.forUploading`. It hands over a temporary zip that is removed when the accessor returns, so the accessor moves it. The archive holds the folder under the folder's name: it unpacks to `medata-export-<stamp>/` with `manifest.json`, `medata.sqlite` and `meals/` inside. Files cannot be put at the archive's root this way.
- It zipped 5 GB of data that does not compress in 69 to 87 s on the Mac, and `unzip -t` passed. That test runs only with `MEDATA_LARGE_EXPORT=1` (`swift test --filter aStagingFolderOfFiveGigabytes`).
- `BuildInfo.stamp` is empty in package tests, so the stamp is an initialiser argument.
- `ExportArchive.hooks` (internal) are three points a test steps in at: before the copy, after it, and after the links.
- `RecordDeletion` removes `tmp/export/` after every deletion's commit. A deletion made through it while an archive is being built therefore removes the staging folder, and the build throws (`Export failed`). The tests of step 4 delete through `EventLog.delete` instead.
- Only `Presets().exportSettings()` is supplied by the app. Each later module that keeps a setting of 12.1 in `UserDefaults` adds its own to the closure in `MedataApp.init`.

## Export row

- `ExportAction` holds the row's state (`isBuilding`, `failed`, `archive`) so `MedataTests/ExportRowTests` drives it without the view.
- The share sheet is `UIActivityViewController` in a representable inside `.sheet`. Its completion handler and the sheet's dismissal both call `shareEnded`, which removes the archive once.
- The row carries `SettingsRow.export` on its button, not on the row, so the UI tests' ordered list of row buttons still finds it. In XCUITest the share sheet is `otherElements["ActivityListView"]`.
- `MedataApp.init` calls `ExportArchive.sweep()` directly, not in the detached task, so it cannot remove an archive asked for just after launch.

## Size tests

- `EventSeeder.seeded` builds the database once per test process, with recursive SQL (under a second), in `tmp/MedataSizeTests-<pid>/`, removed by `atexit`. Each test opens a copy of that directory; on APFS the copy shares the bytes.
- No module but Records has tables yet. `note` and `reading_note` stand for the dependents: one per event and one per hundredth reading. Each has its owner as primary key; a dependent table with no index on its owner makes every cascaded delete scan it. When a module adds a real table with an owner, the seeder fills it in place of these.
- The padded month is the calendar month before the present one in `Europe/Dublin`; the padding readings are half a minute off the others.
- The suite is `.serialized` and `@MainActor` (`DeveloperMode` is). Measured on the Mac in a Debug build: first rows about 30 ms, the count about 50 ms, delete all about 1 s, the month about 80 ms.
- The paging loop that builds the first 50 rows is written out in the test; the app's is private to `RecordsModel`.

## Timed log lines

`LogField.ms(since:)` gives the time since a `ContinuousClock.Instant`. Lines, all `info`: `timeline_loaded` (`RecordsModel.load`, with the row count), `dates_counted` (`DeleteByDateModel`), `records_deleted` (`RecordsModel.delete`, to the commit), `graph_loaded` (`GraphModel.reload`, with the `cgm` element count). Each covers the read or write, not the frame that shows it.

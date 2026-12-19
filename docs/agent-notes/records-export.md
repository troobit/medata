# Records: the export archive

How `specs/records/tasks.md` task 13 is built, and what is not obvious from the code. Package sources: `Packages/MedataKit/Sources/MedataKit/ExportArchive.swift`, `ExportSetting.swift` (the presets' row), `ArtefactStore.files(meal:)` in Platform. App sources: `Medata/Pages/Settings/ExportRow.swift` (`ExportRow`, `ExportAction`), the wiring in `SettingsPage`, `RootTabs` and `MedataApp`. Tests: `Tests/MedataKitTests/ExportArchiveTests.swift`, `MedataTests/ExportActionTests.swift`, `SettingsTests.testExportHandsTheArchiveToTheShareSheet`.

## The two design risks, settled

- `VACUUM INTO` works on a read-only connection outside a transaction, and fails inside one (`cannot VACUUM from within a transaction`). GRDB's `read` opens a transaction, so step 1 opens its own `DatabaseQueue` with `readonly = true` and runs the statement in `inDatabase`. The backup API is not needed. The copy comes out in rollback mode, not WAL.
- `NSFileCoordinator` with `.forUploading` zips a 5 GiB folder in about 9 s on the Mac and writes Zip64; `/usr/bin/unzip -t` passes in about 11 s. No zip library is needed. The test uses a sparse file (`FileHandle.truncate(atOffset:)`), so it takes no disk space and the zip is about 5 MB.

## How the build works

- The zip holds the folder it was given as its one top-level folder. The staging folder is therefore named `medata-export-<YYYYMMDD-HHMMSS>` (local time, like the build stamp), not `stage`, and the archive unzips to a folder of that name.
- The zip handed to the accessor is deleted when the accessor returns, so it is moved inside the block.
- `build` empties `tmp/export/` first. After step 1 no step uses `withIntermediateDirectories`: a deletion's clean-up removes `tmp/export/` (`RecordDeletion`), and a build running then must throw rather than recreate folders and zip a stage with no database. A deletion during an export therefore shows `Export failed`; the user exports again.
- Steps 2 to 5 run in a synchronous helper (`finishCopy`). Inside an `async` function GRDB's `read`/`write` resolve to the async overloads.
- Step 2 empties `sqlite_sequence` (SQLite refuses to drop it) and drops `grdb_migrations` and every `developer` table. The archive's tables are `event`, `reading`, `exported_setting`, `sqlite_sequence` (empty) and every `records` and `settings` table.
- Step 4 deletes a meal from the copy with plain SQL, not `EventLog.delete`: the log's announcer would tell the live screens about a change the live database did not make. Foreign keys are on in the copy (GRDB's default), so the cascades run there.
- Step 5's `VACUUM` is what removes dropped content. Apple's SQLite defaults `secure_delete` to FAST (2), which overwrites content inside a page but not whole pages put on the free list; the trace test fills the developer table with 500 rows so that it fails without the `VACUUM`.
- `ExportArchive` has internal test hooks: `catalogue` (a test adds a `developer` table), `beforeCopy` (given the step 1 connection) and `afterCopy` (between steps 1 and 2; a throw there is the forced failure).
- "A write during step 1 returns before step 1 ends" is tested with an SQLite progress handler installed on the step 1 connection through `beforeCopy` (test only, `import SQLite3`): on its first call it writes two events through the pool, from inside `VACUUM INTO`. A WAL writer never waits for a reader, so the write returns; the events are both in the copy or both absent.

## The row

- `ExportAction` (app, `@Observable`) holds `isBuilding` and `failed`; the row shows `ProgressView` and is disabled while building, and `Export failed` (identifier `ExportFailed`) after a throw until the next press.
- The share sheet is `UIActivityViewController` presented from the top view controller of the key window; `completionWithItemsHandler` runs on completion and on cancellation and calls `remove`. SwiftUI's `ShareLink` has no completion callback.
- In XCUITest the sheet is `app.otherElements["ActivityListView"]`. It opens at half height with no close button; a tap above it cancels.
- `MedataApp.init` calls `sweep()` at launch. Only the presets supply an `ExportSetting` so far; dosing and glucose add theirs to the `settings` closure there.

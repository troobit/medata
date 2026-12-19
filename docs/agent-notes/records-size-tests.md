# Records: size tests

How `specs/records/tasks.md` task 14 is built. Sources: `Packages/MedataKit/Tests/MedataKitTests/EventSeeder.swift` and `SizeTests.swift`; the logged intervals in `RecordsModel` and `GraphModel`.

## The database

- `EventSeeder.seed` writes 1,000,000 `cgm` readings with one recursive-CTE `INSERT` (oldest first, so `seq` grows with time), 20,000 events through `EventLog.insert` (meal, intake, insulin, activity in turn, 17 s after a spacing mark), then pads the month about a year back to 45,000 readings with copies 30 s after its first readings. Seeding takes under a second.
- It has the app's schema (`Schema.all`) and nothing else, and is kept at `$TMPDIR/MedataSizeTests/seeded/medata.sqlite` until the next run, so the same file can be copied to the phone with `devicectl`. A test-only table in it would make `Storage` on the phone see a schema change and erase it.
- No module yet keeps rows of its own for a record. The delete-all test adds a `dependent` table (one row per event, `ON DELETE CASCADE`, indexed) to its own copy after opening it; as modules add tables, the seeder should add their rows instead.
- The delete-all test copies the seeded folder (`copyItem` clones on APFS) so the other tests keep the full database.

## Timing

- The suite is `@MainActor @Suite(.serialized)`, and each test times one run of the operation as the app calls it: `timelineDays` and `Timeline.rows` for the first 50 rows, `count(.days(…))` for the whole span, `RecordDeletion.commit(.all)` to the commit, `graphData` with `GraphSeries.build` for the month.
- Measured on the Mac in a debug build (2026-12-19): first rows 12 ms with every stream on and 1 ms with only meals, count 27 ms, delete all 0.9 s, padded month 22 ms. The bounds are 500 ms, 150 ms, 2 s and 150 ms. Other suites still run in parallel with this one under `swift test`; the margins have absorbed that so far.
- The app logs the same operations for the phone checks: `records_first_rows`, `records_counted`, `records_deleted` (category `records`), `graph_loaded` (category `graph`), each with `ms=` and `count=`, and `export_built ms=` (category `export`). `LogField.ms(since:)` takes a `ContinuousClock.Instant`.

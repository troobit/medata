# Training: the outbox and the inbox

How `specs/training/tasks.md` task 14 is built, and what is not obvious from the code. Package sources: `Packages/MedataKit/Sources/Training/Outbox/`; wiring in `Medata/App/AppData.swift` and, for the scene phase and the switch, `MedataApp.swift` and `DeveloperPage`. Tests: `Tests/TrainingTests/OutboxTests.swift` and `InboxTests.swift`, `MedataUITests/OutboxTests.swift` for when each runs.

## Outbox

- `developer/outbox/` holds `manifest.json` and, with developer mode on, `medata.sqlite`. Both are written in `developer/tmp/` and put in place by `rename(2)`, the snapshot first. Between the two renames the manifest names the earlier snapshot's checksum, which a pull reads as the phone publishing.
- `Outbox` is an actor and `publishAll` has no suspension in it, so a withdrawal asked for by a deletion waits for a publish under way and then removes it.
- GRDB's backup gives the copy its source's write-ahead mode. `PRAGMA journal_mode = DELETE` on the copy makes it one file that opens read-only; without it a reader needs `-wal` and `-shm` files beside it.
- The bundles listed are the rows of the copy, not of the live database, so the manifest and the snapshot agree. Their checksums, and a note's screenshot's, are the stored ones; no large file is read for a publish.
- A publish ends early where its task is cancelled: between steps of 1,000 pages, and between the megabytes it hashes. `BackgroundWork` cancels it when the system's time runs out, and it then leaves neither file.
- `Task.immediate` starts the background publish, so `beginBackgroundTask` is called before the scene's change of phase has been handled.
- A failure is logged as `outbox.failed` in the category `training`, a cancellation with `code=Swift.CancellationError.1`.

## Inbox

- `Outbox.publish` makes `developer/inbox/`, with developer mode on; `Inbox` does not. A pull only writes into it.
- `process` runs at launch, before the launch's publish, and each time the scene becomes active.
- `.ready` is removed before its list: a list left alone deletes nothing.
- A list that cannot be read, or a bundle that cannot be deleted, leaves both files, is logged as `inbox.failed`, and is tried again the next time.
- The attempt's log entry keeps its `written`: the bundle was written.
- The manifest goes on listing a removed bundle until the next publish.

## For the pull

- `PullFolder` has the names: `inContainer` is the path `devicectl` takes, and `url(in:)` beside it the same folder on the phone. If `devicectl` cannot reach it, those two are what changes.
- `PullManifest(json:)` and `PulledBundles.encoded()` come from `PullFile`, as `Note(json:)` does.

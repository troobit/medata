# Training: the outbox and the inbox

A Mac can copy files from the app over the cable but can run nothing in it. So the phone *publishes*: `Outbox` leaves a snapshot of the database and a manifest of what may be copied, and `Inbox` reads the list a pull leaves of bundles that are safely on the Mac, and deletes them from the phone. Package sources: `Packages/MedataKit/Sources/Training/Outbox/`; wiring in `Medata/App/AppData.swift`, `MedataApp.swift` (the scene phase) and `DeveloperPage` (the switch). Tests: `OutboxTests` and `InboxTests` in the package, and `MedataUITests/OutboxTests` for when each runs. The rules are [training 15](../../specs/training/requirements.md#15-wired-pull-and-corpus) and the design's [`Training` module](../../specs/training/design.md#training-module-on-the-phone); the Mac's side is in [training-corpus.md](training-corpus.md).

## Outbox

- `developer/outbox/` holds `manifest.json` and, with developer mode on, `medata.sqlite`. Both are written in `developer/tmp/` and put in place by `rename(2)`, the snapshot first. Between the two renames the manifest names the earlier snapshot's checksum, and a pull that began before a publish has the earlier manifest: in both cases the checksum differs, and the pull reads both files once more.
- `Outbox` is an actor and `publishAll` has no suspension in it, so a withdrawal asked for by a deletion waits for a publish under way and then removes it.
- GRDB's backup gives the copy its source's write-ahead mode. `PRAGMA journal_mode = DELETE` on the copy makes it one file that opens read-only; without it a reader needs `-wal` and `-shm` files beside it.
- The manifest's `spoken` is what `SpokenRequestStore.whole()` gives at the publish, and is absent with developer mode off ([voice-kept-requests.md](voice-kept-requests.md)).
- The bundles listed are the rows of the copy, not of the live database, so the manifest and the snapshot agree. Their checksums, and a note's screenshot's, are the stored ones; no large file is read for a publish.
- A publish ends early where its task is cancelled: between steps of 1,000 pages, and between the megabytes it hashes. `BackgroundWork` cancels it when the system's time runs out, and it then leaves neither file.
- `Task.immediate` starts the background publish, so `beginBackgroundTask` is called before the scene's change of phase has been handled.
- `AttemptRecorder` calls `publish` after the bundle of each attempt it is told of, inside the same background work, through the closure `AppData` gives it. So a pull finds a new bundle with the app still open. `recover` publishes nothing: the launch's own publish runs after it, once for every recovered bundle.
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

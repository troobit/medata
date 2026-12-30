# Training: the corpus and `medata pull`

The *corpus* is a folder on the Mac, outside the repository, that holds what developer mode collected on the phone: capture bundles, log entries, weighed records, notes and kept spoken requests, with an SQLite index. `medata pull` fills it over the cable, and survives being stopped at any moment. Sources: `Tools/medata/Sources/MedataTools/Corpus/`; tests: `CorpusTests`, `PullTests`, `StoppedPullTests` and `DevicectlTests`. The rules are [training 15](../../specs/training/requirements.md#15-wired-pull-and-corpus) and the design's [Mac: corpus](../../specs/training/design.md#mac-corpus); the phone's side is in [training-outbox.md](training-outbox.md).

An *attempt* is one capture and what the estimator made of it, recorded as a meal or not. Its *bundle* is the file with its photos, depth and model outputs.

`Q` numbers are rows of the training [decision log](../../specs/training/decision_log.md).

## Corpus

- `Corpus(folder)` opens one and refuses any other folder; `Corpus.create(at:)` refuses a folder that holds anything. `corpus.index` is the GRDB queue on `index.sqlite`. `Corpus.bundle(_:)`, `note(_:)` and `screenshot(_:)` give a file's path in the corpus, and `corpus[path]` its URL.
- `Corpus.spoken(_:)` gives a kept spoken request's path. Opening a corpus makes `spoken/` and the `spoken` table where it has none. How they are pulled and reported is in [voice-kept-requests.md](voice-kept-requests.md).
- Identities in the index are uppercase text and dates are GRDB's text in UTC. `CaptureRow` and `NoteRow` read a row; a JSON column decodes with a plain `JSONDecoder` into the phone's own type (`EstimationLogEntry`, `WeighedRecord`, `[Correction]`, `RemoteRecord`).
- Every table joined to a capture has a foreign key to `captures` that cascades, so deleting the capture's row deletes them all. `Corpus.remove` deletes the files first, `remote/<attempt>/` with them. A new table joined to an attempt needs the same key, and its insert fails for an attempt with no capture row.
- A capture can have a row and no bundle: read `has_bundle`. `result`, `path`, `time` and the models are null where the phone's log had no entry (Q67).
- `recorded` is set when the snapshot has the attempt's event and is never cleared. `split` is set when there is first a weighed record and never changed.

## Pull

- `Pull` takes the phone as a `PhoneContainer`. `Devicectl` is the real one; it is the only code that runs `devicectl`, with the options of Xcode 27.3.
- A copied file stays in `staging/<manifest id>/` until the index that lists it is committed, and is put in place by a hard link. The snapshot is renamed into place last, inside the transaction. `Pull.pause` is called between every two changes; `StoppedPullTests` stops a pull at each of them.
- `staging/<manifest id>/manifest.json` is written once the snapshot has been read, and is what lets a later pull finish this one (Q68). There is one staging folder at a time.
- A file is taken as held where the index lists it and it is there. A bundle deleted by hand from `captures/` is copied again by the next `pull --bundles`, while the phone has it.
- The phone publishes after each bundle, so the snapshot can be replaced while a pull runs. Where its checksum differs, `Pull.run` copies the manifest and the snapshot once more. A copy that fails in another way is not tried again.
- A snapshot of a database that has not changed is the same file, byte for byte, so it is not copied again.
- An empty file passes `PRAGMA integrity_check`. The comparison of tables refuses it. That comparison is of the `CREATE TABLE` text of the six tables read, so any change to one of them needs `medata` built from the phone's commit, or the phone installed from the Mac's.
- A staged snapshot this build cannot read stops every later pull until a build that can read it has finished that pull, or its folder in `staging/` is removed.
- Each file's line has its size and the time of its copy and checksum together. The last line counts what this run copied, the snapshot included and the manifest not; a pull that ends in a `Refusal` prints none.
- `devicectl` gives the same failure for no manifest and for no phone, so its own words are printed before `developer mode is off on the phone; nothing copied`.
- `--remove-pulled` copies its list into `developer/inbox/`, which the app makes when it publishes with developer mode on. The copy has not been tried on a phone.
- `corpus remove` is not remembered: a later pull brings back what the phone still has of the attempt.
- A phone restored from a backup keeps its `database_id`, so the next pull removes the captures of meals recorded after that backup.
- A log entry of an attempt pulled before `Record` or `Discard` has `recorded` false. If it is recorded and its meal deleted before the next pull, no snapshot has had the meal, and the capture stays.

## Tests

- `Support/TestPhone.swift` records with the phone's own stores and publishes with its own `Outbox`. `TestPhone.frozen()` copies the folder as it is, for a test that needs the phone at several times.
- `TestAttempt`, `TestFoods` and `TrainingDatabase` are links to the files of `TrainingTests`. They compile in both packages, so a conformance of a `MedataKit` type in them names its modules (`extension Estimation.MethodName: Swift.ExpressibleByStringLiteral`).
- `PullCommand` is not run by a test, as it would call `devicectl`.

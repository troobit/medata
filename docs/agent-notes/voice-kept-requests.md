# Voice: what is kept of a request

With developer mode on, the phone keeps each spoken request that reaches Medata, with what became of it. `medata pull` copies them to the Mac, and `medata notes report` lists those that went wrong first. The rules are [voice 7](../../specs/voice/requirements.md#7-learning-from-daily-use) and the design's [What is kept of a request](../../specs/voice/design.md#what-is-kept-of-a-request). `Q` numbers are rows of the voice [decision log](../../specs/voice/decision_log.md).

- Phone: `Packages/MedataKit/Sources/Training/Spoken/SpokenRequestStore.swift`; the callers are in `Medata/App/Voice/VoiceServices.swift`.
- Mac: `Tools/medata/Sources/MedataTools/Corpus/Pull.swift`, `Derive/SpokenReport.swift`.
- Tests: `SpokenRequestStoreTests`, `OutboxTests` and `RecordDeletionTests` in the package, `MedataTests/VoiceServicesTests`, and `PullTests`, `StoppedPullTests` and `NotesReportTests` in `Tools/medata`.

## On the phone

- One request is one file, `developer/spoken/<id>.json`. No table holds it.
- `keep` writes only while developer mode is on. `markUndone`, `cleanUp` and `deleteAll` work with the switch off too, as files kept earlier may be there.
- `VoiceServices.record` keeps `failed` where the write throws. Where the database cannot be opened there is no folder to keep anything in, and nothing is kept.
- `undo` calls `markUndone` before the deletion. `RecordDeletion` runs `cleanUp` after it commits, which removes every request whose record is gone; marked, the request names no record and stays. A deletion that throws has the request put back (Q38).
- `cleanUp` asks the database only about the records the requests name. A request that names none (failed, abandoned, undone) goes only with `Delete collected data`.
- Dates are kept to the second, and a record's time in the database is to the millisecond.
- `received` holds Siri's values by name, or a dictated sentence under `text`. A sentence of several records is kept once for each, with the whole text. Dictation is kept through `VoiceServices.saved` and `left`. A tool that asked for a value keeps in `received` what first arrived, not the answer. A food no source has is kept as `abandoned`, and the figure then said as a request of its own (Q54).

## In a pull

- `PullManifest.spoken` is optional, so a manifest without it is read. It is listed before the database is copied, so the record of each request listed is in the snapshot.
- A request that is undone is written again under the same name. `Pull.held(of:)` therefore compares its checksum with the index's; a note or a bundle is only looked for.
- The `spoken` table's `entry` is the file as the phone wrote it. `SpokenRow.request()` decodes it.
- Step 7 of a pull removes each request of the same database whose record the snapshot no longer holds (Q39). `database_id` is compared because a new database numbers its readings from 1 again.
- `reading` is among the tables a snapshot is refused over where they differ.

## In the report

- `Changed` is worked out when the report is made, from `snapshot/medata.sqlite`: another value, kind, or a time a second or more away. Protein, fat, a name and other details are not compared.
- The groups come in the order Undone, Changed, Failed, Abandoned, Recorded, each oldest first.
- Each request is one line of JSON that decodes as an example of `Requests.json`. `say` is empty for one from Siri and `expect` for a dictated one (Q40). `time` is minutes from the moment of speaking where the record was stored, and the words as said where it was not: change those to minutes before using the example.

# Voice: what developer mode keeps of a request

With developer mode on, each spoken request that reaches Medata is kept as a file with what became of it: recorded, failed, abandoned at a question, or undone. `medata pull` copies the files to the Mac and `medata notes report` lists them, the undone and the changed first. Spec: [specs/voice](../../specs/voice/design.md#what-is-kept-of-a-request), criteria 7.2 and 7.3. Writing and undoing a record are in [voice-services.md](voice-services.md).

- Phone: `Packages/MedataKit/Sources/Training/Spoken/SpokenRequestStore.swift`, hooks in `Medata/App/Voice/VoiceServices.swift`, wiring in `Medata/App/TrainingServices.swift` and `AppData.swift`.
- Mac: `Tools/medata/Sources/MedataTools/Corpus/` (`Pull.swift`, `CorpusIndex.swift`, `Corpus.swift`) and `Derive/NotesReport.swift` (`SpokenReport`).
- Tests: `SpokenRequestStoreTests`, `OutboxTests`, `CollectedKindTests`, `RecordDeletionTests` (package), `MedataTests/VoiceServicesTests`, and `PullTests`, `NotesReportTests` (tool).

`Q` numbers are rows of the voice [decision log](../../specs/voice/decision_log.md).

## The file

- `developer/spoken/<id>.json` is one `SpokenRequestRecord`, a `PullFile`: sorted keys, dates in ISO 8601 to the second. A nil member is left out.
- `received` is Siri's values as they arrived, or the dictated sentence under the key `text` (Q47).
- `matched` is the food, the source's name and kind, the grams and whether the amount was said, as plain values: `Training` does not depend on the lookup (Q46).
- `recorded` is the stored row's value, kind and time when the request was written. `record` is a `RecordRef`, encoded as Swift encodes an enum: `{"event":{"_0":"<uuid>"}}` or `{"reading":{"_0":7}}`.
- `missing` names the value an abandoned request was asked for, as `Requests.json` names it: `units`, `kind`, `value`, `grams`, `time`, and `food` for a choice of foods or quick adds or a food's amount.

## The store

- `keep` reads the switch each time through the closure it is given and writes nothing while it is off. The app gives `DeveloperMode.reader`, which reads the same `UserDefaults` key off the main actor (Q50).
- A write that fails logs `voice.keep_failed` and throws nothing; a clean-up that fails logs `voice.cleanup_failed`. Both are in the category `voice`.
- `markUndone` and `putBack` write with the switch on or off: they change a request already kept.
- `cleanUp` removes each request whose `record` is not in `event` or `reading`, and each file that does not decode as a request. One with no record (failed, abandoned, undone) stays. It runs in `AppData.init` beside the notes', and after every deletion in the closure `RecordDeletion` takes as `dropOutboxSnapshot`, with the switch on or off.
- `delete(meal:)` does nothing: a spoken record is never a meal, and `cleanUp` covers every record.
- `summary()` counts every file in the folder; `whole()` lists only those that decode.

## What VoiceServices keeps

- `record` makes the request as `failed` and a `defer` keeps it, so a write that throws keeps it so; after the write it holds the stored values, the line, the record and `recorded`. With no database (`VoiceFailure.noData`) there is no store and nothing is kept.
- `noted` keeps a record the entry sheet saved from dictation, as `recorded` with the route `dictation`: the whole sentence under `text`, the stored value, kind and time, and no `matched` (Q59). A sentence of several records gives one kept request for each, all with that sentence. A dictated sentence that is never saved keeps nothing.
- `abandoned(_:heard:at:)` keeps the request with the name of the value asked for. The tools' loop calls it where a question throws ([voice-tools.md](voice-tools.md)).
- `undo` marks the request before it deletes the record. The deletion's clean-up runs in the background once the deletion commits and would otherwise remove the request with its record. Where the deletion throws, `putBack` restores the request (Q45).
- A record deleted in Records loses its request at that deletion's clean-up.
- `Heard.Route` is `SpokenRequestRecord.Route`.

## The pull

- `PullManifest.spoken` is optional: nil with developer mode off and in a manifest that lists none (Q48).
- A kept request's file changes when it is undone, so `Pull.held(of:)` takes one as held only where the index row has the checksum the manifest lists. A changed one is copied again and its row replaced.
- The files go to `spoken/` and the rows to the `spoken` table: `id`, `pull`, `at`, `route`, `request`, `outcome`, `sha256`. The rest is read from the file. The table is joined to no capture.
- `Corpus.init` makes the folder and the table where the corpus has none, so a corpus made earlier takes kept requests (Q49).
- The pull's report has a `spoken_added` column; the `pulls` table does not (Q52).
- A request already on the Mac stays when its record is deleted on the phone (Q51).

## The report

- `SpokenReport.blocks(of:)` gives the first section of `medata notes report`: `# Spoken requests`, then `## Undone or changed`, `## Failed or abandoned` and `## Recorded`, each only where it has entries, in order of time. With none it says `None.`.
- An entry is a heading (`### 2027-01-15T08:02:00Z, dose by siri: changed`), a fenced line of JSON, then `Matched:`, `Recorded:`, `Said:` and `Now:` lines, or `Nothing was recorded.`.
- The JSON decodes as `RequestCatalogue.Example`: `say` is the dictated text and empty for Siri, `expect` the values received, `asks` the value abandoned at. A time and a food are there as the words received, where an example of `Requests.json` gives an instant and an amount, so those are rewritten by hand when the line is pasted.
- `changed` is worked out here: the record is read from `snapshot/medata.sqlite` by its identity, and differs where its value or kind differs or its time is a second or more away (Q46). A record the snapshot has not got gives `Now: not in the snapshot` and is not `changed`.
- The `reading` table is read with a plain query. `Snapshot` does not compare its definition, as it does the six tables a pull reads.

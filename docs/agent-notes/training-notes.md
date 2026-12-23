# Training: notes and what developer mode collects

How `specs/training/tasks.md` task 13 is built, and what is not obvious from the code. Package sources: `Packages/MedataKit/Sources/Training/Notes/`, `CollectedKind.swift` and the conformances at the end of `BundleStore`, `EstimationLogStore` and `WeighedStore`. App: `Medata/App/TrainingServices.swift`, `Medata/Pages/Settings/Developer/TrainingRows.swift`. Tests: `Tests/TrainingTests/NoteStoreTests.swift` and `CollectedKindTests.swift`, `MedataUITests/SettingsTests` and `EstimationLogTests`.

## Notes

- Nothing saves a note yet: the note sheet (task 15) calls `NoteStore.save(_:screenshot:)`. The caller gives no screenshot member; the store sets it from the image's bytes.
- `Note.Link` has two initialisers, one for an attempt and one for a refusal without one, so exactly one of `attempt` and `refusalReason` is set. The refusal's takes the flow's `Refusal`, so a failed photo fits too.
- `createdAt` is ISO 8601 with whole seconds. `Note(json:)`, from `PullFile`, is the reader; a plain `JSONDecoder` fails on the date.
- `save` writes with `.atomic`, which is a rename. A throw removes the screenshot, so the same note can be saved again.
- `cleanUp` runs in `MedataApp.init`, on the main thread, before a save can put a screenshot in place without its JSON. It removes every file that is no note's, and each note whose attempt has neither an event nor a log row (Q63).

## The four stores

- `TrainingServices` holds the four stores, in the environment for training's pages. `stores` is the order they are registered with `DeveloperMode`, counted and deleted in; log entries come before bundles for the reason the design gives.
- `delete(meal:)` does nothing in the log's and the weighed records' stores: the event's cascade took the row before `RecordDeletion` calls it. The bundle's file and the notes are what is left to remove.
- `delete(meal:)` of the notes reads every note for each meal deleted.
- `BundleStore` is an actor and its part of `CollectedKindStore` is `nonisolated`, because the protocol's calls are synchronous.
- `summary()` counts rows and sums `octet_length`, which SQLite answers without reading the text. It gives 0 and 0 where the rows cannot be read.
- `NoteStore.cleanUp` logs `note.cleanup_failed` in the category `training`.

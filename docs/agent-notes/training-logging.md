# Training: the logged quantities

How `specs/training/tasks.md` task 29 is built. These lines are what the checks on the phone at the end of the training design's Testing Strategy read. Tests: `Tests/TrainingTests/TrainingLogTests.swift`; the launch line in `PlatformTests/LogTests` and `EstimationTests/CoreMLModelTests`; `note.screenshot_failed` in `MedataTests/NoteTests`.

Read them with `log stream --predicate 'subsystem == "rtob.MeData" && category == "training"'`, or in Console. All are at `info`, but for the failures.

| Line | Written by | Fields |
| --- | --- | --- |
| `bundle.started` | `AttemptRecorder`, as it asks for the bundle | `id` attempt; `ms` since the recorder was told of the attempt |
| `bundle.written` | `BundleStore.write`, once the file is in `bundles/` with its row | `id` attempt; `bytes` of the file; `ms` of the whole write, its checksum and database write included; `peak_memory_bytes` |
| `outbox.published` | `Outbox.publish`, once the manifest is in place | `bytes` of the snapshot, 0 with developer mode off; `ms` |
| `inbox.processed` | `Inbox.process`, each time | `count` and `bytes` of the bundles removed |
| `note.dictation_access` | `SpeechTranscription`, one line for each answer | `microphone` or `speech`, `true` where access is given |
| `note.dictation_locale` | `SpeechTranscription` | `code` the locale's identifier |
| `note.dictation_asset` | `SpeechTranscription`, before the language is asked for, and again once it has been downloaded | `code` `unsupported`, `supported`, `downloading` or `installed` |
| `note.screenshot_failed` | `NoteModel`, as the note is saved | none |

The launch line is in the category `app` ([platform-services.md](platform-services.md)).

## Not obvious

- The recorder is told in `CaptureModel.finished`, in the same turn of the main actor that makes the review or the refusal the flow's state. SwiftUI draws after that turn, and the review is pushed with an animation, so `bundle.started`'s `ms` runs from before the result is drawn. No line marks the drawing, so a small `ms` does not show that the write came after it (Q71).
- `ms` in `bundle.started` holds the wait for the detached task, for `DeveloperMode` on the main actor and for the log entry's database write. A write waiting for an earlier one to end is not in it.
- `peak_memory_bytes` is the app's whole footprint (`phys_footprint`, what iOS limits), not what the write added. It is read every 10 ms, so a shorter peak can be missed. `estimate.memory` is the other way round: the memory still left to the app.
- `ledger_phys_footprint_peak` is the most since the app was started, which an estimate sets, so it says nothing of a write.
- `supported` with no second `note.dictation_asset` line is a download that failed.
- Access refused before the sheet was opened is read from the system and asked for no more, so it leaves no line.
- `SpeechTranscription` needs a microphone and the system's questions answered, so no test runs its lines.
- A test's `TrainingDatabase` has every line in `lines`, and those at `error` in `errors` too.

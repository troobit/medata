# Training: the logged quantities

How `specs/training/tasks.md` task 29 is built. These lines are what the checks on the phone at the end of the training design's Testing Strategy read. Tests: `Tests/TrainingTests/TrainingLogTests.swift`; the launch line in `PlatformTests/LogTests` and `EstimationTests/CoreMLModelTests`; `note.screenshot_failed` in `MedataTests/NoteTests`, and `result.shown` in `MedataTests/CaptureModelTests`, which calls `resultShown` itself: no test sees that the pages call it.

Read them from a simulator with `xcrun simctl spawn booted log stream --level info --predicate 'subsystem == "rtob.MeData" && category == "training"'`, and from the phone in Console with Action > Include Info Messages on. All are at `info`, but for the failures.

| Line | Written by | Fields |
| --- | --- | --- |
| `result.shown` | `CaptureModel.resultShown`, as the review or the refusal's overlay appears | `id` attempt |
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

- The recorder is told in `CaptureModel.finished`, in the same turn of the main actor that makes the review or the refusal the flow's state. SwiftUI draws after that turn, and the review is pushed with an animation, so `bundle.started`'s `ms` runs from before the result is drawn, and a small one does not show that the write came after it (Q71).
- For 11.5, read `result.shown` and `bundle.started` of one `id` together, by the times the log gives them. `bundle.started` first: the write began before the result had appeared. `result.shown` first: it began after, by the difference. SwiftUI calls `onAppear` as the page comes into the hierarchy, before its first frame is on the screen and, for the review, before the push has ended, so a difference shorter than the push animation is a write that began while the review slid in. `bundle.written` has when it ended.
- `result.shown` is not logged with developer mode off, nor for a refusal made before the estimator ran, which has no attempt: both have no `logEntry`. The review presents sheets and pushes no page, so it appears once for an attempt.
- `ms` in `bundle.started` holds the wait for the detached task, for `DeveloperMode` on the main actor and for the log entry's database write. A write waiting for an earlier one to end is not in it.
- `peak_memory_bytes` is the app's whole footprint (`phys_footprint`, what iOS limits), not what the write added. It is read every 10 ms, so a shorter peak can be missed. `estimate.memory` is the other way round: the memory still left to the app.
- `ledger_phys_footprint_peak` is the most since the app was started, which an estimate sets, so it says nothing of a write.
- `supported` with no second `note.dictation_asset` line is a download that failed.
- Access refused before the sheet was opened is read from the system and asked for no more, so it leaves no line.
- `SpeechTranscription` needs a microphone and the system's questions answered, so no test runs its lines: they are a check on the phone.
- A test's `TrainingDatabase` has every line in `lines`, and those at `error` in `errors` too.

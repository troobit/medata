# Training: the logged quantities

Training writes these log lines so that a check on a phone can be read from Console: how long a bundle took to write and whether the result was on screen first, how large a publish was, how dictation got its language. The checks are at the end of the training design's [Testing Strategy](../../specs/training/design.md#testing-strategy). Tests: `TrainingLogTests` in the package; the launch line in `PlatformTests/LogTests` and `EstimationTests/CoreMLModelTests`; `note.screenshot_failed` in `MedataTests/NoteTests`, and `result.shown` in `MedataTests/CaptureModelTests`, which calls `resultShown` itself: no test sees that the pages call it.

Numbers such as 11.5 are criteria of the [training requirements](../../specs/training/requirements.md), and `Q` numbers rows of the [decision log](../../specs/training/decision_log.md).

## Not obvious

- The recorder is told in `CaptureModel.finished`, in the same turn of the main actor that makes the review or the refusal the flow's state. SwiftUI draws after that turn, and the review is pushed with an animation, so `bundle.started`'s `ms` runs from before the result is drawn, and a small one does not show that the write came after it (Q71).
- For 11.5, read `result.shown` and `bundle.started` of one `id` together, by the times the log gives them. `bundle.started` first: the write began before the result had appeared. `result.shown` first: it began after, by the difference. SwiftUI calls `onAppear` as the page comes into the hierarchy, before its first frame is on the screen and, for the review, before the push has ended, so a difference shorter than the push animation is a write that began while the review slid in. `bundle.written` has when it ended.
- `result.shown` is not logged with developer mode off, nor for a refusal made before the estimator ran, which has no attempt: both have no `logEntry`. The review presents sheets and pushes no page, so it appears once for an attempt.
- `ms` in `bundle.started` holds the wait for the detached task, for `DeveloperMode` on the main actor and for the log entry's database write. A write waiting for an earlier one to end is not in it.
- `peak_memory_bytes` is the app's whole footprint (`phys_footprint`, what iOS limits), not what the write added. It is read every 10 ms, so a shorter peak can be missed. `estimate.memory` is the other way round: the memory still left to the app.
- `input.kept`'s `ms` is time the estimate waits: the write is awaited before the first model. `bytes` is the file's size.
- `attempt.interrupted` has the kind the log entry has, as `code=interrupted.volume.prepare`. `bundle.recovered` follows `bundle.written` for a bundle made from a kept input, at a launch only; where the log row was `failed` there is no `attempt.interrupted` before it.
- `ledger_phys_footprint_peak` is the most since the app was started, which an estimate sets, so it says nothing of a write.
- `supported` with no second `note.dictation_asset` line is a download that failed.
- Access refused before the sheet was opened is read from the system and asked for no more, so it leaves no line.
- `SpeechTranscription` needs a microphone and the system's questions answered, so no test runs its lines: they are a check on the phone.
- A test's `TrainingDatabase` has every line in `lines`, and those at `error` in `errors` too.

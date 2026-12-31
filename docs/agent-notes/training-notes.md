# Training: notes and what developer mode collects

With developer mode on, a small button floats over every page and opens a sheet for a *note*: typed or dictated text, with a screenshot and a link to the capture it is about. This note covers the button's window, the sheet and dictation, how notes are stored, and the stores of what developer mode collects (notes, log entries, bundles, weighed records, spoken requests), which the Developer page counts and deletes. The rules are [training 9](../../specs/training/requirements.md#9-developer-settings) and [10](../../specs/training/requirements.md#10-notes), and the design's [App target](../../specs/training/design.md#app-target).

- Package sources: `Packages/MedataKit/Sources/Training/Notes/`, `CollectedKind.swift` and the conformances at the end of `BundleStore`, `EstimationLogStore` and `WeighedStore`.
- App: `Medata/Pages/Note/`, `Medata/Shared/Dictation/`, `Medata/Pages/Capture/CaptureNote.swift`, `Medata/App/TrainingServices.swift`, `Medata/Pages/Settings/Developer/TrainingRows.swift`.
- Tests: `NoteStoreTests` and `CollectedKindTests` in the package, `MedataTests/NoteTests` and `DictationTests`, and `NoteTests`, `SettingsTests` and `EstimationLogTests` in `MedataUITests`.

`Q` numbers are rows of the training [decision log](../../specs/training/decision_log.md).

## Notes

- The caller of `NoteStore.save(_:screenshot:)` gives no screenshot member; the store sets it from the image's bytes.
- `Note.Link` has two initialisers, one for an attempt and one for a refusal without one, so exactly one of `attempt` and `refusalReason` is set. The refusal's takes the flow's `Refusal`, so a failed photo fits too.
- `createdAt` is ISO 8601 with whole seconds. `Note(json:)`, from `PullFile`, is the reader; a plain `JSONDecoder` fails on the date.
- `save` writes with `.atomic`, which is a rename. A throw removes the screenshot, so the same note can be saved again.
- `cleanUp` runs in `AppData.init`, on the main thread, before a save can put a screenshot in place without its JSON. It removes every file that is no note's, and each note whose attempt has neither an event nor a log row (Q63).

## The button's window

- `NoteAffordance`, a modifier on `RootTabs`, makes `NoteWindow` and shows its window while `DeveloperMode.isOn`. It has to come before the `.environment` lines in `MedataApp`, since it reads the router, developer mode and `TrainingServices`.
- The window's root controller is plain UIKit. `hitTest` returns nothing for the window and that controller's view, so touches reach the app; a SwiftUI root would answer for its whole area.
- The button is a plain subview placed by frame in `viewDidLayoutSubviews`, no constraints. Its place is a fraction (0...1 each way) of the safe area, with a small gap at each side, less the button's size, so it holds on rotation and stays inside the safe area; it starts at the left edge, a third down. A `UIPanGestureRecognizer` on the button moves it from where it was gripped (start origin plus translation, clamped), so there is no jump; once a pan begins UIKit cancels the button's touch, so a drag never taps. The place lives in the controller: kept while the app runs, not stored, and back at the start when developer mode is turned off and on.
- `canBecomeKey` is true only while the sheet is presented. `raise` makes the window key then, and the close gives that back to the window beneath, whose field gets its number pad again. `scene.keyWindow` at the tap is therefore always the app's window.
- While the sheet is open the window beneath has `accessibilityElementsHidden`: a presented sheet is modal to VoiceOver only in its own window. UI tests find nothing of the page beneath until the sheet has closed.
- A UI test that uses the Developer mode switch launches without `-developerMode YES`: a launch argument stands over what the switch stores, so the mode stays on.
- The sheet's close is its `onDisappear`, which comes for `Close`, a save and a swipe alike. The presentation delegate hears only of the swipe.

## Which screen a note is of

- `NoteScreens` keeps the pages that have appeared and not gone. A page under a sheet stays in it, and a page pushed over another takes its place, so the last is the one showing. A preference set in a sheet does not reach the view that presented it (Q66).
- Every page needs its own `.noteScreen("<path>")`. One without it reports the page beneath.
- The entry sheet's is on `EntryPage`, for every mode and for the editor Records presents. `PresetEditor` has its own.
- `CaptureModel.noteContext` reads `logEntry` to know whether the estimator ran. The shutter tap clears it, so a photo that could not be made is not taken for the attempt before it.

## The screenshot

- `drawHierarchy` draws the app's window alone: no keyboard, no system alert, and not the affordance.
- The camera's `RealityView` is not in that picture, and the page's ground is opaque black, so the camera's image cannot simply go beneath: the two are combined by the lighter of each pixel (`.lighten`). A dark glass capsule over a bright scene is lost to the scene; its text is not.
- `cameraImage()` gives nothing once the page shows photos. A refusal or the estimating state before any photo has arrived shows the live camera blurred and dimmed; the note's picture has it sharp.
- On the simulator the picture is an ordinary `Image` in the hierarchy, so `cameraImage()` is not used there.
- `drawHierarchy` returns false where the picture lacks something. With a camera on screen that is expected; without one the note is saved with no screenshot and `note.screenshot_failed` is logged, category `training`.

## Dictation

- `Dictation`, `SpeechTranscription` and `DictationControl` are in `Medata/Shared/Dictation/`: the note sheet and the entry sheet both hear through them ([voice design](../../specs/voice/design.md#dictation-on-the-entry-sheet)).
- `Dictation` is the control's state over a `Transcriber`; `SpeechTranscription` is the system's. The simulator supports no locale, so there the control ends at `No supported speech language`; the tests use a fake.
- `Dictation.start(pause:heard:)` with a pause ends listening that long after the last piece heard, as `finish` does, and never before a first piece; each piece starts the pause again. The note sheet gives none and listens until `Stop` or `Save`. The pause sleeps on the `Clock` given to `Dictation.init`, which `DictationTests` replaces with `MovedClock`, a clock that stands still until the test moves it (`MedataTests/DictationFixture.swift`, with `SaidTranscriber`, which hears what the test says).
- A pause still running when a transcription ends is cancelled with it, so it cannot end the next one.
- `installAudioTap(onBus:…)` gives `AVReadOnlyAudioPCMBuffer`, which is `Sendable`. `AnalyzerInputConverter` takes an `AVAudioBuffer`, so each is copied into an `AVAudioPCMBuffer`; it makes the analyser's format itself.
- `SpeechTranscriber`'s `.transcription` preset gives settled text only, a phrase at a time, so words appear a little after they are said and never change once in the field.
- `stop` closes the microphone and nothing else. `transcribe` then finishes the analysis and returns once the last words are in the field, which is what `Save` waits for. Closing the sheet cancels the task, and the words not yet settled are dropped.
- If the conversion of the audio fails, the analyser is finished at once: its results would otherwise never end.
- `SFSpeechRecognizer.requestAuthorization` answers on a queue of its own, so its closure is `@Sendable`.
- Denied access is read as the sheet opens, without asking. A failure of any other kind, as with a call in progress, logs `note.dictation_failed` and leaves the control as it was.

## The stores

- `TrainingServices` holds the five stores, in the environment for training's pages. `stores` is the order they are registered with `DeveloperMode`, counted and deleted in; log entries come before bundles for the reason the design gives.
- `delete(meal:)` does nothing in the log's and the weighed records' stores: the event's cascade took the row before `RecordDeletion` calls it. The bundle's file and the notes are what is left to remove.
- `delete(meal:)` of the notes reads every note for each meal deleted.
- `BundleStore` is an actor and its part of `CollectedKindStore` is `nonisolated`, because the protocol's calls are synchronous.
- `summary()` counts rows and sums `octet_length`, which SQLite answers without reading the text. It gives 0 and 0 where the rows cannot be read.
- The spoken requests' store is in [voice-kept-requests.md](voice-kept-requests.md). Its row on the Developer page reads `Spoken requests`, with the identifier `Collected.spokenRequests`.
- `NoteStore.cleanUp` logs `note.cleanup_failed` in the category `training`.

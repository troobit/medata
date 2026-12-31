# Voice: what Siri runs

Siri and the Shortcuts app record through ten *tools*, App Intents marked `@AppIntent(.tool)`. Seven record, undo or save a quick add; three open a page ([platform-launchers.md](platform-launchers.md)). The rules are the [voice design's](../../specs/voice/design.md#what-the-tools-are); `Q` numbers are rows of its [decision log](../../specs/voice/decision_log.md). What a request means and how it is stored is in [voice-requests.md](voice-requests.md), and what the user sees in [VOICE.md](../VOICE.md).

- Tools: `Medata/App/Voice/RecordingTools.swift`. Card: `Medata/App/Voice/CardIntents.swift` and `Medata/Shared/Components/RecordCard.swift`.
- Tests: `RecordingToolTests`, `CardIntentTests` and `SiriScriptTests` in `MedataTests`; `ToolTests` in `MedataUITests`.

Siri itself has not run these tools: that needs a phone, as `SiriEvaluations` does. [VOICE_CHECKS.md](../VOICE_CHECKS.md) has what to try there, and what to change for each thing that does not work.

## The tools

- `RecordingTool` holds the loop all recording tools share. `perform` gives the values and the dependency to the static `run`, which resolves and records once and returns a `ToolOutcome`; `answer` asks for what is missing and runs again. Tests call `run`, as a `@Dependency` can be read only while the system runs the intent.
- The protocol is `nonisolated` with `@MainActor` members. With the app's default isolation its conformances would belong to the main actor, which `AppIntent` refuses.
- Titles, descriptions, ranges and synonyms are written out in Swift, as the build extracts them; `RecordingToolTests` reads `Metadata.appintents/extract.actionsdata` from the app and compares them with `Requests.json`. Questions are not extracted, so `IntentDialog.asking(_:of:)` reads them from the file, and ends the app where the file has none (Q53). The test makes every tool once for that reason.
- None of the design's fallbacks is in use. An optional `AppEnum`, an optional `String` and a `Double` all build as values of a tool, and the tool trait builds in `Launchers` for both the app and the widgets.
- Every question goes through `requestValue` or `requestChoice`, and a food no source has hands over with `.result(opensIntent:)`. Whether Siri puts them to the user is among the phone checks.
- A required value (`units`, `grams`, `value`, `food`, the activity's `kind`) is asked for by the system before `perform`. The dose's `kind` is optional so that the switch can give it (1.5).
- `RecordFoodIntent` has no value for grams or a weight, so Siri cannot put in one of its own (Q13).
- An `IntentChoiceOption` comes back as the option itself, so the choice is found by its title (`ToolChoice`).

## The card

- `RecordCardIntent` holds `RecordRef.text`: a UUID for an event, a number for a reading. The system runs it again after a button, so the card always shows what is stored, and `Removed` once the record is gone.
- `Adjust` sets `EntryPrefill.edit` and opens `Destination.records`. `RecordsPage` takes it once nothing is presented. `RootTabs` drops it where a later destination replaces a pending one.
- `CardIntentTests` renders the card with `ImageRenderer` and reads its words by Vision: a rendered view gives no accessibility labels.

## Running an intent in a test

`IntentDefinitions(bundleIdentifier: "rtob.MeData").intents["AddInsulinDoseIntent"].makeIntent(units: 4, kind: …).run()`, of Apple's `AppIntentsTesting`, runs it in the app on the simulator as the system would, in the background too. An enum value is made with `definitions.enums["InsulinKindSpoken"].makeCase("bolus")`. An intent that is not discoverable runs as well. A missing value would be asked for with nobody to answer, so `ToolTests` gives them all.

## The script

- `ScriptCase.all(from:)` makes a line from each example of `Requests.json`. The tool's type name is the request's title with `Intent` after it. `SiriScriptTests` says the lines in order to the tools of an empty app and checks each expected response.
- The order matters: `save that as a quick add` expects to be asked for a name, as the last intake before it was stated in grams.
- `MedataUITests/SiriScript.swift` is inside `#if canImport(SiriEvaluations)`, a framework only the phone's platform has. In the simulator it is empty, and `make test` does not compile it. To check that it builds:

  ```sh
  xcodebuild -project Medata.xcodeproj -scheme Medata -derivedDataPath .build/DerivedData \
    -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build-for-testing
  ```

- The UI test bundle links the `Voice` product for `ScriptCase`, and nothing else of the package.
- The switch `Bolus when no kind is said` has to be off in Medata Trial, as it is at first; with it on `add 4 units` is recorded.
- UI tests on a phone need `Enable UI Automation` in its Developer settings.

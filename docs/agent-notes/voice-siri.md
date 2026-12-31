# Voice: Siri's tools, the card and the script

`Medata/App/Voice/RecordingTools.swift` holds the seven tools that record, undo and save a quick add, and `CardIntents.swift` the card Siri shows of a record and its buttons. Each is an App Intent with the tool trait: Siri offers it by what it does, and it is an action in the Shortcuts app. A tool holds values and nothing else; `VoiceResolver` says what is missing and `VoiceServices` writes ([voice-requests.md](voice-requests.md), [voice-services.md](voice-services.md)). The three launchers are tools too, in `Launchers` ([platform-launchers.md](platform-launchers.md)). Spec: [voice design, What the tools are](../../specs/voice/design.md#what-the-tools-are).

Numbers such as 1.2 below are criteria of the voice spec, and `Q` numbers rows of its [decision log](../../specs/voice/decision_log.md).

## The tools

| Tool | Values | Request |
| --- | --- | --- |
| `AddInsulinDoseIntent` | `units: Int` 1 to 60, `kind: InsulinKindSpoken?`, `time: String?` | `dose` |
| `RecordFoodIntent` | `food: String`, `place: String?`, `time: String?` | `food` |
| `AddCarbohydrateIntent` | `grams: Int` 1 to 999, `name: String?`, `time: String?` | `carbohydrate` |
| `RecordGlucoseIntent` | `value: Double` 1.0 to 30.0, `time: String?` | `glucose` |
| `RecordActivityIntent` | `kind: ActivityKindSpoken`, `minutes: Int?` 1 to 999, `time: String?` | `activity` |
| `UndoLastRecordIntent` | none | `undo` |
| `SaveQuickAddIntent` | `name: String?` | `save quick add` |

- Every one is `supportedModes = .background`: it runs with the app closed and opens nothing (1.1).
- The value types are the design's own. An optional `AppEnum`, an optional `String` and a `Double` all build on a tool and appear in `extract.actionsdata`, so none of the design's fallbacks for them is in use. Whether Siri fills each as described is a phone check.
- `RecordFoodIntent` has no value for a carbohydrate figure or a weight, so only the lookup can supply one (Q13). The amount travels inside `food`.
- `InsulinKindSpoken` and `ActivityKindSpoken` are `nonisolated` `AppEnum`s whose raw values are the kinds' own, with the synonyms and mishearings of `Requests.json`.

## Held to the description

- `Requests.json` gives each of the seven requests a `title` and `description`, and each value a `title` and `description`. A request that only opens a page has neither: a launcher's description names the app, which the file may not (Q71).
- The system reads a tool's title, descriptions, ranges and synonyms at build time, so they are written again in Swift. `MedataTests/RecordingToolTests` reads the app's `Metadata.appintents/extract.actionsdata` and compares every one with the file. In that file a range is a parameter's `typeSpecificMetadata`, a flat list of keys and values (`LNValueTypeMetadataKeyNumberLowerBound`, `…UpperBound`), `supportedModes` is 1 for background and 2 for foreground, and a tool has `com.apple.link.systemProtocol.ToolIntent` among its `systemProtocols`.
- A question is not in the metadata. The tools read each from the file at run time through `Ask.dialog(request, value)`, so none is worded twice (Q72).

## How a tool runs

- `RecordingTool` is the protocol of the five that record: `request`, the values as a `SpokenRequest`, and `answer(_:)`, which asks for the one value missing and puts the answer among the tool's values.
- `run(_:choosing:through:)` is static and is what the tests call: resolve, and where the request is complete, `VoiceServices.record`. It returns a `ToolOutcome`: `recorded` with the line, which `perform` returns as the dialog with the record's card, `needs` with the one value missing, or `failed` with what is said. A write that throws, or a database that cannot be opened, is `Nothing was recorded.` and no line. A food of 0 g whose source gives no protein or fat is its line and `Nothing was recorded.` (Q27): it is the one `EntryError.outOfRange` a resolved food can throw, and only that error gives the line.
- `recorded(through:)` is the loop `perform` runs: `run`, ask for what is missing, `run` again. A question the user abandons throws out of `perform`, and `VoiceServices.abandoned` keeps the request. It keeps it too where the loop ends at a value the tool has no question for: a food no source has, which is kept as abandoned at `grams` with the words of the food, before the carbohydrate tool takes over.
- Questions: the kind, the time, and a value out of range by `$value.requestValue`; which food and which quick add by `requestChoice`, each option titled as the sheet titles it (`FoodRows.title`, or `<name>, <carbohydrate> g`) under `Which one?`; a food's amount by `$food.requestValue("How much <food>? …")`.
- An answer to the amount question is read by `RecordFoodIntent.amountAlone`, which parses `<answer> of <food>`: where that gives the matched food and an amount, the amount is given to the resolver as `choosing: .amount` with the food's name as the phrase; anything else is a food said afresh (Q75).
- A food no source has: `RecordFoodIntent` returns `.result(opensIntent: AddCarbohydrateIntent, dialog: "No source has <food>.")` with the food as the name. That tool lacks its grams, so the system asks for them (2.4). `amountAlone` compares the food with the name read by `FoodPhrase` as well, since the parser spaces commas and hyphens and turns number words into digits (`Rice, white, boiled`). A stated figure outside its range that reaches the food tool has no food: the dialog is `Nothing was recorded.` and the carbohydrate tool is opened with no name.
- A dose that leaves a `ScheduleQuestion` asks it with `requestChoice` (`Yes`, `No`) under the record's line and the question; `Yes` goes to `VoiceServices.confirm`. No answer changes nothing (dosing 11.10).
- `UndoLastRecordIntent.run` gives `Removed: <line>`, `Nothing to undo.`, or `Nothing was removed.` where the deletion throws.
- `SaveQuickAddIntent` and the card's `Save as quick-add` both go through `QuickAddSaving.run(from:name:through:)`: `Saved: <name>, <carbohydrate> g carbohydrate`; `needsName` where the record has no name or the one given is empty or over 40 characters, which asks `What should it be called?` again; `There is no meal or intake to save.`; `Nothing was saved.` for figures a quick add may not have (Q73).

## The card

- A recording tool's result is `.result(dialog:snippetIntent:)` with a `RecordCardIntent`, a `SnippetIntent`: the system runs it to get the view, and again after one of the view's buttons. A tool that recorded nothing returns `EmptySnippetIntent()`, which shows no card and keeps one result type for `perform`.
- `RecordCardIntent` holds the record as text (`RecordRef.text`: `event:<identity>` or `reading:<seq>`) and the line said as the record was written. Its view is `RecordCard` (`Medata/Shared/Components/RecordCard.swift`) over a `RecordCard.Content`, which `Content(of:said:through:)` makes by reading the record: the line given, or else the stored row's own (`VoiceServices.line(of:)`), and the actions. A record no longer stored is `Content.removed`: the card says `Removed` and has no buttons (Q76).
- The card is the line in the row font over one row of bordered buttons: `Undo` (destructive), `Adjust`, and on an intake whose figures a quick add may have, `Save as quick-add`. It is drawn outside the app and reads no environment.
- `UndoRecordIntent.run` is `VoiceServices.undo` of that record, not of the last one written; `perform` then calls `RecordCardIntent.reload()`.
- `AdjustRecordIntent` is `.foreground`. Its `run` is `VoiceServices.adjust`, which is `EntryPrefill.openEditor(of:through:)`: it sets `EntryPrefill.edit` and selects the Records tab. `RecordsPage` takes `edit` as it appears, when it changes, and when the router's surfaces become empty, reads the record and presents its editor through its own `.pageSheet`. A record no longer stored opens nothing. While another surface is presented the hand-over waits for it to close (Q77).
- `SaveRecordAsQuickAddIntent.run` saves under the record's name, and `perform` asks `What should it be called?` on `needsName`.
- The four are `isDiscoverable = false` and carry no tool trait, so they are in no list of actions.
- A Debug build given `MEDATA_ADJUST_RECORD=event:<identity>` (or `reading:<seq>`) makes the hand-over at launch, for `MedataUITests/RecordsTests`. `MEDATA_ADJUST` is dosing's (Q78).

## The script

- `ScriptCase` (`Voice/RequestCatalogue.swift`) is one example of `Requests.json` as it is said to Siri: the words, the tool's type name (`ScriptCase.tools`), the values expected, the names of the values expected empty, and words the response should hold. `ScriptCase.all()` gives one for each example that holds one record, in the file's order.
- A value is `equals`, `contains` (a food: its amount travels in the same words) or `present` (a time: the tool takes it as words). Every value of the request that the example does not give is in `empty`.
- The response is the record's line without its time (`4 units bolus`, `40 g carbohydrate`, `6.4 mmol/L`, `Walk, 120 min`), the question of the value an example `asks` for, the food's words for a food, `Removed` for undo, and for `save quick add` the name question or `Saved`. A launcher has none.
- The order matters: undo and save follow the records the cases before them wrote. The record before the save cases is a stated figure with no name, which is why a save with no name expects the question.
- `MedataUITests/SiriScript.swift` is wholly inside `#if canImport(SiriEvaluations)`, a framework of the iPhoneOS platform only, so the simulator's test bundle has no such suite. It builds a `SiriScenario` for each case: `UserTurn`, `Calls` of `IntentDefinitions(bundleIdentifier:).intents[<tool>].expect(…)`, and `SiriResponse(.contains(…, caseSensitive: false))`. `SiriService.run(scenario:)` gives the transcript, and `SiriExpectationEvaluator().metrics` the `intentsAllPass` and `siriResponseAllPass` metrics it checks.
- `expect` is a dynamic callable over a `KeyValuePairs` literal, which cannot be built from an array, so `call(of:)` switches on the number of values, at most three. A number is a `PredicateExpectation`, a kind an `AnyAppEnum` of `InsulinKindSpoken` or `ActivityKindSpoken`, an empty value `.isNil`.
- The suite reads the app's bundle identifier from `MEDATA_BUNDLE_ID` in its environment, which `make test-siri` sets through `TEST_RUNNER_MEDATA_BUNDLE_ID`, and brings that app to the front first.
- `make test-siri DEVICE=<phone>` builds with the trial copy's identifiers into `.build/DerivedData/Trial` and runs only the suite with `-test-iterations 3`. `make test-ui` skips the suite by name. `Config/scripts/tests/test_siri_test.sh` checks both from `make -n`.
- `MedataUITests` links the `Voice` product for `ScriptCase`; it is the bundle's one package dependency.
- The suite has not been run: it needs a phone. It compiles for `generic/platform=iOS`. `MedataTests/SiriScriptTests` covers the cases, and that every tool named is a tool in the app's metadata.

## Isolation

- The app target's default isolation is the main actor, and an `AppIntent` struct that conforms to nothing else is inferred nonisolated. Conforming it to a main-actor protocol as well makes its `title` and `description` main-actor and the build fails with `conformance … crosses into main actor-isolated code`. So `RecordingTool` is a `nonisolated protocol`, its `run` and loop are in a `@MainActor extension`, and what `perform` calls directly (`said`, `dialog`, `choose`) is in a `nonisolated extension`.
- `description` is declared `IntentDescription?` ([platform-launchers.md](platform-launchers.md)).
- `@Dependency var voice: VoiceServices` resolves only while the system runs the tool, so no test calls `perform`.

## Tests

`MedataTests/CardIntentTests`: the four intents' metadata; a reference to and from its text; the card's content for a dose, a reading, an intake and a record that is gone, each drawn with `ImageRenderer`; each button's `run`.

`MedataTests/RecordingToolTests`, on `EntryFixture`: the metadata against the file; each tool's `run` for the record and its line; a dose with no kind with the switch on and off, and `basal` said with the switch on; values out of range; a said time and a refused one; a food with no lookup, with a fake one, to choose from, and of 0 g; a quick add's name; a write that throws; undo; save quick add.

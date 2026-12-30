# Voice: the tools Siri and Shortcuts record through

`Medata/App/Voice/RecordingTools.swift` holds the seven tools that record, undo and save a quick add. Each is an App Intent with the tool trait: Siri offers it by what it does, and it is an action in the Shortcuts app. A tool holds values and nothing else; `VoiceResolver` says what is missing and `VoiceServices` writes ([voice-requests.md](voice-requests.md), [voice-services.md](voice-services.md)). The three launchers are tools too, in `Launchers` ([platform-launchers.md](platform-launchers.md)). Spec: [voice design, What the tools are](../../specs/voice/design.md#what-the-tools-are).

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
- `run(_:choosing:through:)` is static and is what the tests call: resolve, and where the request is complete, `VoiceServices.record`. It returns a `ToolOutcome`: `recorded` with the line, `needs` with the one value missing, or `failed` with what is said. A write that throws, or a database that cannot be opened, is `Nothing was recorded.` A food of 0 g whose source gives no protein or fat is its line and `Nothing was recorded.` (Q27).
- `recorded(through:)` is the loop `perform` runs: `run`, ask for what is missing, `run` again. A question the user abandons throws out of `perform`, and `VoiceServices.abandoned` keeps the request.
- Questions: the kind, the time, and a value out of range by `$value.requestValue`; which food and which quick add by `requestChoice`, each option titled as the sheet titles it (`FoodRows.title`, or `<name>, <carbohydrate> g`) under `Which one?`; a food's amount by `$food.requestValue("How much <food>? …")`.
- An answer to the amount question is read by `FoodPhrase.parse("<answer> of <food>")`: where that gives the matched food and an amount, the amount is given to the resolver as `choosing: .amount` with the food's name as the phrase; anything else is a food said afresh (Q75).
- A food no source has: `RecordFoodIntent` returns `.result(opensIntent: AddCarbohydrateIntent, dialog: "No source has <food>.")` with the food as the name. That tool lacks its grams, so the system asks for them (2.4).
- A dose that leaves a `ScheduleQuestion` asks it with `requestChoice` (`Yes`, `No`) under the record's line and the question; `Yes` goes to `VoiceServices.confirm`. No answer changes nothing (dosing 11.10).
- `UndoLastRecordIntent.run` gives `Removed: <line>`, `Nothing to undo.`, or `Nothing was removed.` where the deletion throws.
- `SaveQuickAddIntent` goes through `QuickAddSaving.run(from:name:through:)`: `Saved: <name>, <carbohydrate> g carbohydrate`; `needsName` where the record has no name or the one given is empty or over 40 characters, which asks `What should it be called?` again; `There is no meal or intake to save.`; `Nothing was saved.` for figures a quick add may not have (Q73).

## Isolation

- The app target's default isolation is the main actor, and an `AppIntent` struct that conforms to nothing else is inferred nonisolated. Conforming it to a main-actor protocol as well makes its `title` and `description` main-actor and the build fails with `conformance … crosses into main actor-isolated code`. So `RecordingTool` is a `nonisolated protocol`, its `run` and loop are in a `@MainActor extension`, and what `perform` calls directly (`said`, `dialog`, `choose`) is in a `nonisolated extension`.
- `description` is declared `IntentDescription?` ([platform-launchers.md](platform-launchers.md)).
- `@Dependency var voice: VoiceServices` resolves only while the system runs the tool, so no test calls `perform`.

## Tests

`MedataTests/RecordingToolTests`, on `EntryFixture`: the metadata against the file; each tool's `run` for the record and its line; a dose with no kind with the switch on and off, and `basal` said with the switch on; values out of range; a said time and a refused one; a food with no lookup, with a fake one, to choose from, and of 0 g; a quick add's name; a write that throws; undo; save quick add.

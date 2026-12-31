---
references:
    - specs/voice/requirements.md
    - specs/voice/design.md
    - specs/voice/decision_log.md
---
# Voice — Follow-up tasks

## The parser and hearing

- [ ] 1. Numbers misheard, a dose with no number, and a whole sentence <!-- id:13b6ja0 -->
  - Starts once `specs/voice/tasks.md` is complete up to its phase `Other specs and documents`; it changes what those tasks built. Every numbered task ends with `make lint` and the tests it touched passing, then one commit. A test subtask may leave its tests failing until the subtask after it. Nothing waits for a person, a phone, Siri or the network.
  - No `CREATE` statement changes, and no file under `Packages/MedataKit/Sources/Dosing/` changes in any task of this file.
  - Stream: 1
  - Requirements: [6.2](requirements.md#6.2), [6.5](requirements.md#6.5), [6.6](requirements.md#6.6), [2.6](requirements.md#2.6)
  - [ ] 1.1. Write tests for the parser's additions <!-- id:13b6ja1 -->
    - `Packages/MedataKit/Tests/VoiceTests/`: `for units bolus` is 4 units, `to units`, `too units` 2, `ate units` 8, `won unit` 1, and `for a muffin` stays a food; `units bolus` and `bolus` beside no number are a dose with no units, not a food.
    - `parse(_ alternatives: [String])`: two readings that are the same request and differ only in a number give that value nil and `words` holding both readings; readings that differ otherwise give the first's parse; one reading is as `parse(_ text:)`.
    - `isComplete`: true for `4 units bolus`, `a muffin`, `a muffin and 4 units bolus`; false for `4 units and`, `a muffin and 4`, `4 units` with no kind, and an empty text.
    - `FoodPhrase`: `a pint of Guinness` is `guinness` and `.count(1, of: "pint")`; `half a pint of lager` is `.count(1, of: "half pint")`; `200 ml of milk` is `.count(200, of: "ml")`; `a glass of milk` is `.count(1, of: "glass")`; `a pint` is the food `pint` with no amount.
    - Add each of these sentences to `Requests.json` as an example, so the catalogue's parameterised test and the script hold them.
    - Stream: 1
    - Requirements: [6.2](requirements.md#6.2), [6.5](requirements.md#6.5), [6.6](requirements.md#6.6), [2.6](requirements.md#2.6)
  - [ ] 1.2. Implement them in `SentenceParser` <!-- id:13b6ja2 -->
    - `Packages/MedataKit/Sources/Voice/SentenceParser.swift`: step 1's five words read as numbers only directly before `unit` or `units`; step 3's rule that a part with `units` or a kind word and no number is a dose; `parse(_ alternatives:)`; `isComplete(_:)`; `FoodPhrase` passes a measure's word through and holds no table of volumes.
    - Blocked-by: 13b6ja1 (Write tests for the parser's additions)
    - Stream: 1
    - Requirements: [6.2](requirements.md#6.2), [6.5](requirements.md#6.5), [6.6](requirements.md#6.6), [2.6](requirements.md#2.6)

- [ ] 2. Hearing short commands, and when listening ends <!-- id:13b6ja3 -->
  - `Medata/Shared/Dictation/`. The note sheet's dictation behaves as it does.
  - Blocked-by: 13b6ja0 (Numbers misheard, a dose with no number, and a whole sentence)
  - Stream: 1
  - Requirements: [6.1](requirements.md#6.1), [6.5](requirements.md#6.5)
  - [ ] 2.1. Write tests for alternatives and the pause rule <!-- id:13b6ja4 -->
    - `MedataTests/`, with the driven `Transcriber` and moved clock of the pause's tests: `heard` now carries a piece's readings, likeliest first; a `pause` closure returning 0.8 s ends listening 0.8 s after the last piece and one returning 2 s after 2 s, the closure being asked with the text so far after each piece; with no closure listening ends only at `finish`.
    - `SpokenEntryModelTests`: the model's pause is 0.8 s where `isComplete` and 2 s otherwise; `understand(_:)` with `15 units bolus` and `50 units bolus` gives a dose with no units and both readings in its words.
    - `NoteTests` and the note UI tests pass with no edit.
    - Stream: 1
    - Requirements: [6.1](requirements.md#6.1), [6.5](requirements.md#6.5)
  - [ ] 2.2. Implement the short-command transcriber, alternatives and the pause rule <!-- id:13b6ja5 -->
    - `Transcriber.transcribe(listening:heard:)`: `heard` takes `[String]`. `SpeechTranscription(mode:)`: `.prose`, the `SpeechTranscriber` the note sheet has, and `.commands(words: [String])`, a `DictationTranscriber(locale:contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [.alternativeTranscriptions], attributeOptions: [])` with `AnalysisContext.contextualStrings` set from `words`. The entry sheet passes `units`, the kind words and activity kinds of `RequestCatalogue.bundled`, and the presets' names.
    - `Dictation.start(pause: ((String) -> Duration)?, heard:)` in place of the fixed pause.
    - Where `DictationTranscriber` does not build as written against the SDK, use `SpeechTranscriber(locale:preset: .transcriptionWithAlternatives)` for `.commands` and record it in `docs/agent-notes/voice-dictation.md`.
    - Blocked-by: 13b6ja4 (Write tests for alternatives and the pause rule)
    - Stream: 1
    - Requirements: [6.1](requirements.md#6.1), [6.5](requirements.md#6.5)

## The entry sheet and the tools

- [ ] 3. A typed sentence <!-- id:13b6ja6 -->
  - The field that shows the sentence heard (Q86).
  - Blocked-by: 13b6ja3 (Hearing short commands, and when listening ends)
  - Stream: 1
  - Requirements: [6.6](requirements.md#6.6), [10.5](requirements.md#10.5)
  - [ ] 3.1. Write the UI tests for a typed sentence <!-- id:13b6ja7 -->
    - `MedataUITests/DictationTests.swift`: `4 units bolus` typed into `SpokenSentence` and returned shows the insulin form with 4 and bolus and writes nothing until `EntrySave`; `a muffin and 4 units bolus` typed lists two records; no permission alert appears and it works with `MEDATA_DICTATION` unset; each of the five kinds of record can be typed and saved (10.5).
    - `MedataTests`: a saved typed record is kept with the route `typed`.
    - Stream: 1
    - Requirements: [6.6](requirements.md#6.6), [10.5](requirements.md#10.5)
  - [ ] 3.2. Implement the typed sentence <!-- id:13b6ja8 -->
    - `Medata/Pages/Entry/Spoken/`: the sentence line is a `TextField`, identifier `SpokenSentence`; return calls `SpokenEntryModel.understand([text])`. `SpokenRequestRecord.Route` gains `typed`.
    - Blocked-by: 13b6ja7 (Write the UI tests for a typed sentence)
    - Stream: 1
    - Requirements: [6.6](requirements.md#6.6), [10.5](requirements.md#10.5)

- [ ] 4. The food tool asks for the carbohydrate itself, and an activity has its shortcut <!-- id:13b6ja9 -->
  - `Medata/App/Voice/RecordingTools.swift`, `Medata/Pages/Settings/Voice/`.
  - Blocked-by: 13b6ja6 (A typed sentence)
  - Stream: 1
  - Requirements: [2.4](requirements.md#2.4), [1.1](requirements.md#1.1), [4.4](requirements.md#4.4), [10.2](requirements.md#10.2), [10.5](requirements.md#10.5)
  - [ ] 4.1. Write tests for the tools' changes <!-- id:13b6jaa -->
    - `MedataTests/RecordingToolTests.swift`: `RecordFoodIntent` has the values `food`, `place`, `time` and `carbohydrate` and no other; its `run` with a food no source has reports the carbohydrate missing whether or not a `carbohydrate` value arrived with it, and given the answer 40 records an intake of 40 g under the food's name; nothing in the tools' results opens another intent.
    - From `extract.actionsdata`: no recording intent asks for confirmation or has an authentication policy (1.1). Each recording intent's `run` records its kind with nothing but `VoiceServices` (10.5). Two runs, a food then a dose, give two records and two lines (4.4).
    - `MedataUITests/VoiceSettingsTests.swift`: a fourth set of steps, `Quick activity`, naming `Record activity` and Kind.
    - Update `Requests.json`'s `food` request and the catalogue test for the `carbohydrate` value and its question, `No source has <food>. How many grams of carbohydrate?`.
    - Stream: 1
    - Requirements: [2.4](requirements.md#2.4), [1.1](requirements.md#1.1), [4.4](requirements.md#4.4), [10.2](requirements.md#10.2), [10.5](requirements.md#10.5)
  - [ ] 4.2. Implement them <!-- id:13b6jab -->
    - `RecordFoodIntent`: `@Parameter` `carbohydrate: Int?`, 1 to 999, described as left empty by Siri and filled only when the tool asks; `perform` never reads the property and takes the figure from `$carbohydrate.requestValue(…)`. Remove the hand-over through `result(opensIntent:)`.
    - `VoiceSettingsPage`: the fourth row and its steps, identifier `VoiceSteps.activity`.
    - Blocked-by: 13b6jaa (Write tests for the tools' changes)
    - Stream: 1
    - Requirements: [2.4](requirements.md#2.4), [1.1](requirements.md#1.1), [4.4](requirements.md#4.4), [10.2](requirements.md#10.2), [10.5](requirements.md#10.5)

- [ ] 5. Undo changes nothing in dosing <!-- id:13b6jac -->
  - Tests only: the behaviour exists, and this keeps it.
  - Blocked-by: 13b6ja9 (The food tool asks for the carbohydrate itself, and an activity has its shortcut)
  - Stream: 1
  - Requirements: [5.3](requirements.md#5.3)
  - [ ] 5.1. Write the tests that hold undo to removing the dose alone <!-- id:13b6jad -->
    - `MedataTests/VoiceServicesTests.swift`: a voice dose inside a schedule's window logs the occurrence; after `undoLast` the dose is gone, the occurrence is still logged, the `ReminderScheduler`'s fake centre has been asked for no new request for it, and `HomeDosing` shows no card for it.
    - `Config/scripts/tests/voice_dosing_test.sh`: fails where any file under `Packages/MedataKit/Sources/Dosing/` contains `Voice`, `Spoken` or `undo` in any case outside a comment. It passes as the code stands; if it does not, the code under `Sources/Dosing/` is put back, not the test.
    - Stream: 1
    - Requirements: [5.3](requirements.md#5.3)

## Documents

- [ ] 6. The guide, the checks and the notes <!-- id:13b6jae -->
  - Documents only; each file is edited once here.
  - Blocked-by: 13b6jac (Undo changes nothing in dosing)
  - Stream: 1
  - Requirements: [1.1](requirements.md#1.1), [4.4](requirements.md#4.4), [7.1](requirements.md#7.1), [10.5](requirements.md#10.5)
  - [ ] 6.1. Update the guide, the phone checks and the notes <!-- id:13b6jaf -->
    - `docs/VOICE.md`: Siri may ask to confirm, and Medata never does; Siri takes one record a sentence and the entry sheet several; a sentence can be typed; the four shortcuts and the entry sheet work with none of Siri's new actions; a long wait for an online lookup suits the entry sheet; `Undo` of a dose leaves its scheduled dose logged, with no reminder and no card.
    - `docs/VOICE_CHECKS.md`, reordered as the design's Order of building and checking: 1, one dose tool: `add 4 units bolus` and `undo the last record` ten times each, noting each time Siri asks to confirm; the card and its three buttons; `a muffin and 4 units bolus` three times, reading Records after. 2, every example of `Requests.json` spoken into the entry sheet, writing down each number heard wrongly, then once in aeroplane mode; where numbers are heard wrongly, the design's fallback transcriber is one initialiser away. 3, the pause: the several-record examples and `four units … bolus` said slowly. 4, the four shortcuts by name from the Lock Screen. 5, `record a zzzz`; the lookup's wait at its longest with the network slowed, to Siri and on the sheet; then the remaining risks in the design's order. State that the script gives Siri typed text and tests no hearing.
    - `docs/agent-notes/voice-dictation.md`, `voice-siri.md`, `voice-requests.md`: what changed here. `CHANGELOG.md`: one line. Run `make lint && make test && make test-ui`.
    - Stream: 1
    - Requirements: [1.1](requirements.md#1.1), [4.4](requirements.md#4.4), [7.1](requirements.md#7.1), [10.5](requirements.md#10.5)

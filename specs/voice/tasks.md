---
references:
    - specs/voice/requirements.md
    - specs/voice/design.md
    - specs/voice/decision_log.md
---
# Voice — Tasks

## The description

- [ ] 1. The `Voice` module and the description of what can be said <!-- id:bmes0vt -->
  - Every numbered task ends with `make lint` and the tests it touched passing, then one commit in the form AGENTS.md gives. A test subtask may leave its tests failing until the subtask after it. Nothing waits for a person, a phone, Siri, a paid model call or the network.
  - The food lookup's service is not on this branch. Everything takes `any FoodLookingUp` (`Packages/MedataKit/Sources/FoodLookup/FoodLookup.swift`, read as it stands when the task is built) and is tested with a fake; the app is wired with no lookup until the last phase.
  - No `CREATE` statement, index or trigger is added or changed by any task (8.2). `MedataKitTests/SchemaTests` and each module's schema tests pass with no edit to them; check it here before anything else, and again in every task that touches `Training`, `Records` or `MedataKit`.
  - Stream: 1
  - Requirements: [8.2](requirements.md#8.2), [10.4](requirements.md#10.4)
  - [ ] 1.1. Add the `Voice` target to the package <!-- id:bmes0vu -->
    - `Packages/MedataKit/Package.swift`, the one edit voice makes to it: a `Voice` library and target depending on `Platform`, `Records` and `FoodLookup`, with `Requests.json` as a processed resource; a `VoiceTests` test target; `Voice` added to the `MedataKit` target's dependencies.
    - `Packages/MedataKit/Sources/Voice/Voice.swift` holds the module's one-line header comment so the target builds. No AppIntents, Speech or SwiftUI import in this module, ever.
    - `.swiftlint.yml` is not changed: the module makes no network request and reads no location.
    - Stream: 1
    - Requirements: [10.4](requirements.md#10.4)
  - [ ] 1.2. Write tests for `RequestCatalogue` <!-- id:bmes0vv -->
    - `Packages/MedataKit/Tests/VoiceTests/RequestCatalogueTests.swift`, Swift Testing.
    - The bundled file decodes; it holds the requests `dose`, `food`, `carbohydrate`, `glucose`, `activity`, `undo`, `save quick add`, `capture`, `log dose`, `speak`; each value's range equals `HandEntry`'s constant (`units`, `carbs`, `glucoseTenths` as tenths, `minutes`); the activity options are `ActivityKind.allCases`; every required value has an `ask`.
    - Every request has at least three examples and the file at least thirty (7.1); the examples include a dose with no kind, a dose with a fraction of a unit (`asks: units`), a food with no amount, a food with a count, a food in grams, a stated carbohydrate, a quick add's name (`a pint`), a time said, and two records in one sentence.
    - Blocked-by: bmes0vu (Add the `Voice` target to the package)
    - Stream: 1
    - Requirements: [10.4](requirements.md#10.4), [7.1](requirements.md#7.1)
  - [ ] 1.3. Write `Requests.json` and `RequestCatalogue` <!-- id:bmes0vw -->
    - `Packages/MedataKit/Sources/Voice/Requests.json` and `RequestCatalogue.swift`, in the form and with the types of the design's section The description. The file names no assistant, platform or framework.
    - Synonyms and mishearings as the design gives them (`bose`, `bolas` for bolus); questions exactly `How many units?`, `Bolus or basal?`, `When was it?`, `How many grams of carbohydrate?`, `What should it be called?`.
    - Examples are worded as the user speaks (decision log, Facts): `add 4 units bolus`, `record a muffin`, `add 40 grams of carbs`, `quick dose`-style short forms.
    - Blocked-by: bmes0vv (Write tests for `RequestCatalogue`)
    - Stream: 1
    - Requirements: [10.4](requirements.md#10.4), [7.1](requirements.md#7.1)

## Parser and resolver

- [ ] 2. Reading a sentence <!-- id:bmes0vx -->
  - The parser is a fixed grammar with no language model (Q12).
  - Blocked-by: bmes0vt (The `Voice` module and the description of what can be said)
  - Stream: 1
  - Requirements: [4.3](requirements.md#4.3), [6.2](requirements.md#6.2), [6.4](requirements.md#6.4), [6.5](requirements.md#6.5), [2.2](requirements.md#2.2)
  - [ ] 2.1. Write tests for `SpokenTime`, `FoodPhrase` and `SentenceParser` <!-- id:bmes0vy -->
    - `Packages/MedataKit/Tests/VoiceTests/`. Against a fixed clock and zone.
    - `SpokenTime.parse`: `now`, `twenty minutes ago`, `20 min ago`, `an hour ago`, `half an hour ago`, `at 14:05`, `at 2 pm`, `at half one`, an ISO 8601 date and time; a clock time later than now comes back later than now; other words give nil.
    - `FoodPhrase.parse`: `two muffins` (count 2 of nil), `150 grams of rice` (grams), `two slices of toast` (count of `slice`), `a muffin` (no amount), `a glass of milk` and `200 ml of juice` (count and unit), `40 grams of carbs` (stated carbohydrate 40).
    - `SentenceParser.parse`: every example of `Requests.json` gives its expected request and values, a parameterised test over the file; `a muffin and 4 units bolus` gives two; `fish and chips` one food phrase; `bose` is bolus; `four and a half units` and `70 units` give nil units; a place after `from` is taken from a food; words that are no request come back with a nil request.
    - Stream: 1
    - Requirements: [4.3](requirements.md#4.3), [6.2](requirements.md#6.2), [6.4](requirements.md#6.4), [6.5](requirements.md#6.5), [2.2](requirements.md#2.2)
  - [ ] 2.2. Implement `SpokenRequest`, `SpokenTime`, `FoodPhrase` and `SentenceParser` <!-- id:bmes0vz -->
    - `Packages/MedataKit/Sources/Voice/SpokenRequest.swift` (`SpokenRequest`, `Missing`, `Understood`, `SpokenIntake`, as the design declares them) and `SentenceParser.swift` (the five steps of the design's table, `SpokenTime`, `FoodPhrase`).
    - Number words through `NumberFormatter` in `.spellOut` style, `en` locale; where the tests show it does not read a form (`six point four`, `a hundred and fifty`), read number words by a table in the parser instead and say so in the note of task 16.2. ISO times through `Date.ISO8601FormatStyle`.
    - Kind words, mishearings and activity kinds are read from `RequestCatalogue.bundled`, not written again.
    - Blocked-by: bmes0vy (Write tests for `SpokenTime`, `FoodPhrase` and `SentenceParser`)
    - Stream: 1
    - Requirements: [4.3](requirements.md#4.3), [6.2](requirements.md#6.2), [6.4](requirements.md#6.4), [6.5](requirements.md#6.5), [2.2](requirements.md#2.2)

- [ ] 3. The switch and the resolver <!-- id:bmes0w0 -->
  - The one place the 1.5 switch is read, so Siri, a shortcut and dictation cannot differ.
  - Blocked-by: bmes0vx (Reading a sentence)
  - Stream: 1
  - Requirements: [1.2](requirements.md#1.2), [1.5](requirements.md#1.5), [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.3](requirements.md#2.3), [2.4](requirements.md#2.4), [2.5](requirements.md#2.5), [3.1](requirements.md#3.1), [4.3](requirements.md#4.3), [9.3](requirements.md#9.3)
  - [ ] 3.1. Write tests for `VoiceSettings.Store` and `VoiceResolver` <!-- id:bmes0w1 -->
    - `Packages/MedataKit/Tests/VoiceTests/`, with `FakeLookup: FoodLookingUp` in the test target returning set answers and counting calls, and a `Presets` and `VoiceSettings.Store` over their own `UserDefaults` suite.
    - Settings: `bolusWhenNoKind` is false until written and comes back as written; `exportSettings` gives one row, key `voice.settings`.
    - One test for each row of the design's Resolving table. The switch: off and no kind needs the kind; on and no kind is bolus; on and `basal` said is basal; off and `bolus` said is bolus.
    - A stated figure, as its own request or inside a food phrase, never calls the lookup. A nil lookup and `.none` both give `needs(.carbohydrate)`. `.choice` needs `whichFood`, and with `choosing: .food` completes; a chosen match with no amount then needs `amount`, and `choosing: .amount` completes.
    - A food's carbohydrate, protein and fat are the match's, each rounded half away from zero; protein and fat are nil where the match has none; a food of 0 g with protein is complete (2.5).
    - A quick add: a match whose source kind is `.quickAdd` takes the one preset of that name with its protein, fat and alcohol and the mark `quick add`; two presets of one name need `whichQuickAdd`; a count of 2 doubles each value.
    - A said time later than now, or not understood, needs `time` whatever the request; a glucose value is rounded to one decimal before its range is checked.
    - Stream: 1
    - Requirements: [1.2](requirements.md#1.2), [1.5](requirements.md#1.5), [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.3](requirements.md#2.3), [2.4](requirements.md#2.4), [2.5](requirements.md#2.5), [3.1](requirements.md#3.1), [4.3](requirements.md#4.3), [9.3](requirements.md#9.3)
  - [ ] 3.2. Implement `VoiceSettings` and `VoiceResolver` <!-- id:bmes0w2 -->
    - `Packages/MedataKit/Sources/Voice/VoiceSettings.swift`: one `Codable` value under the key `voice.settings`, in the form of `GlucoseSettings` and its `exportSettings` (`Packages/MedataKit/Sources/Glucose/GlucoseSettings.swift`).
    - `Packages/MedataKit/Sources/Voice/VoiceResolver.swift`: `init(lookup: (any FoodLookingUp)?, presets:settings:now:zone:)` and `resolve(_:choosing:)`, the first matching row of the design's table.
    - Rounding to whole grams is one private function, `Int(value.rounded())`, as `MealState.whole` does; it is replaced by `MealState.whole` in the last phase.
    - Blocked-by: bmes0w1 (Write tests for `VoiceSettings.Store` and `VoiceResolver`)
    - Stream: 1
    - Requirements: [1.2](requirements.md#1.2), [1.5](requirements.md#1.5), [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.3](requirements.md#2.3), [2.4](requirements.md#2.4), [2.5](requirements.md#2.5), [3.1](requirements.md#3.1), [4.3](requirements.md#4.3), [9.3](requirements.md#9.3)

## Recording through the existing writers

- [ ] 4. Drafts and the lines said <!-- id:bmes0w3 -->
  - Voice makes a record's values only with `HandEntry`, and words them beside the texts they share words with.
  - Blocked-by: bmes0w0 (The switch and the resolver)
  - Stream: 1
  - Requirements: [1.1](requirements.md#1.1), [1.3](requirements.md#1.3), [1.4](requirements.md#1.4), [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.5](requirements.md#2.5), [3.2](requirements.md#3.2), [4.1](requirements.md#4.1), [4.2](requirements.md#4.2), [4.3](requirements.md#4.3)
  - [ ] 4.1. Write tests for `Understood.draft` and `EventText.spoken` <!-- id:bmes0w4 -->
    - `Packages/MedataKit/Tests/VoiceTests/UnderstoodDraftTests.swift`: each kind's draft equals what `HandEntry.insulin`, `.intake`, `.glucose` and `.activity` give for the same values; the product name is the one the closure gives for the kind; a time said is the draft's time and none is `now`; an intake's `detail` holds `spoken` and `food` where there are any, beside hand entry's `protein_g`, `fat_g` and `alcohol_std`; a quick add's draft has the mark `quick add`; a food of 0 g with fat gives an intake, and 0 g with nothing else throws `EntryError.outOfRange`.
    - `Packages/MedataKit/Tests/RecordsTests/EventTextTests.swift` (add to the file there if one exists): `spoken` gives `4 units bolus, 14:05`, `40 g carbohydrate, 14:05`, `A pint: 17 g carbohydrate, quick add`, `Walk, 30 min, 14:05`, `Swim, 14:05`, and for a reading `6.4 mmol/L, 14:05`, in a given zone.
    - Stream: 1
    - Requirements: [1.1](requirements.md#1.1), [1.3](requirements.md#1.3), [2.5](requirements.md#2.5), [3.2](requirements.md#3.2), [4.1](requirements.md#4.1), [4.2](requirements.md#4.2), [4.3](requirements.md#4.3)
  - [ ] 4.2. Implement `Understood.draft` and `EventText.spoken` <!-- id:bmes0w5 -->
    - `Packages/MedataKit/Sources/Voice/SpokenRequest.swift`: `draft(product:now:)` and `Draft`, as the design declares.
    - `Packages/MedataKit/Sources/Records/EventText.swift`: `spoken(_ event: Event, zone:)` and `spoken(_ reading: Reading, zone:)`, using the file's own `time`, `activityKind` and one-decimal format. An intake whose `detail` has `food` and the mark `quick add` reads as the quick-add line.
    - The `lookup` key of the design's Data Models is not written yet: `FoodMatch.detail` is the lookup's and arrives in the last phase.
    - Blocked-by: bmes0w4 (Write tests for `Understood.draft` and `EventText.spoken`)
    - Stream: 1
    - Requirements: [1.1](requirements.md#1.1), [1.3](requirements.md#1.3), [2.5](requirements.md#2.5), [3.2](requirements.md#3.2), [4.1](requirements.md#4.1), [4.2](requirements.md#4.2), [4.3](requirements.md#4.3)

## The journal and undo

- [ ] 5. What voice wrote last, the write and undo <!-- id:bmes0w6 -->
  - `VoiceServices` is in the app target and holds no rule of its own: it calls the entry sheet's writers.
  - Blocked-by: bmes0w3 (Drafts and the lines said)
  - Stream: 1
  - Requirements: [1.1](requirements.md#1.1), [1.3](requirements.md#1.3), [1.4](requirements.md#1.4), [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.4](requirements.md#2.4), [5.2](requirements.md#5.2), [8.2](requirements.md#8.2)
  - [ ] 5.1. Write tests for `VoiceJournal` <!-- id:bmes0w7 -->
    - `Packages/MedataKit/Tests/VoiceTests/VoiceJournalTests.swift`, over its own `UserDefaults` suite: newest first; `remove`; the twenty-first `add` drops the oldest; the stored value is one JSON array under `voice.recorded`.
    - Stream: 1
    - Requirements: [5.2](requirements.md#5.2)
  - [ ] 5.2. Implement `VoiceJournal` and `RecordRef` <!-- id:bmes0w8 -->
    - `RecordRef` (`event(UUID)`, `reading(Int64)`; `Hashable`, `Codable`, `Sendable`) in `Packages/MedataKit/Sources/Records/Event.swift`, so `Voice`, `Training` and the app all see one type without a new dependency. `VoiceJournal` in `Packages/MedataKit/Sources/Voice/VoiceSettings.swift`, holding `UserDefaults` as `Presets` does.
    - Blocked-by: bmes0w7 (Write tests for `VoiceJournal`)
    - Stream: 1
    - Requirements: [5.2](requirements.md#5.2)
  - [ ] 5.3. Write tests for `VoiceServices.record`, `undoLast` and `undo` <!-- id:bmes0w9 -->
    - `MedataTests/VoiceServicesTests.swift`, on `EntryFixture`'s temporary database, with the fake lookup.
    - Each kind writes one row equal to what the entry sheet writes for the same values; a dose carries the product name and, inside a schedule's window, logs it; a dose 2 hours before a schedule returns the `ScheduleQuestion`.
    - The line is `EventText.spoken` of the stored row, and for a food `MealText.spoken`: `Muffin, 160 g: 76 g carbohydrate, CoFID 2021` and `Muffin, 100 g (usual serving): 48 g carbohydrate, CoFID 2021` (also in `MedataTests/MealTextTests.swift`).
    - A write that throws (`breakWrites()`) gives no line and no journal entry. A food of 0 g with no protein or fat throws and writes nothing.
    - `undoLast` removes the newest and returns its line, twice removes two, skips a record deleted meanwhile, and returns nil with none left; an undone dose leaves the scheduled dose it logged as logged (Q26).
    - Blocked-by: bmes0w8 (Implement `VoiceJournal` and `RecordRef`)
    - Stream: 1
    - Requirements: [1.1](requirements.md#1.1), [1.3](requirements.md#1.3), [1.4](requirements.md#1.4), [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [5.2](requirements.md#5.2)
  - [ ] 5.4. Implement `VoiceServices` and wire it at launch <!-- id:bmes0wa -->
    - `Medata/App/Voice/VoiceServices.swift`, as the design's Writing through Siri declares: `resolver()`, `record`, `undoLast`, `undo`, with `Recorded` and `Heard`. A dose goes to `InsulinDoseSaver.save(_:opening: nil, adjust: nil)`, anything else to `EntryServices.write(_:replacing: nil)`; undo is `RecordDeletion.delete(.rows(…))`.
    - `Medata/Shared/Formatters/MealText.swift`: `spoken(_ match: FoodMatch, carbohydrate: Int)`.
    - `Medata/App/AppData.swift`, voice's one edit to it: a `voice` member holding the `VoiceSettings.Store`, the `VoiceJournal` and a `VoiceResolver` made with `lookup: nil`, and `VoiceSettings.Store().exportSettings()` added to the export's settings. `Medata/App/MedataApp.swift`: make the one `VoiceServices` and register it with `AppDependencyManager` beside the router.
    - With no lookup, a spoken food resolves to `needs(.carbohydrate)` (2.4).
    - Log lines `voice.request`, `voice.recorded`, `voice.failed`, `voice.undone`, category `voice`, with no value, food or words.
    - Blocked-by: bmes0w9 (Write tests for `VoiceServices.record`, `undoLast` and `undo`)
    - Stream: 1
    - Requirements: [1.1](requirements.md#1.1), [1.3](requirements.md#1.3), [1.4](requirements.md#1.4), [2.4](requirements.md#2.4), [5.2](requirements.md#5.2)

## Kept requests and the report

- [ ] 6. What developer mode keeps of a request <!-- id:bmes0wb -->
  - Made as `NoteStore` is (`Packages/MedataKit/Sources/Training/Notes/NoteStore.swift`): a JSON file each, no table.
  - Blocked-by: bmes0w6 (What voice wrote last, the write and undo)
  - Stream: 1
  - Requirements: [7.2](requirements.md#7.2), [8.2](requirements.md#8.2)
  - [ ] 6.1. Write tests for `SpokenRequestStore` <!-- id:bmes0wc -->
    - `Packages/MedataKit/Tests/TrainingTests/SpokenRequestStoreTests.swift`.
    - Nothing is written with developer mode off; one file, `developer/spoken/<id>.json`, for each of recorded, failed and abandoned; `markUndone` keeps the file, sets the outcome and clears `record`; `cleanUp` removes the file whose event or reading is no longer stored and keeps an undone one; `deleteAll`; `summary()` counts and sizes; `whole()` lists each file with size and checksum.
    - `PullManifest` encodes and decodes with `spoken`, and one written without it still decodes. `RecordDeletionTests`: deleting a record removes its kept request, with developer mode on and off.
    - `MedataTests/VoiceServicesTests.swift`: `record` keeps a request with what was received, the food and source matched, the stored value, kind and time, and the line; a failed write keeps `failed`; `abandoned` keeps the missing value's name; `undo` marks it undone.
    - `TrainingSchemaTests` passes unchanged.
    - Stream: 1
    - Requirements: [7.2](requirements.md#7.2), [8.2](requirements.md#8.2)
  - [ ] 6.2. Implement `SpokenRequestStore` and its hooks <!-- id:bmes0wd -->
    - `Packages/MedataKit/Sources/Training/Spoken/SpokenRequestStore.swift`: `SpokenRequestRecord` and the store, as the design declares, a `CollectedKindStore`.
    - `CollectedKind.spokenRequests`; `PullManifest.spoken` (optional when decoding) and `Outbox` filling it from `whole()`; `Medata/App/TrainingServices.swift` makes the store and lists it among `stores`, so the Developer page counts it and `Delete collected data` empties it; `cleanUp` runs at launch beside the notes' and from `RecordDeletion` after a deletion commits, through the closure it already takes for the outbox or one beside it.
    - `VoiceServices` takes the store: `record`, a failed write, `abandoned` and `undo` keep or mark a request. A failure to keep logs `voice.keep_failed` and changes nothing else.
    - The Developer page's row for the new kind reads `Spoken requests`.
    - Blocked-by: bmes0wc (Write tests for `SpokenRequestStore`)
    - Stream: 1
    - Requirements: [7.2](requirements.md#7.2)

- [ ] 7. The pull and the report on the Mac <!-- id:bmes0we -->
  - `Tools/medata`; no new command.
  - Blocked-by: bmes0wb (What developer mode keeps of a request)
  - Stream: 1
  - Requirements: [7.2](requirements.md#7.2), [7.3](requirements.md#7.3)
  - [ ] 7.1. Write tests for the pull and the report's section <!-- id:bmes0wf -->
    - `Tools/medata/Tests/`: `PullTests` copies the kept requests a manifest lists, verifies each by checksum, and adds them to a `spoken` table of the corpus index; a second pull adds none.
    - `NotesReportTests`: the report begins with `# Spoken requests`, listing the undone and the changed first, then failed and abandoned, then the rest; `changed` is found by comparing the kept value, kind and time with the record in the pulled snapshot; each entry's printed form decodes as a `RequestCatalogue.Example`; with no kept requests the section says `None.` and the notes follow as before.
    - Stream: 1
    - Requirements: [7.2](requirements.md#7.2), [7.3](requirements.md#7.3)
  - [ ] 7.2. Implement the copy and the section <!-- id:bmes0wg -->
    - `Tools/medata/Sources/MedataTools/Corpus/` (`Pull.swift`, `CorpusIndex.swift`, `Corpus.swift`): copy `developer/spoken/*.json` as notes are copied, into `spoken/`, with a `spoken` table in the corpus index, which is the Mac's own file and no part of the phone's database.
    - `Derive/NotesReport.swift`: the section, before the notes.
    - Blocked-by: bmes0wf (Write tests for the pull and the report's section)
    - Stream: 1
    - Requirements: [7.2](requirements.md#7.2), [7.3](requirements.md#7.3)

## Dictation on the entry sheet

- [ ] 8. Hearing, shared, with a pause that ends it <!-- id:bmes0wh -->
  - The note sheet's dictation, moved and given one option; nothing of hearing is written again.
  - Blocked-by: bmes0w6 (What voice wrote last, the write and undo)
  - Stream: 1
  - Requirements: [6.1](requirements.md#6.1)
  - [ ] 8.1. Write tests for the pause <!-- id:bmes0wi -->
    - `MedataTests/NoteTests.swift` or a `DictationTests.swift` beside it, with a `Transcriber` the test drives and a clock it moves: with a pause given, listening ends that long after the last piece heard and not before a first piece; with none it ends only at `finish`; a piece heard within the pause starts it again.
    - Stream: 1
    - Requirements: [6.1](requirements.md#6.1)
  - [ ] 8.2. Move dictation to `Shared/Dictation/` and add the pause <!-- id:bmes0wj -->
    - Move `Medata/Pages/Note/Dictation/Dictation.swift` and `SpeechTranscription.swift` to `Medata/Shared/Dictation/`, and `DictationControl` with `DictationObstacle`'s texts out of `NoteSheet.swift` into `Medata/Shared/Dictation/DictationControl.swift`. The note sheet uses them unchanged.
    - `Dictation.start(pause: Duration? = nil, heard:)`.
    - `NoteTests` and the note UI tests pass as they are.
    - Blocked-by: bmes0wi (Write tests for the pause)
    - Stream: 1
    - Requirements: [6.1](requirements.md#6.1)

- [ ] 9. A dictated record on the sheet <!-- id:bmes0wk -->
  - The forms and their saves are the entry sheet's own (`Medata/Pages/Entry/`); what is new is in `Medata/Pages/Entry/Spoken/`.
  - Blocked-by: bmes0wh (Hearing, shared, with a pause that ends it), bmes0wb (What developer mode keeps of a request)
  - Stream: 1
  - Requirements: [1.5](requirements.md#1.5), [2.5](requirements.md#2.5), [6.1](requirements.md#6.1), [6.2](requirements.md#6.2), [6.3](requirements.md#6.3), [6.4](requirements.md#6.4), [6.5](requirements.md#6.5), [9.3](requirements.md#9.3), [10.4](requirements.md#10.4)
  - [ ] 9.1. Write tests for `SpokenEntryModel` <!-- id:bmes0wl -->
    - `MedataTests/SpokenEntryModelTests.swift`, with a fixed-text `Transcriber`, the fake lookup and a moved clock.
    - `toggle` listens, and a second `toggle` or the two-second pause moves through `resolving` to `understood`; each item carries its words and its `Resolution`; `a muffin and 4 units bolus` gives two items; words that are no request give an item with no request; `choose` resolves an item again with the choice; two neighbouring food parts are looked up joined first, then singly where the lookup has nothing for the phrase.
    - Stream: 1
    - Requirements: [6.2](requirements.md#6.2), [6.4](requirements.md#6.4), [6.5](requirements.md#6.5)
  - [ ] 9.2. Implement `SpokenEntryModel` <!-- id:bmes0wm -->
    - `Medata/Pages/Entry/Spoken/SpokenEntryModel.swift`, as the design declares, over `Dictation`, `SentenceParser` and the app's `VoiceResolver`.
    - Blocked-by: bmes0wl (Write tests for `SpokenEntryModel`)
    - Stream: 1
    - Requirements: [6.2](requirements.md#6.2), [6.4](requirements.md#6.4), [6.5](requirements.md#6.5)
  - [ ] 9.3. Write the UI tests for dictation <!-- id:bmes0wn -->
    - `MedataUITests/DictationTests.swift`. A Debug build reads `MEDATA_DICTATION` (the text a fixed `Transcriber` gives) and `MEDATA_LOOKUP` (a JSON list of fixed answers a Debug `FoodLookingUp` gives), in a `Debug…` file of `Medata/App/` as the other `MEDATA_` variables are.
    - The control is in every mode of a new entry with developer mode off, and absent from an edit. `4 units bolus` shows the insulin form with 4 and bolus, source line `U`, and no record exists until `EntrySave`; then one insulin event with no calculation snapshot.
    - `4 units` with the switch off leaves the kind unselected and the save disabled; with it on shows bolus.
    - A food shows its name and source, its grams on the wheel, and its protein and fat in the form's fields; turning the wheel changes the three figures in proportion; saving writes an intake with `spoken`, `food`, `protein_g` and `fat_g`. A food with two matches shows them with none chosen and the carbohydrate empty. A food no source has shows its words and an empty carbohydrate field.
    - `a pint` opens the preset's values and saves an intake marked `quick add`. Two records list in two sections and `Save 2 records` writes both. Words not understood are shown and saved as nothing. The sentence heard stays at the top.
    - A saved dictated record is in `voice.recorded`: checked through `MedataTests` on `EntryServices.afterSpokenSave`, not through the UI.
    - Blocked-by: bmes0wm (Implement `SpokenEntryModel`)
    - Stream: 1
    - Requirements: [1.5](requirements.md#1.5), [2.5](requirements.md#2.5), [6.1](requirements.md#6.1), [6.2](requirements.md#6.2), [6.3](requirements.md#6.3), [6.4](requirements.md#6.4), [6.5](requirements.md#6.5), [9.3](requirements.md#9.3)
  - [ ] 9.4. Implement the microphone, the opened forms, the food rows and the list <!-- id:bmes0wo -->
    - `EntryPage`: `DictationControl` in the toolbar where `!configuration.isEditing`, and the sentence heard above the form. `EntryConfiguration` carries the `Understood` value or the `Missing` one, and each form's model opens on it in place of its usual opening value; the insulin form can hold no kind.
    - `Medata/Pages/Entry/Spoken/FoodRows.swift`: a row with the food's name and source, and where the match has a weight a `Picker` in the `.wheel` style over every 5 g from 5 to 1,000 and the matched weight (Q22). A change puts the new grams in the match's amount as stated and sets carbohydrate, protein and fat from the match again; typing in a field breaks the tie for that field. `needs(.amount)` shows the per-100 g figure and the wheel with nothing chosen.
    - `Medata/Pages/Entry/Spoken/SpokenList.swift`: a section for each record holding that form's rows, and one `SaveButton` `Save 2 records` running each form's save in order; written records leave the list where a later write throws.
    - The carbohydrate form's draft adds the voice keys. `EntryServices.afterSpokenSave: (Record, Heard) -> Void`, supplied by the shell as `afterCarbohydrateSave` is, notes the record in `VoiceJournal` and keeps the request with the route `dictation`. A dictated intake still goes to `afterCarbohydrateSave`.
    - Blocked-by: bmes0wn (Write the UI tests for dictation)
    - Stream: 1
    - Requirements: [1.5](requirements.md#1.5), [2.5](requirements.md#2.5), [6.1](requirements.md#6.1), [6.2](requirements.md#6.2), [6.3](requirements.md#6.3), [6.4](requirements.md#6.4), [6.5](requirements.md#6.5), [9.3](requirements.md#9.3)

## Voice settings

- [ ] 10. The Voice page of Settings <!-- id:bmes0wp -->
  - `Medata/Pages/Settings/Voice/VoiceSettingsPage.swift`.
  - Blocked-by: bmes0w6 (What voice wrote last, the write and undo)
  - Stream: 1
  - Requirements: [1.5](requirements.md#1.5), [10.2](requirements.md#10.2)
  - [ ] 10.1. Write the UI tests for Voice settings <!-- id:bmes0wq -->
    - `MedataUITests/VoiceSettingsTests.swift`, and the row order in `SettingsTests`: the `Voice` row is in the list platform 8.1 gives; `Bolus when no kind is said` is off at a first launch and stays as set across a relaunch; `Quick dose`, `Quick food` and `Quick reading` each open their steps, which name the action (`Add insulin dose`, `Record food`, `Record glucose`), the value to set to `Ask Each Time` (Units, Food, Value) and that the shortcut is named by the user.
    - Stream: 1
    - Requirements: [1.5](requirements.md#1.5), [10.2](requirements.md#10.2)
  - [ ] 10.2. Implement the page and its row <!-- id:bmes0wr -->
    - `SettingsPage.Row` gains `voice`, placed as platform 8.1 orders the rows; this is voice's one edit to the Settings root list, and the lookup's row is the lookup's.
    - A `Toggle` over `VoiceSettings.Store`, and three pushed pages of plain steps. Identifiers `SettingsRow.voice`, `VoiceBolusWhenNoKind`, `VoiceSteps.dose`, `.food`, `.reading`.
    - Blocked-by: bmes0wq (Write the UI tests for Voice settings)
    - Stream: 1
    - Requirements: [1.5](requirements.md#1.5), [10.2](requirements.md#10.2)

## Quick adds from a record

- [ ] 11. `Save as quick-add` on any meal or intake <!-- id:bmes0ws -->
  - The meal review's alert and `QuickAddName` (estimation 10.14) are reused; `Presets.save` stores it.
  - Blocked-by: bmes0w6 (What voice wrote last, the write and undo)
  - Stream: 1
  - Requirements: [9.1](requirements.md#9.1), [9.2](requirements.md#9.2)
  - [ ] 11.1. Write tests for a quick add from a record <!-- id:bmes0wt -->
    - `MedataTests/VoiceServicesTests.swift`, `saveQuickAdd(from:name:)`: from an intake with a `food` key the preset has that name and the intake's carbohydrate, protein, fat and alcohol; from an intake of 0 g of carbohydrate with fat; from one with no name it throws `needsName`, and with a name given saves under it; from a meal it takes the displayed total, no macros, and `QuickAddName.make` of its foods; `ref` nil takes the stored meal or intake with the latest time; a name over 40 characters throws and saves nothing; the preset names no record.
    - `MedataUITests/RecordsTests.swift`: the row action `Save as quick-add` on an intake's and on a meal's row presents the alert with the name filled, one tap on `Save` adds the preset, and `Save` is disabled for an empty name. `MealReviewTests` pass as they are.
    - Stream: 1
    - Requirements: [9.1](requirements.md#9.1), [9.2](requirements.md#9.2)
  - [ ] 11.2. Implement `QuickAddAlert`, the Records action and `saveQuickAdd` <!-- id:bmes0wu -->
    - `Medata/Shared/Components/QuickAddAlert.swift`: the alert of `MealReviewPage`, as a view modifier both pages use; the meal review keeps its behaviour.
    - `Medata/Pages/Records/`: a leading swipe action `Save as quick-add` on a meal's or intake's row, offered where `Delete` is.
    - `VoiceServices.saveQuickAdd(from:name:)`, with a meal's foods read as meal detail reads them, through `MealServices`.
    - Blocked-by: bmes0wt (Write tests for a quick add from a record)
    - Stream: 1
    - Requirements: [9.1](requirements.md#9.1), [9.2](requirements.md#9.2)

## Siri tools, card and launchers

- [ ] 12. Speak, and the launchers as tools <!-- id:bmes0wv -->
  - A third launcher made exactly as Capture and Log dose are (`docs/agent-notes/platform-launchers.md`).
  - Blocked-by: bmes0wk (A dictated record on the sheet)
  - Stream: 1
  - Requirements: [8.1](requirements.md#8.1), [10.3](requirements.md#10.3)
  - [ ] 12.1. Write tests for Speak and the launcher tools <!-- id:bmes0ww -->
    - `NavigationTests`: `Destination(url: medata://speak) == .speak` and back; `open(.speak)` presents `.entry(.intake)` and sets `listens`, under each row of the router's `open` table; the property test includes `.speak`.
    - `LaunchersTests`: `Launcher.speak.destination == .speak`. `MedataTests/LauncherIntentTests`: the three launcher intents are `.foreground`, run in `.main`, and conform to `ToolIntent`; each has a description.
    - `MedataUITests`: the link, the quick action and (through `onAppIntentExecution`) the intent each open the entry sheet listening, from a cold start and a warm one, with `MEDATA_DICTATION` set; `InfoPlistTests` finds the third quick action.
    - Stream: 1
    - Requirements: [8.1](requirements.md#8.1), [10.3](requirements.md#10.3)
  - [ ] 12.2. Implement `Destination.speak`, `SpeakIntent` and the tool trait <!-- id:bmes0wx -->
    - `Packages/MedataKit/Sources/Navigation/`: `Destination.speak`, its link, and `AppRouter.listens`, set by `open(.speak)` and cleared by `takeListens()`, which the entry page calls once to start its model.
    - `Packages/MedataKit/Sources/Launchers/`: `Launcher.speak`; `SpeakIntent`; `@AppIntent(.tool)` and an `IntentDescription` on all three (`Opens Medata's camera to photograph a meal`, `Opens Medata's insulin entry`, `Opens Medata listening for a record`).
    - `MedataWidgets/LauncherControls.swift`: `SpeakControl`, in the bundle. `Config/Medata-Info.plist`: the quick action. `Medata/App/MedataShortcuts.swift`: the third App Shortcut. `MedataApp`: `onAppIntentExecution(SpeakIntent.self)`.
    - Where `@AppIntent(.tool)` on an intent in `Launchers` fails to build or breaks the widget extension's metadata, move the trait's intents to the app target, keep plain intents for the controls, and record it in the note of task 16.2.
    - Blocked-by: bmes0ww (Write tests for Speak and the launcher tools)
    - Stream: 1
    - Requirements: [8.1](requirements.md#8.1), [10.3](requirements.md#10.3)

- [ ] 13. The recording tools <!-- id:bmes0wy -->
  - `Medata/App/Voice/RecordingTools.swift`. The system is not needed to test them: each tool's work is a static `run(_:through:)`.
  - Blocked-by: bmes0wv (Speak, and the launchers as tools), bmes0ws (`Save as quick-add` on any meal or intake), bmes0wb (What developer mode keeps of a request)
  - Stream: 1
  - Requirements: [1.1](requirements.md#1.1), [1.2](requirements.md#1.2), [1.3](requirements.md#1.3), [1.4](requirements.md#1.4), [1.5](requirements.md#1.5), [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.3](requirements.md#2.3), [2.4](requirements.md#2.4), [2.5](requirements.md#2.5), [3.1](requirements.md#3.1), [3.2](requirements.md#3.2), [4.1](requirements.md#4.1), [4.2](requirements.md#4.2), [4.3](requirements.md#4.3), [5.2](requirements.md#5.2), [9.2](requirements.md#9.2), [9.3](requirements.md#9.3), [10.1](requirements.md#10.1), [10.2](requirements.md#10.2), [10.4](requirements.md#10.4)
  - [ ] 13.1. Write tests for the tools <!-- id:bmes0wz -->
    - `MedataTests/RecordingToolTests.swift`.
    - Metadata, read from the test host's `Metadata.appintents/extract.actionsdata`: for each recording request of `Requests.json` there is a tool whose title, description, value names, value descriptions and questions equal the file's, with ranges and synonyms equal too; every recording tool is `.background`; `RecordFoodIntent` has no value but `food`, `place` and `time`; each has a parameter summary.
    - `run`, on `EntryFixture`: values in, the record and its line out, for a dose, a stated carbohydrate, a glucose reading and an activity; a dose with no kind takes bolus with the switch on and reports the kind missing with it off; a food reports the carbohydrate missing, as the app has no lookup, and with the fake lookup records the food with its protein and fat; a quick add's name records its values; a said time is the record's time; `UndoLastRecordIntent` gives `Removed: 4 units bolus, 14:05` and `Nothing to undo.`; `SaveQuickAddIntent` gives `Saved: Muffin, 48 g carbohydrate` and reports the name missing.
    - A write that throws gives `Nothing was recorded.`.
    - Stream: 1
    - Requirements: [1.1](requirements.md#1.1), [1.2](requirements.md#1.2), [1.3](requirements.md#1.3), [1.4](requirements.md#1.4), [1.5](requirements.md#1.5), [2.1](requirements.md#2.1), [2.3](requirements.md#2.3), [2.4](requirements.md#2.4), [2.5](requirements.md#2.5), [4.1](requirements.md#4.1), [4.2](requirements.md#4.2), [4.3](requirements.md#4.3), [5.2](requirements.md#5.2), [9.2](requirements.md#9.2), [9.3](requirements.md#9.3), [10.4](requirements.md#10.4)
  - [ ] 13.2. Implement the seven tools <!-- id:bmes0x0 -->
    - `AddInsulinDoseIntent`, `RecordFoodIntent`, `AddCarbohydrateIntent`, `RecordGlucoseIntent`, `RecordActivityIntent`, `UndoLastRecordIntent`, `SaveQuickAddIntent`, with the values of the design's table, `InsulinKindSpoken` and `ActivityKindSpoken` as `nonisolated enum`s, and wording copied from `Requests.json`.
    - `perform` reads the values and calls `run`; `run` is the design's loop. `run` returns what is missing as a value; `perform` turns it into the question of the design's table (`requestValue`, `requestChoice`, or `.result(opensIntent: AddCarbohydrateIntent(name:), dialog:)` for a food no source has) and into `requestChoice` for a `ScheduleQuestion`, confirmed through `ScheduledDoseStore.confirm`.
    - A value type the build refuses on a tool takes the design's fallback for that risk at once: an optional `AppEnum` becomes a third case `not said`, an optional `String` an empty default, the glucose `Double` a `String` read by the parser's number rule. Record which in the note of task 16.2.
    - Until the card exists the result is the dialog alone.
    - Blocked-by: bmes0wz (Write tests for the tools)
    - Stream: 1
    - Requirements: [1.1](requirements.md#1.1), [1.2](requirements.md#1.2), [1.3](requirements.md#1.3), [1.4](requirements.md#1.4), [1.5](requirements.md#1.5), [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.3](requirements.md#2.3), [2.4](requirements.md#2.4), [2.5](requirements.md#2.5), [3.1](requirements.md#3.1), [3.2](requirements.md#3.2), [4.1](requirements.md#4.1), [4.2](requirements.md#4.2), [4.3](requirements.md#4.3), [5.2](requirements.md#5.2), [9.2](requirements.md#9.2), [9.3](requirements.md#9.3), [10.1](requirements.md#10.1), [10.2](requirements.md#10.2), [10.4](requirements.md#10.4)

- [ ] 14. The card <!-- id:bmes0x1 -->
  - `Medata/App/Voice/CardIntents.swift`, `Medata/Shared/Components/RecordCard.swift`.
  - Blocked-by: bmes0wy (The recording tools)
  - Stream: 1
  - Requirements: [5.1](requirements.md#5.1), [9.1](requirements.md#9.1), [1.3](requirements.md#1.3), [2.1](requirements.md#2.1)
  - [ ] 14.1. Write tests for the card and its buttons <!-- id:bmes0x2 -->
    - `MedataTests/CardIntentTests.swift`: `RecordCardIntent`, `UndoRecordIntent`, `AdjustRecordIntent` and `SaveRecordAsQuickAddIntent` are not discoverable and not tools (from `extract.actionsdata`); `UndoRecordIntent.run` removes that record and the card's content for it is then `Removed`; `SaveRecordAsQuickAddIntent.run` saves under the record's name and reports the name missing where there is none; `AdjustRecordIntent.run` gives `EntryPrefill` the record and selects Records.
    - `RecordCard`: with `ImageRenderer`, as the widget view tests do, the card of a dose shows its line, `Undo` and `Adjust`; of an intake also `Save as quick-add`.
    - `MedataUITests/RecordsTests.swift`: with a Debug variable `MEDATA_ADJUST=<seq>` standing for the hand-over, the Records page opens its editor on that record; on a record already removed nothing opens.
    - Stream: 1
    - Requirements: [5.1](requirements.md#5.1), [9.1](requirements.md#9.1)
  - [ ] 14.2. Implement the card, its intents and the hand-over <!-- id:bmes0x3 -->
    - `RecordCardIntent: SnippetIntent` holding the record's reference as a string; the recording tools return `.result(dialog:snippetIntent:)` with it.
    - `EntryPrefill` gains `edit: RecordRef?` and `openEditor(of:through:)`; `RecordsPage` takes it on appear and on change and presents its editor through its own `.pageSheet`.
    - A food's card shows its line; the lookup's `FoodAnswerRow` with the working joins it in the last phase.
    - Blocked-by: bmes0x2 (Write tests for the card and its buttons)
    - Stream: 1
    - Requirements: [5.1](requirements.md#5.1), [9.1](requirements.md#9.1), [1.3](requirements.md#1.3), [2.1](requirements.md#2.1)

- [ ] 15. The script <!-- id:bmes0x4 -->
  - Written and proven as far as the Mac allows; its run against Siri is a line of `docs/VOICE_CHECKS.md`.
  - Blocked-by: bmes0wy (The recording tools)
  - Stream: 1
  - Requirements: [7.1](requirements.md#7.1)
  - [ ] 15.1. Write tests for the script's scenarios <!-- id:bmes0x5 -->
    - `MedataTests/SiriScriptTests.swift`, over a pure function `ScriptCase.all(from: RequestCatalogue)`: one case for each example, holding the words, the tool's type name, the expected values, the names of the values expected empty, and the text the response should contain; a case for `add 4 units` expects `kind` and `time` empty; there are at least thirty.
    - Stream: 1
    - Requirements: [7.1](requirements.md#7.1)
  - [ ] 15.2. Implement `ScriptCase`, the suite and `make test-siri` <!-- id:bmes0x6 -->
    - `ScriptCase` in `Packages/MedataKit/Sources/Voice/RequestCatalogue.swift`, since the Mac's report prints the same form.
    - `MedataUITests/SiriScript.swift`, the whole file inside `#if canImport(SiriEvaluations)`: a serialized Swift Testing suite building one `SiriScenario` for each case (`UserTurn`, `Calls` with `IntentDefinitions(bundleIdentifier:)`, `SiriResponse(.contains(…))`), run through `SiriService.run(scenario:)`, expecting `.intentsAllPass` and `.siriResponseAllPass`, and printing for each failed case whether no tool was called, another tool or other values were, or the response lacked the line.
    - `Makefile`: `test-siri` builds the trial copy for `DEVICE` and runs only this suite three times; `test-ui` gains `-skip-testing:MedataUITests/SiriScript`. `Config/scripts/tests/` gains a test that `make -n test-siri` names the suite, the device and three runs.
    - The suite is not run here. `make test-ui` passes as before.
    - Blocked-by: bmes0x5 (Write tests for the script's scenarios)
    - Stream: 1
    - Requirements: [7.1](requirements.md#7.1)

## Other specs and documents

- [ ] 16. What other specs and documents say because of voice <!-- id:bmes0x7 -->
  - Each shared file is edited once, in the subtask that names it, and only by adding voice's lines: the lookup's build edits the same files on another branch.
  - Blocked-by: bmes0x4 (The script), bmes0x1 (The card), bmes0wp (The Voice page of Settings), bmes0we (The pull and the report on the Mac)
  - Stream: 1
  - Requirements: [8.1](requirements.md#8.1), [8.2](requirements.md#8.2), [10.2](requirements.md#10.2), [10.3](requirements.md#10.3), [10.4](requirements.md#10.4), [7.1](requirements.md#7.1), [7.2](requirements.md#7.2)
  - [ ] 16.1. Update the platform and training specs <!-- id:bmes0x8 -->
    - `specs/platform/design.md`: a `Voice` row in the module table (may depend on `Platform`, `Records`, `FoodLookup`) and `Voice` among `MedataKit`'s; `Settings/Voice` in the page inventory; the Launchers row of App target names three launchers and that all three are tools; `Destination` with `speak` and `medata://speak`; `Shared/Dictation/` in the layout; `Destination(url:)`'s test row says seven links.
    - `specs/platform/requirements.md` 6.7: the link list gains the one that opens the entry sheet listening. `specs/platform/visual/components.md`: a row for the amount wheel, `Picker` with `.wheel`.
    - `specs/training/design.md`: `Training/Spoken/`, the `spokenRequests` kind, `PullManifest.spoken`, the `spoken/` folder and table of the corpus, and the first section of `medata notes report`. `specs/training/requirements.md` 15.11: the notes report also lists the spoken requests, as voice 7.3 orders them.
    - State what is true at the commit, with no history.
    - Stream: 1
    - Requirements: [8.1](requirements.md#8.1), [10.3](requirements.md#10.3), [7.2](requirements.md#7.2), [7.3](requirements.md#7.3)
  - [ ] 16.2. Write the agent notes and link them <!-- id:bmes0x9 -->
    - `docs/agent-notes/voice-requests.md` (the description, parser, resolver, drafts, lines), `voice-siri.md` (tools, card, launchers, what `run` is for, every fallback taken in tasks 2.2, 12.2 and 13.2), `voice-dictation.md` (shared dictation, the sheet, the Debug variables), `voice-kept-requests.md` (store, clean-up, pull, report). Update `platform-launchers.md`, `records-entry.md`, `training-notes.md` and `training-outbox.md` where they changed.
    - `docs/CODEBASE.md`, one edit: `Voice` in the module table and the dependency graph, and a `Voice` group of rows in To change something linking the four notes.
    - Blocked-by: bmes0x8 (Update the platform and training specs)
    - Stream: 1
    - Requirements: [10.4](requirements.md#10.4)
  - [ ] 16.3. Write the guide and the phone checks <!-- id:bmes0xa -->
    - `docs/VOICE.md`, for the person using the app: what can be said to Siri with Medata on screen, with examples from `Requests.json`; the three shortcuts and how to make each; the Action button and controls for Speak; dictating on the entry sheet; the `Bolus when no kind is said` switch; undo, adjust and quick adds; what a food said records while the lookup is absent.
    - `docs/VOICE_CHECKS.md`: one numbered check for each Risk and Assumption of the design, in the design's order, then the design's phone checks. Each gives what to set up, the exact words to say or thing to tap, what should happen, and what it means if it does not, with the design's fallback named. The first is `add 4 units` with the switch off, said three times, expecting `Bolus or basal?` and no record; it includes `four and a half units bolus`, `record a muffin`, `record a zzzz`, the card's three buttons, `make test-siri`, the three shortcuts, the trial copy beside Medata, a shortcut with the app not running, `open the camera in Medata` ten times, the Action button, and a slow two-record sentence.
    - Link both from `docs/QUICKSTART.md` or `docs/CODEBASE.md` where the other guides are linked, in the same edit as 16.2 where that is `CODEBASE.md`.
    - Blocked-by: bmes0x9 (Write the agent notes and link them)
    - Stream: 1
    - Requirements: [7.1](requirements.md#7.1), [10.1](requirements.md#10.1), [10.2](requirements.md#10.2), [10.3](requirements.md#10.3)
  - [ ] 16.4. Close the build: changelog, specs index, and the whole suite <!-- id:bmes0xb -->
    - `CHANGELOG.md`: one line under `[Unreleased]`. `specs/README.md`: nothing but the voice row of Closing a spec, where its open tasks are now the last phase only.
    - Run `make lint && make test && make test-ui`; all pass. `git diff integration --stat -- '*Schema*.swift'` shows no change to a `CREATE` statement (8.2).
    - Blocked-by: bmes0xa (Write the guide and the phone checks)
    - Stream: 1
    - Requirements: [8.2](requirements.md#8.2)

## After the lookup is merged

- [ ] 17. Wire the real lookup <!-- id:bmes0xc -->
  - Run only once the lookup's branch is merged into this one: `FoodLookupService`, `FoodMatch.detail`, `FoodAnswerRow`, `MealText.working` and a public `MealState.whole` are then present. Read `specs/lookup/design.md` and `FoodLookup.swift` as they then stand.
  - Blocked-by: bmes0x7 (What other specs and documents say because of voice)
  - Stream: 1
  - Requirements: [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.5](requirements.md#2.5), [3.1](requirements.md#3.1), [3.2](requirements.md#3.2), [9.3](requirements.md#9.3)
  - [ ] 17.1. Write tests over the real lookup <!-- id:bmes0xd -->
    - `Packages/MedataKit/Tests/VoiceTests/`: `VoiceResolver` over a real `FoodLookupService` with the starting presets and the test food database: `a pint` gives the preset's values and the mark; `two pints` doubles them; a food with a usual serving completes with `isStated` false; a volume needs the amount.
    - `MedataTests/VoiceServicesTests.swift`: a recorded food's `detail` holds `lookup`, an array of the one `FoodMatch.detail`, and `FoodMatch(detail:)` of it gives the match back; rounding equals `MealState.whole`. `DictationTests` and `CardIntentTests`: the food's row is `FoodAnswerRow` and a tap shows the working. With `MEDATA_LOOKUP` unset the app answers from the real service.
    - Stream: 1
    - Requirements: [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.5](requirements.md#2.5), [3.1](requirements.md#3.1), [3.2](requirements.md#3.2), [9.3](requirements.md#9.3)
  - [ ] 17.2. Give the app's lookup to voice <!-- id:bmes0xe -->
    - `Medata/App/AppData.swift`: the `VoiceResolver` takes `lookup`. `VoiceResolver` rounds through `MealState.whole`; `Understood.draft` adds the `lookup` key; `RecordCard` and `FoodRows` place `FoodAnswerRow`.
    - Handle any source kind `FoodSource.Kind` has gained: the line says the source's name whatever its kind.
    - Update `docs/VOICE.md` and `docs/agent-notes/voice-requests.md` for a food now being looked up. Run `make lint && make test && make test-ui`.
    - Blocked-by: bmes0xd (Write tests over the real lookup)
    - Stream: 1
    - Requirements: [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.5](requirements.md#2.5), [3.1](requirements.md#3.1), [3.2](requirements.md#3.2), [9.3](requirements.md#9.3)

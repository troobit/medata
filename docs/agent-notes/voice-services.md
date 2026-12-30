# Voice: writing, the line and undo

`VoiceServices` (`Medata/App/Voice/VoiceServices.swift`) is what a spoken request is written, read back and undone through, and what saves a quick add from a record, and `VoiceJournal` (`Packages/MedataKit/Sources/Voice/VoiceSettings.swift`) is the list of what voice wrote last. The entry sheet's dictation gives it the records it saves ([voice-dictation.md](voice-dictation.md)), and the tools write through it ([voice-tools.md](voice-tools.md)). Spec: [specs/voice](../../specs/voice/design.md#writing-through-siri); reading and resolving a request are in [voice-requests.md](voice-requests.md), and what developer mode keeps of each request in [voice-kept-requests.md](voice-kept-requests.md).

Numbers such as 5.2 below are criteria of the voice spec, and `Q` numbers rows of its [decision log](../../specs/voice/decision_log.md).

## How it is made

- `MedataApp.init` makes one and registers it with `AppDependencyManager`, beside the router, whether or not the database opened.
- It is given a closure, not the data: each call runs it, and it calls `DataAccess.open`, so a call made before the first unlock after a restart throws `VoiceFailure.noData` and the next one tries again (Q42).
- The closure gives a `VoiceServices.Source`: the `EntryServices` the entry sheet writes through, `RecordDeletion`, `AppData.voice`, and the `SpokenRequestStore` of `TrainingServices`. `MedataApp.entry(over:)` makes the `EntryServices` for the sheet and for voice, so the two cannot write differently.
- `AppData.voice` is a `VoiceData`: the `VoiceSettings.Store`, the `VoiceJournal` and one `VoiceResolver` over the app's presets and clock. Its lookup is nil, so every spoken food resolves to `needs(.carbohydrate)` (2.4). The entry sheet's microphone uses the same resolver. A Debug build given `MEDATA_LOOKUP` has a lookup of fixed answers.
- `MedataApp` puts the one `VoiceServices` in the environment, and `RootTabs` sets the entry sheet's `afterSpokenSave` to its `noted`.
- The router and `EntryPrefill` it takes are for `adjust(_:)`, the hand-over of a record to the Records page's editor ([voice-tools.md](voice-tools.md#the-card)).

## record

`record(_:heard:)` takes a complete request (`Understood`) and returns `Recorded`: the record's `RecordRef`, its line, and a `ScheduleQuestion` where the dose left one.

1. `Understood.draft` makes the values, with the product name and clock of `EntryServices`. It is where a value out of range, a time later than now, or a food of 0 g with no protein or fat throws `EntryError.outOfRange`, before anything is written.
2. A dose goes to `InsulinDoseSaver.save(_:opening: nil, adjust: nil)`: no calculation snapshot, the product name the saver reads from the insulin settings, and the scheduled dose it logs. Anything else goes to `EntryServices.write(_:replacing: nil)`.
3. The record is added to the journal and its line is worded.
4. The request is kept, as `recorded` or, where the write threw, as `failed`.

- **The saver returns no identity.** The stored dose is read back by `EntryServices.stored(_:)` as the newest insulin event at the draft's instant with those units and that kind (Q41). Two doses alike written in the same millisecond would give the later one, which is the one just written.
- **The question is returned, not asked.** `EntryServices.ask` is not called; the tool asks it and confirms through `confirm(_:)`, which is `EntryServices.confirm`.
- **A throw has written nothing and noted nothing in the journal.** Each write is one transaction, and the journal is written after it.
- **`Heard`** carries the route (`siri` or `dictation`) and the values as they arrived, or the dictated text under `text`. The route is in the log line, and both are in the kept request.
- **`abandoned(_:heard:at:)`** keeps a request left at a question. The tools' loop calls it where a question throws.

## The line

The line is worded from the stored row, in the phone's zone:

- A reading, a dose, an activity and a stated intake: `EventText.spoken`.
- A food just looked up: `MealText.spoken(match, carbohydrate:)` with the match the request holds and the stored row's carbohydrate. `Muffin, 160 g: 76 g carbohydrate, CoFID 2021`; `Muffin, 100 g (usual serving): 48 g carbohydrate, CoFID 2021` where no amount was said; with no weight from the source, `Muffin (usual serving): …` or, where a count was said, `Muffin: …` (Q44).
- A food's line and a quick add's (`A pint: 17 g carbohydrate, quick add`) hold no time. Where a time was said, `record` adds it: `…, CoFID 2021, 13:15`.
- A stored intake holds no match, so a food's line read later, by `undo`, is the plain intake's: `48 g carbohydrate, 14:05` (Q43).

## Undo and the journal

- `VoiceJournal` is one JSON array of `RecordRef` under the `UserDefaults` key `voice.recorded`, newest first, at most twenty. `add` of a record already listed moves it to the front. A stored value that cannot be read is an empty list.
- `RecordRef` (`event(UUID)`, `reading(Int64)`) is in `Records/Event.swift`. `EventLog.reading(_:in:)` reads a reading by its `seq`, as `event(_:in:)` reads an event by its identity.
- `noted(_:heard:)` is for a record the entry sheet saved from dictation: it adds the record to the journal and keeps its request as `recorded`, with the route `dictation`, the whole sentence under `text`, the stored value, kind and time, and the plain line of the stored row. The request's name is read from the record (an intake holding `spoken` is `food`, any other `carbohydrate`), and it has no `matched` (Q59). Undo by voice therefore reaches dictated records (Q18).
- `undo(_:)` reads the record, marks its kept request undone, deletes it with `RecordDeletion.delete(.rows(…))` of its `seq`, as a swipe in Records does, takes it off the journal and returns its line as it was. A record that is no longer stored gives nil and leaves the journal too.
- `undoLast()` tries each journal entry from the newest and returns the first that was still stored, so it passes over records deleted in Records and drops their entries. Said twice it removes two.
- A deletion that throws leaves the record, its journal entry and its kept request as they were.
- A scheduled dose the undone dose had logged stays logged, as after any deletion (Q26).

## A quick add from a record

`saveQuickAdd(from:name:)` saves a quick add from a stored meal or intake and returns it as stored (9.1, 9.2). `QuickAddSaving.run` calls it for `SaveQuickAddIntent` ([voice-tools.md](voice-tools.md)); the Records action makes the same preset through `QuickAddName` and saves it from the alert.

- `ref` nil takes the newest of the latest meal and the latest intake, by time. A reading, another event type, or a record no longer stored throws `QuickAddError.noRecord` (Q68).
- The name is the one given, or else `QuickAddName.name(of:)`: an intake's `food` key, or `QuickAddName.make` of the names under a meal event's `foods` key. With neither it throws `QuickAddError.needsName`. A name given is used even where the record has its own.
- `QuickAddName.preset(from:name:)` (`Medata/Shared/Formatters/MealText.swift`) makes the preset: an intake's carbohydrate, protein, fat and alcohol, or a meal event's `value` with no macros. It reads the event alone, so a meal needs no `MealStore` (Q66). `Presets.validated` checks it: a name that is empty or over 40 characters, a meal with no total, or figures out of range throw `EntryError.outOfRange` and nothing is saved.
- The preset has an identity of its own and names no record. The record is not changed.
- An intake of 0 g with protein, fat or alcohol is a preset; a meal of 0 g is not.

## Log lines

Category `voice`, with no value, food or words: `voice.request` (the request's name as `code`, and `route`), `voice.recorded`, `voice.failed` (the error's domain and code), `voice.undone`, `voice.keep_failed`, `voice.cleanup_failed`. An `Understood` intake that holds the words of a food is named `food`, and one that does not `carbohydrate`.

## Tests

- `VoiceJournalTests` (package) runs over a `UserDefaults` suite of its own.
- `MedataTests/VoiceServicesTests` runs on `EntryFixture`'s temporary database, with a journal and switch over its own suite, a `SpokenRequestStore` whose switch is on, and a lookup that gives one answer. It reads the kept requests from `developer/spoken/`. Each kind's stored row is compared field by field with `HandEntry`'s draft for the same values.
- The muffin of the tests holds 47.5 g of carbohydrate in 100 g, so 160 g is 76 g and 100 g is 48 g.
- `MealTextTests` holds the food lines.
- The quick-add tests insert an intake with a `food` key and a meal as its event summarises it (`value` and `foods`), with no meal rows.

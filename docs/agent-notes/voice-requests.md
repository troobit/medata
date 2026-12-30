# Voice: what a sentence means

`Packages/MedataKit/Sources/Voice/` turns words into a record's values, and `Medata/App/Voice/VoiceServices.swift` stores them. The package module imports no AppIntents, Speech or SwiftUI, writes nothing but its own setting and the journal, and its tests run with `swift test --package-path Packages/MedataKit --filter VoiceTests`. The rules are the [voice design's](../../specs/voice/design.md#resolving); numbers such as 1.5 are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/voice/decision_log.md).

## The path

`SentenceParser.parse(text)` gives a `SpokenRequest` for each record of the sentence. `VoiceResolver.resolve(request)` gives `complete(Understood)` or `needs(Missing)`, the one value still to be asked for. A caller that has values and not a sentence, as Siri does, starts at the resolver.

## The description

- `Requests.json` holds the words for each kind, their mishearings and the examples. The parser reads the kind words and the first words of requests that record nothing (`undo`, `open`) from it; `FoodPhrase` and `SpokenTime` hold their own words. A new example is a parser test and a line of the script at once ([voice-siri.md](voice-siri.md#the-script)).
- With the 1.5 switch on, a kind word the file lacks is recorded as a bolus. A word for basal therefore matters more than one for bolus (Q31).

## The parser

- `SpokenWords` cuts the text into words, each with its range in the text, so a food keeps the user's spelling. It reads number words by its own table: `NumberFormatter` reads `twenty four` as 2004.
- Digits that are no single number (`4,5`, `14:05`) are a number that is `nan`. They are still counted, so `4,5 units` has unclear units and not 5.
- The order matters: numbers, then lengths of time, then times, then the cut at `and`. Cutting first breaks `four and a half` and `an hour and ten minutes ago`.
- Swift's `\d` in a `Regex` also matches `½`; use `[0-9]`.
- A dose takes its units only where the part holds one number once the time is taken out (Q33).
- `SpokenRequest` carries a time as words. `SpokenTime.parse` reads them in the resolver, also for words the parser could tell were a time and not which (`yesterday`), which is what makes them asked for.
- `Parsed.parts` holds the single foods of `fish and chips`, for a caller to look up where the whole has no answer. The resolver looks up only the request it is given.

## The resolver

- It reads the clock once for each call, and the switch and the presets at each call.
- `time(of:)`, `kind(_:)` and `SpokenRequest.untimed` give the parts of `resolve` to dictation, which reads the time apart from the rest (Q41).
- A weight for a match that already has one scales the servings (Q44).
- `choosing` answers `whichFood`, `whichQuickAdd` or `amount`, and calls no lookup. `amount` takes the match it is for, which `Missing.amount(of:)` carried (Q32).
- `FoodPhrase.parse` gives a stated carbohydrate of 0 for a figure that no record takes (`40.5 grams of carbs`), so the resolver asks for it and does not look up a food called `carbs`.
- A count multiplies a quick add only where it has no unit, which is the only count the lookup matches a quick add for.
- Empty text for a time, place or name is taken as not said.
- `Understood` is not checked against every range: minutes out of range, or a food over 999 g, are refused by `HandEntry` when the draft is made.

## The draft and the line said

- `Understood.draft(product:now:)` is the only place voice makes a record's values. It calls `HandEntry`, so ranges and the time are checked there and throw `EntryError.outOfRange`; a food of 0 g with no protein, fat or alcohol is refused by the same check.
- An intake's `detail` gains `food` and `spoken`, whose names are in `HandEntry.Key`. `HandEntry.edit` keeps both when the record is edited, and `event.food` reads the name. `SpokenIntake.match` is not written: the draft holds no `lookup` key.
- `EventText.spoken` (`Records/EventText.swift`) words a stored event or reading, not the request, so what is said is what is in the database. An intake reads as a quick add only where it has both the mark `quick add` and a `food`; a tap on a preset stores no name.
- A quick add's line has no time, and a stored record does not say whether its time was spoken. The caller, which has the `Understood`, adds the time where one was said.

## The write and undo

- `VoiceServices` (app target, main actor) is made once in `MedataApp.init` and registered with `AppDependencyManager`. The recording tools write through `record` ([voice-siri.md](voice-siri.md)); the entry sheet notes what it stored through `saved` and `left`. It opens the database through `DataAccess.open()` at each call, so a launch before the first unlock throws `VoiceError.noData` and writes nothing.
- `record` holds no rule: a dose goes through `InsulinDoseSaver.write`, anything else through `EntryServices.write`, and the line is worded from the row the write returned. Nothing after the write can throw. A read back that failed would have a stored dose reported as not recorded, and the user would say it again (Q36).
- `AppData.entry` makes the `EntryServices` that both the entry sheet and voice write through.
- `AppData.lookup` gives the resolver no lookup, except the one a Debug build is given ([voice-dictation.md](voice-dictation.md#debug-launch-environment)), so a spoken food always needs its carbohydrate, quick adds included: the lookup is what finds a quick add by name.
- With developer mode on, `record`, `abandoned` and `undo` keep or mark a copy of the request: [voice-kept-requests.md](voice-kept-requests.md).
- `VoiceJournal` is in `UserDefaults`, so it outlives an erased database, whose new `reading.seq` start at 1 again. Undo therefore passes over a reading that is not marked `manual`, which could be a sensor's.
- `undo` removes the journal entry whether or not the record was still there, but not where the deletion throws. `undoLast` is `undo` down the journal until one gives a record.
- `saveQuickAdd(from:name:)` saves a meal or an intake as a preset, for `SaveQuickAddIntent`, the card and Records. With no record named it takes the meal or intake with the latest time, typed and photographed ones included. `needsName` means the name is to be asked for, and also covers a name given that is empty or over 40 characters.
- The line of an undone food is `48 g carbohydrate, 14:05`, with no name: the record holds no `lookup` key to word the match from.
- Tests: `EntryFixture.voice(lookup:log:)` gives a `VoiceServices` over the test's database. `Log`'s `observer` lets the suite check that no value, food or word is logged.

## Settings

- `Medata/Pages/Settings/Voice/VoiceSettingsPage.swift` writes `VoiceSettings.Store` at each change of the switch, and the resolver reads the store at each call, so a change needs no relaunch.
- `VoiceShortcut` holds the action and the value each set of steps names. `VoiceShortcutTests` holds them to `Requests.json`. The actions are the recording tools ([voice-siri.md](voice-siri.md)).
- Each steps page is a `NavigationLink` with its view, not a `SettingsPage.Row`, so it is not in the path `RootTabs` keeps.
- Identifiers: `VoiceSettingsPage`, `VoiceBolusWhenNoKind`, `VoiceSteps.dose`, `.food` and `.reading` for the rows, `VoiceStepsPage` for the page each opens.

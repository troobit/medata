# Voice: the requests

The `Voice` module of `MedataKit` (`Packages/MedataKit/Sources/Voice/`) holds the part of voice that is neither Apple's nor interface. It depends on `Platform`, `Records` and `FoodLookup`, imports no AppIntents, Speech or SwiftUI, and its tests run with `swift test --package-path Packages/MedataKit --filter VoiceTests`. Spec: [specs/voice](../../specs/voice/design.md).

`Requests.json` also gives each request that has a tool, and each of its values, a `title` and a `description`: what the tool and the value are called and described as to whatever fills them in ([voice-siri.md](voice-siri.md)).

## The description

`Requests.json` is the one description of what can be said (voice 10.4): ten requests, the values each takes, their ranges, the question asked for each value, what the request records, and example sentences. `RequestCatalogue.bundled` is the file decoded once; it traps if the resource is missing or does not decode, which `RequestCatalogueTests` would show first.

- **Ranges are `HandEntry`'s.** `rangesAreHandEntrys` fails if `units`, `grams`, `value` (glucose, in mmol/L, `glucoseTenths` divided by ten) or `minutes` differ from `HandEntry`'s constants. Change a range in `HandEntry` and the file together.
- **Kinds are the records' own.** The keys of a `one of` value's `options` are the raw values of `InsulinKind` and `ActivityKind`; each key is also among its own words. `heardAs` holds mishearings (`bose`, `bolas` for bolus). No word may mean two kinds of one value; a test checks it.
- **Every value has an `ask`**, required or not ([Q32](../../specs/voice/decision_log.md)).
- **The file names no assistant, platform or framework.** `namesNoAssistantOrPlatform` reads the source file and fails on such a word, matched anywhere in the text, so a new example must avoid a word that contains one.

## Examples

Each example is a sentence (`say`), the values it should give (`expect`), and where a required value is missing or out of range, the value asked for (`asks`). A value absent from `expect` was not said.

- A time is `-20 min` (that long before now) or `14:05` (today's), not the words ([Q30](../../specs/voice/decision_log.md)).
- A food's `food` is its words without the amount. The amount is beside it: `grams`, or `count` with a `unit` where one was said. `count`, `unit` and `grams` are not values of the request; they are what `FoodPhrase` reads from the phrase.
- Words (`food`, `place`, `name`, `unit`) are lower case.
- A sentence holding several records is an example of its first request, with the others in `also`, in the order said ([Q31](../../specs/voice/decision_log.md)). Only the entry sheet takes such a sentence.
- A number outside its range is not in `expect`: `70 units bolus` expects the kind and asks for the units.

`expectedValuesFitTheirRequest` checks every expected value against its request's value types and ranges, so an example cannot expect a record `HandEntry` would refuse. Every request has at least three examples and the file at least thirty (7.1).

## Reading a sentence

`SentenceParser.parse` turns dictated text into `SpokenRequest`s by a fixed grammar (`SentenceParser.swift`, with `SpokenTime` and `FoodPhrase`; the request types are in `SpokenRequest.swift`). Siri's tools do not use it: they build a `SpokenRequest` from their values. Both hand a time and a food on as words, which `SpokenTime` and `FoodPhrase` read for either route.

- **Words first.** `SpokenWords.read` lower-cases the text, splits `4u`, `150g` and `2pm`, drops the comma of `1,200`, and turns number words into digits. Everything else reads its output, so `Parsed.words`, a food's phrase, a time and a place are in that form (`2 muffins`, `20 minutes ago`), not as spoken ([Q36](../../specs/voice/decision_log.md)).
- **Number words are read by a table, not `NumberFormatter`** ([Q33](../../specs/voice/decision_log.md)). Its spell-out style reads `twenty five` as 2005. The table reads `twenty five`, `a hundred and fifty`, `twelve hundred`, `six point four` and `four and a half` (4.5). Two numbers side by side (`one fifty`, `six four`) stay two, and a part holding two numbers is no dose or reading.
- **The sentence is cut** at `and`, `then` and commas, after the numbers are read, so the `and` inside a number does not cut.
- **A time is taken from the end of a part first**: the longest run of last words `SpokenTime` reads. `a run twenty minutes ago` is therefore a run with a time and no minutes.
- **Every word must be read** for a part to be a dose, a glucose reading or an activity ([Q34](../../specs/voice/decision_log.md)): the one number, the cue or kind, and a few joining words listed in each function. Anything else makes it a food. This is what keeps `3 glucose tablets` from being a reading of 3.0, and `4 units bolus yesterday` from being a dose at the present. To accept a new wording, add its joining word to that function's list, with a test.
- **Out of range is nil.** Units not whole or outside 1 to 60, glucose outside 1.0 to 30.0, minutes and grams outside 1 to 999 leave the value nil; the request is still of its kind. The ranges are `HandEntry`'s, through `SpokenValue`.
- **Kind words come from the description.** Dose and activity kinds and mishearings are read from `RequestCatalogue`, longest phrase first (`water polo` before `polo`). The cue words of a glucose reading and of a stated carbohydrate are in the parser.
- **Neighbouring foods joined by `and` are one phrase** (`fish and chips`), unless the first has its own time or place. Looking the parts up singly where the joined phrase has no answer is the caller's.
- **No request.** A part with no food in it (`12`, `record`, a time alone) has a nil request and its words. `undo`, `save quick add` and the launcher phrases are not read from a sentence; said to dictation they come back as foods.

`SpokenTime.parse` reads `now`, `N minutes ago`, `an hour ago`, `half an hour ago`, a clock time and an ISO 8601 date and time (with no zone: the zone given). A clock time is today's and may come back later than now; the resolver refuses it. A bare number is a time only after `at`. An hour from 1 to 12 with no `am` or `pm` and no leading zero is the later of its two times of day not later than now ([Q35](../../specs/voice/decision_log.md)): at 14:30, `at half one` is 13:30 and `at 3` is 03:00. `yesterday`, `this morning` and `an hour and a half ago` are not read.

`FoodPhrase.parse` splits the amount from the food: grams (`150 grams of rice`), a count of a unit in the singular (`two slices of toast`, `a glass of milk`, `200 ml of juice`), a bare count (`two muffins`), or none (`a muffin`). A phrase that begins `N grams of carbs` gives `statedCarbohydrate` whatever follows, so stated grams are never looked up as a weight of food. A figure that is not whole (`40.5 grams of carbs`) gives 0, which is outside the range, so the figure is asked for or its field left empty.

## Resolving a request

`VoiceResolver.resolve` (`VoiceResolver.swift`) takes a `SpokenRequest` from either route and gives `complete(Understood)` or `needs(Missing)`: the one value still wanted. It reads the clock, the switch, the presets and the lookup, writes nothing and keeps nothing between calls. The rows of the design's Resolving table are its order.

- **The time is read first**, for every request: words `SpokenTime` cannot read, or an instant later than now, give `needs(.time)` before anything is looked up. White space alone is no time. `time(of:)` gives that instant on its own, nil where none was said or it is refused; the entry sheet reads it for a request that still lacks another value.
- **The switch is read in one place.** `VoiceSettings.Store.read()` is called by `VoiceResolver.kind(said:)`, which `resolve` uses, and only where a dose has no kind, so a kind that is said always wins and a change of the switch applies to the next request (voice 1.5). `VoiceSettings` is one JSON value under the `UserDefaults` key `voice.settings`, and `exportSettings` gives it as one row owned by `voice`.
- **Units are checked before the kind**, so a dose with neither asks for its units first.
- **A stated figure never reaches the lookup**, whether it is a `carbohydrate` request or a food phrase beginning `N grams of carbs`. Grams missing or outside 1 to 999 give `needs(.carbohydrate)` ([Q37](../../specs/voice/decision_log.md)).
- **A food's figures are the match's**: `FoodMatch.carbohydrate`, `protein` and `fat`, each rounded to whole grams half away from zero by the private `whole`, which is `MealState.whole`'s rule. Protein and fat stay nil where the match has none. `SpokenIntake(of:spoken:time:)` is that intake, nil for a match with no amount; the entry sheet makes one after a change of weight. A food of 0 g is complete here; `HandEntry.intake` refuses it later if it has no protein or fat either.
- **No lookup, `.none` and an empty answer** all give `needs(.carbohydrate(food:))` with the food's words without its amount. The app has no lookup until the lookup's service is merged, so every spoken food ends there, unless a Debug build is given `MEDATA_LOOKUP`.
- **Choices.** `.food(match)` uses the match and asks the lookup nothing. `.amount(amount)` replaces the amount said and asks the lookup again with the same food words; a caller holding a chosen match passes that match's food as the phrase so the second answer is the same food. `.quickAdd(preset)` gives the preset's values.
- **A quick add** is a match whose source kind is `.quickAdd`; its `food` is the preset's name, compared exactly. One preset of that name gives its carbohydrate, protein, fat and alcohol with the mark `quick add` and no match; several give `needs(.whichQuickAdd)`; none (deleted meanwhile) leaves the match to be recorded by its own figures. A count of the quick add itself (`two pints`) multiplies each value. Grams, and a count of a measure (`30 ml of`, `two slices of`), change nothing: 30 ml would otherwise record thirty of it ([Q38](../../specs/voice/decision_log.md)).
- **Glucose** is rounded to one decimal place before its range is checked, by `SpokenValue.glucose`, which the parser uses too. An activity's minutes are not checked here: the parser and the tools' ranges keep them in range, and `HandEntry.activity` refuses the rest.

`VoiceResolverTests` uses `FakeLookup`, an actor giving set answers in turn and recording the questions and places it was asked, and a `UserDefaults` suite of its own for the presets and the switch.

## The draft and the line said

`Understood.draft(product:now:)` (`SpokenRequest.swift`) is the only place voice makes a record's values, and it makes them with `HandEntry`: a dose with `HandEntry.insulin` and the product name the closure gives for its kind, an intake with `HandEntry.intake`, a reading with `HandEntry.glucose`, an activity with `HandEntry.activity`. It gives `Draft.event` or, for a glucose value, `Draft.reading`.

- **Every range and the time are `HandEntry`'s checks.** A value out of range or a time later than `now` throws `EntryError.outOfRange`; `draft` checks nothing itself.
- **A time of nil is `now`**, the argument, which is also the instant `HandEntry` compares the time with.
- **An intake's `detail`** holds hand entry's `protein_g`, `fat_g` and `alcohol_std`, and beside them `spoken` (the words of the food) and `food` (the name), each only where the intake has one. The keys are `IntakeKey.spoken` and `IntakeKey.food` in `Records/HandEntry.swift`; `Event.food` reads the name. The `lookup` key of the design is not written: it is `FoodMatch.detail`, which the lookup's service brings.
- **0 g of carbohydrate** is an intake where protein or fat is above 0 or alcohol is given, and is refused otherwise, protein and fat of 0 included ([Q27](../../specs/voice/decision_log.md)).
- **`EventDraft` is not `Equatable`** and makes a new identity each time; `UnderstoodDraftTests` compares the stored fields one by one.

`EventText.spoken` (`Records/EventText.swift`) words a stored event or reading to be said aloud, in a given zone:

| Record | Line |
| --- | --- |
| Insulin | `4 units bolus, 14:05`; `1 unit bolus, 14:05` ([Q39](../../specs/voice/decision_log.md)) |
| Intake | `40 g carbohydrate, 14:05`, whether or not it has a name |
| Intake marked `quick add` that has a `food` | `A pint: 17 g carbohydrate, quick add`, with no time |
| Activity | `Walk, 30 min, 14:05`; `Swim, 14:05` |
| Reading | `6.4 mmol/L, 14:05` |

A preset tapped in the app is marked `quick add` and has no `food`, so it reads as a plain intake. An intake from a looked-up food has a line of its own, `MealText.spoken`, in the app. Any other event type is its `valueLine` and its time. `VoiceServices` is what calls `draft` and `spoken` ([voice-services.md](voice-services.md)).

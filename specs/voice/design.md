# Voice — Design

## Overview

Voice turns a sentence into a record. A sentence reaches Medata in one of two ways: Siri picks one of Medata's *tools* (an action the app offers, with named values Siri fills in from what was said) and hands over the values, or the entry sheet's dictation hands over the text the phone heard. Both become the same value, a `SpokenRequest`, and one resolver fills in what was not said, looks a food up and says what is still missing.

Voice writes nothing by a path of its own. A complete request becomes the draft the entry sheet would make for the same values, and is stored by the writers the sheet uses. What is new is what comes before the write (the tools, the parser, the resolver) and three small things after it: the line Siri says, a list of what voice wrote last, and developer mode's copy of the request.

What can be said is written once, in a data file that names no assistant ([The description](#the-description)). The Siri tools and the dictation parser are both checked against it.

Requirement numbers refer to [requirements.md](requirements.md). The project layout, modules, pages, Settings, `SaveButton`, permissions and logging are those of the [platform design](../platform/design.md); the event log, hand entry and presets are those of the [records design](../records/design.md); a food's figures are the [lookup design's](../lookup/design.md).

## Architecture

### What it builds on

Each row is something the app or its tools already have, and what voice takes from it.

| Existing | Where | What voice takes | What changes there |
| --- | --- | --- | --- |
| `HandEntry`, `EventDraft`, `ReadingDraft` | `Records/HandEntry.swift` | Every draft voice stores, and every range and time check | `intake` takes 0 g of carbohydrate beside protein, fat or alcohol ([records 3.2](../records/requirements.md#3.2)) |
| `EntryServices.write` | `Medata/Pages/Entry/EntryServices.swift` | The one write of an intake, a reading and an activity, for Siri as for the sheet | None |
| `InsulinDoseSaver` | `Dosing/InsulinDoseSaver.swift` | The one write of a new dose, with the scheduled dose it logs | None |
| The entry sheet's forms, `EntryFormModel`, `EntryForm`, `SaveButton` | `Medata/Pages/Entry/`, `Medata/Shared/Components/` | Where a dictated record is shown, adjusted and saved | A form can open on dictated values; the amount form gains the food rows |
| `Dictation`, `Transcriber`, `SpeechTranscription`, `DictationControl`, `DictationObstacle` | `Medata/Pages/Note/Dictation/`, `NoteSheet.swift` | All of hearing: access, the language asset, on-phone transcription, the control and its denied states | They are in `Shared/Dictation/`, as two pages use them. `SpeechTranscription` can be made for short commands, and `Dictation.start` takes an optional rule for the pause that ends it |
| `Presets`, `Preset` | `Records/Presets.swift` | Quick adds: read by name, saved from a record | None |
| `Save as quick-add` and `QuickAddName` | `MealReviewPage.swift`, `Shared/Formatters/MealText.swift` ([estimation 10.14](../estimation/requirements.md#10.14)) | The alert that asks only for a name, and a meal's name | The alert is a shared view, `QuickAddAlert`, so Records can present it |
| `EventText` | `Records/EventText.swift` | `time`, `activityKind` and the number formats of the lines Siri says | Gains `spoken(_:)` for an event and for a reading |
| `MealText` | `Medata/Shared/Formatters/MealText.swift` | `grams` and the lookup's `working(_:)` | Gains `spoken(_:)` for a food |
| `FoodLookingUp`, `FoodMatch`, `FoodMatch.detail(asked:place:)`, `FoodAnswerRow`, `MealState.whole`, the lookup's `Online wait` | [lookup design](../lookup/design.md) | A food's figures, alcohol and volume, their rounding, how a match is kept with a record so that a choice is not asked again, its row, and how long an online answer is waited for | None |
| `RecordDeletion` | `MedataKit/RecordDeletion.swift` | Undo, as a swipe in Records deletes | Runs the kept requests' `cleanUp` with its other removals |
| `EntryPrefill` | `Medata/Shared/EntryPrefill.swift` | The hand-over from `Adjust` to the editor | Gains the record to edit |
| The Records page's editor | `Medata/Pages/Records/RecordsPage.swift` | Where `Adjust` ends | Opens for a record `EntryPrefill` carries |
| `Launcher`, `CaptureIntent`, `LogDoseIntent`, the controls, quick actions and `MedataShortcuts` | `Launchers/`, `MedataWidgets/LauncherControls.swift`, `Medata/App/` | The pattern of a launcher, used whole for Speak | The two intents become tools; a third launcher is added beside them |
| `Destination`, `AppRouter` | `Navigation/` | How a launcher opens the entry sheet | `Destination.speak` |
| `NoteStore`, `CollectedKindStore`, `PullFile`, `PullManifest`, `Outbox` | `Training/` | The form of a developer-mode store: a JSON file each, counted, deleted and listed for a pull as notes are | A `spokenRequests` kind and a list in the manifest |
| `medata pull`, `medata notes report`, the corpus index | `Tools/medata/Sources/MedataTools/Corpus/`, `Derive/NotesReport.swift` | The copy to the Mac and the report | The pull copies the kept requests; the report gains a section |
| `ScheduledDoseStore`, `ReminderScheduler`, Home's scheduled-dose card | `Dosing/` | Nothing: an undone dose is a deleted dose to them | None; no file under `Sources/Dosing/` changes for voice (5.3) |
| `GlucoseSettings` and `exportSettings` | `Glucose/GlucoseSettings.swift` | The form of a settings value: one `Codable` value under one key, given to the export | None |
| `SettingsPage.Row` | `Medata/Pages/Settings/SettingsPage.swift` | The Voice row and its pushed page | One case |
| The trial copy | [training design](../training/design.md#trial-copy) | The app the script is run against | None |
| `MedataUITests` | The app's UI test bundle | The bundle the script is a suite of | One suite, left out of `make test-ui` |

Not used, and why:

- `Note` is not what a kept request is stored as: a note is text the developer wrote about a screen, and a kept request has values, a record and an outcome to be sorted by.
- `IntakeModel.add` is not called for a quick add said by name: it is the preset list's page model. Voice builds the same draft, `HandEntry.intake` with the preset's values and the mark `quick add`.
- `EventText.valueLine` is not the line Siri says: it is written to be read (`12 U`), and Siri speaks it.
- `FoodRow` and `GramEditing` are not the amount form's food rows: they are built on a meal's rows, with split and merge.
- `EntryPrefill` does not carry Speak: the launcher intents are in a package that cannot see it, and run where no scene has set it.

### Module

`Voice` is a module of `MedataKit` holding the part of voice that is not Apple's and not interface: the description, the parser and the resolver. It may depend on `Platform`, `Records` and `FoodLookup`, and is a row of the platform design's [module table](../platform/design.md#package-modules); the `MedataKit` module depends on it. It imports no AppIntents, Speech or SwiftUI, so it builds for the Mac and its tests run with `swift test`. It makes no network request and reads no location, and nothing in [`.swiftlint.yml`](../../.swiftlint.yml) changes for it: an online lookup is the food lookup's own, behind `FoodLookingUp`, and the speech language asset is fetched by the system.

| File in `Sources/Voice/` | Holds | Criteria |
| --- | --- | --- |
| `Requests.json` | The description: every request, its values, their ranges, the question asked for each, what it records, and example sentences | 10.4, 7.1 |
| `RequestCatalogue.swift` | The description decoded, for the parser, the questions and the tests | 10.4 |
| `SpokenRequest.swift` | `SpokenRequest`, `Missing`, `Understood` and the draft an `Understood` gives | 10.4, 1.1, 2.5, 4.1, 4.2 |
| `SentenceParser.swift` | Text to requests, spoken or typed: numbers, kinds, times, amounts, and the split of one sentence into several | 6.2, 6.4, 6.5, 6.6, 4.3, 2.6 |
| `VoiceResolver.swift` | Fills a request in, looks a food up, and says what is missing | 1.2, 1.5, 2.1 to 2.5, 3.1, 4.3, 9.3 |
| `VoiceSettings.swift` | The `Bolus when no kind is said` switch, and `VoiceJournal`, the list of what voice wrote last | 1.5, 5.2 |

Elsewhere in the package:

| Path | Holds | Criteria |
| --- | --- | --- |
| `Records/EventText.swift` | `spoken(_:)`: the line said for a dose, a stated intake, an activity and a reading | 1.3, 4.1, 4.2 |
| `Training/Spoken/SpokenRequestStore.swift` | One kept request, and their store | 7.2 |
| `Training/CollectedKind.swift`, `Training/Outbox/PullManifest.swift` | The `spokenRequests` kind, and the kept requests in the manifest a pull reads | 7.2 |
| `Tools/medata/Sources/MedataTools/Corpus/`, `Derive/NotesReport.swift` | The copy to the Mac, and the report's section | 7.2, 7.3 |

### The app

| Path | What | Criteria |
| --- | --- | --- |
| `Launchers/Intents.swift`, `Launchers/Launchers.swift` | `CaptureIntent` and `LogDoseIntent` as tools, and a third launcher, `SpeakIntent` | 8.1, 10.3 |
| `Medata/App/Voice/RecordingTools.swift` | The seven tools that record, undo and save a quick add | sections 1, 2, 4; 5.2, 9.2, 10.1, 10.2, 10.5 |
| `Medata/App/Voice/CardIntents.swift` | The card and the three intents behind its buttons | 5.1, 9.1 |
| `Medata/App/Voice/VoiceServices.swift` | What the tools work through, registered at launch | 1.1, 1.3, 5.2, 9.2 |
| `Medata/App/MedataShortcuts.swift` | The three launchers as App Shortcuts | 8.1, 10.3 |
| `Medata/Shared/Components/RecordCard.swift`, `QuickAddAlert.swift` | The card's view; the name alert | 1.3, 2.1, 5.1, 9.1 |
| `Medata/Shared/Dictation/` | Hearing, used by the note sheet and the entry sheet | 6.1 |
| `Medata/Pages/Entry/Spoken/` | The model behind the microphone and the typed sentence, the list of several records, and the food rows of the amount form | section 6, 9.3, 10.5 |
| `Medata/Pages/Settings/Voice/` | Voice settings, pushed from Settings; a row of the platform's [page inventory](../platform/design.md#page-inventory) | 1.5, 10.2 |
| `Medata/Pages/Records/` | `Save as quick-add` on a meal's or intake's row, and the editor opened by `Adjust` | 5.1, 9.1 |
| `MedataWidgets/LauncherControls.swift`, `Config/Medata-Info.plist` | The Speak control and quick action | 10.3 |
| `MedataUITests/SiriScript.swift` | The script, run against Siri on the phone | 7.1 |

The recording tools are in the app target, not `Launchers`: they write through the database, which the widgets never open, and the widgets link `Launchers`.

### How a request flows

```mermaid
flowchart TD
    Siri[Siri or a shortcut] -->|values| Tool[A tool in the app]
    Mic[Entry sheet microphone] -->|text| Parser[SentenceParser]
    Tool --> Request[SpokenRequest]
    Parser --> Request
    Request --> Resolver[VoiceResolver]
    Resolver -->|food, amount, place| Lookup[FoodLookingUp]
    Resolver -->|missing| Ask[Siri asks for it / the field is left empty]
    Ask --> Request
    Resolver -->|complete, from Siri| Write[EntryServices.write, InsulinDoseSaver]
    Resolver -->|complete, dictated| Form[The entry sheet's form and its save]
    Form --> Write
    Write --> After[VoiceJournal; SpokenRequestStore in developer mode]
    Write -->|line from the stored record| Out[Siri's card / the sheet closes]
```

Through Siri the record is written as soon as the request is complete (1.1). On the entry sheet the complete request fills the form of its mode, and the form's own save writes it when the user taps (6.2).

## Components and Interfaces

### The description

`Requests.json` is the one description of what voice understands (10.4). It names no assistant, platform or framework, and is a resource of the `Voice` module.

```json
{
  "request": "dose",
  "records": "one insulin event: units, kind, the product name set for the kind",
  "values": [
    { "name": "units", "type": "whole number", "range": [1, 60], "required": true, "ask": "How many units?" },
    { "name": "kind", "type": "one of", "options": { "bolus": ["bolus", "mealtime insulin", "rapid insulin", "correction"], "basal": ["basal", "background insulin", "long-acting insulin"] },
      "required": true, "ask": "Bolus or basal?", "heardAs": { "bolus": ["bose", "bolas"] } },
    { "name": "time", "type": "time not later than now", "required": false, "ask": "When was it?" }
  ],
  "examples": [
    { "say": "add 4 units bolus", "expect": { "units": 4, "kind": "bolus" } },
    { "say": "12 units basal twenty minutes ago", "expect": { "units": 12, "kind": "basal", "time": "-20 min" } },
    { "say": "add 4 units", "expect": { "units": 4 }, "asks": "kind" }
  ]
}
```

| Request | Values (required in bold) | Records | Criteria |
| --- | --- | --- | --- |
| `dose` | **units** 1 to 60, **kind** bolus or basal, time | One insulin event ([records 5](../records/requirements.md#5.1)) | 1.1, 1.2 |
| `food` | **food** as said, with its amount; place; time | One intake event, its carbohydrate, protein and fat from the lookup | 2.1, 2.2, 2.5, 3.1 |
| `carbohydrate` | **grams** 1 to 999, name, time | One intake event with that figure | 2.3 |
| `glucose` | **value** 1.0 to 30.0 mmol/L, time | One `bgl` reading ([records 6](../records/requirements.md#6.1)) | 4.1 |
| `activity` | **kind** of the seven, minutes 1 to 999, time | One activity event ([records 7](../records/requirements.md#7.1)) | 4.2 |
| `undo` | none | Removes the last record voice wrote | 5.2 |
| `save quick add` | name | One quick add from the last meal or intake | 9.2 |
| `capture`, `log dose`, `speak` | none | Nothing; each opens a page | 8.1, 10.3 |

The ranges are those of `HandEntry`, and a package test fails if the file and `HandEntry` differ. The file is followed in three places, each held to it by a test ([Testing Strategy](#testing-strategy)):

- **The tools.** The file gives each request that has a recording tool, and each of its values, a `title` and a `description` ([Q71](decision_log.md)). A tool's title, description, value names, value descriptions, ranges and synonyms are written in Swift, because the system reads them when the app is built, and a test compares each with the file. A tool's questions are read from the file as it runs ([Q72](decision_log.md)).
- **The parser.** It reads its kind words, mishearings and questions from `RequestCatalogue` at run time.
- **The script.** Every example is a line of the parser's test and of the script run against Siri (7.1).

```swift
public struct RequestCatalogue: Decodable, Sendable {
    public static let bundled: RequestCatalogue           // Requests.json, decoded once
    public var requests: [Described]
    public func described(_ name: String) -> Described?
    public struct Described: Decodable, Sendable { public var request, records: String; public var title, description: String?; public var values: [Value]; public var examples: [Example] }
    public struct Value: Decodable, Sendable { public var name, type: String; public var title, description: String?; public var range: [Double]?; public var options, heardAs: [String: [String]]?; public var required: Bool; public var ask: String }
    public struct Example: Decodable, Sendable { public var say: String; public var expect: [String: Detail.Value]; public var asks: String? }
}
```

### A request and what it lacks

```swift
public enum SpokenRequest: Equatable, Sendable {
    case dose(units: Int?, kind: InsulinKind?, time: String?)
    case food(phrase: String, place: String?, time: String?)
    case carbohydrate(grams: Int?, name: String?, time: String?)
    case glucose(value: Double?, time: String?)
    case activity(kind: ActivityKind?, minutes: Int?, time: String?)
}

/// The one value a request still needs. Siri asks for it alone; the sheet leaves its field empty.
public enum Missing: Equatable, Sendable {
    case units, kind, glucose, activityKind
    case time(said: String)                    // not understood, or later than now
    case whichFood([FoodMatch])                // lookup 2.4
    case amount(of: FoodMatch)                 // no usual serving, or a volume, and no weight said (lookup 2.3)
    case carbohydrate(food: String)            // no source has the food (2.4), or the stated grams are missing or outside 1 to 999
    case whichQuickAdd([Preset])               // several share the name (9.3)
}

/// A request with everything it needs.
public enum Understood: Equatable, Sendable {
    case dose(units: Int, kind: InsulinKind, time: Date?)
    case intake(SpokenIntake)
    case glucose(value: Double, time: Date?)
    case activity(kind: ActivityKind, minutes: Int?, time: Date?)

    /// What the entry sheet would write for the same values: `HandEntry`'s draft, at `time` or at `now`.
    /// Throws `EntryError.outOfRange` as `HandEntry` does. A dose gives the draft of its event; its write is the saver's.
    public func draft(product: (InsulinKind) -> String?, now: Date) throws -> Draft
    public enum Draft: Sendable { case event(EventDraft), reading(ReadingDraft) }
}

public struct SpokenIntake: Equatable, Sendable {
    public var carbs: Int                      // `MealState.whole(match.carbohydrate)` for a food
    public var protein: Int?, fat: Int?        // for a food, `match.protein` and `match.fat` through `MealState.whole`; nil where the source gives none (2.5)
    public var alcohol: Double?                // a quick add's, or the standard drinks the lookup's answer gives (2.7)
    public var name: String?                   // the food matched, or the quick add's name
    public var mark: String                    // HandEntry.manual, or HandEntry.quickAdd for a quick add
    public var match: FoodMatch?               // nil for a stated figure or a quick add
    public var spoken: String?                 // the words of the food, as received (3.2)
    public var time: Date?

    /// An intake of a looked-up food: the match's figures in whole grams. Nil where the match has no amount.
    public init?(of match: FoodMatch, spoken: String?, time: Date?)
}
```

A time is carried as the words received until it is resolved, so one parser reads it for Siri and for dictation. A `time` of nil is the instant of storing (4.3).

`draft` is the only place voice makes a record's values, and it makes them with `HandEntry`:

| Understood | Draft | Criteria |
| --- | --- | --- |
| `dose` | `HandEntry.insulin`, with the product name set for the kind | 1.1 |
| `intake` | `HandEntry.intake` with the intake's values and mark, and its voice keys added to `detail` ([Data Models](#data-models)) | 2.1 to 2.3, 2.5, 3.2, 9.3 |
| `glucose` | `HandEntry.glucose` | 4.1 |
| `activity` | `HandEntry.activity` | 4.2 |

`HandEntry.intake` takes carbohydrate from 0 where protein, fat or alcohol is given, and from 1 otherwise ([records 3.2](../records/requirements.md#3.2)); `Presets.validated` follows, as it checks through the same function ([records 4.1](../records/requirements.md#4.1)). A food with 0 g of carbohydrate whose source gives no protein, no fat and no alcohol is therefore refused, and nothing is recorded: a zero is not written in place of a figure the source does not have ([product rule 10](../README.md#product-rules), [Q27](decision_log.md)).

### Resolving

```swift
public enum Resolution: Equatable, Sendable {
    case complete(Understood)
    case needs(Missing)
}

public struct VoiceResolver: Sendable {
    public init(lookup: (any FoodLookingUp)?, presets: Presets, settings: VoiceSettings.Store, now: @escaping @Sendable () -> Date, zone: @escaping @Sendable () -> TimeZone = { .current })
    public func resolve(_ request: SpokenRequest, choosing: Choice? = nil) async -> Resolution
    /// The instant of the time a request states; nil where none was said or it cannot be the record's.
    public func time(of request: SpokenRequest) -> Date?
    public enum Choice: Equatable, Sendable { case food(FoodMatch), quickAdd(Preset), amount(FoodAmount) }
}
```

`resolve` reads the clock, the switch, the presets and the lookup, and writes nothing. The first row that applies gives its result:

| Request | Rule | Result | Criteria |
| --- | --- | --- | --- |
| any | A time was said and `SpokenTime.parse` gives nil or an instant later than now | `needs(.time)` | 4.3 |
| `dose` | Units absent, not a whole number, or outside 1 to 60 | `needs(.units)` | 1.2 |
| `dose` | Kind absent and the switch is on | Kind is bolus | 1.5 |
| `dose` | Kind absent and the switch is off | `needs(.kind)` | 1.2 |
| `carbohydrate` | Grams absent or outside 1 to 999 | `needs(.carbohydrate)`, with the name given, or no words | 2.3, 6.5 |
| `carbohydrate` | Otherwise | An intake of that figure, marked `manual`; the lookup is not called | 2.3 |
| `food` | The phrase states carbohydrate itself (`40 grams of carbs`) | As the two rows above | 2.3 |
| `food` | Otherwise | `FoodPhrase.parse` splits the amount from the food, and `lookup.answers(to:at:)` is called with the one question and the place | 3.1 |
| `food` | The answer is `.choice` and none is chosen | `needs(.whichFood)`. Voice remembers no choice: the record of the food chosen is what the lookup answers the same words from next time ([lookup 3.4](../lookup/requirements.md#3.4)) | 2.1 |
| `food` | The answer is `.none`, or the app has no lookup | `needs(.carbohydrate)` | 2.4 |
| `food` | The match's source is a quick add | The presets whose name is the match's food: one gives its values, several give `needs(.whichQuickAdd)`, and none leaves the match to the rows below | 9.3 |
| `food` | The match has no amount | `needs(.amount)` | [lookup 2.3](../lookup/requirements.md#2.3) |
| `food` | Otherwise | An intake of the match's carbohydrate, protein and fat, each through `MealState.whole`, with the match, and the answer's alcohol: `FoodMatch.alcohol` in grams ÷ 10, to one decimal place, in hand entry's own `alcohol_std`, and absent where it rounds to 0 ([lookup 2.8](../lookup/requirements.md#2.8)). A food of 0 g of carbohydrate is an intake like any other | 2.1, 2.2, 2.5, 2.7 |
| `glucose` | Value absent or outside 1.0 to 30.0 | `needs(.glucose)` | 4.1 |
| `activity` | Kind absent | `needs(.activityKind)` | 4.2 |

- **Whole units (1.2).** The parser gives no units for `four and a half units`. Siri's `units` value is an `Int`, so a fraction can reach Medata only as a whole number Siri made of it; its description tells Siri to leave the value empty for a fraction, and the script holds that example ([Risks](#risks-and-assumptions)).
- **A kind that is said always wins (1.5).** The switch is read only where `kind` is nil. It is read in `resolve`, which Siri, a shortcut and dictation all pass through, so the three cannot differ.
- **Amounts.** `FoodPhrase.parse("two muffins")` gives the food `muffins` and `FoodAmount.count(2, of: nil)`; `150 grams of rice` gives `rice` and `.grams(150)`; `two slices of toast` gives `toast` and `.count(2, of: "slice")`; `a muffin` gives `muffin` and no amount, for which the lookup gives one usual serving with `isStated` false (2.2). A measure is passed as its count and the unit's word, and the lookup decides what the word is (2.6, [lookup 1.3](../lookup/requirements.md#1.3)): `a pint of Guinness` is `guinness` and `.count(1, of: "pint")`, `half a pint of lager` is `lager` and `.count(1, of: "half pint")`, `200 ml of milk` is `milk` and `.count(200, of: "ml")`, `a glass of milk` is `milk` and `.count(1, of: "glass")`. A bare `a pint` has no food after it and is looked up whole, which finds the quick add. Voice holds no table of volumes and no density. Where the lookup gives the amount as missing, as for a volume of a solid, the weight is asked for. Voice does no arithmetic on a food: the figures are `FoodMatch.carbohydrate`, `protein` and `fat`, rounded by `MealState.whole`, all the lookup's own ([lookup 2.5](../lookup/requirements.md#2.5), [2.6](../lookup/requirements.md#2.6)). A `.choice` can hold a match with no amount; once that one is chosen, its amount is the next thing missing.
- **A quick add (9.3).** The lookup's first source is the user's quick adds by name ([lookup 3.1](../lookup/requirements.md#3.1)), and its match carries the quick add's name as `food` ([lookup design](../lookup/design.md#the-interface)), so a quick add's name needs no rule of its own to be found. The record takes the preset's carbohydrate, protein, fat and alcohol and the mark `quick add`, as a tap on it gives ([records 4.3](../records/requirements.md#4.3)). Where a count of the quick add was said (`two pints`), each value is multiplied by it: the count is the one `FoodPhrase` reads from the phrase, carbohydrate, protein and fat are rounded to whole grams and alcohol to one decimal place. A weight said of a quick add, or a count of a measure (`30 ml of`, `two slices of`), changes nothing, as a quick add has neither ([Q38](decision_log.md)).
- **A time** of white space alone is no time said. A request whose time is refused is not looked up.
- **A choice.** `choosing: .food` takes that match and asks the lookup nothing. `choosing: .quickAdd` gives that preset's values. `choosing: .amount` puts the amount in place of the one said and asks the lookup again, so the figure is still the lookup's; the resolver keeps nothing between calls, and a caller that has a match chosen already gives its food's name as the phrase.
- **Rounding.** A glucose value is rounded to one decimal place, half away from zero, before its range is checked.

```swift
public enum SpokenTime {
    /// `now`, `twenty minutes ago`, `20 min ago`, `an hour ago`, `half an hour ago`, `at 14:05`, `at 2 pm`, `at half one`,
    /// and an ISO 8601 date and time, which Siri may give in place of the words; one with no zone is in `zone`.
    /// A clock time is today's, so one later than now is returned as later and refused by the resolver. An hour
    /// from 1 to 12 with no `am` or `pm` and no leading zero is the later of its two times of day that is not
    /// later than now (Q35). Nil where the words are none of these.
    public static func parse(_ words: String, now: Date, zone: TimeZone) -> Date?
}

public enum FoodPhrase {
    public static func parse(_ phrase: String) -> (question: FoodQuestion, statedCarbohydrate: Int?)
}
```

Number words are read by a table of voice's own, `SpokenWords` ([Q33](decision_log.md)), and an ISO time by `Date.ISO8601FormatStyle`; the phrases around them are voice's own. Two numbers side by side (`one fifty`) stay two numbers and are no value. A phrase that begins by stating carbohydrate (`40 grams of carbs for the pasta`) gives the stated figure whatever follows it, so those grams are never taken as a weight of food. A stated figure that is not whole (`40.5 grams of carbs`) is outside the range, and is asked for.

### Writing through Siri

```swift
/// What the tools work through. `MedataApp.init` registers one with `AppDependencyManager`, beside the router.
/// `VoiceData` is `AppData`'s `voice` member: the `VoiceSettings.Store`, the `VoiceJournal` and the `VoiceResolver`.
@Observable final class VoiceServices {            // main-actor, as the app target's types are
    /// `open` gives the app's data, opening the database where it is not open yet; nil where it cannot be.
    init(router: AppRouter, prefill: EntryPrefill, open: @escaping () -> Source?)
    struct Source { var entry: EntryServices; var deletion: RecordDeletion; var voice: VoiceData }

    /// The resolver over the app's lookup and presets. Throws where the database cannot be opened.
    func resolver() throws -> VoiceResolver
    /// Writes the record, notes it, and reads its line back.
    func record(_ understood: Understood, heard: Heard) async throws -> Recorded
    /// Nil where voice has written nothing that is still stored.
    func undoLast() async throws -> Recorded?
    func undo(_ ref: RecordRef) async throws -> Recorded?
    /// `ref` nil: the stored meal or intake with the latest time. Throws `QuickAddError.needsName` where the record has no name and none is given, and `noRecord` where there is no such meal or intake.
    func saveQuickAdd(from ref: RecordRef?, name: String?) async throws -> Preset
    func abandoned(_ request: SpokenRequest, heard: Heard, at missing: Missing?)
}

/// A stored record of either table, as the entry sheet's `Record` names one, without its values.
public enum RecordRef: Hashable, Codable, Sendable { case event(UUID), reading(Int64) }    // in `Records`, so `Voice`, `Training` and the app share it

struct Recorded: Equatable {
    let ref: RecordRef
    let line: String                           // `4 units bolus, 14:05`
    let question: ScheduleQuestion?            // dosing 11.10
}

struct Heard: Equatable {
    var route: Route                           // .siri, .dictation or .typed; a kept request stores it as `SpokenRequestRecord.Route`
    var received: [String: Detail.Value]       // the values or the text, as they arrived
}
```

`record` holds no rule of its own:

1. `understood.draft(product:now:)`, with the product name the insulin settings give and the app's clock.
2. A dose is stored by `InsulinDoseSaver.save(_:opening: nil, adjust: nil)`, as the insulin form stores one: no calculation snapshot ([dosing 9.3](../dosing/requirements.md#9.3)), and the scheduled dose it logs, if any ([dosing 11.9](../dosing/requirements.md#11.9)). The saver returns no identity, so the stored dose is read back as the newest insulin event of that instant, units and kind ([Q41](decision_log.md)). Anything else is stored by `EntryServices.write(_:replacing: nil)`, as the other forms store theirs.
3. `VoiceJournal.add`, and the kept request while developer mode is on.
4. The stored event or reading is read and worded.

- **The line is read back (1.3, 1.4).** It states what is in the database, not what was asked for, and a throw from the write gives no line.
- **Undo** is `RecordDeletion.delete(.rows(…))` with the record's `seq`, as a swipe in Records, so everything that belongs to the record goes with it. It returns the line of the record removed, read before the delete (5.2). `Undo` removes the dose and nothing else (5.3): a scheduled dose the undone dose had logged stays logged, its reminder is not renewed and its card on Home does not come back, as after any deletion ([dosing 11.11](../dosing/requirements.md#11.11), [Q26](decision_log.md)). Nothing in the scheduled-dose or reminder logic is changed or called for voice.
- **A quick add from a record (9.1, 9.2)** is `Presets.save` of a `Preset` holding an intake's carbohydrate, protein, fat and alcohol, or a meal's displayed total with no macros ([records 4.7](../records/requirements.md#4.7)). A meal's total and foods are read from its event ([Q66](decision_log.md)). The name is the one given, or the record's own: an intake's `food` key, or for a meal `QuickAddName.make` of its foods, as the meal review fills it in. The preset names no record.

The line comes from two functions beside the texts they share words with:

| Record | Function | Line |
| --- | --- | --- |
| Insulin | `EventText.spoken(_ event: Event, zone:)` | `4 units bolus, 14:05` |
| Intake, stated figure | the same | `40 g carbohydrate, 14:05` |
| Intake, quick add | the same | `A pint: 17 g carbohydrate, quick add` |
| Activity | the same | `Walk, 30 min, 14:05`; `Swim, 14:05` |
| Glucose | `EventText.spoken(_ reading: Reading, zone:)` | `6.4 mmol/L, 14:05` |
| Intake from a food, amount said | `MealText.spoken(_ match: FoodMatch, carbohydrate: Int)` | `Muffin, 160 g: 76 g carbohydrate, CoFID 2021` |
| Intake from a food, usual serving | the same | `Muffin, 100 g (usual serving): 48 g carbohydrate, CoFID 2021` |
| Intake from a food whose source gives no weight | the same | `Muffin (usual serving): 48 g carbohydrate, CoFID 2021`; `Muffin: 96 g carbohydrate, CoFID 2021` where a count was said ([Q44](decision_log.md)) |
| Intake from a drink by volume (2.6) | the same | `Stout, Guinness, 568 ml (574 g): 18 g carbohydrate, CoFID 2021` |

One unit is said as `1 unit bolus` ([Q39](decision_log.md)). A stated intake's line does not say a name given with it. An event of any other type is worded by its `valueLine` and its time.

A food's line states its carbohydrate alone; its protein and fat are stored and not said. Its match is the one the request holds as it is recorded, its carbohydrate is the stored row's, its grams are worded by `MealText.grams`, its volume is `MatchedAmount.millilitres` where the lookup set one, and its source is `FoodSource.name`. A food read again later, as undo reads it, is worded as a plain intake ([Q43](decision_log.md)). Times are `EventText.time`. A record whose time was said ends with that time in every case: `record` adds it to a food's line and to a quick add's, which hold none.

### Which records voice wrote

```swift
public struct VoiceJournal: Sendable {
    public init(defaults: UserDefaults = .standard)
    public func add(_ ref: RecordRef)
    public func remove(_ ref: RecordRef)
    public func newestFirst() -> [RecordRef]
}
```

One JSON array under the `UserDefaults` key `voice.recorded`: the identities of the twenty records voice wrote last, by any route. Nothing the app has says this already: a reading has no `detail` in which to say that voice wrote it, and its mark is `manual` like a typed one's. `undoLast` takes the newest entry whose record is still stored and drops the entries it passes, so `undo` said twice removes two records. Twenty is as far back as undoing by voice reaches; an older record is deleted in Records.

### What the tools are

Each tool is a struct in the app target with `@AppIntent(.tool)`, a title, a description, and a title and description on each value, all as the description file gives them. Every recording tool has `supportedModes = .background`, so it runs with the app closed or behind another and opens nothing, and has a parameter summary, so that it reads as a sentence in the Shortcuts app (10.2).

Medata adds no confirmation of its own (1.1): no tool calls `requestConfirmation`, and none sets an authentication policy. Siri may still ask before it runs a tool, by a rule of its own that an app cannot switch off; that question is Siri's, and it is the first thing checked on the phone ([Risks](#risks-and-assumptions)).

The trait is the only part of a tool that belongs to the new Siri. Without it each is an ordinary App Intent, which the Shortcuts app runs as an action and asks for values as it has since App Intents began. So a named shortcut records with no part of Siri's custom app actions (10.5), and every question below is put by an API that works in a shortcut's run as in Siri's.

```swift
@AppIntent(.tool)
struct AddInsulinDoseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add insulin dose"
    static let description = IntentDescription("Records an insulin dose the person has taken …")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Units", description: "The number of whole units of insulin, from 1 to 60. Leave empty where a fraction was said.", inclusiveRange: (1, 60), requestValueDialog: "How many units?")
    var units: Int
    @Parameter(title: "Kind", description: "Bolus or basal, only where the person said which. Leave empty otherwise.")
    var kind: InsulinKindSpoken?
    @Parameter(title: "Time", description: "When it was taken, in the person's words, such as twenty minutes ago. Leave empty for now.")
    var time: String?

    @Dependency private var voice: VoiceServices
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent
}
```

| Tool | Values | Criteria |
| --- | --- | --- |
| `AddInsulinDoseIntent` | `units: Int` (1 to 60), `kind: InsulinKindSpoken?`, `time: String?` | 1.1 to 1.5 |
| `RecordFoodIntent` | `food: String`, `place: String?`, `time: String?`, `carbohydrate: Int?` (1 to 999), which only the tool's own question fills | 2.1, 2.2, 2.4, 2.5, 2.6, 3.1, 9.3 |
| `AddCarbohydrateIntent` | `grams: Int` (1 to 999), `name: String?`, `time: String?` | 2.3 |
| `RecordGlucoseIntent` | `value: Double` (1.0 to 30.0), `time: String?` | 4.1 |
| `RecordActivityIntent` | `kind: ActivityKindSpoken`, `minutes: Int?` (1 to 999), `time: String?` | 4.2 |
| `UndoLastRecordIntent` | none | 5.2 |
| `SaveQuickAddIntent` | `name: String?` | 9.2 |
| `CaptureIntent`, `LogDoseIntent`, `SpeakIntent` | none; `supportedModes = .foreground` | 8.1, 10.3 |

`InsulinKindSpoken` and `ActivityKindSpoken` are `nonisolated enum`s conforming to `AppEnum`, with the synonyms of the description file. The tool structs are not `nonisolated`, as each holds mutable `@Parameter` properties.

**No figure from Siri on the food tool.** `RecordFoodIntent` has no value for a weight, and its `carbohydrate` value is never read as it arrives: its description tells Siri to leave it empty, and `perform` takes a figure only as the answer to its own question, where no source has the food (2.4). So nothing but the lookup or the user can supply a figure ([lookup, Non-Goals](../lookup/requirements.md#non-goals)). The amount travels inside `food`, in the user's words, and Medata parses it.

Every recording tool's `perform` is the same loop:

1. Build the `SpokenRequest` from the values.
2. `resolve`. On `needs`, ask for that value alone, as the table below says, put the answer in, and resolve again (1.2). A question the user abandons throws out of `perform`; `abandoned` keeps the request, and nothing is recorded. A request that ends at a value the tool has no question for is kept in the same way.
3. On `complete`, `voice.record`. A throw returns the dialog `Nothing was recorded.` and no card (1.3).
4. Return the line as the dialog, and the card. Each run of a tool stores one record and says one line, so of a sentence holding several records Siri says a line for each one it ran a tool for, and nothing for one it did not (4.4).
5. Where the record left a `ScheduleQuestion`, ask it with `requestChoice` (`Yes`, `No`); `Yes` confirms it through `ScheduledDoseStore.confirm`, as the app's own alert does ([dosing 11.10](../dosing/requirements.md#11.10)). No answer changes nothing.

| Missing | How Siri asks | Criteria |
| --- | --- | --- |
| Units, glucose value, activity kind, grams | The system asks before `perform`, with the value's `requestValueDialog`; a value outside `inclusiveRange` is asked for again | 1.2 |
| Kind | `$kind.requestValue("Bolus or basal?")` | 1.2 |
| Time | `$time.requestValue("When was it?")` | 4.3 |
| Which food | `requestChoice(between:dialog:)`, one option for each match, titled with its line (`Blueberry muffin, 110 g: 52 g`), best first, under `Which one?` | 2.1 |
| Amount | `$food.requestValue("How much <food>? Say its weight, such as 150 grams.")`; an answer that is an amount alone is put with the food already matched | 2.2 |
| Carbohydrate | `$carbohydrate.requestValue("No source has <food>. How many grams of carbohydrate?")`, inside the one tool; the answer is recorded under the food's name, as a stated figure is | 2.4 |
| Which quick add | `requestChoice`, each option titled `<name>, <carbohydrate> g` | 9.3 |

`UndoLastRecordIntent` calls `undoLast` and says `Removed: 4 units bolus, 14:05`, or `Nothing to undo.` (5.2). `SaveQuickAddIntent` calls `saveQuickAdd(from: nil, name:)`, asks `What should it be called?` on `needsName`, and says `Saved: Muffin, 48 g carbohydrate` (9.2).

A tool's `perform` only reads its values and calls a static `run(_:through:)` that takes the `VoiceServices`, because a dependency can be read only while the system runs the tool; the tests call `run`. A tool can run in a launch that has no scene. `VoiceServices` opens the database through the closure it is given, which calls `DataAccess.open` as a background refresh does ([Q42](decision_log.md)); the `EntryServices` it writes through is made by the one function that makes the entry sheet's. Where the phone has not been unlocked since it restarted, the database cannot be opened, the tool says `Nothing was recorded.`, and nothing is written.

### Siri without the app's name

- **On screen (10.1).** Siri offers an app's tools without its name while the app is in the foreground. Nothing in Medata is needed for this beyond the tools.
- **From anywhere else (10.2).** The tools are actions in the Shortcuts app. The user makes a shortcut holding one action, leaves the value to be asked for set to `Ask Each Time`, and names it; saying the name to Siri runs it, and Siri asks for that value alone. A dose with no kind set follows 1.5 or is asked for, as from Siri. Voice settings shows the steps for each of four shortcuts, with the action to choose and the value to leave open: a dose (`Add insulin dose`, Units), a food (`Record food`, Food), a meter reading (`Record glucose`, Value) and an activity (`Record activity`, Kind).
- **Without Siri's custom actions (10.5).** Where they are not offered, two ways in remain, each taking every kind of record: the four shortcuts, which are ordinary App Intents run by the Shortcuts app, and dictation or a typed sentence on the entry sheet, which uses nothing of Siri. Both are built and checked before the tools are tried through Siri ([Order of building and checking](#order-of-building-and-checking)).
- **Speak (10.3).** `SpeakIntent` is a third launcher, made as the two there are: a `Launcher.speak` whose destination is `Destination.speak`, an intent in `Launchers`, a `ControlWidget` for Control Centre and the Lock Screen, an app-icon quick action in the Info.plist, and an App Shortcut, which is what the Action button is set to. `AppRouter.open(.speak)` presents the entry surface and sets `listens`.
- **Capture and Log dose (8.1).** Once an app has any tool, Siri no longer runs its App Shortcuts' phrases. `CaptureIntent` and `LogDoseIntent` therefore carry `@AppIntent(.tool)` and a description each (`Opens Medata's camera to photograph a meal`), and still open their pages by Siri. Nothing else about them changes, and the `AppShortcutsProvider` stays, for Spotlight, Shortcuts and the Action button.

### The card

The card is what Siri shows beside what it says. The result of a recording tool carries `.result(dialog:snippetIntent:)` with a `RecordCardIntent`: a `SnippetIntent`, an intent whose only work is to give the system a view to show, and which the system runs again after one of the view's buttons has been used. It holds the record's reference as a string, and the line said of it ([Q76](decision_log.md)). Its `perform` reads the record and returns `RecordCard`, a SwiftUI view in `Shared/Components`:

- the line, and for a food the lookup's `FoodAnswerRow`, whose tap shows the working ([lookup 2.5](../lookup/requirements.md#2.5));
- `Undo`, a `Button(intent: UndoRecordIntent(record:))`, which calls `undo(_:)`; the system then runs `RecordCardIntent` again, which finds no record and shows `Removed` (5.1);
- `Adjust`, a `Button(intent: AdjustRecordIntent(record:))`, whose `supportedModes` is `.foreground`: it gives the record to `EntryPrefill` and selects the Records tab, and the Records page presents its editor on that record ([records 8.1](../records/requirements.md#8.1)) with its own `.pageSheet`, once nothing else is presented over the tabs ([Q77](decision_log.md)) (5.1);
- on an intake, `Save as quick-add`, a `Button(intent: SaveRecordAsQuickAddIntent(record:))`, which saves the quick add under the record's name in the one tap, or asks `What should it be called?` where it has none (9.1).

The three button intents and the card intent are not tools and have `isDiscoverable` false, so they appear nowhere but on the card.

In Records, a meal's or an intake's row has the leading swipe action `Save as quick-add` ([Q67](decision_log.md)), which presents `QuickAddAlert`: the meal review's alert, with the name filled in where the record has one and `Save` disabled while the name is not one a preset may have (9.1).

### Dictation on the entry sheet

The entry sheet's toolbar has `DictationControl` in every mode of a new entry, whether developer mode is on or off (6.1). It is absent from the editor of a stored record.

```swift
@Observable final class SpokenEntryModel {
    func pause(after heard: String) -> Duration  // 0.8 s where the parser reads `heard` as complete, 2 s otherwise
    enum State: Equatable {
        case idle
        case listening(heard: String)
        case resolving(heard: String)
        case understood(heard: String, items: [Item])
    }
    struct Item: Identifiable, Equatable {
        let id: UUID
        var request: SpokenRequest?            // nil: these words are no request
        var resolution: Resolution?            // nil with no request
        var words: String                      // the part of the sentence this item came from
        var timeNotTaken: String?              // a time said that is later than now
        var time: Date?                        // the time said, whatever else the record still lacks
    }
    private(set) var state: State
    let dictation: Dictation                   // its own state gives `preparing` and `unavailable`
    init(dictation: Dictation, parser: SentenceParser, resolver: VoiceResolver)
    func toggle()                              // start, or stop and understand
    func understand(_ alternatives: [String])  // a spoken sentence's readings, or the one typed sentence (6.6)
    func choose(_ choice: VoiceResolver.Choice, for item: UUID) async
    func clear()                               // forgets what was heard
}
```

`EntryServices.spoken` makes one for each opening of the sheet, over the app's one `VoiceResolver`; the page asks for it as it appears, and never for the editor.

- **Hearing (6.1).** `Dictation`, `SpeechTranscription` and `DictationControl` are the note sheet's, in `Shared/Dictation/`. Speech is turned into text by `SpeechAnalyzer` on the phone; the microphone's buffers go straight to it and none is written to a file. The first use asks for the microphone and for speech recognition, and the system fetches the language asset if the phone lacks it. Where either is refused, the control says why, as it does on the note sheet, and typing works as before: the notice shows above the sentence's field, and the microphone leaves the toolbar ([Q60](decision_log.md), [Q86](decision_log.md)).
- **Short commands.** The note sheet wants prose and keeps `SpeechTranscriber`. The entry sheet wants a few words with numbers in them, and makes `SpeechTranscription` with `DictationTranscriber(locale:contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [.alternativeTranscriptions], attributeOptions: [])`, and gives the analyser an `AnalysisContext` whose `contextualStrings` are the description's own words: `units`, the kind words, the activity kinds and the quick adds' names. Its `Result.alternatives` are the ways it heard the sentence, likeliest first. `Transcriber.transcribe` hands them on as it hands on the text.
- **A number heard two ways.** The parser reads the first two alternatives. Where both are the same request and differ only in a number (`15 units` and `50 units`), that value is left empty and both readings show in the sentence at the top, so the user types the number; this is 6.5's empty field, with no control of its own. Where they differ in anything else, the likeliest is used.
- **Stopping.** Listening ends at a second tap on the control, or after a pause, so that a record can be spoken with no touch but the save: 0.8 seconds after the last word where the parser reads every part heard so far as a complete request, and 2 seconds otherwise, as after a trailing `and`, a bare number or a kind word with no units. `Dictation.start(pause:heard:)` takes the rule as a closure from the text so far to a duration; the note sheet gives none and listens until its `Stop`. The words heard so far show at the top of the sheet while it listens. Before the first word it shows `Listening…`. A tap on the control with a record showing listens again, and what was understood before goes.
- **A typed sentence (6.6).** The sentence at the top of the sheet is a text field. Typing into it and pressing return gives the text to the same `understand(_:)` a spoken sentence reaches, so 6.2 to 6.5 hold for it unchanged. It needs no microphone, speech access or language asset ([Q86](decision_log.md)).
- **Understanding.** `SentenceParser.parse` gives the requests, and each is resolved as a Siri request is. A dose with no kind said has the kind of the switch (1.5) whatever else it lacks, so one whose units were not understood opens with bolus selected while the switch is on.
- **One record (6.2).** The sheet moves to the record's mode with its fields filled: `EntryConfiguration` carries the item, and the form's model opens on it in place of its usual opening value, at the time said. The insulin form names its source as `U` and the dose has no calculation snapshot. The number pad waits for a tap, so the whole record can be read ([Q58](decision_log.md)). The save control is the form's own, labelled as ever (`Save 4 U bolus`), and nothing is written until it is tapped. The write is the form's own, through `EntryServices`: an intake's draft is `Understood.draft` of the form's figures with the name, mark, match and words dictated, so it holds the voice keys of [Data Models](#data-models) ([Q56](decision_log.md)). `EntryServices.afterSpokenSave: (Record, Heard) -> Void`, a closure the shell supplies as it does `afterCarbohydrateSave`, calls `VoiceServices.noted`, which adds the record to `VoiceJournal` and keeps the request with the route `dictation`, or `typed` for a typed sentence ([Q59](decision_log.md)). A dose is read back for it as Siri's is ([Q41](decision_log.md)). A mode chosen from the mode menu is typed in, and what was dictated goes ([Q61](decision_log.md)).
- **Several records (6.4).** The sheet shows one list with a section for each record, headed by its words and holding the rows of that record's form and its time, and one `SaveButton` labelled `Save 2 records`. It runs each form's save in the order said, and is disabled while any record has an empty field. Where a write throws, the records already written leave the list, the rest stay with `Couldn't save`, and a second tap writes only those. The intakes go to `afterCarbohydrateSave` once the last record is written ([Q55](decision_log.md)).
- **Adjusting (6.3).** Every value is in the form's own control. A looked-up food adds two rows to the amount form: the lookup's `FoodAnswerRow`, and, where the match has a weight, its grams on a dial, a `Picker` in the `.wheel` style holding every 5 g from 5 to 1,000 and the matched weight itself. The app has no dial: a food row's `Stepper` counts servings, and a number field is typed. A change of amount puts the new grams in the match's amount, marked as stated, with its servings in the same proportion, and the carbohydrate is `MealState.whole` of that match's, so the figure and the working always agree ([Q57](decision_log.md)). The match's protein and fat fill the form's own protein and fat fields, and follow the amount in the same way (2.5). Typing in a field breaks that tie for it: a field follows only while it still holds the figure it was given ([Q56](decision_log.md)). Until the lookup's `FoodAnswerRow` is in the app, the first row is the food's name over its source, with `usual serving` where the amount was not said.
- **What was not understood (6.5).** The sentence heard stays at the top of the sheet. A value that `resolve` reports as `needs` is an empty field, and the form's save control is disabled as it is for any empty field: an unsaid kind with the switch off leaves the kind unselected; `.whichFood` and `.whichQuickAdd` show the matches under `Which one?`, one row each with none chosen, and the carbohydrate empty; `.amount` shows the food's carbohydrate in 100 g and the dial with nothing chosen; `.carbohydrate` shows the food's words over `No source has it` and an empty carbohydrate field. A time later than now leaves the time row at the present, with the words shown beneath it (`“at 23:00” is not a time before now`), and the record's other values still fill the form ([Q54](decision_log.md)); words that are no time are not read as one by the parser, and stay in the food. A record that lacks a value keeps the time said of it ([Q53](decision_log.md)). A part of the sentence that is no request at all is a section holding its words and `Not understood`, which the save leaves out; where no part is a request, the form stays as it was under the sentence and `Not understood`.
- **A quick add's name (9.3)** is a food phrase like any other: the amount form opens with the preset's values and saves an intake marked `quick add`.
- **Speak (10.3).** The entry page reads the router's `listens` once and clears it; the model then starts as if the control had been tapped.
- **After the save.** A dictated intake is handed to `afterCarbohydrateSave` as a typed one is, so the insulin sheet opens where [dosing 8.6](../dosing/requirements.md#8.6) says.

```swift
public struct SentenceParser: Sendable {
    public init(catalogue: RequestCatalogue = .bundled)
    public func parse(_ text: String) -> [Parsed]
    /// Whether every part is a request with its required values, for the pause that ends listening.
    public func isComplete(_ text: String) -> Bool
    public struct Parsed: Equatable, Sendable {
        public var request: SpokenRequest?     // nil: these words are no request
        public var words: String
    }
}
```

The parser is a fixed grammar, with no language model, so the same words always give the same request and it runs on the Mac.

| Step | Rule |
| --- | --- |
| 1 | Lower-case the text; turn number words into digits (`four` → `4`, `six point four` → `6.4`, `four and a half` → `4.5`, `a hundred and fifty` → `150`; `a` before a food is left alone). Directly before `unit` or `units`, read `for` as 4, `to` and `too` as 2, `ate` as 8 and `won` as 1. The words a request carries, and `Parsed.words`, are the text in this form. |
| 2 | Cut the text at `and`, `then` and commas into parts. |
| 3 | Take a time phrase (`SpokenTime`) from the end of the part: the longest run of its last words that is a time. |
| 4 | Read what is left as the first of these it fits: a dose (one number with `unit`, `units` or `u`, or beside a kind word or one of its mishearings); a glucose reading (`glucose`, `blood sugar`, `reading` or `mmol` with one number); an activity (one of the seven kinds, with a number of `minutes` or `hours` if there is one); a stated carbohydrate (a number of grams `of carbs` or `of carbohydrate`); otherwise a food, from which a place after `from` or `at` is taken. A part holding `units` or a kind word and no readable number is a dose with no units, not a food. A food with no letter in it (`12`, or nothing) is no request. |
| 5 | Join neighbouring food parts back with `and` (`fish and chips`), unless the first has a time or place of its own. The joined phrase is looked up first; where the lookup has nothing for it, its parts are looked up singly. |

A part is a dose, a reading or an activity only where every one of its words is accounted for: the number, the cue or kind, and a short list of joining words (`of`, `a`, `my`, `for`). Any other word leaves it a food ([Q34](decision_log.md)): `3 glucose tablets` and `polo mints` are foods, and `4 units bolus yesterday` is offered as no dose, since its time was not read. A number outside its range leaves that value nil, so its field is empty (6.5). `undo` and `save quick add` are requests to Siri and are not read from dictation, where the sheet has not written anything to undo.

### What is kept of a request

The store is made as `NoteStore` is: one JSON file for each item, written by a rename, under `developer/`, a `CollectedKindStore` the Developer page counts and `Delete collected data` empties ([training 9.3, 9.4](../training/requirements.md#9.3)), and a `PullFile` the manifest lists.

```swift
public struct SpokenRequestRecord: Sendable, Equatable, Identifiable, PullFile {
    public enum Route: String, Codable, Sendable { case siri, dictation, typed }
    public enum Outcome: String, Codable, Sendable { case recorded, failed, abandoned, undone }

    public let id: UUID
    public var at: Date
    public var route: Route                             // a shortcut's run arrives as Siri's does
    public var request: String                          // `dose`, `food`, …
    public var received: [String: Detail.Value]         // Siri's values as they arrived, or the dictated text under `text`
    public var missing: String?                         // the value asked for when it was abandoned, by its name in the description
    public var matched: Matched?                        // food, source name, source kind, grams, whether the amount was said
    public var recorded: Stored?                        // the stored record's value, kind and time, to the second
    public var line: String?                            // what Siri said of it
    public var record: RecordRef?                       // the stored record; nil once undone
    public var outcome: Outcome
    public var buildStamp: String
}

public struct SpokenRequestStore: CollectedKindStore {
    public init(storage: Storage, developerMode: @escaping @Sendable () -> Bool, log: Log = Log(category: "voice"))
    public func keep(_ record: SpokenRequestRecord)
    /// Gives the requests it marked, as they were.
    @discardableResult public func markUndone(_ ref: RecordRef) -> [SpokenRequestRecord]
    /// Writes them back, where the record was not removed after all.
    public func putBack(_ records: [SpokenRequestRecord])
    /// Removes each kept request whose record is no longer stored. Run after every deletion and at launch.
    public func cleanUp()
    public func whole() -> [PullManifest.Spoken]
}
```

- **Kept (7.2).** While developer mode is on, one `SpokenRequestRecord` is kept for each request that reaches Medata: recorded, failed, or abandoned at a question. A food no source has, left at the tool's question, is kept as abandoned at `grams`, with its words. Each is `developer/spoken/<id>.json`. `keep` reads the switch at that moment, through `DeveloperMode.reader`, and writes nothing while it is off ([Q50](decision_log.md)). The value abandoned at is named as the description names it: `units`, `kind`, `value`, `grams`, `time`, and `food` for a choice of foods or quick adds or a food's amount ([Q47](decision_log.md)). A failure to write is logged and changes nothing the user sees ([training 9.6](../training/requirements.md#9.6)). A request Siri never took to Medata leaves nothing; the script (7.1) is what finds those.
- **Undone.** `undo` calls `markUndone`, which sets the outcome and clears `record`, so the kept request names no stored record and stays ([Q8](decision_log.md)). It is called before the deletion, and `putBack` restores the request where the deletion throws ([Q45](decision_log.md)).
- **Deleted.** `cleanUp` is the notes' own pattern: it removes each file whose `record` is no longer in the database, and each file that is no request's. `RecordDeletion` runs it after a deletion commits, in the closure that withdraws the outbox's snapshot, with the switch on or off, and launch runs it with the notes' (7.2).
- **Changed.** The phone does not note a later edit. The pull copies the database snapshot beside the kept requests, and the Mac compares each request's `recorded` value, kind and time with the record as the snapshot holds it: a difference is `changed`. A kept time is to the second, so times differ where they are a second or more apart ([Q46](decision_log.md)).
- **Pulled.** `PullManifest.spoken` lists the files with their sizes and checksums, as it lists notes, and is absent from a manifest with developer mode off. `medata pull` copies them to `spoken/` of the corpus under the rules of [training 15](../training/requirements.md#15.1), with a `spoken` table in the corpus index beside `notes`. A request undone since it was pulled has another checksum and is copied again ([Q48](decision_log.md)). A corpus gets the folder and the table when it is opened ([Q49](decision_log.md)).
- **Reported (7.3).** `medata notes report` begins with a section, `Spoken requests`, in three groups: `Undone or changed`, `Failed or abandoned`, `Recorded`. Each entry has a heading with its time, request, route and outcome; a line of JSON in the form of an example of the description file, with the dictated text as `say`, the values received as `expect` and the value abandoned at as `asks`; then the food and source matched, what was recorded, the line said, and what the record holds in the snapshot. Adding one to the script is pasting that line into `Requests.json` and giving it the sentence, where Siri brought it. A request whose record the snapshot has not got says so and stays in `Recorded` ([Q51](decision_log.md)).

### Settings

`Pages/Settings/Voice/` is one list, pushed from the `Voice` row of Settings ([platform 8.1](../platform/requirements.md#8.1)), a case of `SettingsPage.Row`.

```swift
public struct VoiceSettings: Codable, Sendable, Equatable {
    public var bolusWhenNoKind = false         // 1.5

    public struct Store: Sendable {
        public init(defaults: UserDefaults = .standard)
        public func read() -> VoiceSettings
        public func write(_ settings: VoiceSettings)
        public func exportSettings() -> [ExportSetting]
    }
}
```

The value is kept as `GlucoseSettings` and the lookup's settings are: one JSON value under one key, `voice.settings`, given to the export with the others.

| Row | Content | Criteria |
| --- | --- | --- |
| `Bolus when no kind is said` | A `Toggle`, off until the user turns it on | 1.5 |
| `Quick dose`, `Quick food`, `Quick reading`, `Quick activity` | Each opens the steps to make that shortcut in the Shortcuts app: the action to add, the value to set to `Ask Each Time`, and to name it | 10.2 |

## Data Models

**No table changes.** Voice adds, alters and removes no `CREATE` statement, index or trigger, and `Schema.all` lists what it listed. A build with voice therefore opens the stored database as it is and keeps every record (8.2).

| Store | Holds |
| --- | --- |
| `event.detail`, on an intake voice wrote | The keys below |
| `UserDefaults.standard` | `voice.settings` (a JSON object), `voice.recorded` (a JSON array of at most twenty record references) |
| `Application Support/Medata/developer/spoken/<id>.json` | One `SpokenRequestRecord`, while developer mode is on; excluded from backup with the rest of `developer/` |

Keys in an intake's `detail`. `spoken` and `food` are named by `IntakeKey`, in `Records/HandEntry.swift`, and `Event.food` reads the name. `HandEntry.edit` keeps them when the record is edited, so a corrected figure sits beside what the lookup gave ([product rule 9](../README.md#product-rules)):

| Key | Value | Present |
| --- | --- | --- |
| `spoken` | The words of the food as received (3.2) | A food or a quick add said by name |
| `food` | The name: the food matched, the quick add's name, or the name given with a stated figure | Where there is one; it is the name `Save as quick-add` fills in (9.1) |
| `lookup` | An array holding the one match, as `FoodMatch.detail(asked:place:)` gives it, with the words asked and the place; its keys are the [lookup design's](../lookup/design.md#kept-with-a-record), and it is what the lookup answers the same words from later ([lookup 3.4](../lookup/requirements.md#3.4)) | A food the lookup answered |
| `protein_g`, `fat_g`, `alcohol_std` | The match's protein and fat in whole grams and its alcohol in standard drinks; these are hand entry's own keys (2.5, 2.7) | Where the food's source gives them |

An insulin dose, an activity and a glucose reading written by voice are stored exactly as the entry sheet stores them, marked `manual`, and are edited in Records as any other.

`Destination` gains `speak`, with the link `medata://speak`, and `AppRouter` a `listens` flag; neither is stored.

## Error Handling

| Condition | Behaviour | Criteria |
| --- | --- | --- |
| A food has 0 g of carbohydrate and its source gives no protein, fat or alcohol | Siri says the food's line and `Nothing was recorded.`, with no card. The sheet shows the food with `0` and the save control disabled, as the amount form is for 0 g alone | 2.5 |
| One sentence to Siri holds two records and Siri runs one tool | Siri says the one line. The other record was not stored and nothing is said of it; the user says it again | 4.4 |
| The write throws | Siri says `Nothing was recorded.` and shows no card. The sheet stays open with its values and `Couldn't save`, as `SaveButton` does | 1.3 |
| The database cannot be opened (not unlocked since a restart) | As a write that throws | 1.3 |
| A value is missing or out of range | Siri asks for that value alone; the sheet leaves its field empty. Nothing is written until it is there | 1.2, 6.5 |
| The user abandons a question | Nothing is written. The request is kept as `abandoned` while developer mode is on | 1.2, 7.2 |
| The lookup has no figure | Siri says so and asks for the carbohydrate in grams; the sheet shows the words and an empty field | 2.4, 6.5 |
| The food database did not load, so the app has no lookup | A food is answered as one no source has | 2.4 |
| No online answer within the wait the lookup's setting gives | The lookup gives what is on the phone ([lookup 3.2](../lookup/requirements.md#3.2)); voice waits for the lookup's answer and has no timer of its own | 3.1 |
| A said time is later than now or not understood | Siri asks `When was it?`; the sheet leaves the time at the present and shows the words | 4.3 |
| `Undo` or `Adjust` on a record already removed | The card shows `Removed`; nothing is opened | 5.1 |
| `Undo the last record` with nothing left | `Nothing to undo.` | 5.2 |
| The microphone or speech recognition is refused, or the phone has no English speech language | The control says why; typing works | 6.1 |
| Keeping a request fails | Logged as `voice.keep_failed`; the record and what Siri says are unchanged | 7.2 |
| A quick add's name is over 40 characters or empty | The name is asked for again; nothing is saved | 9.1, 9.2 |

Log lines use the category `voice` and carry no value, food or words ([platform 2.5](../platform/requirements.md#2.5)): `voice.request` with the request's name and route, `voice.recorded`, `voice.failed`, `voice.undone`.

## Risks and Assumptions

Checked in the SDK of Xcode 27.3 (`AppIntents.swiftinterface`): the macro `@AppIntent(_ traits:)` with `.tool` and the `ToolIntent` protocol (iOS 27.3); `IntentParameter.requestValue(_:)` and `requestDisambiguation(among:dialog:)`; `AppIntent.requestChoice(between:dialog:)`; `SnippetIntent` and `.result(dialog:snippetIntent:)`; `.result(opensIntent:dialog:)`; `UndoableIntent`; and, in the `SiriEvaluations` and `AppIntentsTesting` frameworks, `SiriScenario`, `UserTurn`, `Calls`, `SiriResponse`, `SiriService.run(scenario:)` and `IntentDefinitions(bundleIdentifier:)`. From Apple's [Siri AI developer preview](https://developer.apple.com/documentation/appintents/siri-ai-developer-preview) pages: what a tool needs, when Siri offers it without the app's name, that App Shortcuts stay for Spotlight and the Action button, and that evaluations run only on a phone. Those pages do not say how a tool asks a question or shows a card, so each of those is a risk below. Checked in `Speech.swiftinterface`: `DictationTranscriber` with `ContentHint.shortForm` and `ReportingOption.alternativeTranscriptions`, `Result.alternatives` on both transcribers, `SpeechTranscriber.Preset.transcriptionWithAlternatives`, and `AnalysisContext.contextualStrings`.

- Risk: Siri asks the user to confirm before it runs a tool that writes, by its own judgment of risk, which no public setting turns off. `Recorded at once` ([Q1](decision_log.md)) is then Siri's to grant | Verify: the first phone check, `add 4 units bolus` and `undo the last record` with Medata on screen, ten times each, noting each time Siri asks | If wrong: nothing in Medata changes, since Medata asks for nothing; the guide says that Siri may ask, and the named shortcut and the entry sheet are the ways that never do.
- Risk: Siri's custom app actions are not offered on this phone for long. Apple describes them as worked out on its servers, metered by a daily allowance, and not available to developers located in the EU; they reached the app on this phone once | Verify: the same first check, and again a week later | If wrong: the shortcuts and the entry sheet carry every kind of record (10.5), and the tools stay in the build unused.
- Risk: a tool that returns a dialog stops Siri running a second tool, so `a muffin and 4 units bolus` said to Siri records one of the two | Verify: that sentence, with Medata on screen, three times, reading Records afterwards | If wrong: nothing is added; Siri says the one line (4.4), and the guide says that Siri takes one record a sentence and the entry sheet takes several.
- Risk: Siri puts in a value the user did not say: a kind for `add 4 units`, a time, a weight inside `food` (`muffin 113 g`), or `4` or `5` for `four and a half units`. A dose would then be recorded with a kind or units nobody chose, or a food with a made-up weight | Verify: the script's examples with no kind, no time, no amount and a fraction of a unit expect those values empty, and are run on the phone three times (7.1) before anything else is built on the tools | If wrong: the value's description is reworded and the script run again; if kind is still filled in, `kind` leaves `AddInsulinDoseIntent` and the tool always asks or applies 1.5, with `add 4 units basal` served by a second tool, `AddBasalDoseIntent`.
- Risk: Siri does not show a snippet intent's card, or its buttons, for a tool's result | Verify: the first tool task returns the card from `AddInsulinDoseIntent` on the phone and taps each button | If wrong: the tool returns a plain snippet view with no buttons; `Undo` is `UndoableIntent` with the removal registered on its `undoManager`, and `Adjust` and `Save as quick-add` are said (`undo that`, `save that as a quick add`), which 5.2 and 9.2 already serve. 5.1 and 9.1 would then be met only in part, and the requirements would need to say so.
- Risk: `requestValue` and `requestChoice` called inside a tool's `perform` do not put the question to the user through Siri | Verify: `add 4 units` with the switch off, and a food with two matches, on the phone | If wrong: the tool returns its question as its dialog and records nothing; the user answers with a whole new request.
- Risk: a tool may not have an optional value, a `String` value or a `Double` value. The trial used `Int`, `String` and an `AppEnum`, none optional | Verify: the tools build, appear in the app's `Metadata.appintents/extract.actionsdata`, and run on the phone | If wrong: an optional kind becomes an `AppEnum` with a third case, `not said`; an optional `String` becomes an empty default; the glucose value becomes a `String` read by the parser's number rule.
- Risk: Siri fills the food tool's `carbohydrate` value from its own knowledge. Medata never reads the value as it arrives, so no made-up figure can be stored; the risk is only that Siri then does not put the tool's question to the user | Verify: `record a zzzz` on the phone, expecting `No source has zzzz. How many grams of carbohydrate?` | If wrong: the tool hands over with `.result(opensIntent: AddCarbohydrateIntent(name:))`, which has been reported as not performed in some builds of the preview, and is tried only then.
- Risk: Siri ends a tool that takes longer than Siri allows. The wait for an online answer is a setting of the food lookup, so a long wait set for slow internet may not finish through Siri or a shortcut, and nothing is then recorded; dictation in the app has no such limit | Verify: with the lookup's wait set to its longest and the network slowed, `record a muffin` to Siri and on the entry sheet | If wrong: nothing is added to voice; the guide says that a long wait suits the entry sheet, and the kept request shows the run as abandoned.
- Risk: the script cannot be run by Xcode on the phone. Siri evaluations are UI tests and do not run in the simulator, and the project's own UI tests on a phone stop at `Timed out while enabling automation mode` | Verify: one `SiriScenario` run from `MedataUITests` on the phone, with UI automation enabled in the phone's Developer settings | If wrong: the script is printed as a list, the developer says it to Siri three times with developer mode on, and the report's `Spoken requests` section is read against it in order. A request that never reached Medata shows as a gap in that order.
- Risk: the food and glucose tools do not appear as Shortcuts actions, or `Ask Each Time` does not ask for a `String` or `Double`. Only the dose has been made into a shortcut and run | Verify: the shortcuts are made and run on the phone | If wrong: the value asks for itself through `requestValueDialog` with nothing set in the shortcut.
- Risk: with the trial copy installed beside Medata, a request without a name goes to the wrong one of the two, or the script writes into the user's own records | Verify: the script runs with the trial copy on screen and each response is checked; Medata's Records are read afterwards | If wrong: the script names the trial copy in every request, and the unnamed wording is checked by hand.
- Risk: a tool run in the background is not handed `VoiceServices`, because the system ran it before `MedataApp.init` registered it | Verify: a shortcut run with the app not running | If wrong: the tool makes its own `DataAccess`, as it would at launch.
- Risk: `Launchers`, linked by the widgets, puts tools in the widget extension's metadata and the system offers each launcher twice or refuses the extension | Verify: `extract.actionsdata` of both bundles, and Siri asked to `open the camera in Medata` on the phone | If wrong: the launcher tools move to the app target and the controls keep plain intents.
- Risk: the Action button cannot be set to `SpeakIntent`'s App Shortcut once the app has tools | Verify: on the phone's Action button settings | If wrong: the user makes a one-action shortcut of `Speak` and sets the button to it; Voice settings gains a set of steps for it.
- Risk: `DictationTranscriber` is worse than `SpeechTranscriber` at these sentences, does not take the contextual strings, or sends audio off the phone. That contextual strings reach only this transcriber is an Apple engineer's forum answer, not the documentation | Verify: the second phone check, the script's sentences spoken into the entry sheet, counting the numbers heard wrongly, then with the phone in aeroplane mode | If wrong: the entry sheet uses `SpeechTranscriber` with the preset `.transcriptionWithAlternatives`, a change of one initialiser.
- Risk: the two readings of a sentence differ in a number so often that most dictated numbers are left empty | Verify: the same check | If wrong: the likeliest reading alone is used.
- Risk: 0.8 seconds ends listening before a slow speaker's next word, or the parser reads `four units` as complete while `bolus` is still to come | Verify: the third phone check, speaking the several-record examples and doses with their kind last | If wrong: the short pause is lengthened, or dropped so that 2 seconds applies throughout.
- Assumption: Siri's custom actions stay as the preview has them. Apple says they may change, and a build given to outside testers or the App Store does not have them; dictation and the user's own shortcuts do not depend on them ([Non-Goals](requirements.md#non-goals)).
- Assumption: Siri hears `Medata` well enough for Capture and Log dose by name. Alternative app names in the Info.plist are untried ([Facts](decision_log.md#facts-the-design-starts-from)) | Verify: `open the camera in Medata`, ten times | If wrong: `INAlternativeAppNames` is given the spellings Siri heard.

## Order of building and checking

What does not need the new Siri is built first and is complete without it: the description, the parser and resolver, the writes, undo, the kept requests, the entry sheet with its microphone and typed sentence, Voice settings and quick adds. The recording intents come next and are proven as Shortcuts actions. The tool trait, the card and the script come last.

On the phone the order is the reverse of the cost of being wrong:

1. One dose tool: whether Siri asks to confirm, whether the card and its buttons show, and what a two-record sentence records. These three decide how much of the Siri route there is.
2. The script's sentences spoken into the entry sheet, counting the numbers heard wrongly.
3. The pause that ends listening.
4. The four shortcuts, each run by its name from the Lock Screen.
5. The remaining risks, in the order above.

## Testing Strategy

Package tests use Swift Testing and run with `swift test`.

| Area | Tests | Criteria |
| --- | --- | --- |
| `RequestCatalogue` | The file decodes; every range equals `HandEntry`'s; every request has at least three examples and the file at least thirty | 10.4, 7.1 |
| `SentenceParser` | Every example of the file gives its expected request and values; `a muffin and 4 units bolus` gives two; `fish and chips` one food phrase; `bose` is bolus; `for units bolus` is 4 units and `for a muffin` is a food; `units bolus` is a dose with no units; a number out of range gives a nil value; words that are no request come back as words; two readings that differ only in a number give that value empty; `isComplete` is true for `4 units bolus` and false for `4 units and`, `4 units` with the switch off, and `a muffin and 4` | 6.2, 6.4, 6.5, 6.6, 10.4 |
| `SpokenTime`, `FoodPhrase` | Each form in their comments, against a fixed clock and zone; a clock time later than now is returned as later, for the resolver to refuse; `a pint of Guinness`, `half a pint of lager`, `200 ml of milk` and `a glass of milk` are passed as a count and the unit's word, and `a pint` whole | 2.2, 2.6, 4.3 |
| `VoiceResolver` | One test for each row of its table, with a fake lookup, and the quick-add rows also over the real `FoodLookupService` with the starting presets. The switch: off and no kind needs the kind; on and no kind is bolus; on and `basal` said is basal; off and `bolus` said is bolus. A stated figure never calls the lookup. A food's protein and fat are the match's, rounded, and absent where the match has none; a food of 0 g with protein is complete. A quick add: one name gives its values and the mark; two of one name need a choice; `two pints` doubles each value | 1.2, 1.5, 2.1 to 2.5, 3.1, 4.3, 9.3 |
| `Understood.draft`, `HandEntry` | Each kind's draft equals what `HandEntry` gives the entry sheet for the same values, plus the voice keys on an intake; a food of 0 g of carbohydrate with protein or fat gives an intake holding them, and one with neither throws; `HandEntry.intake` (in `RecordsTests`) takes 0 g with protein, with fat or with alcohol and refuses it alone; a time said is the draft's time | 1.1, 2.5, 3.2, 4.1 to 4.3 |
| Dosing untouched | A build-script test fails where any file under `Sources/Dosing/` names a type of voice's or the word `undo`; `DosingTests` pass with no edit | 5.3 |
| `EventText.spoken` | Each of its rows of the lines table, from a stored event or reading | 1.3, 4.1, 4.2 |
| `VoiceJournal`, `VoiceSettings` | The journal keeps twenty, newest first; the switch is off until written and comes back as written | 5.2, 1.5 |
| `SpokenRequestStore` | Nothing is written with developer mode off; a file for each of recorded, failed and abandoned; `markUndone` keeps the file and clears its record; `cleanUp` removes the file of a deleted record and keeps an undone one; `deleteAll`; counts and bytes | 7.2 |
| `medata` | A pull copies the kept requests and verifies them; the report's section lists undone, then changed, then the rest, and `changed` is found from the snapshot; an entry's printed form decodes as an example | 7.2, 7.3 |

App tests run on the simulator, in a Debug stub build.

| Area | Tests | Criteria |
| --- | --- | --- |
| Tool metadata (unit) | For each request of the file there is a tool whose title, description, value names, descriptions, ranges, synonyms and questions equal the file's; every recording tool is `.background`, and the launchers `.foreground`; the card intents are not discoverable; `RecordFoodIntent` has no value but `food`, `place`, `time` and `carbohydrate`; no tool asks for confirmation or sets an authentication policy | 10.4, 1.1, 8.1, 10.5 |
| `VoiceServices` (unit) | Against a database in a temporary directory, through each tool's `run`: each kind writes one row equal to what the entry sheet writes; the product name is the kind's; a dose within a schedule's window logs it; the line equals the stored row's; a write that throws gives no line, no journal entry and a kept request marked `failed`. `undoLast` removes the newest and returns its line, twice removes two, skips a record deleted meanwhile, returns nil with none left, and leaves a scheduled dose the undone dose logged as logged, with no reminder asked for and no card on Home (5.3, [Q26](decision_log.md)); a food tool run with a `carbohydrate` value already set and a food no source has still reports the carbohydrate missing; two runs give two lines (4.4). A quick add from an intake with a name, carrying its protein and fat; from one of 0 g of carbohydrate; without a name (`needsName`); from a meal's displayed total; the last meal or intake is the one with the latest time | sections 1, 2, 4; 5.2, 5.3, 9.2 |
| `MealText.spoken` (unit) | The food rows of the lines table | 2.1, 2.2, 2.6 |
| Dictated forms (unit) | Each form opened on an item: the units and kind said and no others, a kind not said unselected, the time said kept, a food's three figures following a change of weight and a typed field keeping its figure, the draft equal to `Understood.draft`'s; the list saved in order, and only the rest after a write that throws | 6.2 to 6.5, 1.4, 2.5 |
| Dictation (UI) | With a `Transcriber` that gives fixed text (`MEDATA_DICTATION`), fixed lookup answers (`MEDATA_LOOKUP`) and the switch as `MEDATA_VOICE_SETTINGS` stores it: the control is there with developer mode off; one dose fills the insulin form and writes nothing until `EntrySave`; no kind with the switch off leaves the kind unselected and the save disabled, and with it on shows bolus; a food shows its row, its dial and its protein and fat, and a turn of the dial changes the three figures in proportion; two records list and one tap writes both; words not understood are shown; a quick add's name opens its values; a sentence typed into the field and returned gives the same forms as the same sentence spoken, with no microphone asked for; two readings `15 units bolus` and `50 units bolus` leave the units empty and show both | 6.1 to 6.6, 1.5, 2.5, 9.3, 10.5 |
| Speak (UI) | The link, the quick action and the control's intent each open the entry sheet listening, from a cold start and a warm one | 10.3 |
| Settings (UI) | The Voice row; the switch is off at first and stays as set across a launch; the four sets of steps open | 1.5, 10.2 |
| Records (UI) | `Save as quick-add` on an intake's and a meal's row opens with the name filled and one tap saves it; `Adjust`'s hand-over, made by the Debug variable `MEDATA_ADJUST_RECORD`, opens the editor on the record, and opens nothing for a record already removed | 5.1, 9.1 |

**The script (7.1).** The script gives Siri each request as typed text. It shows what Siri's model does with words it has been given rightly: which tool it runs and with what values. It never hears a voice, so it cannot find `bolus` heard as `Bose` or `fifteen` as `fifty`; those are found by the user speaking, in the order of [Order of building and checking](#order-of-building-and-checking). `MedataUITests/SiriScript.swift` is a suite of Swift Testing tests in the app's UI test bundle, built for the phone and left out of `make test-ui`. It builds one `SiriScenario` from each example of `Requests.json`: a `UserTurn` with the words, expecting `Calls` of the request's tool with the example's values, the values not said expected empty, and a `SiriResponse` containing the line the record should give, without its time ([Q80](decision_log.md)). The cases are `ScriptCase.all()`, in the file's order ([Q81](decision_log.md)). `make test-siri` installs the trial copy ([training design](../training/design.md#trial-copy)), brings it to the front and runs the suite three times. Its report names each request Siri did not take to Medata (no call), misunderstood (another tool, or other values) or recorded wrongly (the response lacks the line, which is read from the stored record). It is run before a build with a change to this spec is put on the phone, with the table check of [RELEASE.md](../../docs/RELEASE.md#will-it-erase-the-records) (8.2).

Checked on the phone once built, from a `phone-test-<n>` tag: each risk above; every tool by Siri with Medata on screen and no name (10.1); the four shortcuts from the Lock Screen and from another app, each asking only for its value, and each with Siri's custom actions unavailable where that can be arranged (10.2, 10.5); a dose by shortcut with the switch on and off (1.5); the card's three buttons (5.1, 9.1); `undo the last record` (5.2); `save that as a quick add` (9.2); `record a pint` (9.3); Capture and Log dose by Siri with the app's name (8.1); Speak from the Action button, Control Centre and the Lock Screen (10.3); a dictated sentence with the phone in aeroplane mode (6.1); and that the records of the build before are all there after the install (8.2).

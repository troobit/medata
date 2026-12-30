# Voice: the requests

The `Voice` module of `MedataKit` (`Packages/MedataKit/Sources/Voice/`) holds the part of voice that is neither Apple's nor interface. It depends on `Platform`, `Records` and `FoodLookup`, imports no AppIntents, Speech or SwiftUI, and its tests run with `swift test --package-path Packages/MedataKit --filter VoiceTests`. Spec: [specs/voice](../../specs/voice/design.md).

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

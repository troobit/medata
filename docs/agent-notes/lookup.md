# Food lookup

Turns a described food into its carbohydrate, with where the figure is from. Sources are in `Packages/MedataKit/Sources/FoodLookup/`, tests in `Tests/FoodLookupTests/`, which run on the Mac. The rules are the [lookup requirements](../../specs/lookup/requirements.md); numbers such as 2.4 are its criteria and `Q` numbers rows of its [decision log](../../specs/lookup/decision_log.md). No online source, page or `FoodLookupService` is in the app; the export has the two switches.

## A call

- `FoodLookupService.answers` works out the phone's matches for every question first, then asks online only while something online could change an answer. `Call` (private) holds the replies so far, and `Call.matches(for:)` is the whole order of sources: it gives nil while a reply that is preferred to what has arrived is awaited. Change the order there.
- `ask` races its requests with the limit through one `AsyncStream` and unstructured tasks. A task group would wait for a source that ignores its cancellation, and the limit would not hold.
- A call returns as soon as no reply still to come can change an answer (Q31), so a held source late in the list delays nothing.
- With a place named and a food the phone lacks, each source gets two requests, one with the place and one without.
- Sources get the words as said (Q30). `FoodIndex.words` is for comparing only.

## Amounts

- `amount(_:of:)` has one form for a `Food` and one for an `OnlineFood`. Both give nil for a missing amount, and never a guess.
- `MatchedAmount.servings` multiplies a `.perServing` figure and `grams` a `.per100Grams` one. An amount set for the wrong one gives a wrong dose, so grams of a food with a figure for a serving become a fraction of a serving (Q32).
- `MatchedAmount.servings` is 1 for a volume, whatever the count; the volume is in `millilitres`.
- A match whose amount is missing has a nil `carbohydrate`, and among several makes the answer a choice (Q9).

## Kept with a record

`FoodMatch.detail` and `init?(detail:)` are in `LookupDetail.swift`. Protein and fat are not in it, and `read` is kept to the second, so a match read back can differ from the one recorded in those.

## Tests

- `TestClock` is a real `Clock` moved by hand; wait for `isSlept()` before advancing it. `Gate` holds a source and ignores cancellation, which is how the tests of the limit prove that nothing waits.
- `LabelCheckTests` prints one line for each food of `Fixtures/label_check.json` and passes whatever the count while `complete` is false. Two of its four rows are within 10 g: `weetabix` is a choice, since its two records have no serving, and `baked beans` is too far, since the usual serving is 120 g and the label's half can is 207 g.

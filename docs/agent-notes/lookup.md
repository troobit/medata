# Food lookup

`Packages/MedataKit/Sources/FoodLookup` (specs/lookup). It gives a described food's carbohydrate from a named source. Its figures feed a dose. No screen asks it yet.

## Sources on the phone (`FoodSources.swift`)

- `QuickAddSource` reads the presets at each call. A name matches where its `FoodIndex.words`, sorted, are the question's: `chips` does not find `Chips and curry sauce`. A question in grams or a named unit passes quick adds by, since they hold no weight. Figures are per serving.
- `DatabaseSource` is `FoodIndex.foods(named:)` over the bundled database, drinks only where the amount is a volume. Protein and fat are held only where their source text is the carbohydrate's.
- `amount(_:of:)` turns what the user said into grams. It returns nil, a missing amount, rather than guess: another unit, a volume of a solid, a count or weight of zero or less. The household unit is tried before a volume. Its second form, `amount(_:unit:usual:density:)`, takes the weights alone, for a food that is not from the database.
- A match with a nil amount has a nil `carbohydrate`, and its `figure` is what the source gives: per 100 g from the database, per serving from a quick add or an online dish. Words for it must say which.
- No source sets `FoodSource.read`; the service does.

## Settings

`LookupSettings.Store` keeps both switches, off until set, as one JSON value under `lookup.settings`, and gives it to the export from `AppData`'s closure. The FoodData Central key is `CredentialKey.foodDataCentral` in the Keychain and is not exported.

## The service (`FoodLookupService.swift`)

- Steps, the first with any match answering: quick adds, the place's published online figures, the database, published online figures with no place, a model's estimate. Among online sources the list's order decides, not arrival.
- A source is asked only where it can change the answer: with the place where no quick add matched, without it where the database had nothing either. The place is searched for only where something would be asked with it.
- The limit is one timer over the place search and every request. Each runs in an unstructured task that yields into one `AsyncStream`, so a source that ignores cancellation cannot hold the call past the limit, as a task group would.
- An online food whose figure is for a serving takes a number of servings only. Grams or a named unit leave the amount missing: `FoodMatch` would otherwise count them as one serving.
- The sources are trusted to leave out a food with no carbohydrate or one outside 0 to 100 per 100 g; the service does not check again.
- Choices compare unrounded carbohydrate, with 1e-9 g of slack, so figures 10 g apart are not a choice through binary arithmetic.
- Tests move a `TestClock` and hold sources at a `Gate` (`Tests/FoodLookupTests/Fakes.swift`).

## Kept with a record (`LookupDetail.swift`)

`FoodMatch.detail` is one food's object under `detail`'s `lookup` key; the asker assembles the array. It goes through a private `Codable` struct, so the keys are the struct's. `read` is kept to the second. Protein and fat are not in it, so a match read back has neither. A value with an unknown source kind, or half an amount, reads as nil. Nothing writes it yet.

## The label check (lookup 5.1)

`swift test --package-path Packages/MedataKit --filter LabelCheckTests` prints each row of `Tests/FoodLookupTests/Fixtures/label_check.json` against the phone's sources, and the count within 10 g. The file has five rows from makers' pages and `complete` false, so it only reports. With the user's 20 foods in it, set `complete` and raise `phoneOnlyFloor` to the count reached.

Of the five, three are within 10 g. `weetabix` is a choice between two foods, fortified and not, and `ready salted crisps` finds nothing, since no crisps in the database are named `ready salted`.

# Food lookup

`Packages/MedataKit/Sources/FoodLookup` (specs/lookup). It gives a described food's carbohydrate from a named source. Its figures feed a dose. No screen asks it yet. [FOOD_LOOKUP.md](../FOOD_LOOKUP.md) is the account for a person.

## Sources on the phone (`FoodSources.swift`)

- `QuickAddSource` reads the presets at each call. A name matches where its `FoodIndex.words`, sorted, are the question's: `chips` does not find `Chips and curry sauce`. A question in grams or a named unit passes quick adds by, since they hold no weight. Figures are per serving.
- `DatabaseSource` is `FoodIndex.foods(named:)` over the bundled database, drinks only where the amount is a volume. Protein and fat are held only where their source text is the carbohydrate's.
- `amount(_:of:)` turns what the user said into grams. It returns nil, a missing amount, rather than guess: another unit, a volume of a solid, a count or weight of zero or less. The household unit is tried before a volume. Its second form, `amount(_:unit:usual:density:)`, takes the weights alone, for a food that is not from the database.
- A match with a nil amount has a nil `carbohydrate`, and its `figure` is what the source gives: per 100 g from the database, per serving from a quick add or an online dish. Words for it must say which.
- No source sets `FoodSource.read`; the service does.

## Settings

`LookupSettings.Store` keeps both switches, off until set, as one JSON value under `lookup.settings`, and gives it to the export from `AppData`'s closure. The FoodData Central key is `CredentialKey.foodDataCentral` in the Keychain and is not exported.

## The service (`FoodLookupService.swift`)

- A call: read the settings and the quick adds, answer from the phone, then ask the online sources and the place finder only where they can change an answer, under one 8 second timer.
- Steps, the first with any match answering: quick adds, the place's published online figures, the database, published online figures with no place, a model's estimate. Among online sources the list's order decides, not arrival.
- A source is asked only where it can change the answer: with the place where no quick add matched, without it where the database had nothing either. The place is searched for only where something would be asked with it.
- The limit is one timer over the place search and every request. Each runs in an unstructured task that yields into one `AsyncStream`, so a source that ignores cancellation cannot hold the call past the limit, as a task group would.
- An online food whose figure is for a serving takes a number of servings only. Grams or a named unit leave the amount missing: `FoodMatch` would otherwise count them as one serving.
- The sources are trusted to leave out a food with no carbohydrate or one outside 0 to 100 per 100 g; the service does not check again.
- Choices compare unrounded carbohydrate, with 1e-9 g of slack, so figures 10 g apart are not a choice through binary arithmetic.
- Tests move a `TestClock` and hold sources at a `Gate` (`Tests/FoodLookupTests/Fakes.swift`).

## Online

The sources are in `Sources/RemoteEstimation/Lookup/`, one `OnlineFoodSource` each. Each returns an empty list on any failure and logs `event=online_failed source= code=`, never the request.

| Source | Is sent | Needs |
| --- | --- | --- |
| `OpenFoodFactsSource` | The words and the place, `User-Agent: Medata/<version>` | `Online lookup` |
| `FoodDataCentralSource` | The words, the place, the key | The user's key |
| `ModelFoodSource` | The words and the place, in `FoodFigureRequest`'s fixed text | Remote estimation on, with a key |

- `OpenFoodFactsSource` and `FoodDataCentralSource` share `FoodDatabaseRequest`: no cookie or cache, `NoRedirects`, one try. Replies are read as loose JSON, so one odd product does not lose the reply.
- `Tests/RemoteEstimationTests/Fixtures/openfoodfacts_search.json` and `fdc_search.json` are recorded replies of the two services for `muffin`, cut to a few foods: the first eight hits of Open Food Facts; two Branded, one SR Legacy and two Survey foods of FoodData Central with their protein, fat, carbohydrate, energy and fibre. A recorded reply's field names are what the sources read.
- FoodData Central's search is a POST with a JSON body: as a GET, `Survey (FNDDS)` is refused with 400. Its carbohydrate counts fibre, which is taken off (decision Q20). Most of its `Survey` foods state no serving, so without an amount they are a missing amount.
- A place is matched by whole words against a brand, shop, maker or description. `FoodIndex.words` splits at an apostrophe: `McDonald's` is `mcdonald` and `s`, so a source that writes `McDonalds` is not matched.
- `ModelFoodSource` sends `FoodFigureRequest` through `ProviderClient.ask`. `anthropic_food_reply.json` and `openai_food_reply.json` are written from the providers' documented forms; no request with web search has been sent to either.
- `FoodFigureRequest.wording` is raised when the instructions, message or schema change.

## Place (`RemoteEstimation/PlaceSearch/PlaceFinder.swift`)

The one folder where lint lets location be read. `requestPermission()` holds a `CLServiceSession`, which macOS does not have, so it is under `#if os(iOS)`. Refused or approximate location gives no place. Only `nearest(to:among:)` is tested; the rest is checked on the phone.

## In the app

- `AppData.foodLookup` makes the one service, over `MealServices`' `FoodIndex` and `Presets`; `AppData.lookup` is nil where the food database did not load. Nothing reads it yet. The online sources' order is that list's.
- The model and both keys are read at each call, from `RemoteEstimationStore` (`atTap`, `credentials`), which is `nonisolated` so that a source can read it off the main actor.
- `Pages/Settings/FoodLookup` writes `LookupSettings` on each change. Turning `Use my location` on calls `PlaceFinder.requestPermission()`; it is called again on return from system settings. Its key field is `Shared/Components/KeyField`, which Remote estimation uses too.
- The UI test types a key and then deletes it, since the Keychain outlives a launch. It never turns `Use my location` on, so no permission alert appears.
- `FoodAnswerRow` is placed nowhere, so no UI test covers it. Its words are `MealText.figure`, `portion` and `working`, tested in `MealTextTests`.
- In `working`, grams and figures print as they are, to three decimals, and only the carbohydrate is rounded, so a line's arithmetic gives its result. The exception is a volume: its grams are shown whole, on its own line and the next.

## Kept with a record (`LookupDetail.swift`)

`FoodMatch.detail` is one food's object under `detail`'s `lookup` key; the asker assembles the array. It goes through a private `Codable` struct, so the keys are the struct's. `read` is kept to the second. Protein and fat are not in it, so a match read back has neither. A value with an unknown source kind, or half an amount, reads as nil. Nothing writes it yet.

## The label check (lookup 5.1)

`swift test --package-path Packages/MedataKit --filter LabelCheckTests` prints each row of `Tests/FoodLookupTests/Fixtures/label_check.json` against the phone's sources, and the count within 10 g. The rows and the report are `Tests/LabelCheckReport`. The file has five rows from makers' pages and `complete` false, so it only reports. With the user's 20 foods in it, set `complete` and raise `phoneOnlyFloor` to the count reached.

Of the five, three are within 10 g. `weetabix` is a choice between two foods, fortified and not, and `ready salted crisps` finds nothing, since no crisps in the database are named `ready salted`.

With `MEDATA_LOOKUP_ONLINE=1`, `OnlineLabelCheckTests` runs the same rows against the real services as well, and without it is skipped. `MEDATA_FDC_KEY` adds FoodData Central; `MEDATA_LOOKUP_PROVIDER`, `MEDATA_LOOKUP_MODEL` and `MEDATA_LOOKUP_KEY` add the model, which is paid for by the provider's account. It prints each source's time and waits 12 seconds between rows.

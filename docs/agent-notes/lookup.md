# Food lookup

Turns a described food into its carbohydrate, with where the figure is from. Sources are in `Packages/MedataKit/Sources/FoodLookup/`, tests in `Tests/FoodLookupTests/`, which run on the Mac. The rules are the [lookup requirements](../../specs/lookup/requirements.md); numbers such as 2.4 are its criteria and `Q` numbers rows of its [decision log](../../specs/lookup/decision_log.md). The online sources are in `RemoteEstimation/Lookup/`, tested in `OnlineSourceTests` and `ModelFoodSourceTests` in `Tests/RemoteEstimationTests/`. The app makes the one service in `AppData.lookup`, over the meal review's `FoodIndex` and quick adds and the sources of `AppModels.onlineFoodSources`; no page asks it. Its Settings page is in [platform-settings.md](platform-settings.md#food-lookup-foodlookupfoodlookupsettingspageswift). For a person, the same in plain words is [FOOD_LOOKUP.md](../FOOD_LOOKUP.md).

## A call

- `FoodLookupService.answers` works out the phone's matches for every question first, then asks online only while something online could change an answer. `Call` (private) holds the replies so far, and `Call.matches(for:)` is the whole order of sources: it gives nil while a reply that is preferred to what has arrived is awaited. Change the order there.
- The limit is `LookupSettings.wait`, read with the switches at the start of each call; the service has none of its own, so a test sets it in the store.
- `ask` races its requests with the limit through one `AsyncStream` and unstructured tasks. A task group would wait for a source that ignores its cancellation, and the limit would not hold.
- A call returns as soon as no reply still to come can change an answer (Q31), so a held source late in the list delays nothing.
- With a place named and a food the phone lacks, each source gets two requests, one with the place and one without.
- Sources get the words as said (Q30). `FoodIndex.words` is for comparing only.

- The order is quick adds, the user's earlier record of the same words and place, the place's own figures online, the food database, any figure online, and last a model's own estimate. Online, the order is that of the list the service is given: Open Food Facts, FoodData Central, the model.
- Several matches of the source that answers are one answer, the first, only where every one has a carbohydrate and they lie within 10 g before rounding. Otherwise all of them are a choice, best first.

## Earlier records

- `EarlierSource` (`FoodSources.swift`) finds the newest intake with a `lookup` entry of the same `asked` and `place` that can be given again, and passes over the rest. `Call.Asked.own` holds its one match or the quick adds', and nothing is asked online for a question that has one.
- A food of the database (`.table` with no page) is read again by its name, so it has its protein, fat and alcohol and the time of the call. An online food comes from the entry, with the `read` it was kept with, and without protein or fat, which the entry does not hold.
- An online entry's serving is its grams ÷ its servings, and none where `amount_source` is absent, which is how an entry shows that the user said the grams.
- `place` in the entry is what the asker names. A place found from the position is not told to the asker, so a record made at one keeps none, and its figure then answers the same words wherever no place is named.
- A test of the service has a database of its own, `TestRecords`; an empty one remembers nothing.

## Amounts

- `amount(_:of:)` has one form for a `Food` and one for an `OnlineFood`. Both give nil for a missing amount, and never a guess.
- `MatchedAmount.servings` multiplies a `.perServing` figure and `grams` a `.per100Grams` one. An amount set for the wrong one gives a wrong dose, so grams of a food with a figure for a serving become a fraction of a serving (Q32).
- A `.per100Millilitres` figure is multiplied by `millilitres` alone and never by grams: a match with such a figure and an amount in grams has no carbohydrate.
- `MatchedAmount.servings` is 1 for a volume, whatever the count; the volume is in `millilitres`.
- With a volume, `DatabaseSource` drops the solids only where a drink matched too. `chips` by the pint are still found, with the amount missing.
- `DatabaseSource` drops the foods marked `trace` after it has picked the drinks, so a volume of `spirits` is no match and does not fall to a solid with the word. `Lager, standard`, `Lager, premium` and `Spirits, 40% volume` are the three; a whisky or a gin is so answered online or not at all.
- The name of the food database's source ends `, as monosaccharide`, as FoodData Central's ends `, less fibre`: a source's way of counting is in its name. The names of a serving and a density have none.
- A match whose amount is missing has a nil `carbohydrate`, and among several makes the answer a choice (Q9).

## Online sources

- `DatabaseRequest` carries the request of both databases: one try, no redirect, and one `event=online_failed source= code=` line where it fails. A request cancelled because its answer was not needed writes no line.
- What is sent is the food's words and the place's, and nothing of the amount. Open Food Facts gets them with `Medata/<version>` as `User-Agent`, FoodData Central with the user's key in the address, the model in a fixed text with the user's key in a header.
- `holds` compares a name, a brand or a shop with the words asked for by `FoodIndex.words`. A place found as `Tesco Express` is not the brand `Tesco`: every word of the place has to be in the brand's name.
- **Open Food Facts.** A product's fields are read one by one, so one in an unexpected form (a figure written as text, a null) loses that product and not the reply. A place matches a product's shops as well as its brands, so a Warburtons muffin sold at Tesco is one of Tesco's foods. `carbohydrates_100g` of an American packet has the fibre in it; nothing in the fields asked for tells.
- **FoodData Central.** The search is a `POST`: as a `GET` it answers 400 to a `dataType` with brackets. `foodNutrients` is for 100 g whatever `servingSize` is. Survey and SR Legacy foods come with no serving, so they need an amount in grams.
- **The remote model.** `ModelFoodSource` reads the selected model and key at each call. `FoodFigureRequest` holds the wording; raise its `wording` with any change to the text or the schema. An answer whose `page` is no `https` address is an estimate, even where it names a publisher. The page is not opened to check it.
- A figure for a serving stays `.perServing`. One above the serving's stated weight is left out, protein and fat as well.
- A reply that stops at `pause_turn` is `invalid`: going on would be a second request.
- The databases read a drink's figure for 100 ml as one for 100 g, and take no serving in millilitres; the model is told that `100 g` stands for 100 ml of a drink.
- **The place.** `PlaceFinder` (`RemoteEstimation/PlaceSearch/`) takes the first position Core Location gives and asks Apple's map search for places within 50 m; `nearest` picks among them and is the part under test. `place()` has no limit of its own: the wait set ends it, and `event=place_search_failed code=no_position` then says that no position came. The other codes are `map_search` and `nothing_near`.
- `CLServiceSession` is absent on macOS, so `requestPermission()` asks for nothing there and gives `permission`. The session is held for as long as the finder is, so the app has one finder, `AppModels.places`, which the Settings page and the service share.
- `Fixtures/openfoodfacts_search.json` and `fdc_search.json` are replies of the two services for `muffin`, recorded on 31 December 2026 and cut to a few products. `anthropic_food_reply.json` and `openai_food_reply.json` are written from the providers' documentation of a reply that used web search; no reply of either has been recorded.

## Shown

`FoodAnswerRow` (`Medata/Shared/Components/`) shows one match and opens its working beneath itself. No page places it. The words are `MealText.amount(_:)` and `working(_:)`, tested in `FoodWorkingTests` in `MealTextTests.swift`.

- A figure is shown to at most three decimals, so a density of 0.95519… reads `0.955`. The grams of a volume are shown whole, and the carbohydrate is still worked out from all their decimals.
- The last line of `working` is always the source of the carbohydrate; the row makes that one a link.

## Kept with a record

`FoodMatch.detail(asked:place:)` and `init?(detail:)` are in `LookupDetail.swift`. `asked` is the question's words as `FoodIndex.words` gives them, and is no part of the match read back. Protein and fat are not in it, and `read` is kept to the second, so a match read back can differ from the one recorded in those.

## Tests

- `TestClock` is a real `Clock` moved by hand; wait for `isSlept()` before advancing it. `Gate` holds a source and ignores cancellation, which is how the tests of the limit prove that nothing waits.
- The label check's rows, its run and its report are the target `Tests/LabelCheck/`, `package` and in no product, because two test targets use them.
- `LabelCheckTests` prints one line for each food of `Fixtures/label_check.json` and passes whatever the count while `complete` is false. Two of its four rows are within 10 g: `weetabix` is a choice, since its two records have no serving, and `baked beans` is too far, since the usual serving is 120 g and the label's half can is 207 g.
- `OnlineLabelCheckTests` is the same check with the online sources. It sends the rows' foods and places over the network, and with a model's key it costs money, so it is skipped unless `MEDATA_LOOKUP_ONLINE` is set. A source whose key is absent is left out. It passes whatever the count while `complete` is false, and then needs 16.

  ```sh
  MEDATA_LOOKUP_ONLINE=1 MEDATA_FDC_KEY=<key> MEDATA_LOOKUP_PROVIDER=anthropic MEDATA_LOOKUP_MODEL=claude-sonnet-5-6 \
    MEDATA_LOOKUP_KEY=<key> swift test --package-path Packages/MedataKit --filter OnlineLabelCheckTests
  ```

  A line for each row gives the seconds and the number of foods of each call, `stopped` for one cut off by the limit or no longer needed, and `not asked` where the phone had the answer.

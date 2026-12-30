# The food lookup

The lookup gives the carbohydrate of a food you describe: what it is, how much of it where you know, and where you bought it where that matters. What it must do is in [specs/lookup](../specs/lookup/requirements.md); how the code works is in the [notes](agent-notes/lookup.md).

**Nothing in the app asks it yet.** Voice is to be the first to. What can be tried now is its settings page and the label check, which prints what it answers.

## How it finds a figure

It takes the first of these that has the food:

1. Your quick adds, where the name is the words you said, in any order.
2. The named place's own published figures, online.
3. The food database on the phone, the one photo estimates use.
4. Any published figure online.
5. A remote model's own estimate, named `Estimate by <model>`, only where nothing else has the food.

Online means three sources, preferred in this order: Open Food Facts, USDA FoodData Central, then the remote model you set up for remote estimation, which gives the page it read. All are asked at once. After 8 seconds it answers with what has arrived and what is on the phone.

The amount is what you said, in grams, a count, or for a drink a volume (a pint is 568 ml). With no amount it is one usual serving, and the answer says so. With neither, the answer is the carbohydrate per 100 g, marked `amount missing`. Where several foods match and differ by more than 10 g of carbohydrate, you are given all of them to choose from.

The figure always comes from the source. Medata does the multiplication and rounds only the result.

## Settings > Food lookup

| | |
| --- | --- |
| **Online lookup** | Off at first. Sends the food and the place to the three online sources |
| **Use my location** | Off at first, and can be changed only while Online lookup is on. Asks for the permission when turned on. Sends your position to Apple Maps to find the shop, café or pub you are at. While location is denied, `Location access denied` and `Open Settings` show beneath it |
| **FoodData Central** | Your own key, from <https://fdc.nal.usda.gov/api-key-signup>. Without one that source is not asked. It is kept in the Keychain and is not exported |
| The last line | `Remote model: <name>`, or `No remote model set up`. The model is chosen on the Remote estimation page, and each question to it is paid for by your account with its provider |

## An answer on screen

`FoodAnswerRow` is the row whoever asks will show. It has no place in the app yet.

- The food's name, with the rounded carbohydrate at the right (`38 g carbs`), beneath the name where both do not fit. With the amount missing it shows what the source gives instead: `47.8 g per 100 g` or `31.5 g per serving`.
- The amount: `200 g`, `100 g · usual serving`, `2 servings` for a quick add, or `amount missing`.
- The source's name.

A tap shows the working, and the source's page as a link named by its site:

```
568 ml × 1.01 g per ml = 574 g
density of Beer
574 g × 3.2 g per 100 g = 18 g
CoFID 2021, 17-767
```

## Add a serving

A serving is a row of [`Tools/food_db/sources/servings.csv`](../Tools/food_db/sources/servings.csv): the food (a food-list name such as `white_rice`, or a further food's id such as `cofid_11_973`), the unit and its weight, the usual serving, and the record each weight is from. A usual serving needs a record; a row may give it alone, with no unit. Then build the database again as [MODEL_TRAINING.md](MODEL_TRAINING.md#the-food-database-and-calibration) says, and copy the file over `Packages/MedataKit/Tests/EstimationTests/Fixtures/FoodDatabase.json`. The meal review steps by the same servings.

## Add an online source

Write a conformer of `OnlineFoodSource` in `Packages/MedataKit/Sources/RemoteEstimation/Lookup/`. It returns the foods whose name holds the words, each with its source's kind, name and page, and an empty list on any failure. Test it against a recorded reply in `Tests/RemoteEstimationTests/Fixtures/`. Then add one line to the list in `foodLookup` of [`AppData.swift`](../Medata/App/AppData.swift); its place in the list is its place in the order of preference. Say what it is sent in the [design](../specs/lookup/design.md#online) and on the settings page.

## Check it against labels

`Packages/MedataKit/Tests/FoodLookupTests/Fixtures/label_check.json` holds foods, the words said for each and the carbohydrate on its label. This prints each answer from the phone alone, its difference from the label, and how many are within 10 g:

```sh
swift test --package-path Packages/MedataKit --filter LabelCheckTests
```

With the online sources, which sends the rows' words to them and, with a model, costs money on the provider's account:

```sh
export MEDATA_LOOKUP_ONLINE=1
export MEDATA_FDC_KEY=<key>                 # optional
export MEDATA_LOOKUP_PROVIDER=anthropic     # or openai; the next three go together, and are optional
export MEDATA_LOOKUP_MODEL=claude-sonnet-5-6
export MEDATA_LOOKUP_KEY=<key>
swift test --package-path Packages/MedataKit --filter OnlineLabelCheckTests
```

It prints the source that answered each row and each source's seconds, and waits 12 seconds between rows.

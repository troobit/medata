# The food lookup

The food lookup turns a description of a food, such as `two slices of white bread`, into its carbohydrate, and says where the figure is from. It is made for recording by voice. This page says how it finds a figure, how to add to what it knows, and how to check it. Paths that start with a module's name are under `Packages/MedataKit/Sources/`.

The app has the lookup and its page in Settings, and no page that asks it. What it answers can be seen by running [the check against labels](#check-it-against-labels).

## How it finds a figure

It asks these in order and uses the first that has the food:

1. **Your quick adds**, where the name is exactly the words you use.
2. **What you recorded before** for the same words, and the same place where you name one. A food you chose from several is not asked about again. An estimate is not repeated this way, and a record you delete is forgotten.
3. **The place's own figures**, found online, where a place is known: what a shop, café or maker publishes.
4. **The food database** in the app, the one a photo estimate uses.
5. **Any published figure**, found online.
6. **The remote model's own estimate**, where nothing else has the food. It is named as an estimate.

Online, three sources are asked at the same time and preferred in this order: Open Food Facts, which holds packets' labels; USDA FoodData Central, which needs a free key of your own ([sign up](https://fdc.nal.usda.gov/api-key-signup)); and the remote model set up for remote estimation, which has to give the page it read. They are asked only while [`Online lookup`](#set-it-up) is on. After the [`Online wait`](#set-it-up), 8 seconds until you change it, the answer is made from what has arrived and what is on the phone.

**The amount** is what you say: grams, a number of pieces or servings, or for a drink a volume. With no amount it is the *usual serving*, the weight a published survey gives as eaten at once. Where neither is known, the answer is the carbohydrate for 100 g, marked `amount missing`.

**The arithmetic** is done by Medata and can always be seen. Two slices of white bread:

```text
2 × 36 g = 72 g
BDA Food Fact Sheet: Portion sizes April 2021, Bread
72 g × 48.7 g per 100 g = 35 g
CoFID 2021, 11-1145, as monosaccharide
```

**Alcohol** is worked out as the carbohydrate is, where the food database or your quick add gives it. A record made from the answer holds it in standard drinks of 10 g. The online sources give none.

**A trace** in the food table counts as 0 g: cheese and meat are answered with no carbohydrate. The exception is a drink with alcohol. The table gives `Lager, standard`, `Lager, premium` and `Spirits, 40% volume` a trace, though makers print about 2.5 g per 100 ml on a lager, so those three are not answered from the table. They are looked up online, or not found.

**Several foods can match.** Where their carbohydrate is within 10 g, the best match is the answer. Where it is further apart, or the amount of one is unknown, all of them are given to choose from. A fuller name gives a shorter list. A food you eat often is best kept as a quick add, which comes first.

### What carbohydrate means

On a label in Ireland or the UK it is the carbohydrate the body can use, by weight, without the fibre. Not every source counts so:

| Source | Its figure |
| --- | --- |
| Quick add | Yours, as you typed it |
| Food database | As monosaccharide, about a tenth above a label's for starch. The source's name ends `as monosaccharide` |
| USDA FoodData Central | Less its fibre where the fibre is given; the name then ends `less fibre` |
| Open Food Facts | The packet's. An American packet counts the fibre in and reads high by it; nothing tells the two apart |
| Remote model | The page's. The model is asked for carbohydrate without fibre, which cannot be checked |

### How a found food looks

A row has the food's name with its carbohydrate at the right (`35 g carbs`), beneath it the amount, and beneath that the source. The amount reads `100 g · usual serving` where you gave none. A tap on the row opens the arithmetic beneath it, as above, and another closes it. The last line is the source of the carbohydrate, underlined where it opens the page the figure was read on.

## Set it up

**Settings > Food lookup** has all of it. With everything off, a lookup uses what is on the phone and sends nothing.

| On the page | What it does |
| --- | --- |
| **Online lookup** | Off at first. On, it sends the food and the place to the online sources, never the amount |
| **Use my location** | Off at first, and can be changed only while `Online lookup` is on. On, a food said with no place is looked up at the shop, café or pub you are at: your position goes to Apple Maps, and the place's name to the online sources. The position is not stored. iOS asks for permission the first time. Where it is refused, `Location access denied` shows beneath the switch, with `Open Settings` |
| **Online wait** | How long an online answer is waited for: 5, 8, 15 or 30 seconds, or a minute. Set it longer where the connection is slow or the remote model is cut off |
| **USDA FoodData Central** | Your key for it. With none, it is not asked. The key is kept in the Keychain; clear the field to remove it |
| **Remote model** | The model that is asked, or `No remote model set up`. It is chosen, with its key, under **Settings > Remote estimation**, which has to be on. Each question it is asked costs money on your account |

## Add a serving

A food with no serving is answered only for 100 g, or where you say grams. A serving is a row of `Tools/food_db/sources/servings.csv`:

| Column | Holds |
| --- | --- |
| `food` | The food's `id` in `Medata/Resources/FoodDatabase.json`. For a food of the photo estimate's list it is a name, `white_bread`; for any other, one such as `cofid_11_737` |
| `unit`, `plural`, `grams_per_unit`, `step` | A piece: `slice`, `slices`, 36, and how much of one the meal review steps by, 0.5. All four, or none |
| `dataset`, `record` | Where the piece's weight is published |
| `usual_grams`, `usual_dataset`, `usual_record` | The weight eaten at once and where that is published. All three, or none |

Every weight has to name a record that states it: the figure ends in a dose. The sources in use, in order of preference, are the Irish Food Portion Sizes Database (`iuna_portion_sizes`), the BDA's portion sheet (`bda_portion_sizes`) and USDA FoodData Central (`usda_fdc`). For the last, the build reads the weight from the dataset, so the row leaves it empty.

Then build the database, as in [MODEL_TRAINING.md](MODEL_TRAINING.md#the-food-database-and-calibration), and read the `checks` it prints. No code changes. The meal review steps the food by the same piece.

## Add an online source

1. Record one reply of the service, cut it to a few foods, and put it in `Packages/MedataKit/Tests/RemoteEstimationTests/Fixtures/`. Tests use no network.
2. In `RemoteEstimation/Lookup/`, add a type that conforms to `OnlineFoodSource`. It has one function, which takes the words and perhaps a place and gives the foods found. `OpenFoodFactsSource.swift` is the shortest to copy: `DatabaseRequest` makes the request, and `holds` compares names. Each food needs the name of its source and, where there is one, its page. A failure gives no foods.
3. Write its tests beside `OnlineSourceTests`: what is sent, what is left out, and a carbohydrate figure that is for 100 g and one that is for a serving, whichever the service gives. Taking one for the other gives a wrong dose.
4. Add it to `AppModels.onlineFoodSources` in `Medata/App/AppModels.swift`. Its place in the list is its place in the order.

Say in the [design](../specs/lookup/design.md#online) what it sends, before the code, and name it in the line under `Online lookup` on the Settings page.

## Check it against labels

`Packages/MedataKit/Tests/FoodLookupTests/Fixtures/label_check.json` lists foods with the carbohydrate on their labels. A test looks each one up and prints what it found, how far it is from the label and why a miss missed:

```sh
swift test --package-path Packages/MedataKit --filter LabelCheckTests
```

This uses the phone's own sources and no network. The aim is 16 of 20 foods within 10 g, with online lookup on ([lookup 5.1](../specs/lookup/requirements.md#5.1)). The file has four foods, so nothing is judged yet: two of the four are within 10 g from the phone alone. To add your own, copy a row and change it. `amount` is `null`, `{"grams": 80}` or `{"count": 2, "unit": "slice"}`, with `null` for a unit you would not say. At 20 foods, set `complete` to `true`, and the tests fail where too few are close.

The same check with the online sources sends those foods and places over the network, and with a model's key it costs money. Leave out the variables of a source you have no key for:

```sh
MEDATA_LOOKUP_ONLINE=1 \
MEDATA_FDC_KEY=<your FoodData Central key> \
MEDATA_LOOKUP_PROVIDER=anthropic MEDATA_LOOKUP_MODEL=claude-sonnet-5-6 MEDATA_LOOKUP_KEY=<your key> \
  swift test --package-path Packages/MedataKit --filter OnlineLabelCheckTests
```

It prints how long each source took, and which were cut off at 8 seconds, the wait this check uses.

How the code works is in the [notes](agent-notes/lookup.md); the rules are in the [spec](../specs/lookup/requirements.md).

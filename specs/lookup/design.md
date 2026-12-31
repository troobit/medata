# Food lookup — Design

## Overview

The food lookup turns a food's description into its carbohydrate. One object answers every asker. It tries its sources in a fixed order, takes the first that has the food, and returns the source's own figure with the amount it is for; Medata does the multiplication and shows it. Where that source also gives the food's protein and fat, the answer holds them too. Two sources are on the phone: the user's quick adds, and the food database the photo estimate already uses, with its servings. The rest are online, asked only while a switch is on, first for a named place's own figures and last for any published figure: two public food databases, Open Food Facts and USDA FoodData Central, and then the remote model the user has set up for remote estimation, which is asked for the food's published figures and the page it read them on. A model's answer with no page is an estimate, given only where nothing else has the food and named as one. Every figure carries where it was read and when. Nothing about any place is kept in the app or the repository. Requirement numbers refer to [requirements.md](requirements.md); layout, modules, storage, Settings, permissions, logging and test conventions are those of the [platform design](../platform/design.md).

Terms used below:

- **Question**: one food as the user described it, with its amount where one was given.
- **Match**: one food a source holds, with its figure, its source and the amount it is worked out for.
- **Serving**: the household unit a food is stepped by in the meal review, with its weight: a slice, a spoon, a muffin ([estimation 5.6](../estimation/requirements.md#5.6)).
- **Usual serving**: the weight used where the user gave no amount.
- **Place**: a shop, café, pub or maker, named by the user or found from the phone's position.

## Architecture

### What it builds on

The lookup is mostly existing code put to a second use. Each row is something the app or its tools already have, and what the lookup takes from it.

| Existing | Where | What the lookup takes | What changes there |
| --- | --- | --- | --- |
| `FoodDatabase`, `Food`, `Sourced` | `Estimation/Foods/FoodDatabase.swift` | Every figure on the phone: carbohydrate, protein and fat per 100 g, each with its source; and a drink's `kind` and `density` with its source, by which a volume becomes grams | `Food` gains `usual`, below |
| `Serving`, [`servings.csv`](../../Tools/food_db/sources/servings.csv), `medata food-db build` | The same file; `Tools/food_db/sources/`; `Tools/medata` (`FoodDatabaseBuild.swift`, `SourceTables.swift`) | The weight of a named unit, and the usual serving. No second table, file or command | `Serving` gains `source`; the table gains rows for further foods and three columns; the build writes both |
| `FoodIndex` | `Estimation/Foods/FoodIndex.swift` | The search by words the change-food sheet uses, and its folding of case and accents | A second search, by whole words, beside the one that follows typing |
| `MealState.whole`, `MealState.sum` | `Estimation/Meal/MealState.swift` | The one rounding to whole grams and the one sum of unrounded figures, as a meal's total uses | Both become `public` |
| `MealText` (`grams`, `amount(_:serving:)`, `total`, `whole`) | `Medata/Shared/Formatters/MealText.swift` | The words for grams, servings and a carbohydrate figure | Gains `working(_:)`; `whole` calls `MealState.whole` |
| `Presets` | `Records/Presets.swift` | Quick adds, read at each call | None |
| `Detail` | `Records/Detail.swift` | Where a recorded match is kept | None |
| The `event` table and its index over type and time | `Records/EventLog.swift` | The user's earlier records of a food, read from the `lookup` key their intakes already hold; no store of the lookup's own | One read, `EventLog.newestIntake(holding:in:where:)` |
| CoFID's alcohol column and its `Tr` cells | `Tools/medata/Sources/MedataTools/SourceTables.swift`, which reads the workbook's proximates | Alcohol for drinks | The build reads column `X`, and marks the carbohydrate of a drink with alcohol whose cell is `Tr`; every other `Tr` stays 0 as now |
| `RemoteReply` | `Estimation/Remote/RemoteRunner.swift` | The reply of a provider | One field, `searched`, the addresses the provider's search returned |
| `ProviderClient`, `ProviderFormat`, `AnthropicFormat`, `OpenAIFormat`, `NoRedirects` | `RemoteEstimation/` | The request to the user's model provider: endpoint, headers, key, one try, no redirect, the reading of the reply and of a failure | `ProviderClient` gains `ask`, and each format a second body, for a request of text beside the one for a photo |
| `RemoteEstimationStore.atTap()`, `RemoteModel`, `RemoteProvider`, `remote-models.json` | `Medata/Pages/Settings/RemoteEstimation/`, `Estimation/Remote/` | Which model is asked and with which key: the one selected for remote estimation, and nothing while that is off or has no key | None |
| `Credentials`, `CredentialKey` | `Platform/Credentials.swift` | Where the user's FoodData Central key is kept, as the providers' keys are | One case, `foodDataCentral` |
| The session pattern of `ProviderClient` | `RemoteEstimation/ProviderClient.swift` | For the two databases: an ephemeral session, one try, `NoRedirects`, a configuration tests replace | None |
| `GlucoseSettings` and `exportSettings` | `Glucose/GlucoseSettings.swift` | The form of a settings value: one `Codable` value under one `UserDefaults` key, given to the export as `ExportSetting` rows. There is no shared settings store to use | None |
| The Developer page's `Model wait` (`CaptureDefaults.modelWait`, read at each capture through `ModelWait`) | `Medata/Pages/Settings/Developer/DeveloperPage.swift`, `Estimation/Pipeline/ModelWait.swift` | The form of `Online wait`: a `Picker` over fixed seconds whose value is read when the work starts | None. The value is kept in `LookupSettings` with the switches, not under a key of its own, so the service reads one value |
| `PermissionNotice` | `Medata/Shared/Components/` | The denied state of the location permission | None |
| `FoodDatabase.licence`, About | `Estimation`, `Medata/Pages/Settings/About/` | Attribution of the serving sources, which the food database's own records already carry | None |

`FoodRow`, the meal review's row, is not used for an answer: it is built on a meal's row with its stepper, split and merge.

### Modules

The `FoodLookup` module of `MedataKit` depends on `Platform`, `Records` and `Estimation`. It makes no network request and reads no location: it is given an online source and a place finder as values, and both are in `RemoteEstimation`, which depends on `FoodLookup`.

| File in `Sources/FoodLookup/` | Holds | Criteria |
| --- | --- | --- |
| `FoodLookup.swift` | The interface every asker uses: `FoodQuestion`, `FoodAmount`, `FoodSource`, `FoodMatch`, `FoodAnswer`, `FoodLookingUp` | 1.1, 2.1, 2.2, 2.6 |
| `FoodSources.swift` | The two sources on the phone, and the amount a food is worked out for | 1.1, 2.1 to 2.3, 2.6, 3.1 |
| `FoodLookupService.swift` | The one implementation of `FoodLookingUp`: source order, the choice rule, the wait; the protocols `OnlineFoodSource` and `PlaceFinding` | 1.1, 1.2, 2.4, 3.1 to 3.3 |
| `LookupSettings.swift` | The two switches | 4.1, 4.2 |
| `LookupDetail.swift` | A match as keys of an event's `detail` | 2.1, 2.2, 2.5, 2.7 |

| Folder in `Sources/RemoteEstimation/` | Holds | Criteria |
| --- | --- | --- |
| `Lookup/` | The online sources, one file each: `OpenFoodFactsSource`, `FoodDataCentralSource`, `ModelFoodSource`. The only places a lookup makes a network request | 3.1, 3.2, 3.3, 4.1 |
| `PlaceSearch/` | `PlaceFinder`: the one place Medata reads location, and its request to Apple's map search | 4.2 |

### Lint

[`.swiftlint.yml`](../../.swiftlint.yml) changes in one place. Network requests stay where they are allowed today, since both new folders are inside `RemoteEstimation`. The rule `device_identity_or_location` is split in two:

| Rule | Matches | Allowed in |
| --- | --- | --- |
| `device_identity` | `identifierForVendor`, `advertisingIdentifier`, `ASIdentifierManager`, `import AdSupport` | nowhere |
| `location_outside_place_search` | `import CoreLocation`, `CLLocation…`, `CLServiceSession`, `import MapKit`, `MKLocalSearch`, `MKLocalPointsOfInterestRequest` | `/Sources/RemoteEstimation/PlaceSearch/` |

`Config/scripts/tests/lint-fixtures` gains a file that fails for `import CoreLocation` in another `RemoteEstimation` folder and one that passes inside `PlaceSearch/`. The platform design's module table gains the `FoodLookup` row and its Lint row names the one folder where location is read ([platform 2.4](../platform/requirements.md#2.4)).

### App target

| Path | What | Criteria |
| --- | --- | --- |
| `Medata/App/AppData.swift` | Makes the one `FoodLookupService` over the `FoodIndex` and `Presets` the app already has, and holds it as `lookup: any FoodLookingUp`, nil where the food database did not load | 1.2 |
| `Medata/App/AppModels.swift` | The list of online sources, the one `PlaceFinder`, and the store of typed keys, which the page and the service share | 3.3, 4.2 |
| `Medata/Pages/Settings/FoodLookup/` | The Food lookup page of Settings ([platform 8.1](../platform/requirements.md#8.1)), pushed: two switches and the FoodData Central key | 3.3, 4.1, 4.2 |
| `Medata/Shared/Components/FoodAnswerRow.swift` | One match as a row; a tap shows its working | 2.1, 2.2, 2.5 |
| `Medata/Shared/Formatters/MealText.swift` | `working(_:)`, beside the meal's texts | 2.5 |
| `Config/Medata-Info.plist` | `NSLocationWhenInUseUsageDescription`: `Finds the shop, café or pub you are at when you look up a food.` | 4.2 |

The page inventory of the platform design gains `Settings/FoodLookup` (Food lookup settings, pushed, lookup). The lookup adds no other page: the surfaces that show an answer are those of whoever asks, and they place `FoodAnswerRow`. The lookup adds no bundled file, no source table and no command.

### Order of work in one call

```mermaid
flowchart TD
    Q[questions, place named or not] --> P{place named?}
    P -- no, both switches on --> L[PlaceFinder: position, then Apple's map search]
    P -- yes --> S
    L --> S[for each question]
    S --> A[1 quick adds]
    A -- none --> R[the user's earlier record of the same words and place]
    R -- none --> C[2 the place's own figures: Open Food Facts, FoodData Central, then the model with a page]
    C -- none --> D[3 food database]
    D -- none --> E[4 any published figure: Open Food Facts, FoodData Central, then the model with a page]
    E -- none --> F[the model's own estimate]
    F -- none --> N[no answer]
```

Steps 1 and 3 are on the phone and finish in milliseconds. Steps 2 and 4 and the estimate run only while `Online lookup` is on, and the whole call, place search included, has one limit, the wait set (3.2, 3.5). With `Online lookup` off, or no place, step 2 is passed over. The diagram is the order in which answers are preferred; the online sources are asked at the same time.

## Components and Interfaces

### The interface

`FoodLookup.swift` is as it stands in the package. An asker makes `FoodQuestion`s, calls `answers(to:at:)` and gets one `FoodAnswer` for each, in their order (1.1). How the fields are filled:

| Field | Value | Criteria |
| --- | --- | --- |
| `FoodMatch.food` | The name as the source has it: the quick add's name, the database's name, the product's name | 2.1 |
| `FoodMatch.figure` | `.per100Grams` from the food database, a packet or an online table; `.perServing` from a quick add, and from a model where the page gives a dish's figure and not its weight | 2.1, 2.5 |
| `FoodMatch.alcoholFigure` | Grams of alcohol, from the food database's drinks and from a quick add that holds alcohol; nil from every other source | 2.8 |
| `FoodMatch.proteinFigure`, `fatFigure` | The protein and fat the same record, packet or quick add gives, in the form of `figure`; nil where it gives none. Never taken from another source | 2.6 |
| `FoodMatch.source` | Where the carbohydrate figure was published (table below), and so the protein and fat | 2.2, 2.6 |
| `MatchedAmount.isStated` | True where the question had an amount; false where it had none and one usual serving is used | 2.1 |
| `MatchedAmount.grams` | All of it. Nil for a `.perServing` figure with no weight | 2.1 |
| `MatchedAmount.source` | Where the weight of the serving was published, or the density a volume was turned into grams by. Nil only where the user said grams | 2.2, 1.3 |
| `MatchedAmount.millilitres` | The volume the grams were worked out from; nil for every other amount | 1.3 |
| `FoodMatch.amount` | Nil where the user gave no amount and the food has no usual serving, and where the user named a unit the food's serving is not | 2.3 |

A match with a nil `amount` has a nil `carbohydrate`; its `figure` is then the carbohydrate per 100 g, and the asker says the amount is missing (2.3). A food whose source gives 0 g of carbohydrate is a match like any other: its `figure` is 0, its `carbohydrate` 0 g, and its protein and fat are held where given (2.6).

| Source | `FoodSource.kind` | `name` as shown | `page` |
| --- | --- | --- | --- |
| A quick add | `.quickAdd` | `Quick add` | none |
| The food database | `.table` | The table and its record, as the database stores it, and how the table counts carbohydrate (2.10): `CoFID 2021, 11-862, as monosaccharide` | none |
| A serving's weight | `.table` | The table and its record, as the database stores it: `Irish Food Portion Sizes Database 2013, Muffins` | none |
| A drink's density | `.table` | The density's source, as the database stores it: `CoFID 2021, 12-313` for milk, `density of Beer` for a stout | none |
| A packet's figures, the place's or any other | `.publisher` | The maker, and where it was read: `Tesco, label on Open Food Facts`; `McDonald's, label on USDA FoodData Central` | The product's page in that database |
| An online table's food | `.table` | The table and its entry: `USDA FoodData Central, SR Legacy 18274` | The food's page in that database |
| A model's answer with the page it read | `.model` | The page's publisher and the model: `Wetherspoon, read by sonnet5.6` | The page the model read |
| A model's own estimate | `.estimate` | `Estimate by sonnet5.6` | none |

Every source also carries `read`, the instant the lookup read it: for the phone's sources and the online ones alike, the time of the call (2.7). No match is made without both sources filled as this table says. A product with no maker is not given, and a model's answer with no page is never given as anything but an estimate (2.2).

**The change to `FoodLookup.swift`.** `FoodSource` gains two kinds and one field, `MatchedAmount` one field, `NutrientFigure` one case and `FoodMatch` its alcohol, and nothing else in the file changes:

```swift
public struct FoodSource: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable {
        case quickAdd, table, publisher
        /// A remote model's answer, with the page it read the figure on (2.2).
        case model
        /// A remote model's own estimate, with no page (2.2).
        case estimate
    }

    public var kind: Kind
    /// As it is shown: `Quick add`, `CoFID 2021, 11-862`, the maker's or place's name, or the model's.
    public var name: String
    /// The page an online figure was read from.
    public var page: URL?
    /// When the lookup read the figure; set on every match (2.7).
    public var read: Date?

    public init(kind: Kind, name: String, page: URL? = nil, read: Date? = nil)
}

public struct MatchedAmount: Sendable, Equatable {
    // … as it is, and:
    /// The volume the grams were worked out from, for a drink asked for by volume (1.3); nil otherwise.
    public var millilitres: Double?

    public init(servings: Double = 1, grams: Double?, isStated: Bool, source: FoodSource?, millilitres: Double? = nil)
}

public enum NutrientFigure: Sendable, Equatable {
    case per100Grams(Double)
    case perServing(Double)
    /// A drink whose label gives its figures by volume; worked out from `MatchedAmount.millilitres`.
    case per100Millilitres(Double)
}

public struct FoodMatch: Sendable, Equatable {
    // … as it is, and:
    /// Grams of alcohol; nil where the carbohydrate's source gives none (2.8).
    public var alcoholFigure: NutrientFigure?

    public init(
        food: String, figure: NutrientFigure, protein: NutrientFigure? = nil, fat: NutrientFigure? = nil,
        alcohol: NutrientFigure? = nil, source: FoodSource, amount: MatchedAmount?
    )

    /// Grams of alcohol, not rounded; a standard drink is 10 g.
    public var alcohol: Double? { get }
}
```

`.per100Millilitres(v)` gives `millilitres × v ÷ 100`, and nothing where the amount has no `millilitres`.

### Servings in the food database

The weights the lookup needs are the food database's own, built from the table that already holds them.

```swift
public struct Serving: Sendable, Codable, Equatable {
    public var unit: String
    public var plural: String
    public var gramsPerUnit: Double
    public var step: Double
    /// The table and its record, as `Sourced.source` is written.
    public var source: String
}

public struct Food {
    // … as it is, and:
    /// The weight usually eaten at once, in grams, with the table and record that give it.
    public var usual: Sourced<Double>?
}
```

`Serving.source` is the `dataset` and `record` each row of `servings.csv` already has, which the build reads today and leaves out of the file. `Food.usual` is new because one serving for each food cannot meet 2.1 and 2.3 for every food: the serving of rice is a spoon of 50 g, which is what the review steps by and not what is usually eaten. For a food eaten by the piece the two are the same weight from the same record.

Beside its columns for a unit, `servings.csv` has two things for the lookup, and `medata food-db build` writes them into the file:

| In the table | Detail |
| --- | --- |
| Rows for further foods | A row's `food` may be a further food's id (`cofid_11_973`) as well as a food-list key. The build refuses an id the database does not hold |
| Three columns: `usual_grams`, `usual_dataset`, `usual_record` | The usual serving and where it is published. Empty for a food with none. A row may hold these alone, with no unit, for a food that has a usual serving and no piece |

A weight is taken from these, the first that has the food; the first two are the sources the table uses today ([training design](../training/design.md)):

| Order | Source | What is taken | On the Mac |
| --- | --- | --- | --- |
| 1 | Irish Food Portion Sizes Database (Irish Universities Nutrition Alliance, first edition, 2013) | A piece where it states one (`1 medium = 100 g`); the median weight eaten by adults aged 18 to 64 (its Table 4) as the usual serving | `data/iuna_portion_sizes/` |
| 2 | BDA Food Fact Sheet: Portion sizes (British Dietetic Association, April 2021) | Named pieces, spoons and handfuls | typed from the sheet |
| 3 | USDA FoodData Central, SR Legacy 2018-04 and Foundation Foods 2026-10-29 | A named piece from the record's `foodPortions` (`1 muffin = 57 g`) | `data/usda_fdc/` |

For a USDA row the record names the portion after its number (`SR Legacy 11529, medium whole (2-3/5" dia)`) and the row has no weight: the build reads it from the dataset's file, and refuses a row whose record or portion is not there. For the two printed sources the row carries the weight, and its record is the printed row's name. The build refuses a weight with no record, a unit without all its columns, and a second row for one food. A food for which none of the three states a weight has no row: `cereal`, wheat biscuits with their milk, is one.

A food with no row has no serving and no usual serving. It is answered per 100 g with the amount missing (2.3), or in full where the user says grams. Rows are added for the foods of the accuracy check first; a new row changes the file and no code. The meal review gains the same servings, since it reads the same field.

### Matching words

`FoodIndex` gains a second search beside the one the change-food sheet uses. The sheet's search follows typing, so it finds a word by its beginning or middle; a spoken description is whole words.

```swift
extension FoodIndex {
    /// The words of a description or a name, as they are compared whole.
    public static func words(_ text: String) -> [String]
    /// The foods whose name holds every word of the description, whole and in any order, best first.
    public func foods(named description: String) -> [Food]
}
```

`words` uses the index's own folding of case and accents and its split at white space and punctuation, also splits at anything else that is not a letter or digit (so an emoji in a quick add's name is dropped), drops `a`, `an`, `the`, `of`, `some`, `and`, `with`, and brings a plural and its singular to the same word by one rule: a final `s`, not of `ss`, is removed from a word of four letters or more; then a final `ie` becomes `y`, and a final `e` after `ch`, `sh`, `x`, `ss` or `o` is removed (`berries`, `sandwiches`, `potatoes`; `pie` and `pies` are both `py`). A possessive's apostrophe is dropped before the split, so `Sainsbury's` and `Sainsburys` are both `sainsbury`. Words are compared whole, so `rice` is not found in `licorice`. The index folds each name into words once, when it is made. Quick adds' names and products' names are compared by the same `words`, so the rule is one for every source and every asker (1.2).

**The food itself.** Where a food's name is exactly the description's words, `foods(named:)` returns the foods of that name and no other: `milk` is `Milk`, not the 120 foods made with milk. Otherwise every food that holds the words is returned: `guinness` gives `Stout, Guinness`, `orange juice` the two orange juices and, last, mandarins canned in juice, `lager` the five lagers and the shandy made with it.

**Best first.** `foods(named:)` orders its foods by how many words of the name the description does not have, fewest first; then the food list's 101 foods before the rest; then the database's own order.

### Sources on the phone

```swift
protocol PhoneSource: Sendable {
    /// Every match for the question, best first; empty where the source does not have the food.
    func matches(_ question: FoodQuestion) -> [FoodMatch]
}
struct QuickAddSource: PhoneSource { init(presets: Presets) }
struct DatabaseSource: PhoneSource { init(index: FoodIndex) }

/// The amount a food is worked out for, or nil where it is missing (2.3).
func amount(_ asked: FoodAmount?, of food: Food) -> MatchedAmount?
/// The same for an online food, whose one serving is the source's own.
func amount(_ asked: FoodAmount?, of food: OnlineFood) -> MatchedAmount?
```

| Source | Has the food where | Figure and amount | Protein and fat (2.6) | Criteria |
| --- | --- | --- | --- | --- |
| Quick adds | A quick add's name has exactly the question's words, and the question's amount is none or a count with no unit | `.perServing(carbs)`; `servings` is the count or 1; no grams. Its source and the amount's source are both `Quick add` | The quick add's own, for a serving, where it holds them | 3.1, 2.2 |
| Food database | `FoodIndex.foods(named:)` returns it and its carbohydrate is not marked absent (2.9); where the question's amount is a volume and any food returned is a `liquid`, only those that are | `.per100Grams` of the food's carbohydrate; the amount from `amount`, with the food's `serving`, `usual`, `kind` and `density` | The food's per 100 g, each only where its source is the carbohydrate's record | 3.1, 2.3 |

Quick adds are read at each call, so one saved a moment ago is found, in the order of the preset list. A quick add has no weight, so a question in grams or in a named unit passes it by. A quick add or a food with 0 g of carbohydrate is matched as any other (2.6, [records 4.1](../records/requirements.md#4.1)).

| The question's amount | Grams | `servings` | Weight's source |
| --- | --- | --- | --- |
| None | The usual serving's | 1 | `usual.source` |
| `.grams(g)` | `g` | 1 | None: the user said it |
| `.count(n, of: nil)` where the serving's unit is a word of the food's name (`two boiled potatoes`) | `n` × `gramsPerUnit` | `n` | `serving.source` |
| `.count(n, of: nil)` otherwise (`two doughnuts`) | `n` × the usual serving's | `n` | `usual.source` |
| `.count(n, of: unit)` where the unit is the serving's `unit` or `plural`, compared as words (`two slices`) | `n` × `gramsPerUnit` | `n` | `serving.source` |
| `.count(n, of: unit)` where the unit is a volume and the food's `kind` is `liquid` (`a pint of Guinness`, `200 ml of milk`) | `n` × the unit's millilitres × `density` | 1 | `density.source`; `millilitres` is `n` × the unit's |
| Anything else (no usual serving; another unit; a volume of a solid) | Missing | | |

A count of a food that comes in pieces is of its pieces. The usual serving is what is eaten at once, which may be several: 181 g of boiled potatoes is about three, so two counted by it would be 362 g and not 116 g.

**Volumes (1.3).** The serving's unit is tried first, then the volumes. The units of volume are exact and name no source:

| Unit, compared as words | Millilitres |
| --- | --- |
| `ml`, `millilitre` | 1 |
| `l`, `litre` | 1,000 |
| `pint` | 568 |
| `half pint` | 284 |

The pint is the imperial one, 568 ml, which is what a pint is in Ireland and the UK, where the user's food tables and pubs are; the US pint of 473 ml is not used. A drink's density is the food database's own: a g per ml with its source, which for most drinks is the density of the food-list drink it is like (`density of Beer`). A solid's density there includes the air between pieces and depends on how it is served, so a volume of a solid stays a missing amount.

`glass`, `cup`, `can`, `bottle`, `mug` and the like are not volumes: they are servings, rows of `servings.csv` with their source for the drinks that have one (`Milk`: a glass of 200 g, Irish Food Portion Sizes Database, `Milk as a beverage`), and a drink asked for with no amount gets its usual serving as any food does. A unit a drink has no row for is a missing amount.

| Said | Question | Answer |
| --- | --- | --- |
| `a pint` | `pint`, no amount | The user's quick add `A pint`, which is the first source |
| `a pint of Guinness` | `guinness`, 1 of `pint` | `Stout, Guinness`: `568 ml × 1.01 g per ml = 574 g`, `density of Beer`; `574 g × 3.2 g per 100 g = 18 g`, `CoFID 2021, 17-767, as monosaccharide` |
| `a glass of milk` | `milk`, 1 of `glass` | `Milk`: `1 × 200 g = 200 g`, the Irish database's glass; `200 g × 4.7 g per 100 g = 9 g`, `CoFID 2021, 12-313, as monosaccharide` |
| `a pint of lager` | `lager`, 1 of `pint` | Four drinks the table has a figure for, from 3 g (`Lager, low alcohol`) to 17 g (the shandy): more than 10 g apart, so a choice of the four, best first (2.4). `Lager, standard` and `Lager, premium` are not among them (2.9) |
| `a pint of orange juice` | `orange juice`, 1 of `pint` | Two drinks, 50 g and 48 g: within 10 g, so the first |

**Traces and values not measured (2.9).** CoFID writes `Tr` where a food holds a trace and `N` where a value was not measured. `N` is absent, never 0: a food with `N` for carbohydrate is not in the database, and protein or fat given as `N` is left out. `Tr` is 0 g, as the build reads it, so meat, cheese and the like are answered with 0 g of carbohydrate and their protein and fat. The one exception is a drink that holds alcohol: where a row has alcohol above 0 and `Tr` for carbohydrate, the carbohydrate is absent. CoFID gives `Tr` for `Lager, standard` (17-749) and `Lager, premium` (17-751), whose makers' own figures are about 2.5 g per 100 ml. The build marks those foods alone, `trace` on the carbohydrate (Data Models), since the photo estimate still lists them with the value 0; the lookup does not answer from a marked food, and goes on to the online sources as it does for a food the database lacks. A pint of lager is then a choice among the four the table has figures for (`Lager, alcohol-free`, `Lager, extra strong`, `Lager, low alcohol` and the shandy), or what an online source has for it; and `a pint of Carlsberg`, which the table lacks, is answered online or not at all.

**Alcohol (2.8).** CoFID's proximates give alcohol in g per 100 g (`Stout, Guinness` 3.3, `Lager, standard` 3.2, `Cider, dry` 3.8). The build writes it to `Food.alcohol` for a food where it is above 0, and the database source gives it as `.per100Grams`; a quick add that holds alcohol gives `.perServing` of its standard drinks × 10. The online sources give none. A pint of Guinness is `574 g × 3.3 g per 100 g = 18.9 g`, 1.9 standard drinks. Whoever records the answer writes `alcohol ÷ 10`, to one decimal place, as the intake's alcohol ([records 3.2](../records/requirements.md#3.2)).

**What carbohydrate means (2.10).** One meaning for every figure: a label's in Ireland and the UK, the carbohydrate the body can use, by weight, without fibre.

| Source | Its own way | What the lookup does |
| --- | --- | --- |
| Quick add | The user's figure | As given |
| Food database (CoFID) | Available carbohydrate as monosaccharide equivalents, about a tenth above the label's weight for starch | As given, and the source's name ends `as monosaccharide`. The database holds no split of starch and sugars to convert by; converting it is a change to the food database ([estimation 5.4](../estimation/requirements.md#5.4)) |
| USDA FoodData Central | Carbohydrate by difference, fibre included; it says so | Less fibre where the food gives its fibre, and the name ends `less fibre` |
| Open Food Facts | The packet's. An Irish or UK packet leaves fibre out and a US packet counts it in; the search does not give the product's country | As given. The two cannot be told apart, so a US product reads high by its fibre |
| A model's page | The page's | The instructions ask for carbohydrate without fibre; what the model did with the page's figure cannot be checked |

### The service

```swift
/// One online source of figures. A further source is a further conformer, added to the list the app gives the
/// service; no other source changes (3.3).
public protocol OnlineFoodSource: Sendable {
    /// Foods whose name holds the words, compared by `FoodIndex.words`; with a place, only that place's own.
    /// The words of both are as the user said them. Empty on any failure, and where the source is not set up.
    func foods(named words: [String], place: [String]?) async -> [OnlineFood]
}

public struct OnlineFood: Sendable, Equatable {
    public var name: String
    /// Its kind, name and page, as the table of sources gives them.
    public var source: FoodSource
    public var figure: NutrientFigure
    public var protein: NutrientFigure?
    public var fat: NutrientFigure?
    /// The serving the source states, in grams.
    public var servingGrams: Double?
}

public protocol PlaceFinding: Sendable {
    /// The shop, café or pub the phone is at, or nil.
    func place() async -> String?
}

public struct FoodLookupService: FoodLookingUp {
    /// `online` is in the order its answers are preferred: the databases, then the model.
    public init(
        presets: Presets, index: FoodIndex, eventLog: EventLog, reader: any DatabaseReader, settings: LookupSettings.Store,
        online: [any OnlineFoodSource], places: (any PlaceFinding)?,
        clock: any Clock<Duration> = ContinuousClock(),
        now: @escaping @Sendable () -> Date = Date.init, log: Log = Log(category: "lookup")
    )
    public func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer]
}
```

`AppData` makes one and every asker is handed it, so the same question gets the same answer whichever part of Medata asks (1.2). Its answer depends only on the questions, the place, the quick adds, the food database, the settings and what the online sources return.

For each question it takes the matches of the first step, in the order of 3.1, that has any:

1. Quick adds, then the user's earlier record of the same words and place (below).
2. The place's own published figures: while `Online lookup` is on and a place is known, what the online sources return for that place.
3. The food database.
4. While `Online lookup` is on, what the online sources return with no place.

Within steps 2 and 4 the sources are taken in the order of the list, and the first that returns a food with a source other than `.estimate` answers: Open Food Facts, then FoodData Central, then the model (3.3). A model's estimate is set aside and used only where steps 1 to 4 have nothing (2.2).

The online sources are asked at the same time, for all questions, and only where they can change the answer: with the place where step 1 found nothing, and without it where step 3 also found nothing. Requests without a place do not wait for the place to be found. The order above, not the order of arrival, decides which is used. Once every question is answered by a source that no reply still to come is preferred to, the call returns, and what has not replied is cancelled (Q31). A source is given the words as the user said them, divided at white space, and compares names by `FoodIndex.words`, whose words (`py` for `pie`) find nothing in a search (Q30). A café's or pub's dish is usually answered by the model, from the place's own nutrition page; where the user has set up no model, by the food database's average, until they keep the dish as a quick add.

An online food becomes a match as a database food does: its figures as given, the amount from `amount`, and both sources the food's `source` with `read` set. The source's serving is its usual serving, and it has no other unit and no density:

| The question's amount | A figure per 100 g | A figure for a serving |
| --- | --- | --- |
| None, or a count with no unit | The count × the serving's grams; missing where the source states none | The count of servings, with their grams where the source states them |
| Grams | Those grams | The grams ÷ the serving's grams, as the count of servings; missing where the source states no weight (Q32) |
| A count of a unit, a volume included | Missing | Missing |

**One answer or several (2.4).** From the matches of the step and source that answered:

| Matches | Answer |
| --- | --- |
| None in any source | `.none` |
| One | `.match` |
| Several, each with a carbohydrate for the amount, the greatest and least no more than 10 g apart before rounding | `.match` of the first |
| Several otherwise: more than 10 g apart, or any with its amount missing | `.choice` of them all, best first |

A match with its amount missing counts as differing, so a food with a known serving is never picked over a better match only because it has one. A choice is never cut down: it holds every match.

**The limit (3.2, 3.5).** The call starts a clock. Place search and online requests are raced against it. When the time set has passed, 8 seconds unless the user has set another, what has not answered is cancelled, and each question is answered from what has arrived and from the phone's sources, which are already worked out. With `Online lookup` off, or no network, nothing is waited for. The time is `LookupSettings.wait`, read at the start of each call as the two switches are, so a change applies from the next lookup; the service has no limit of its own.

**Earlier records (3.4).** `EventLog.newestIntake(holding:in:where:)` reads the newest intake whose `detail` holds the text `"asked":"<the question's words>"` and that has an entry the lookup can answer from, one statement over the events of type `intake`, newest first, read a row at a time. That entry is one of the event's `lookup` array with the same `asked`, and the same `place` compared by `FoodIndex.words`, or none where the question names none. One that is passed over does not hide an older one that can answer: a pie eaten at another place since leaves this place's as it was.

| The entry's source | Answer |
| --- | --- |
| `.table` with no page (the food database) | The database food of that name, by the rules of Sources on the phone, so a food chosen from several is the one answered |
| `.publisher`, `.model`, or `.table` with a page | The entry's figures and source, with the `read` it was kept with; the amount from `amount`, the usual serving being the entry's grams ÷ servings where its amount was not said in grams |
| `.estimate`, `.quickAdd`, or none; a food the database no longer has | Passed over |

An online entry's answer names its source as the record did, and its `read` is the day it was first found; a database food is read again, so its `read` is the time of the call. The place is the one the asker names in the question and gives to `detail`: one found from the position is known only after this step. Deleting the record removes it from here, since nothing else holds it. Changing the record's carbohydrate by hand leaves its `lookup` entry as it was.

### Online

All three sources are in `RemoteEstimation/Lookup/`. Each sends what the table says and nothing else: no amount, since Medata does the arithmetic; no cookie, account, position or identifier (4.1). The place sent is the one the user named or the one found from the position (4.2). The two databases use a session as `ProviderClient` does: no cookie or cache (`URLSessionConfiguration.ephemeral`, replaced in tests), no redirect followed (`NoRedirects`), one try.

| Source | Asked where | Sent | To |
| --- | --- | --- | --- |
| `OpenFoodFactsSource` | `Online lookup` is on | The question's words, with the place's where there is one | Open Food Facts |
| `FoodDataCentralSource` | `Online lookup` is on and the user has typed a FoodData Central key | The same, and the key | USDA FoodData Central |
| `ModelFoodSource` | `Online lookup` is on and remote estimation is on with a key for its model | The question's words and the place, in a fixed text | The provider of the model selected for remote estimation |

**Open Food Facts.** One `GET` to its search service, `https://search.openfoodfacts.org/search`, with `q` (the words), `page_size` 20, `fields` (`code`, `product_name`, `brands`, `stores`, `nutriments`, `serving_quantity`, `serving_quantity_unit`) and the `User-Agent` `Medata/<version>`. The reply's products are in `hits`; `brands` and `stores` are lists, a brand written as `xx:Warburtons`; a field a product lacks is absent or null, and the reply gives no address, so a product's page is `https://world.openfoodfacts.org/product/<code>`. A product is kept where its name holds every word of the question (`FoodIndex.words`), `nutriments.carbohydrates_100g` is a number from 0 to 100 and, with a place, its brands or shops hold the place's words. Its serving is `serving_quantity` where it is above 0: millilitres where `serving_quantity_unit` is `ml`, and grams otherwise, the unit being absent on many products. A product whose serving is in millilitres is a drink labelled by volume: its figures are `.per100Millilitres`, an amount by volume is used as it is, and one in grams is a missing amount. A drink above 20 g of carbohydrate per 100 ml is left out where the question's amount is a volume (1.4); protein and fat are `nutriments.proteins_100g` and `nutriments.fat_100g`, each kept where it is a number from 0 to 100. Its source is `.publisher`, its first brand, or the product's own name where it has no brand, with `label on Open Food Facts`, and the product's page. Products keep the order the service returns them in.

**USDA FoodData Central.** One `POST` to `https://api.nal.usda.gov/fdc/v1/foods/search?api_key=<key>` with the JSON body `{"query": <the words>, "dataType": ["Branded", "Survey (FNDDS)", "SR Legacy"], "pageSize": 20}`. The same search as a `GET` is refused with 400 where `dataType` holds a name with brackets. The source is optional: it holds almost nothing sold in Ireland or the UK and no beer, the lookup is whole without it, and no guide tells the user to get a key. The service gives no answer without one, and a key found in a public repository is cancelled, so a user who wants the source types their own on the Food lookup page; it is kept in the Keychain as `CredentialKey.foodDataCentral`, as a provider's key is, and the source returns nothing while there is none. A food is kept where its `description` holds every word of the question and, with a place, its `brandOwner`, `brandName` or `description` holds the place's words. Its figures are per 100 g from `foodNutrients`: carbohydrate (nutrient number `205`), protein (`203`) and fat (`204`). These sets give carbohydrate with the fibre in it, so the figure taken is carbohydrate less fibre (`291`) where the food gives its fibre, and the source's name then ends `less fibre`. Its serving is `servingSize` where `servingSizeUnit` is `g`. A branded food's source is `.publisher`, its `brandOwner` with `label on USDA FoodData Central`; another's is `.table`, `USDA FoodData Central` with its data type and its number in that set (`ndbNumber` for SR Legacy, `foodCode` for the survey). A branded food with no `brandOwner`, or whose owner is `NOT A BRANDED ITEM`, as the set writes a product with no maker, is left out. The page is `https://fdc.nal.usda.gov/food-details/<fdcId>/nutrients`.

**The remote model.** `ModelFoodSource` asks the model the user selected for remote estimation, with the key they typed for it; the app gives it `RemoteEstimationStore.atTap`, so there is one place those settings are read. The request goes through `ProviderClient`:

```swift
/// What a model is asked about a food: fixed instructions and one line naming the food and the place.
public struct FoodFigureRequest: Sendable, Equatable {
    public static let wording = "1"
    public var food: String
    public var place: String?
    public var instructions: String { get }
    public var message: String { get }
    /// The answer's form as a JSON schema, in the part of the language both providers accept.
    public static let schema: String
}

extension ProviderClient {
    /// Carries the question to the model's provider, with web search allowed. One try, no redirect.
    public func ask(_ request: FoodFigureRequest, of model: RemoteModel) async -> RemoteReply
}
```

`ProviderFormat` gains `body(_ request: FoodFigureRequest, model:)`; the endpoint, the headers, the reading of a reply and of a failure are those the photo request uses. The body differs from the photo's in three things: no image, the answer's schema is `FoodFigureRequest.schema`, and the provider's own web search is switched on, so the model can read the page:

| Provider | Web search in the body |
| --- | --- |
| Anthropic, Messages API | `"tools": [{"type": "web_search_20260318", "name": "web_search", "max_uses": 2, "allowed_callers": ["direct"]}]`. Without `allowed_callers` the search runs through the provider's code execution, an extra step that some models refuse |
| OpenAI, Responses API | `"tools": [{"type": "web_search"}]`, `"max_tool_calls": 2` |

The instructions ask for the food's nutrition figures as its maker or seller publishes them, at the place named where one is, with the address of the page they were read on and carbohydrate without fibre; where no such page is found, for the model's own estimate with `page` null; and for nothing else. The figures are to be copied and not worked out, for 100 g or for a serving, a drink's 100 ml standing for 100 g; and the page for the United Kingdom or Ireland is preferred. The answer is a list `foods`, each with `name`, `publisher`, `page`, `carbohydrate`, `protein`, `fat`, `per` (`100 g` or `serving`) and `serving_grams`; protein, fat and the serving's grams may be null.

| The answer's food | Becomes |
| --- | --- |
| `page` is among the addresses the provider's search returned in this reply (`RemoteReply.searched`), compared by host and path | A food with source `.model`, named `<publisher>, read by <the model's tag>`, with that page |
| `page` is null, not an address, or not among them | A food with source `.estimate`, named `Estimate by <the model's tag>` |
| Carbohydrate missing, negative, or above 100 per 100 g or the serving's own weight; no name; a page with no publisher; or, with a place, a page whose publisher's name does not hold the place's words | Left out |
| The reply is refused, late, paused, invalid, or names another model than the one asked (`RemoteModel.isNamed`) | No foods |

With an answer in JSON neither provider marks which page a figure came from, so `page` is text the model wrote; what the reply does carry is every address its search returned. `reply(_:)` of each format fills `RemoteReply.searched` from them: the `url` of each result in Anthropic's `web_search_tool_result` blocks, and the sources of OpenAI's `web_search_call` items, asked for with `"include": ["web_search_call.action.sources"]`. The answer's JSON is the last text block of the reply. The model supplies figures and the page; it does no arithmetic, which stays Medata's (2.5). The tag is the model's `tag` from `remote-models.json`, as it follows a food's name in a meal.

**Finding the place (4.2).** `PlaceFinder` in `RemoteEstimation/PlaceSearch/` is called only by `FoodLookupService`, only while both switches are on, and only where the asker named no place.

1. It takes the first position from `CLLocationUpdate.liveUpdates()` and stops listening.
2. It asks Apple's map search with `MKLocalPointsOfInterestRequest(center:radius:)`, radius 50 m, filtered with `MKPointOfInterestFilter(including:)` to `.restaurant`, `.cafe`, `.bakery`, `.foodMarket`, `.store`, `.nightlife` and `.brewery`, through `MKLocalSearch(request:).start()`.
3. It returns the `name` of the nearest `MKMapItem`, by the distance from the position to the item's `location`, or nil with none.

The position is a local value of that one function. It is put in no property, record, file, setting or log line, and it is sent only to Apple's map search. The name found is used as a named place is: it goes to every online source, and it is kept only as part of the source of a figure that came from that place.

Permission is asked for when the user turns `Use my location` on, by holding a `CLServiceSession(authorization: .whenInUse)` ([platform 3.4](../platform/requirements.md#3.4)). While it is denied, the Food lookup page shows `PermissionNotice` beneath the switch and `place()` returns nil ([platform 3.5, 3.6](../platform/requirements.md#3.5)).

### Settings

```swift
public struct LookupSettings: Codable, Sendable, Equatable {
    public var online = false          // 4.1
    public var useLocation = false     // 4.2
    /// Whole seconds an online answer is waited for (3.5).
    public var wait = 8
    public static let waits = [5, 8, 15, 30, 60]

    public struct Store: Sendable {
        public init(defaults: UserDefaults = .standard)
        public func read() -> LookupSettings
        public func write(_ settings: LookupSettings)
        public func exportSettings() -> [ExportSetting]
    }
}
```

The value is kept as `GlucoseSettings` is: one JSON value under one key, `lookup.settings`. The Food lookup page is one list. Beneath the switches is `Online wait`, a `Picker` of `LookupSettings.waits` in seconds, in the form of the Developer page's `Model wait`: a row whose label ends in the value chosen. It is not behind developer mode, since a slow connection is an everyday condition. The page has two switches, `Online lookup` and `Use my location`, each with one line beneath it saying what is sent: `Sends the food and the place to Open Food Facts, USDA FoodData Central and your remote model.` and `Sends your position to Apple Maps to find where you are.` `Use my location` can be changed only while `Online lookup` is on, since a place is used only online. Beneath them is a field for the FoodData Central key, a secure field as the Remote estimation page has for a provider's key, and a line naming the model that is asked, or `No remote model set up`, with nothing to set here: the model is chosen on the Remote estimation page. The service reads the settings at the start of each call.

### Arithmetic and working

The lookup rounds and words its figures with the code a meal uses, so a meal and a looked-up food cannot round differently.

| Step | Code | Criteria |
| --- | --- | --- |
| A food's carbohydrate, protein and fat, unrounded | `FoodMatch.carbohydrate`, `protein`, `fat`: grams × the figure ÷ 100, or servings × the figure for a serving. Part of the interface, and the only multiplication | 2.5, 2.6 |
| The total of several foods | `MealState.sum` over the unrounded figures: the sum of those there are, and nothing where there is none | 2.5 |
| Rounding to whole grams | `MealState.whole`, the one rounding a meal's figures get, applied to a food's figure or to a total and to nothing before them | 2.5, 2.6 |
| Grams, a count of servings, a figure as text | `MealText.grams`, `MealText.amount(_:serving:)`, `MealText.total` | 2.1 |
| The working as text | `MealText.working(_ match: FoodMatch) -> [String]` | 2.5 |

`MealState.whole` and `MealState.sum` become `public`, and `MealText.whole` calls `MealState.whole`, so there is one rounding in the app. `working` gives the carbohydrate's lines:

| Line | Shown where | Example |
| --- | --- | --- |
| Serving | The grams came from a serving | `2 × 100 g = 200 g`, then the serving's source |
| Volume | `millilitres` is set | `568 ml × 1.01 g per ml = 574 g`, then the density's source; the density shown is grams ÷ millilitres |
| Carbohydrate, by weight | `.per100Grams` with an amount | `80 g × 47.8 g per 100 g = 38 g` |
| Carbohydrate, by serving | `.perServing` | `2 × 31.5 g per serving = 63 g` |
| Amount missing | No amount | `47.8 g per 100 g · amount missing` |
| Source | Always | `CoFID 2021, 11-862, as monosaccharide` |

Grams and figures are printed as the source gives them, without trailing zeros; the result is the rounded one. `FoodAnswerRow(match:)` shows the food, its grams with `usual serving` beside them where `isStated` is false, its rounded carbohydrate and its source's name. Where the source gives no weight the amount is a count of servings, and where the amount is missing it is the `Amount missing` line, with no carbohydrate. A tap opens the lines above beneath the row, the last being a link to the source's page where there is one (Q38). It writes nothing.

### Kept with a record

```swift
extension FoodMatch {
    /// The match as a value of an event's `detail`.
    public func detail(asked question: FoodQuestion, place: String?) -> Detail.Value
    public init?(detail: Detail.Value)
}
```

An asker that records an answer stores each match under the key `lookup` of the event's `detail`, an array with one object for each food, so the working can be shown again from the record. Each object keeps where its figures came from: the source's name, which holds a table's entry, its page where it has one, and when it was read, for the carbohydrate's source and for the serving's, the phone's sources included (2.7). A time is kept to the second. A value that is not one `detail` writes, such as one with an unknown kind of source, gives no match. The key holds the carbohydrate's figures, so a match read back has no protein or fat; the protein and fat an asker records go in the intake's own `protein_g` and `fat_g` ([records 3.2](../records/requirements.md#3.2)). The asker decides what else it keeps.

## Data Models

**No database table is created or changed, and no `CREATE` statement of any module changes.** The lookup keeps nothing in the database of its own, and nothing about any place anywhere.

| Place | Holds | Criteria |
| --- | --- | --- |
| `Medata/Resources/FoodDatabase.json` | As it is, with `source` in each food's `serving`; where there is one, `usual` (`value`, `source`); `alcohol` (`value`, `source`) on a food with any; and `trace`, true, on the carbohydrate of a drink with alcohol whose table gives it as a trace, and on no other | 2.2, 2.3, 2.8, 2.9 |
| `UserDefaults.standard`, `lookup.settings` | `online`, `useLocation` and `wait`; absent is both off and 8 seconds | 3.5, 4.1, 4.2 |
| An event's `detail`, key `lookup` | For each food: `food`, `per_100_g` or `per_serving`, `source`, and `asked` (the question's words as `FoodIndex.words` gives them, joined by spaces), `place` where one was named, `alcohol_per_100_g` or `alcohol_per_serving` where there is one, and, where there is an amount, `servings`, `grams`, `stated`, `amount_source` and, for a volume, `millilitres`. A figure by volume is `per_100_ml`. Each of the two sources is `kind`, `name`, `page` where there is one, and `read`, an ISO 8601 instant | 2.1, 2.2, 2.7 |
| Keychain, `foodDataCentral` | The user's FoodData Central key, kept as the providers' keys are ([platform 3.1](../platform/requirements.md#3.1)) | 3.3 |

`detail` is a JSON object whose unknown keys every module keeps, so the key needs no schema change. The food database is a file in the app bundle, not a table; a new edition of it changes no record. The lookup has no store of its own: what it remembers of earlier answers is what the user's records hold (3.4). It keeps no position.

`Tools/food_db/sources/servings.csv` has the columns `food`, `unit`, `plural`, `grams_per_unit`, `step`, `dataset`, `record`, `usual_grams`, `usual_dataset`, `usual_record`.

## Error Handling

| Condition | Behaviour |
| --- | --- |
| No network, a failed request, a status other than 200, or a body that does not decode | That source returns nothing and the others answer; with none, the answer comes from the phone (3.2). Logged as `event=online_failed source= code=` |
| No FoodData Central key; remote estimation off or with no key | That source returns nothing and makes no request |
| The model refuses, is rate limited, answers in another form or as another model | No foods from it; logged as above with the outcome as the code |
| An online source has not answered in the time set | Its request is cancelled and the answer comes from what has arrived and from the phone (3.2). Logged with `timed_out=1` |
| Location denied, no position, or the map search fails or finds nothing within 50 m | No place; the lookup goes on without one. Logged as `event=place_search_failed code=`, the code being `no_position`, `map_search` or `nothing_near` |
| The food database did not load | `AppData.lookup` is nil and askers say that nothing was found |
| A product or food with no carbohydrate figure, or one outside 0 to 100 per 100 g; a branded food of FoodData Central with no maker | Left out |
| The earlier records cannot be read | The lookup goes on without them. Logged as `event=earlier_records_failed code=` |
| A question with no words left | `.none` |
| A count of zero or less, or grams of zero or less | The amount is treated as missing |

Log lines are in the category `lookup` and carry counts, durations and codes only: no food, place, position or figure ([platform 2.5](../platform/requirements.md#2.5)). `event=lookup ms= questions= online=0|1 timed_out=0|1` is written for each call.

## Risks and Assumptions

- Risk: fewer than 16 of the 20 foods come within 10 g of their labels (5.1). The food database's figures are averages, and CoFID gives carbohydrate as the weight of the simple sugars it breaks down into (monosaccharide equivalents), which reads about a tenth higher for starch than the weight printed on a label. A choice counts as a miss, and a bare word such as `muffin` is a choice. | Verify: the label check below, as soon as its fixture has the user's 20 foods. | If wrong: the misses are listed by cause (no match, a choice, no serving, figure too far). Missing servings are added to `servings.csv`; a food that still misses is one to keep as a quick add, which is the first source.
- Risk: a description matches many foods, so most answers are a long `.choice` (`rice`, `bread`). | Verify: a fixture of the phrases in voice's script, counting the answers that are choices and their lengths. | If wrong: the choice is not cut down; it stays whole and best first. The user says more of the name, and a food asked for often is kept as a quick add.
- Risk: the two databases have few dishes from cafés and pubs, so without a remote model set up a meal out is seldom answered from the place. | Verify: the label check's rows that name a place, with and without the model. | If wrong: nothing is added to hold a place's figures. The food database answers, as an average for the kind of food, and the user keeps the dish as a quick add once they know its figure.
- Risk: a model with web search seldom answers inside 8 seconds (measured elsewhere at 5 to 22), so at the wait's first value the source that knows a pub's dish is cut off and the food database answers. | Verify: the timings the online label check prints for each source. | If wrong: the user sets a longer wait on the Food lookup page (3.5); the request already asks for low effort and at most two searches.
- Risk: a model names a page its search returned but gives a figure the page does not hold. | Verify: the online label check's rows answered by the model, each opened and compared. | If wrong: the answer is asked to carry the words it read, and is an estimate where they hold no such figure.
- Risk: with a long wait set, an asker that the system itself limits, such as an action run for Siri, is ended before the lookup answers. | Verify: on the phone, a food recorded through Siri with `Online wait` at 30 and 60 seconds and the network slowed. | If wrong: that asker gives the lookup the shorter time it has; the setting stays the longest any asker waits.
- Risk: OpenAI does not take web search and a schema in one request, which its web search guide does not say; or a model listed in `remote-models.json` lacks web search. Anthropic's documentation says that the two go together and that the answer is then in the last text block. | Verify: one request to each provider by hand, its reply kept as the parser's fixture. | If wrong: the schema is put in the instructions and the answer's JSON is read from the text.
- Assumption: a lookup with a place sends a paid request to the model for every food a quick add or an earlier record does not answer. It is what 3.1 orders, a place's own figures before the food database; remote estimation or `Online lookup` off stops it.
- Risk: Open Food Facts limits searches to 10 a minute for each address and asks for a contact address in the `User-Agent`, which `Medata/<version>` lacks, so a day of many lookups may be refused. | Verify: the count of `event=online_failed source=open_food_facts` lines over a week of use. | If wrong: an address the user chooses for the purpose is added; it is theirs to decide, since it is sent with every lookup.
- Risk: a packet's figures in Open Food Facts are typed by contributors and can be wrong or out of date. | Verify: the online misses of the label check, each compared with the packet. | If wrong: the answer already names Open Food Facts and links the product, so the user can see where it came from; a food that is wrong there is kept as a quick add.
- Risk: servings for further foods also appear in the meal review, where a food stepped in grams becomes one stepped by the piece. | Verify: the estimation tests of the stepper and the review's UI tests, run on the rebuilt database. | If wrong: it is settled in the [estimation design](../estimation/design.md), which owns the review; the lookup needs only the field.
- Risk: the nearest map item within 50 m is not where the user is, in a shopping street or centre. | Verify: on the phone, at five places the user buys food. | If wrong: the answer names the maker it used, so it is seen; the user names the place, which is always used before one that was found.
- Risk: Apple's map search gives a pub a category outside the seven listed. | Verify: the same five places. | If wrong: the category is added to the filter.
- Risk: no position is delivered where the lookup runs for Siri with Medata in the background, since permission is for while the app is in use. | Verify: on the phone, a food recorded through a shortcut from the Lock Screen with both switches on, reading `event=place_search_failed`. | If wrong: a place is found only with Medata on screen; elsewhere the user names it.
- Risk: `CLLocationUpdate.liveUpdates()` takes more than a few seconds to give its first position indoors, using up the 8 seconds. | Verify: the timings of `event=lookup` on the phone. | If wrong: place search gets its own share of the limit, 3 seconds, after which the lookup goes on without a place.
- Risk: the plural rule makes two different foods the same word, or misses an irregular plural (`loaves`). | Verify: the rule run over every name in the food database, listing the names that become equal. | If wrong: the pairs found are added to the rule as exceptions.
- Risk: the Irish database's median for adults is far from what the user eats of a food (its muffin is 100 g). | Verify: the label check's rows with no amount. | If wrong: the answer shows `usual serving` and its grams, and the user says the amount or keeps the food as a quick add.
- Assumption: the platform design, the lint configuration, the estimation design's account of the provider request, and the estimation and training designs' accounts of `Serving`, `servings.csv` and `food-db build` are changed as this design says when the tasks are written; they belong to other specs.

## Testing Strategy

Package tests use Swift Testing and run on macOS with `swift test`. The clock, the quick adds' store, the online source and the place finder are parameters, so no test waits, reads the device or uses the network.

| Area | Tests |
| --- | --- |
| `FoodIndex` (in `EstimationTests`) | `words`: case, accents, emoji and punctuation; the dropped words; each plural rule. `foods(named:)`: whole words only (`rice`, `licorice`), any order, best first by the three keys; a name that is exactly the words is returned alone (`milk`). The search the sheet uses gives what it gave. |
| `FoodDatabase` (in `EstimationTests`) | The bundled file decodes with `source` on every serving and `usual` where the table has one; every `usual` names its record (2.2). |
| `food-db build` (in `Tools/medata`) | A further food's row is taken and an unknown id refused; a row with the usual columns alone; a USDA row takes its weight from the dataset; a row with no record is refused; the same tables give the same bytes. |
| `amount` | One test for each row of its table; each unit of volume, a pint being 568 ml and a half pint 284; a drink's volume names its density's source and sets `millilitres` (1.3); another unit and a volume of a solid give a missing amount (2.3); a serving's unit is used before a volume; the amount's source is nil only for grams (2.2). |
| `QuickAddSource` | Exact words match and a longer name does not; a quick add of 0 g of carbohydrate with fat is matched, with its fat (2.6); an emoji in the name; a count; a question in grams passes it by; a quick add saved after the service was made is found. |
| `DatabaseSource` | A food whose carbohydrate is marked `trace` is not a match; one with 0.0, and a food without alcohol whose table gives a trace, are matches with 0 g and their protein and fat (2.9); a drink's alcohol is held and a pint of `guinness` gives 18.9 g of it (2.8); the source's name ends `as monosaccharide` (2.10). With the bundled database: `guinness` by the pint is `Stout, Guinness` at 18 g; `milk` by the glass is `Milk` alone; `lager` by the pint is the four foods the table has a figure for; a volume is of the drinks alone where there are any, and otherwise every food matches with its amount missing (1.3). A food with 0 g of carbohydrate is a match with 0 g; protein and fat are held where their source is the carbohydrate's and left out where it is another (2.6). |
| `FoodLookupService`, order | With fakes for each source: the first step with the food answers and later ones are not used (3.1); a place's food comes before the database, and the database answers where the place has none; among online sources the first in the list answers whatever order they return in, and adding a source to the end changes no answer the others gave (3.3); an estimate is given only where no step has the food, and never where the database has it (2.2); every match's sources carry `read` from the injected `now` (2.7); one answer for each question, in order (1.1). |
| `FoodLookupService`, choice | Matches 10 g of carbohydrate apart give the first, whatever their protein and fat; 10.1 g apart give a choice of all, best first; one with a missing amount gives a choice; none gives `.none` (2.4). |
| `FoodLookupService`, limit | With the online source held and a test clock: at the `wait` set (8 seconds, and again at 30) the phone's answer is returned and the request is cancelled (3.2, 3.5); with `Online lookup` off the online source and the place finder are never called; with `Use my location` off, or a named place, the place finder is never called (3.2, 4.1, 4.2). |
| `FoodLookupService`, earlier records | Against a temporary database: an intake whose `lookup` entry has the same `asked` and `place` answers before any online source is called; a database entry answers with that food alone where the words match several; an online entry gives its figure, source and first `read`; an estimate and another place's entry are passed over; the newest of two is used; a deleted record is not (3.4). |
| `FoodLookupService`, sameness | The same questions twice, and through two references to the service, give equal answers (1.2). |
| Rounding and totals | Through `MealState.whole` and `MealState.sum`: two foods of 0.4 g each total 1 g, not 0 (2.5); protein and fat total the same way (2.6); a food and a meal row of the same grams and figure round to the same number. |
| `LookupDetail` | The entry holds `asked` and `place`, alcohol and a figure by volume (2.8, 3.4). A match of each kind of source goes to `detail` and back unchanged, with the name, page and `read` of both its sources (2.7); the object's keys are those of Data Models. |
| `LookupSettings` | `wait` is 8 on a fresh store, and a stored value outside `waits` reads as 8 (3.5). Both are off on a fresh store (4.1, 4.2); a write changes only its key; the export row, which holds no key (platform 3.1). |
| `OpenFoodFactsSource` | A product with no brand is kept and named by its own name; a serving with no unit is grams; one in `ml` gives `.per100Millilitres` and a pint of it is worked out from 568 ml; a drink above 20 g per 100 ml is left out for a volume (1.4, 2.10). Against a stub `URLProtocol` and a recorded reply: the request's address, query and headers hold the words, the place and `User-Agent` and nothing else (4.1); a redirect is not followed; a product without a carbohydrate figure is left out, one of another brand is left out where a place is given, and one without protein or fat is kept without them (2.6); a failure gives no foods. |
| `FoodDataCentralSource` | The same, against a recorded reply: no key makes no request; the key is in the query and in no log line; carbohydrate is less fibre where fibre is given and the name says so; a branded food is `.publisher` and another `.table`, each with its page. |
| `ModelFoodSource`, `ProviderClient.ask` | `searched` holds the addresses of each provider's recorded reply; a page among them is `.model` and one that is not, or none, is `.estimate` (2.2); Anthropic's tool has `allowed_callers` of `direct` and OpenAI's body asks for the search's sources. Against recorded replies of each provider: the body holds the words, the place, the schema and the web search tool, and no image; an answer with a page is `.model` with the page and the model's tag, one without is `.estimate`; a refusal, another model's reply and an answer in another form give no foods; with remote estimation off or no key no request is made. The photo request's bodies are unchanged, byte for byte. |
| `PlaceFinder` | The choice of the nearest item, as a pure function over positions and names. The reading of the position and the map search are checked on the phone. |
| Lint | The two fixture files of Architecture. |

App tests run on the simulator with a Debug stub build.

| Area | Tests |
| --- | --- |
| `MealText.working` (unit test) | The line of 2.5 exactly (`80 g × 47.8 g per 100 g = 38 g`); each row of the lines table. |
| Food lookup settings (UI test) | The row opens the page; both switches are off at first launch and keep their state; `Use my location` cannot be changed while `Online lookup` is off; `OnlineWait` shows 8 seconds at first launch and keeps a chosen value (3.5); a typed FoodData Central key is kept and shown as set; the model line reads `No remote model set up` at first launch. |
| `FoodAnswerRow` (UI test, through the surface that places it) | A tap shows the working's lines; `usual serving` shows only where no amount was stated. |

**The label check (5.1).** It is a fixture and a test, not a command. `Tests/FoodLookupTests/Fixtures/label_check.json` holds 20 foods the user commonly eats, each with `said`, `amount`, `place`, `label`, `label_carbohydrate_g` and `page`: the words the user says, the amount and place where they would say one, the product as its packet names it, the carbohydrate its label gives for what is eaten (one serving as the packet states it where the row has no amount, otherwise that amount), and where the label was read. The file also holds `complete`, false until the user's 20 foods are in it; until then the tests report the count and fail on nothing. `LabelCheckTests` runs each row through `FoodLookupService` over the bundled food database with no quick adds, since a quick add would answer with the label's own figure. Its rows, run and report are the test-only target `LabelCheck` (`Tests/LabelCheck/`), which both runs below share. It prints for each row the food matched, its source, its grams, the carbohydrate found, the label's, their difference and why a miss missed, then the count within 10 g. A `.choice`, a missing amount and `.none` are misses.

| Run | How | Judged |
| --- | --- | --- |
| Phone only | In `FoodLookupTests`, in every `make test` | Once the file is complete, fails where the count falls below the number recorded in the test, so a change to the servings or the matching cannot lower it unseen |
| With `Online lookup` on | The same rows in `RemoteEstimationTests` with the real online sources, run only where `MEDATA_LOOKUP_ONLINE` is set; it reads a FoodData Central key and a provider's key and model from the environment, leaves out a source whose key is absent, sends the rows' words and places, and prints for each row the source that answered and how long each source took, pausing between rows so that Open Food Facts gets no more than 10 searches a minute | 5.1 is met where this count is 16 or more; the phone-only count is printed beside it |

Checked on the phone once the app is built:

- With both switches off, a lookup makes no network request and reads no position (4.1, 4.2).
- The location permission request appears when `Use my location` is first turned on, with its one line, and not before.
- With both switches on, a food asked for at five places the user buys food uses the right place.
- With flight mode on, an answer comes from the phone at once; with a slow network it comes within the wait set (3.2, 3.5).
- A lookup through Siri with Medata in the background, with both switches on.

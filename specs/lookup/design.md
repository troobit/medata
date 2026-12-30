# Food lookup — Design

## Overview

The food lookup turns a food's description into its carbohydrate. One object answers every asker. It tries four sources in a fixed order, takes the first that has the food, and returns the source's own figure with the amount it is for; Medata does the multiplication and shows it. Where that source also gives the food's protein and fat, the answer holds them too. Three of the sources are on the phone: the user's quick adds, a table of figures places have published, and the food database with a table of portions beside it. The fourth, and a second way to reach a place's figures, is Open Food Facts, a public database of what is printed on food packets, asked only while a switch is on. No language model takes part. Requirement numbers refer to [requirements.md](requirements.md); layout, modules, storage, Settings, permissions, logging and test conventions are those of the [platform design](../platform/design.md).

Terms used below:

- **Question**: one food as the user described it, with its amount where one was given.
- **Match**: one food a source holds, with its figure, its source and the amount it is worked out for.
- **Portion**: a named amount of one food with its weight in grams, such as one muffin or one slice. A food's **usual serving** is the portion used where the user gave no amount.
- **Place**: a shop, café, pub or maker, named by the user or found from the phone's position.

## Architecture

### Modules

The `FoodLookup` module of `MedataKit` depends on `Platform`, `Records` and `Estimation`. It makes no network request and reads no location: it is given an online source and a place finder as values, and both are in `RemoteEstimation`, which depends on `FoodLookup`.

| File in `Sources/FoodLookup/` | Holds | Criteria |
| --- | --- | --- |
| `FoodLookup.swift` | The interface every asker uses: `FoodQuestion`, `FoodAmount`, `FoodSource`, `FoodMatch`, `FoodAnswer`, `FoodLookingUp` | 1.1, 2.1, 2.2, 2.6 |
| `FoodWords.swift` | How a description is compared with a name | 1.2, 3.1 |
| `LookupTables.swift` | The bundled portions and place figures, decoded once | 2.2, 2.3, 3.1 |
| `Amounts.swift` | From a question's amount and a food's portions to grams and their source | 1.1, 2.1 to 2.3 |
| `PhoneSources.swift` | The three sources on the phone: quick adds, place figures, the food database | 3.1, 3.2 |
| `OnlineSources.swift` | The protocols `OnlineFoodSource` and `PlaceFinding`, and `OnlineProduct` | 3.1, 4.1, 4.2 |
| `FoodLookupService.swift` | The one implementation of `FoodLookingUp`: source order, the choice rule, the 8-second limit | 1.1, 1.2, 2.4, 3.1, 3.2 |
| `FoodWorking.swift` | Rounding, the total of several foods, the working as text | 2.5, 2.6 |
| `LookupSettings.swift` | The two switches | 4.1, 4.2 |
| `LookupDetail.swift` | A match as keys of an event's `detail` | 2.1, 2.2, 2.5 |

| Folder in `Sources/RemoteEstimation/` | Holds | Criteria |
| --- | --- | --- |
| `Lookup/` | `OpenFoodFactsSource`: the one place a lookup makes a network request | 3.1, 3.2, 4.1 |
| `PlaceSearch/` | `PlaceFinder`: the one place Medata reads location, and its request to Apple's map search | 4.2 |

### Lint

[`.swiftlint.yml`](../../.swiftlint.yml) changes in one place. Network requests stay where they are allowed today, since both new folders are inside `RemoteEstimation`. The rule `device_identity_or_location` is split in two:

| Rule | Matches | Allowed in |
| --- | --- | --- |
| `device_identity` | `identifierForVendor`, `advertisingIdentifier`, `ASIdentifierManager`, `import AdSupport` | nowhere |
| `location_outside_place_search` | `import CoreLocation`, `CLLocation…`, `CLServiceSession`, `import MapKit`, `MKLocalSearch`, `MKLocalPointsOfInterestRequest` | `/Sources/RemoteEstimation/PlaceSearch/` |

`Config/scripts/tests/lint-fixtures` gains a file that fails for `import CoreLocation` in another `RemoteEstimation` folder and one that passes inside `PlaceSearch/`. The platform design's module table gains the `FoodLookup` row and its Lint row names the one folder where location is read ([platform 2.4](../platform/requirements.md#2.4)).

### App target and tools

| Path | What | Criteria |
| --- | --- | --- |
| `Medata/App/AppData.swift` | Makes the one `FoodLookupService` and holds it as `lookup: any FoodLookingUp`, nil where the food database did not load | 1.2 |
| `Medata/Pages/Settings/FoodLookup/` | The Food lookup page of Settings ([platform 8.1](../platform/requirements.md#8.1)), pushed: two switches | 4.1, 4.2 |
| `Medata/Shared/Components/FoodAnswerRow.swift` | One match as a row; a tap shows its working | 2.1, 2.2, 2.5 |
| `Medata/Resources/LookupTables.json` | Portions and place figures, built on the Mac | 2.2, 3.1 |
| `Config/Medata-Info.plist` | `NSLocationWhenInUseUsageDescription`: `Finds the shop, café or pub you are at when you look up a food.` | 4.2 |
| `Tools/food_db/sources/portions.csv`, `places.csv` | The committed tables `LookupTables.json` is built from | 2.2, 3.1 |
| `Tools/food_db/sources/label_check.csv` | The 20 foods of the accuracy check with their label figures | 5.1 |
| `Tools/medata`, commands `food-db lookup-tables` and `lookup check` | Build the bundled file; run the accuracy check | 2.2, 5.1 |

The page inventory of the platform design gains `Settings/FoodLookup` (Food lookup settings, pushed, lookup). The lookup adds no other page: the surfaces that show an answer are those of whoever asks, and they place `FoodAnswerRow`.

### Order of work in one call

```mermaid
flowchart TD
    Q[questions, place named or not] --> P{place named?}
    P -- no, Use my location on --> L[PlaceFinder: position, then Apple's map search]
    P -- yes --> S
    L --> S[for each question]
    S --> A[1 quick adds]
    A -- none --> B[2 place figures on the phone]
    B -- none --> C[2 place's products, Open Food Facts]
    C -- none --> D[3 food database]
    D -- none --> E[4 any product, Open Food Facts]
    E -- none --> N[no answer]
```

Steps on the phone finish in milliseconds. Steps 2 online and 4 run only while `Online lookup` is on, and the whole call, place search included, has one limit of 8 seconds (3.2).

## Components and Interfaces

### The interface

`FoodLookup.swift` is as it stands in the package. An asker makes `FoodQuestion`s, calls `answers(to:at:)` and gets one `FoodAnswer` for each, in their order (1.1). How the fields are filled:

| Field | Value | Criteria |
| --- | --- | --- |
| `FoodMatch.food` | The name as the source has it: the quick add's name, the database's name, the product's name | 2.1 |
| `FoodMatch.figure` | `.per100Grams` from a food table or a packet; `.perServing` from a quick add, and from a place that publishes a dish's carbohydrate without its weight | 2.1, 2.5 |
| `FoodMatch.proteinFigure`, `fatFigure` | The protein and fat the same record, row, packet or quick add gives, in the form of `figure`; nil where it gives none. Never taken from another source | 2.6 |
| `FoodMatch.source` | Where the carbohydrate figure was published (table below), and so the protein and fat | 2.2, 2.6 |
| `MatchedAmount.isStated` | True where the question had an amount; false where it had none and one usual serving is used | 2.1 |
| `MatchedAmount.grams` | All of it. Nil for a `.perServing` figure with no published weight | 2.1 |
| `MatchedAmount.source` | Where the weight of the portion was published. Nil only where the user said grams | 2.2 |
| `FoodMatch.amount` | Nil where the user gave no amount and no source has a usual serving, and where the user named a portion no source has for this food | 2.3 |

A match with a nil `amount` has a nil `carbohydrate`; its `figure` is then the carbohydrate per 100 g, and the asker says the amount is missing (2.3). A food whose source gives 0 g of carbohydrate is a match like any other: its `figure` is 0, its `carbohydrate` 0 g, and its protein and fat are held where given (2.6).

| Source | `FoodSource.kind` | `name` as shown | `page` |
| --- | --- | --- | --- |
| A quick add | `.quickAdd` | `Quick add` | none |
| The food database | `.table` | The table and its record, as the database stores it: `CoFID 2021, 11-862` | none |
| A portion's weight | `.table` | The table and its record: `Irish Food Portion Sizes Database 2013, Muffins` | none |
| A volume turned into grams | `.table` | The source of the food's density, as the database stores it: `CoFID 2021, 12-313` | none |
| A place's own figures, on the phone | `.publisher` | The place: `Wetherspoon` | The page it was read from |
| A packet's figures | `.publisher` | The maker, and that it was read from Open Food Facts: `Tesco, label on Open Food Facts` | The product's page on Open Food Facts |

No match is made without both sources filled as this table says. A database food whose portion has no named record, a place figure with no page and a product with no maker are not given (2.2).

### Comparing words

```swift
public enum FoodWords {
    /// The words of a description or a name, as they are compared.
    public static func words(_ text: String) -> [String]
    /// Whether a name holds every word of the description, in any order.
    public static func holds(_ name: [String], all description: [String]) -> Bool
}
```

`words` removes case and accents, splits at anything that is not a letter or digit (so an emoji in a quick add's name is dropped), drops `a`, `an`, `the`, `of`, `some`, `and`, `with`, and makes a plural singular by one rule: a final `ies` becomes `y`, a final `es` after `s`, `x`, `ch` or `sh` is removed, and otherwise a final `s` is removed from a word of four letters or more. Words are compared whole, so `rice` is not found in `licorice`. The rule is the same for every source and every asker (1.2).

### Tables on the phone

```swift
public struct LookupTables: Sendable, Codable, Equatable {
    public var edition: String
    /// The food database edition the portions were built against.
    public var foodDatabaseEdition: String
    public var sources: [SourceTable]
    public var licence: [LicenceRecord]
    public var portions: [Portion]
    public var places: [PlaceFigure]
    public static func load(_ data: Data, for database: FoodDatabase) throws -> LookupTables
}

public struct Portion: Sendable, Codable, Equatable {
    public var food: String          // a food's id in the food database
    public var unit: String          // `muffin`, `slice`, `bowl`
    public var grams: Double
    public var isUsual: Bool         // at most one for a food
    public var source: String        // the table and its record
}

public struct PlaceFigure: Sendable, Codable, Equatable {
    public var place: String
    public var food: String
    public var grams: Double?        // the dish's published weight, where there is one
    public var carbohydrate: Double  // for the whole dish as served
    public var protein: Double?      // as the same page gives them, for the whole dish (2.6)
    public var fat: Double?
    public var page: URL
    public var read: String          // the date the page was read, `2026-12-30`
}
```

`load` throws where `foodDatabaseEdition` is not the loaded database's edition, so a portion never points at another build's food. `MedataApp` then runs without the lookup, as it runs without meal services where the database does not load.

**Where a portion's weight comes from (2.2).** `Tools/food_db/sources/portions.csv` has one row for each portion: the foods it applies to, the unit, whether it is the usual serving, and the dataset and record that publish the weight. The foods are named either by a food-list key (`banana`) or, for the 2,188 foods that come from CoFID, by `words` the food's name holds whole, as [`groups.csv`](../../Tools/food_db/sources/groups.csv) picks foods; the first row that fits a food and unit decides. The weight is taken from these, the first that has the food:

| Order | Source | What is taken | In `data/` |
| --- | --- | --- | --- |
| 1 | Irish Food Portion Sizes Database (Irish Universities Nutrition Alliance, first edition, 2013) | The median weight eaten by adults aged 18 to 64 (its Table 4) as the usual serving, and a piece where it states one (`1 medium = 100 g`) | `iuna_portion_sizes/` |
| 2 | BDA Food Fact Sheet: Portion sizes (British Dietetic Association, April 2021) | Named pieces, spoons and handfuls | typed from the sheet |
| 3 | USDA FoodData Central, SR Legacy 2018-04 and Foundation Foods 2026-10-29 | A named piece or measure from the record's `foodPortions` (`1 muffin = 57 g`) | `usda_fdc/` |

For a USDA row the build reads the weight from the dataset file by the record's number and refuses a row whose record or portion is not there. For the two printed sources the row carries the weight and the build checks only that a record is named. The rows of [`servings.csv`](../../Tools/food_db/sources/servings.csv), which already name their dataset and record, are taken as portions that are not usual servings, so `two slices of bread` works with the slice the meal review steps by.

A food that no row fits has no portion. It is answered per 100 g with the amount missing (2.3), or in full where the user says grams. The table begins with rows for the foods of `label_check.csv` and grows a row at a time; nothing in the app changes when it does.

**Place figures (3.1).** `Tools/food_db/sources/places.csv` has one row for each dish a place publishes: the place, the dish as the place names it, its weight where published, its carbohydrate, its protein and fat where the same page gives them, the address of the page and the date it was read. Rows are typed from the place's own nutrition page or document. The build refuses a row with no page. The table begins with the places named in `label_check.csv`.

`medata food-db lookup-tables --sources Tools/food_db/sources --database Medata/Resources/FoodDatabase.json --out Medata/Resources/LookupTables.json` writes the file with sorted keys, and prints, for each `words` row, the foods it fitted, so a row that takes in a food it should not (an English muffin under `muffins`) is seen before the file is used. The command is listed in the [training design](../training/design.md) with `food-db build`.

### Amounts

```swift
enum Amounts {
    /// The amount a database food is worked out for, or nil where it is missing (2.3).
    static func amount(_ asked: FoodAmount?, of food: Food, portions: [Portion]) -> MatchedAmount?
}
```

| The question's amount | Grams | `servings` | Weight's source |
| --- | --- | --- | --- |
| None | The usual serving's | 1 | The portion's |
| `.grams(g)` | `g` | 1 | None: the user said it |
| `.count(n, of: nil)` (`two muffins`) | `n` × the usual serving's | `n` | The portion's |
| `.count(n, of: unit)` where the food has a portion with that unit (`two slices`) | `n` × that portion's | `n` | The portion's |
| `.count(n, of: unit)` where the unit is a volume and the food has an `ml` portion (`200 ml of milk`) | `n` × the unit's millilitres × that portion's grams | 1 | The portion's, which is the density's |
| Anything else (no usual serving; a unit no portion has) | Missing | | |

Units are compared as `FoodWords` compares words. The volumes are `ml` and `millilitre` (1), `l` and `litre` (1,000), `teaspoon` (5), `tablespoon` (15) and `pint` (568). The build gives a food an `ml` portion, its grams being the food's density, only where the food is a liquid and its density, or the density of the food-list food it takes its own from (`density of Milk`), is a record of a published table; the portion's source names that record. A density that is Medata's own estimate gives none (2.2). A solid gets none either: its density there includes the air between pieces and depends on how it is served, so a solid needs a portion of its own.

### Sources on the phone

```swift
protocol PhoneSource: Sendable {
    /// Every match for the question, best first; empty where the source does not have the food.
    func matches(_ question: FoodQuestion, place: [String]) -> [FoodMatch]
}
struct QuickAddSource: PhoneSource { init(presets: Presets) }
struct PlaceTableSource: PhoneSource { init(figures: [PlaceFigure]) }
struct DatabaseSource: PhoneSource { init(database: FoodDatabase, portions: [Portion]) }
```

| Source | Has the food where | Figure and amount | Protein and fat (2.6) | Criteria |
| --- | --- | --- | --- | --- |
| Quick adds | A quick add's name has exactly the question's words, and the question's amount is none or a count with no unit | `.perServing(carbs)`; `servings` is the count or 1; no grams. Its source and the amount's source are both `Quick add` | The quick add's own, for a serving, where it holds them | 3.1, 2.2 |
| Place figures | A place is known, the row's place and the known place share all the words of the shorter, and the dish's name holds every word of the question, and the question's amount is none, a count with no unit, or grams | `.perServing(carbohydrate)` for the dish; `servings` is the count or 1; grams where published. A question in grams uses the row only where its weight is published, as `.per100Grams(carbohydrate ÷ grams × 100)` | The row's, in the form the carbohydrate takes | 3.1 |
| Food database | The food's name holds every word of the question | `.per100Grams` of the food's carbohydrate; the amount from `Amounts` | The food's per 100 g, each only where its source is the carbohydrate's record | 3.1, 2.3 |

Quick adds are read at each call, so one saved a moment ago is found. A quick add has no weight, so a question in grams or in a named portion passes it by. A quick add or a food with 0 g of carbohydrate is matched as any other (2.6, [records 4.1](../records/requirements.md#4.1)).

**Best first.** Matches of the food database are ordered by how many words of the name the question does not have, fewest first; then the food list's 101 foods before the rest; then the database's own order. Quick adds keep the order of the preset list, and place figures the order of the table.

### The service

```swift
public struct FoodLookupService: FoodLookingUp {
    public init(
        presets: Presets, database: FoodDatabase, tables: LookupTables, settings: LookupSettings,
        online: (any OnlineFoodSource)?, places: (any PlaceFinding)?,
        limit: Duration = .seconds(8), clock: any Clock<Duration> = ContinuousClock()
    )
    public func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer]
}
```

`AppData` makes one and every asker is handed it, so the same question gets the same answer whichever part of Medata asks (1.2). Its answer depends only on the questions, the place, the quick adds, the two bundled files, the two switches and what the online source returns.

For each question it takes the matches of the first source, in the order of 3.1, that returns any:

1. Quick adds.
2. The place's own figures: the table on the phone, then, while `Online lookup` is on, Open Food Facts products of that place.
3. The food database.
4. While `Online lookup` is on, any Open Food Facts product.

Steps 2 and 4 that need the network run at the same time for all questions, and only where they can change the answer: the place's products are asked for where step 1 and the table found nothing, and any product where step 3 also found nothing. A place's product, where one comes back, is used before the food database, as 3.1 orders them.

**One answer or several (2.4).** From the matches of the source that answered:

| Matches | Answer |
| --- | --- |
| None in any source | `.none` |
| One | `.match` |
| Several, each with a carbohydrate for the amount, the greatest and least no more than 10 g apart before rounding | `.match` of the first |
| Several otherwise: more than 10 g apart, or any with its amount missing | `.choice` of them all, best first |

A match with its amount missing counts as differing, so a food with a known serving is never picked over a better match only because it has one.

**The limit (3.2).** The call starts a clock. Place search and online requests are raced against it. When 8 seconds have passed, what has not answered is cancelled and each question is answered from the phone's sources, which are already worked out. With `Online lookup` off, or no network, nothing is waited for.

### Online

```swift
public protocol OnlineFoodSource: Sendable {
    /// Products whose name holds the words; with a place, only those the place makes or sells. Empty on any failure.
    func products(named words: [String], place: [String]?) async -> [OnlineProduct]
}

public struct OnlineProduct: Sendable, Equatable {
    public var name: String
    public var maker: String
    public var carbohydratePer100Grams: Double
    public var proteinPer100Grams: Double?
    public var fatPer100Grams: Double?
    /// The serving printed on the packet, in grams.
    public var servingGrams: Double?
    public var page: URL
}

public protocol PlaceFinding: Sendable {
    /// The shop, café or pub the phone is at, or nil.
    func place() async -> String?
}
```

`FoodLookupService` turns a product into a match as it does a database food: `.per100Grams` for carbohydrate and for the protein and fat the packet gives (2.6), the amount from the question, the usual serving being the packet's serving, and both sources the maker's (`Tesco, label on Open Food Facts`).

**Open Food Facts.** `OpenFoodFactsSource` in `RemoteEstimation/Lookup/` sends one `GET` to Open Food Facts' search service, `https://search.openfoodfacts.org/search`, for each question it is asked about.

| Sent | Value | Criteria |
| --- | --- | --- |
| The food | The question's words, as the search text | 4.1 |
| The place | Where there is one, as a filter on the product's brand and shops | 4.1 |
| Fields wanted, and 20 results | `product_name`, `brands`, `stores`, `nutriments`, `serving_quantity`, `serving_quantity_unit`, `url` | |
| `User-Agent` | `Medata/<version>`, with no address or identifier | 4.1 |

Nothing else is sent: no amount, since Medata does the arithmetic; no cookie, account, position or identifier. The session keeps no cookie or cache (`URLSessionConfiguration.ephemeral`), follows no redirect (`NoRedirects`, as the provider clients use) and tries once. A product is kept where its name holds every word of the question (`FoodWords`), it has a brand, and `nutriments.carbohydrates_100g` is a number from 0 to 100; `servingGrams` is `serving_quantity` where its unit is `g`. Protein and fat are `nutriments.proteins_100g` and `nutriments.fat_100g`, each kept where it is a number from 0 to 100. Products keep the order the service returns them in. The figures are what is printed on the packet, entered into Open Food Facts by its contributors, and the answer's source says so.

**Finding the place (4.2).** `PlaceFinder` in `RemoteEstimation/PlaceSearch/` is called only by `FoodLookupService`, only while `Use my location` is on, and only where the asker named no place.

1. It takes the first position from `CLLocationUpdate.liveUpdates()` and stops listening.
2. It asks Apple's map search with `MKLocalPointsOfInterestRequest(center:radius:)`, radius 50 m, filtered with `MKPointOfInterestFilter(including:)` to `.restaurant`, `.cafe`, `.bakery`, `.foodMarket`, `.store`, `.nightlife` and `.brewery`, through `MKLocalSearch(request:).start()`.
3. It returns the `name` of the nearest `MKMapItem`, by the distance from the position to the item's `location`, or nil with none.

The position is a local value of that one function. It is put in no property, record, file, setting or log line, and it is sent only to Apple's map search. What is kept is what any place leaves: the place's name, as the source of a figure that came from it. The name found is used as a named place is, so with `Online lookup` on it is sent to Open Food Facts as a filter.

Permission is asked for when the user turns `Use my location` on, by holding a `CLServiceSession(authorization: .whenInUse)` ([platform 3.4](../platform/requirements.md#3.4)). While it is denied, the Food lookup page shows `PermissionNotice` beneath the switch and `place()` returns nil ([platform 3.5, 3.6](../platform/requirements.md#3.5)).

### Settings

```swift
public struct LookupSettings: Sendable {
    public init(defaults: UserDefaults = .standard)
    public var online: Bool { get nonmutating set }          // `lookup.online`, false until set (4.1)
    public var useLocation: Bool { get nonmutating set }     // `lookup.location`, false until set (4.2)
    public func exportSettings() -> [ExportSetting]
}
```

The Food lookup page is one list with two switches, `Online lookup` and `Use my location`, each with one line beneath it saying what is sent: `Sends the food and the place to Open Food Facts.` and `Sends your position to Apple Maps to find where you are.` The switches are independent: with `Use my location` on and `Online lookup` off, a place that is found is used for the place figures on the phone. The service reads them at the start of each call.

### Arithmetic and working

```swift
public enum FoodWorking {
    /// Whole grams, half away from zero; nil for nil.
    public static func rounded(_ grams: Double?) -> Int?
    /// The sum of the unrounded figures of one nutrient (`\.carbohydrate`, `\.protein`, `\.fat`), then rounded.
    /// Nil where any match has none.
    public static func total(_ matches: [FoodMatch], of nutrient: KeyPath<FoodMatch, Double?>) -> Int?
    /// The working, a line for each step.
    public static func lines(_ match: FoodMatch) -> [String]
}
```

`FoodMatch` holds the only multiplication, one function for carbohydrate, protein and fat: grams × the figure ÷ 100, or servings × the figure for a serving. Nothing there is rounded; `rounded` and `total` are the only places a figure is rounded (2.5, 2.6). The lines below are the carbohydrate's working.

| Line | Shown where | Example |
| --- | --- | --- |
| Portion | The grams came from a portion | `2 × 100 g = 200 g · Irish Food Portion Sizes Database 2013, Muffins` |
| Volume | The grams came from a volume | `200 ml × 1.03 g per ml = 206 g`, then the density's source |
| Carbohydrate, by weight | `.per100Grams` with an amount | `80 g × 47.8 g per 100 g = 38 g` |
| Carbohydrate, by serving | `.perServing` | `2 × 31.5 g per serving = 63 g` |
| Amount missing | No amount | `47.8 g per 100 g · amount missing` |
| Source | Always | `CoFID 2021, 11-862` |

Grams and figures are printed as the source gives them, without trailing zeros; the result is the rounded one. `FoodAnswerRow(match:)` shows the food, its grams with `usual serving` beside them where `isStated` is false, its rounded carbohydrate and its source's name; a tap opens the lines above, with the source's page as a link where there is one. It writes nothing.

### Kept with a record

```swift
extension FoodMatch {
    /// The match as a value of an event's `detail`.
    public var detail: Detail.Value { get }
    public init?(detail: Detail.Value)
}
```

An asker that records an answer stores each match under the key `lookup` of the event's `detail`, an array with one object for each food, so the working can be shown again from the record. The key holds the carbohydrate's figures; the protein and fat an asker records go in the intake's own `protein_g` and `fat_g` ([records 3.2](../records/requirements.md#3.2)). The asker decides what else it keeps.

## Data Models

**No database table is created or changed, and no `CREATE` statement of any module changes.** The lookup keeps nothing in the database of its own.

| Place | Holds | Criteria |
| --- | --- | --- |
| `Medata/Resources/LookupTables.json` in the app bundle | `edition`, `food_database_edition`, `sources`, `licence`, `portions`, `places`; read-only | 2.2, 3.1 |
| `UserDefaults.standard`, `lookup.online` | Whether online lookup is on; absent is off | 4.1 |
| `UserDefaults.standard`, `lookup.location` | Whether the phone's location is used; absent is off | 4.2 |
| An event's `detail`, key `lookup` | For each food: `food`, `per_100_g` or `per_serving`, `source` (`kind`, `name`, `page`), and, where there is an amount, `servings`, `grams`, `stated`, `amount_source` | 2.1, 2.2 |

`detail` is a JSON object whose unknown keys every module keeps, so the key needs no schema change. The lookup stores no question, answer, position or reply from the network; each call starts from nothing. `LookupTables.json` carries its own `licence` records, which About shows with the food database's ([platform 8.4](../platform/requirements.md#8.4)).

The committed tables, each row naming its source:

| File in `Tools/food_db/sources/` | Columns |
| --- | --- |
| `portions.csv` | `food`, `words`, `unit`, `grams`, `usual`, `dataset`, `record` |
| `places.csv` | `place`, `food`, `grams`, `carbohydrate_g`, `protein_g`, `fat_g`, `page`, `read` |
| `label_check.csv` | `said`, `amount`, `place`, `label`, `label_carbohydrate_g` |

## Error Handling

| Condition | Behaviour |
| --- | --- |
| No network, a failed request, a status other than 200, or a body that does not decode | The online source returns no products; the answer comes from the phone (3.2). Logged as `event=online_failed code=` |
| No online answer in 8 seconds | The request is cancelled and the answer comes from the phone (3.2). Logged with `timed_out=1` |
| Location denied, no position, or the map search fails or finds nothing within 50 m | No place; the lookup goes on without one. Logged as `event=place_search_failed code=` |
| `LookupTables.json` missing, undecodable or built for another food database | `AppData.lookup` is nil and askers say that nothing was found; logged as `event=tables_load_failed` |
| The food database did not load | As above |
| A product with no brand, no carbohydrate per 100 g, or one outside 0 to 100 | Left out |
| A question with no words left after `FoodWords` | `.none` |
| A count of zero or less, or grams of zero or less | The amount is treated as missing |

Log lines are in the category `lookup` and carry counts, durations and codes only: no food, place, position or figure ([platform 2.5](../platform/requirements.md#2.5)). `event=lookup ms= questions= online=0|1 timed_out=0|1` is written for each call.

## Risks and Assumptions

- Risk: fewer than 16 of the 20 foods come within 10 g of their labels (5.1). The food database's figures are averages, and CoFID gives carbohydrate as the weight of the simple sugars it breaks down into (monosaccharide equivalents), which reads about a tenth higher for starch than the weight printed on a label. | Verify: `medata lookup check`, as soon as `label_check.csv` has the user's 20 foods. | If wrong: the misses are listed by cause (no match, wrong match, no portion, figure too far). Missing portions and place rows are added to the tables; a food that still misses is one to keep as a quick add, which is the first source.
- Risk: a description matches many foods, so most answers are a long `.choice` (`rice`, `bread`). | Verify: a fixture of the phrases in voice's script, counting the answers that are choices and their lengths. | If wrong: the choice is not cut down; it stays whole and best first. The user says more of the name, and a food asked for often is kept as a quick add, which is the first source.
- Risk: the search service's address, its parameters for the fields, the number of results and the brand filter, and the names `serving_quantity_unit` and `stores` are not as written here. They were not checked against the service; Open Food Facts' own documentation confirms only that full-text search is not in its `/api/v2/search`, that `/cgi/search.pl` is the older search, and that search is limited to 10 requests a minute for each address. | Verify: one request by hand from the Mac, and a recorded reply kept as the parser's fixture. | If wrong: the request is changed to the documented form; the older `https://world.openfoodfacts.org/cgi/search.pl` takes the same words.
- Risk: Open Food Facts asks apps to send a `User-Agent` of the form `AppName/Version (contact address)`, and may refuse or slow one without an address. | Verify: the same request by hand with `Medata/<version>`. | If wrong: an address the user chooses for the purpose is added; it is theirs to decide, since it is sent with every lookup.
- Risk: a packet's figures in Open Food Facts are typed by contributors and can be wrong or out of date. | Verify: the online misses of `lookup check`, each compared with the packet. | If wrong: the answer already names Open Food Facts and links the product, so the user can see where it came from; a food that is wrong there is kept as a quick add.
- Risk: Open Food Facts has few dishes from cafés and pubs, so a place's products are mostly a shop's own packets. | Verify: `lookup check` rows that name a place. | If wrong: those places get rows in `places.csv`, which is why the table exists.
- Risk: the nearest map item within 50 m is not where the user is, in a shopping street or centre. | Verify: on the phone, at five places the user buys food. | If wrong: the answer names the place it used, so it is seen; the user names the place, which is always used before one that was found.
- Risk: Apple's map search gives a pub a category outside the seven listed. | Verify: the same five places. | If wrong: the category is added to the filter.
- Risk: no position is delivered where the lookup runs for Siri with Medata in the background, since permission is for while the app is in use. | Verify: on the phone, a food recorded through a shortcut from the Lock Screen with `Use my location` on, reading `event=place_search_failed`. | If wrong: a place is found only with Medata on screen; elsewhere the user names it.
- Risk: `CLLocationUpdate.liveUpdates()` takes more than a few seconds to give its first position indoors, using up the 8 seconds. | Verify: the timings of `event=lookup` on the phone. | If wrong: place search gets its own share of the limit, 3 seconds, after which the lookup goes on without a place.
- Risk: the plural rule makes two different foods the same word, or misses an irregular plural (`loaves`). | Verify: the rule run over every name in the food database, listing the names that become equal. | If wrong: the pairs found are added to the rule as exceptions.
- Risk: the Irish database's median for adults is far from what the user eats of a food (its muffin is 100 g). | Verify: `lookup check` rows with no amount. | If wrong: the answer shows `usual serving` and its grams, and the user says the amount or keeps the food as a quick add.
- Assumption: a figure typed into `places.csv` from a place's page is that place's own published figure, and stays right until the page changes. The row keeps the page and the date read so it can be checked again.
- Assumption: the platform design, the lint configuration, About and the training design's command list are changed as this design says when the tasks are written; they belong to other specs.

## Testing Strategy

Package tests use Swift Testing and run on macOS with `swift test`. The clock, the quick adds' store, the online source and the place finder are parameters, so no test waits, reads the device or uses the network.

| Area | Tests |
| --- | --- |
| `FoodWords` | Case, accents, emoji and punctuation; the dropped words; each plural rule; whole words only (`rice`, `licorice`); `holds` in any order. |
| `LookupTables` | Decodes the bundled file; refuses another database's edition; every portion's food is in the database; at most one usual serving for a food; every portion has a source and every place figure a page (2.2). |
| `Amounts` | One test for each row of its table; an unknown unit and a solid with a volume give a missing amount (2.3); the amount's source is nil only for grams (2.2). |
| `QuickAddSource` | Exact words match and a longer name does not; a quick add of 0 g of carbohydrate with fat is matched, with its fat (2.6); an emoji in the name; a count; a question in grams passes it by; a quick add saved after the service was made is found. |
| `PlaceTableSource` | No place gives nothing; `Starbucks` matches `Starbucks Coffee`; a count; grams with and without a published weight; protein and fat with and without the columns filled (2.6). |
| `DatabaseSource` | Every word needed; a food with 0 g of carbohydrate is a match with 0 g; protein and fat are held where their source is the carbohydrate's and left out where it is another (2.6); best first by the three keys, on a small fixture database. |
| `FoodLookupService`, order | With fakes for each source: the first source with the food answers and later ones are not used (3.1); a place's product comes before the database; one answer for each question, in order (1.1). |
| `FoodLookupService`, choice | Matches 10 g of carbohydrate apart give the first, whatever their protein and fat; 10.1 g apart give a choice of all, best first; one with a missing amount gives a choice; none gives `.none` (2.4). |
| `FoodLookupService`, limit | With the online source held and a test clock: at 8 seconds the phone's answer is returned and the request is cancelled; with `Online lookup` off the online source and the place finder are never called; with `Use my location` off, or a named place, the place finder is never called (3.2, 4.1, 4.2). |
| `FoodLookupService`, sameness | The same questions twice, and through two references to the service, give equal answers (1.2). |
| `FoodWorking` | The line of 2.5 exactly (`80 g × 47.8 g per 100 g = 38 g`); each row of the lines table; two foods of 0.4 g each total 1 g, not 0 (2.5); a missing amount gives nil; protein and fat total the same way, and a total is nil where one food has none (2.6). |
| `LookupDetail` | A match of each kind goes to `detail` and back unchanged; the object's keys are those of Data Models. |
| `LookupSettings` | Both are off on a fresh store (4.1, 4.2); a write changes only its key. |
| `OpenFoodFactsSource` | Against a stub `URLProtocol` and a recorded reply: the request's address, query and headers hold the words, the place and `User-Agent` and nothing else (4.1); a redirect is not followed; a product without a brand or a carbohydrate figure is left out, and one without protein or fat is kept without them (2.6); a failure gives no products. |
| `PlaceFinder` | The choice of the nearest item, as a pure function over positions and names. The reading of the position and the map search are checked on the phone. |
| `food-db lookup-tables` (in `Tools/medata`) | A USDA row takes its weight from the dataset; a row with no record, and a place row with no page, are refused; the same tables give the same bytes. |
| Lint | The two fixture files of Architecture. |

App tests run on the simulator with a Debug stub build.

| Area | Tests |
| --- | --- |
| Food lookup settings (UI test) | The row opens the page; both switches are off at first launch and keep their state. |
| `FoodAnswerRow` (UI test, through the surface that places it) | A tap shows the working's lines; `usual serving` shows only where no amount was stated. |

**The accuracy check (5.1).** `label_check.csv` holds 20 foods the user commonly eats. Each row has the words the user says for it, the amount and place where they would say one, the product as its packet names it, and the carbohydrate its label gives for what is eaten: for one serving as the packet states it where the row has no amount, otherwise for that amount. `medata lookup check --foods Tools/food_db/sources/label_check.csv [--online]` runs each row through `FoodLookupService` with the build's two bundled files and no quick adds, since a quick add would answer with the label's own figure. It prints for each row the food matched, its source, its grams, the carbohydrate found, the label's, their difference and why a miss missed; then the count within 10 g. A `.choice` is a miss, as are a missing amount and `.none`; the number of each is printed with the count. With `--online` the command makes the real requests to Open Food Facts, sending only the rows' words and places. 5.1 is met where the count with `--online` is 16 or more; the count without it is printed beside it. The count without the network is also a package test over the same file, which fails where it falls below the number recorded in the test, so a change to the tables or the matching cannot lower it unseen.

Checked on the phone once the app is built:

- With both switches off, a lookup makes no network request and reads no position (4.1, 4.2).
- The location permission request appears when `Use my location` is first turned on, with its one line, and not before.
- With `Use my location` on, a food asked for at five places the user buys food names the right place.
- With flight mode on, an answer comes from the phone at once; with a slow network it comes within 8 seconds (3.2).
- A lookup through Siri with Medata in the background, with `Use my location` on.

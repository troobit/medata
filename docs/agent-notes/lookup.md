# Food lookup

`Packages/MedataKit/Sources/FoodLookup` (specs/lookup). It gives a described food's carbohydrate from a named source. Its figures feed a dose. No screen asks it yet.

## Sources on the phone (`FoodSources.swift`)

- `QuickAddSource` reads the presets at each call. A name matches where its `FoodIndex.words`, sorted, are the question's: `chips` does not find `Chips and curry sauce`. A question in grams or a named unit passes quick adds by, since they hold no weight. Figures are per serving.
- `DatabaseSource` is `FoodIndex.foods(named:)` over the bundled database, drinks only where the amount is a volume. Protein and fat are held only where their source text is the carbohydrate's.
- `amount(_:of:)` turns what the user said into grams. It returns nil, a missing amount, rather than guess: another unit, a volume of a solid, a count or weight of zero or less. The household unit is tried before a volume. Its second form, `amount(_:unit:usual:density:)`, takes the weights alone, for a food that is not from the database.
- A match with a nil amount has a nil `carbohydrate`, and its `figure` is what the source gives: per 100 g from the database, per serving from a quick add.
- No source sets `FoodSource.read`; the service does.

## Settings

`LookupSettings.Store` keeps both switches, off until set, as one JSON value under `lookup.settings`, and gives it to the export from `AppData`'s closure. The FoodData Central key is `CredentialKey.foodDataCentral` in the Keychain and is not exported.

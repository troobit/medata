# Training: the `medata` tool

How `Tools/medata` (`specs/training/tasks.md` task 2) is built, and what is not obvious from the code. Sources: `Tools/medata/Sources/MedataTools/`; tests in `Tools/medata/Tests/MedataToolsTests/`, with `swift test --package-path Tools/medata`.

## Package

- The library `MedataTools` holds the commands; the executable `medata` only starts them. It links the products `Estimation`, `Platform` and `RemoteEstimation` of `Packages/MedataKit`, not the umbrella `MedataKit`. A command that needs another module adds its product to `Package.swift`.
- `Tool.main` is an `async` function because a call to `Medata.main()` at the top level of a `main.swift` resolves to the parser's synchronous entry point, which the compiler shows only as the warning `no 'async' operations occur within 'await' expression`.
- `swift run --package-path Tools/medata medata …` runs in the caller's folder, so relative paths work from the repository root. The build's own output goes to standard error.
- `.swiftlint.yml` covers `Tools/medata/Sources`, so the network rule applies: a command makes no request itself.

## Adding a command

- A command is a `ParsableCommand` (or `AsyncParsableCommand`) listed in `Medata.configuration`, or in a parent's for `food-db build` and the like. It holds `@OptionGroup var shared: SharedOptions`, which gives `--corpus` and `--out`; `CommandTests` fails for a command without them.
- `shared.publish(report)` prints the report and writes its JSON. A command whose `--out` is a file of its own form (`food-list`) prints `report.text` and calls `shared.write`.
- A `Report` is its tables and a `SkipTally`. A table's title is its member's name in the JSON and its column names are the rows' keys, so they are what Python reads. The text shows six significant digits; the JSON holds the number whole.
- `SkipTally<Reason>` takes a `String` enum per command and lists every case. The design puts this type in `Training/Benchmark` (task 9); `MedataTools` has its own because it does not link `Training`. Once it does, that one serves.
- A `URL` can be an option's type directly. Read it with `path(percentEncoded: false)`: `path()` alone escapes a space.
- `JSONEncoder.file` is the form of every file written: sorted keys, indented, slashes as they are.

## `food-list`

- `Tools/food_list.json` is committed. A package test fails when it differs from `FoodList`; write it again with `swift run --package-path Tools/medata medata food-list --out Tools/food_list.json`.

## `food-db build`

- `swift run --package-path Tools/medata medata food-db build --sources Tools/food_db/sources --out <file>`, with `MEDATA_DATA` set in a worktree. The datasets are read only to look the cited records up: the file is the same with none of them on the Mac. With them a build takes about 5 seconds, most of it CoFID's workbook and the 210 MB SR Legacy file.
- `Datasets` reads the descriptions and `licence_order.json` as `datasets.py` does, but hashes the files it opens and does not read `verified.json`. A dataset whose `path` is a folder cannot be read this way.
- `Datasets.look(up:in:)` has a case for each dataset it can read. A workbook is read by `unzip` and `XMLDocument`; a PDF holds a record when its text does. PDFKit prints a line of its own for the FAO file.
- `TabularData` gives a column the type its values look like (`Int`, `Double`, `String`), which a new row can change, so every column is read as text and `Row.number` parses the numbers.
- FoodData Central is one dataset and two places in the source order, so its records are cited as `SR Legacy 11584` or `Foundation Foods <number>`.
- A calibration's factors are found by food-list name (`white_rice`), and compared with the density as a number, with no tolerance.
- The densities and servings are those of `research:tools/food_db/generate.py`. A row whose source does not hold its value names no record, and each build prints them. They are the FAO table's for `pasta` (0.58, between its two entries), `carrot` (0.73; it has raw carrot only, at 0.54 and 0.71) and `peas` (0.75; it has fresh peas at 0.73); CoFID's for every liquid but `milk` (it gives none for them, and 1.00 for the wine used where the table has 0.99); and the servings of `egg` (50 g, where the BDA's sheet makes it 60), `white_fish` (90 g, where it has 140), `broccoli`, `tomato` and the five from Food Portion Sizes. The density of `chips` cites Table II of Dehais and others, which compares feature detectors and holds no density.

## `shape-volumes`

- The files' form is in the training design, Shape target. Only `*.tensors` files of the predictions folder are read, in name order. A target with no prediction is not reported.
- A skip is one of `no target`, `prediction cannot be read`, `target cannot be read` and `no food in the target`. A target whose plane has a normal with z not negative counts as one that cannot be read; `HeightGrid` would give it no volume.
- A food of the mask has a row even where its volume is 0. `HeightGrid` leaves such a food out.
- Both volumes use the target's plane, so an error in a prediction's scale is read as height. A box 25 mm high at 350 mm (120 cm³) gives 232 cm³ from a depth image 10 % too near, 117 cm³ from one 1 % too far and 0 from one 10 % too far. The estimator's `own` method fits its plane in the model's own depth image, and there a scale error of k changes a volume by k³.
- A 640 × 480 image and its target take about 0.3 s in a debug build and 0.01 s with `-c release`.

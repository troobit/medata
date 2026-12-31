# Training: the `medata` tool

`Tools/medata` is a Swift command-line tool that runs the phone's estimator on the Mac: it pulls captures from the phone, replays and scores them, and builds the food database. This note covers how the package is put together, how to add a command, and the commands `food-list`, `food-db build` and `shape-volumes`. Sources: `Tools/medata/Sources/MedataTools/`; tests in `Tools/medata/Tests/MedataToolsTests/`, run with `swift test --package-path Tools/medata`. The rules are in the [training design](../../specs/training/design.md#the-medata-tool).

The other commands have their own notes:

| Commands | Note |
| --- | --- |
| `pull`, `corpus` | [corpus](training-corpus.md) |
| `replay`, `parity` | [replay](training-replay.md) |
| `benchmark`, `compare` | [benchmark on the Mac](training-mac-benchmark.md) |
| `remote-score`, `outside-check` | [remote scoring](training-remote-score.md) |
| `derive`, `dataset-samples`, `notes report` | [derive](training-derive.md) |
| `scale-threshold` | [scale threshold](training-scale-threshold.md) |
| `order build` | [estimate order](training-order.md) |
| `phone-run` | [phone runner](training-phone-runner.md) |

Numbers such as 1.6 are criteria of the [training requirements](../../specs/training/requirements.md), and `Q` numbers rows of the [decision log](../../specs/training/decision_log.md).

## Package

- The library `MedataTools` holds the commands; the executable `medata` only starts them. It links the products of `Packages/MedataKit` it uses, listed in `Package.swift`, not the umbrella `MedataKit`, and GRDB for the corpus. A warning fails the build of every target.
- `Tool.main` is an `async` function because a call to `Medata.main()` at the top level of a `main.swift` resolves to the parser's synchronous entry point, which the compiler shows only as the warning `no 'async' operations occur within 'await' expression`.
- `swift run --package-path Tools/medata medata …` runs in the caller's folder, so relative paths work from the repository root. The build's own output goes to standard error.
- `.swiftlint.yml` covers `Tools/medata/Sources`, so the network rule applies: a command makes no request itself.

## Adding a command

- A command is a `ParsableCommand` (or `AsyncParsableCommand`) listed in `Medata.configuration`, or in a parent's for `food-db build` and the like. It holds `@OptionGroup var shared: SharedOptions`, which gives `--corpus` and `--out`; `CommandTests` fails for a command without them.
- `shared.publish(report)` prints the report and writes its JSON. A command whose `--out` is a file of its own form (`food-list`) prints `report.text` and calls `shared.write`.
- A `Report` is its tables and a `SkipTally`. A table's title is its member's name in the JSON and its column names are the rows' keys, so they are what Python reads. The text shows six significant digits; the JSON holds the number whole.
- `SkipTally<Reason>` takes a `String` enum per command and lists every case. The type is `Training`'s.
- A report of accuracy is given `statement: Report.weighedByChoice`, which is its last line and `statement` in the JSON (1.6).
- `ModelRole.file(in:)` finds a model's `.mlpackage` in a build's resources or a run's `export/`. `Datasets.resources` is the checkout's `Medata/Resources/`.
- A cell can be a value of several members (`.json`), on one line in the text and nested in the JSON, or `.absent`, which is `-` and `null`. `json(_:)` in `Report.swift` is the one-line form.
- A `URL` can be an option's type directly. Read it with `path(percentEncoded: false)`: `path()` alone escapes a space.
- Another program is started with `Process.start()` (`Process+Start.swift`), which gives the wait for its end. `waitUntilExit` once went on waiting in a test, on a task's thread, for a program that had ended; 56,000 tries in a small program did not repeat it, so the cause is not known.
- `Devicectl` is one app on one phone: Medata unless another `app` is given. It copies files and folders, lists a folder and the crash logs, asks for the lock and launches an app.
- `JSONEncoder.file` is the form of every file written: sorted keys, indented, slashes as they are.

## `food-list`

- `Tools/food_list.json` is committed. A package test fails when it differs from `FoodList`; [MODEL_TRAINING.md](../MODEL_TRAINING.md#the-food-model-segmenter) has the command that writes it again.

## `food-db build`

The database is built from the tables in `Tools/food_db/sources/`: `composition.csv` and `densities.csv` for the 101 foods of the food list, `servings.csv` for those and any further food, and `groups.csv`, which picks the *further foods*, those the user can choose by name but the segmenter does not know, from CoFID, the UK's food composition tables. The command is in [MODEL_TRAINING.md](../MODEL_TRAINING.md#the-food-database-and-calibration).

- Set `MEDATA_DATA` in a worktree. The build needs CoFID's workbook and FoodData Central's two files, from which it reads the weights of `tomato` and `pancakes`. The other datasets are read only to look the cited records up. A build takes about 7 seconds, most of it CoFID's workbook and the 210 MB SR Legacy file.
- `groups.csv` decides what becomes of each CoFID record: rows are read in order and the first that fits wins, so a row with `words` stands above the row of the rest of its group. A phrase is compared as whole words with punctuation as spaces (`eve s pudding`). A record's group may be one letter (`J`, `A`), which a row for `JA` does not match, so each letter has a last row of its own. After a change, read the names it keeps and leaves out: `Bacon loin steaks` are ham and not rashers, and `Mango, unripe` is in the vegetables.
- A density in `groups.csv` is multiplied by the volume from above, like the others: a `cup` of the food is right and a `cubic inch` or a piece's own weight ÷ volume is too high.
- CoFID's sheet `1.3 Proximates` has 2,887 records: 32 with `N` for carbohydrate and 2 with nothing. The code `13-669` and the names `Beef, mince, stewed` and `Red snapper, flesh only, fried in blended oil, weighed with bones and skin` are there twice.
- `composition.csv` has no alcohol column: `holdingAlcohol` finds the CoFID record a food's carbohydrate names in the workbook, for the list's foods and the further ones alike, so without a workbook there is none.
- CoFID's energy does not follow from protein, fat and carbohydrate for 166 records outside the alcoholic drinks, so that check is made for the food list only.
- `Datasets` reads the descriptions and `licence_order.json` as `datasets.py` does, but hashes the files it opens and does not read `verified.json`. A dataset whose `path` is a folder cannot be read this way, so MetaFood3D's workbook is described as `metafood3d_nutrition`, apart from its meshes.
- `Datasets.look(up:in:)` has a case for each dataset it can read. A workbook is read by `unzip` and `XMLDocument`; a PDF holds a record when its text does. PDFKit prints a line of its own for the FAO file.
- `TabularData` gives a column the type its values look like (`Int`, `Double`, `String`), which a new row can change, so every column is read as text and `Row.number` parses the numbers.
- An empty cell can be missing from a sheet's XML, so `Workbook.rows` keys each cell by the letters of its `r`, not by its place in the row.
- `Workbook` finds a sheet by name through an XPath string, in which an ampersand is written `&amp;` (AFCD's sheet has one).
- FoodData Central is one dataset and two places in the source order, so its records are cited as `SR Legacy 11584` or `Foundation Foods <number>`.
- A calibration's factors are found by food-list name (`white_rice`), and compared with the density as a number, with no tolerance.
- For the first 25 solids and the liquids the densities are those of `archive/research:tools/food_db/generate.py`, the tag that holds the earlier app. The other foods' follow Q59, and each names its record.
- `servings.csv`: a weight with no record is refused (`ServingRow`). A record of the Irish database is its row's name without what follows in brackets, because the PDF's text has a footnote's number inside them (`200g1 ]`) and the check would not find it. A record of FoodData Central is its number and then the portion's name as the file has it (`modifier`, or `measureUnit` in Foundation Foods), and its weight cell stays empty; where the file has one name twice, the first counts. The BDA's sheet is a web page and is not on the Mac: its rows were read there.
- Count pieces with `serving` and not `usual`: the median serving of boiled potatoes is about three of them.
- A row whose source does not hold its value names no record, and each build prints them. They are the FAO table's for `pasta` (0.58, between its two entries), `carrot` (0.73; it has raw carrot only, at 0.54 and 0.71) and `peas` (0.75; it has fresh peas at 0.73); CoFID's for every liquid but `milk` (it gives none for them, and 1.00 for the wine used where the table has 0.99).
- The density of `chips` cites Table II of Dehais and others, which compares feature detectors and holds no density.
- A density from MetaFood3D is the workbook's weight ÷ the volume `medata shape-volumes` gives for the object's target in the prepared shape set (`metafood3d_*.tensors`, given as both `--predictions` and `--targets`). The app multiplies its volume from above by the density, so the space under a piece has to be in it. By the scan's own volume pizza is 0.62 and by the volume from above 0.37; pie 0.81 and 0.47; sushi 0.88 and 0.63.
- The scans of a food can hold its container: four of the five of fries are in a plate, packet or basket, so they say nothing of `chips`. Look at the renders before using a category.
- One whole piece from above, against the table: apple 0.68 (0.55), banana in its skin 0.72 (0.87), kiwi 0.77 (0.76), strawberry 0.55 (0.61), sweet potato 0.72 (0.65), tomato 0.87 (0.65), boiled egg 0.79 (1.03).
- CoFID's code `13-669` is both cooked aubergine and raw watercress; `aubergine` takes the first, and the watercress is the further food `cofid_13_669`.
- `risotto` and `pizza` are the plain forms (11-999, 11-936) and are at the top of the range of CoFID's records for the food: 35.6 of 17.3 to 35.6 g and 36.1 of 22.6 to 36.1 g of carbohydrate per 100 g.

## `shape-volumes`

Measures the food in a shape model's depth images as the phone would, beside the food in the measured *targets*. The shape models' export and evaluation call it.

- The files' form and the rule are in the [training design](../../specs/training/design.md#the-medata-tool), Shape target and How a depth image is measured. Only `*.tensors` files of the predictions folder are read, in name order. A target with no prediction is not reported.
- Every image has its plane fitted through its own distances, at the surface pixels the estimator finds in the target's depth. An error of scale k changes `volume_cm3` by k³ and leaves `true_scale_volume_cm3` as it was. An image shifted or tilted as a whole is measured from its own surface too.
- The target's `plane` is not read. `shape/train.py` takes its heights from it.
- The surface is the estimator's ring 8 to 25 mm round the food, or 25 to 60 mm where that is too small, so a target needs readings that far out. A food mask that reaches the photo's edge on most sides gives `no resting surface in the target`.
- For depth completion the phone uses the image as it is (`fused`), so `volume_cm3` is the number it shows.
- A food of the mask has a row even where its volume is 0. `HeightGrid` leaves such a food out.
- A flat image can have a volume a little above 0: 0.009 cm³ from rounding alone, and 1.8 cm³ from 0.5 mm of noise under a food of 290 cm². `agrees` asks that the checkpoint's volume does not round to 0 cm³, which finds the first and not the second.
- A 640 × 480 target takes about 0.6 s to read and an image about 0.4 s to measure in a debug build, and about 0.02 s each with `-c release`.
- `HeightGrid` counts a cell whole when a point falls in it, so a volume grows in steps as the scale changes: for a food 200 mm across, by up to 2 % for each side.
- A target that cannot be read, holds no food or has no surface is skipped under its own reason, before the prediction is read.

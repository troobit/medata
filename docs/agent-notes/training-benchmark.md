# Training: benchmark arithmetic and the Benchmark page

The benchmark says how far the app's carbohydrate is from the truth, method by method, over meals whose foods the user weighed on a kitchen scale. This note covers the arithmetic, which the phone and `medata benchmark` share, and the Benchmark page in Settings. Sources: `Packages/MedataKit/Sources/Training/Benchmark/`, `Weighed/WeighedRecord.swift` beside it, and `Medata/Pages/Settings/Benchmark/`; tests: `BenchmarkTests` and `BenchmarkModelTests` in the package, `MedataTests/BenchmarkTextTests` and `MedataUITests/BenchmarkTests`. The rules are [training 1](../../specs/training/requirements.md#1-measurement-rules) and [14](../../specs/training/requirements.md#14-benchmark), and the design's [Benchmark by method](../../specs/training/design.md#benchmark-by-method).

Each weighed meal falls by its identity on the *fit side*, used to fit calibration, or the *scoring side*, used here. A meal is never on both, so calibration is not judged on the meals it was fitted to.

Numbers such as 14.1 are criteria of the [training requirements](../../specs/training/requirements.md).

## Scoring a meal

- `ScoredMeal` can be made only from a `WeighedRecord` whose `carbohydrate` is known; its initialiser gives nothing otherwise. That is how a sample without truth stays out of every sum (1.1, 1.2).
- `ScoredMeal.rows(attempt:time:estimate:weighed:)` holds every condition of 14.1 and 7.6 in one place: complete record, scoring side, every model `bundled`, and a total by the chosen method. So every scored meal has exactly one row with `isChosen`, which is the one the page lists. The phone and `medata benchmark` both call it.
- `WeighedRecord.isComplete` asks only for grams. `carbohydrate` is also nil where a weighed food is not in the database, so such a meal is complete and still has no score; it is never scored with a food missing from its truth.
- A chosen blend is not among a food's recorded methods, so `rows` adds it. Without that row the meal would be in no tier figure.
- The row's tier is worked out again from the recorded order, total and confidence. `Estimate.tier` of a stored meal is the remote entry's, or nothing, once a remote answer is applied.

## Figures

- `benchmark(meals:attempts:)` gives a group for each path and method with a scored meal or with an attempt that could have chosen it, so a method can have a completion rate and a count of 0.
- Shares are from 0 to 1, the percentage error included. `interval` is half the interval's width.
- `ErrorFigures` gives the error figures of any group of meals, for a figure that is not for one path and method, such as the errors `medata compare` gives its verdict on.
- Below two scored meals every error figure is nil. The percentage error has its own count and can rest on one meal when the others weighed 0 g.
- `chosenCount` is how many of the group's meals showed that method, for the marked row of 14.1: the chosen method can differ from meal to meal on one path. The page shows it as `chosen in 4 of 5`.
- A fit-side meal is never scored, and its attempt counts in the completion rate: 14.3 takes every attempt on the path with every model `bundled`. An attempt with a `stub` or `host` model is out of both.

## Calibration split

- `CalibrationSplit.side` hashes the identity in upper case, as `UUID.uuidString` writes it and as every table stores it. A tool in another language has to use the same case; lower case gives other sides.
- The corpus index keeps the side a capture had at its first pull, so the Mac also leaves out a capture the index calls `fit` though its record was completed later.

## The page

- `BenchmarkModel.observe()` gives a `BenchmarkReport` now and after each change. It is in the package, so its tests run on the Mac and nothing of it is on the app target's main actor. `TrainingServices.benchmark` is the app's one.
- The observation names its tables (`weighed_record`, `meal`, `estimation_log`). With the region taken from what is read, GRDB fetches on the writer's queue, and a correction written on the main actor in the pushed meal detail would wait for it. A new table the report reads has to be added to that list.
- `event` is not in the list: a meal's time cannot be edited, and a deleted event takes its weighed row by the cascade, which GRDB reports.
- `MealStore.estimate(_:in:)` reads the estimate alone, with empty masks, inside the observation's read. `EstimationLogStore.outcomes(in:)` takes one member of each entry by `json_extract`, so a log of any length is not decoded.
- `complete` counts every complete record, whatever its models. The empty state is for `complete == 0`, so a phone whose complete records are all on the fit side shows the completion rates, a `Scored meals` of 0 and `Kept for calibration, not scored`.
- The partly weighed count shows beside the empty state too (14.9).
- A meal's difference is rounded from the unrounded amounts, so it can be a gram away from the difference of the two amounts shown.
- A meal is pushed with a `NavigationLink` that holds its destination, as the Estimation log's entries are ([training-record.md](training-record.md)).

## The page's UI tests

- A stub meal is never scored, so `MedataUITests/BenchmarkTests` writes meals with `bundled` models as rows, through `AppDatabase.execute`, between two launches. GRDB is told of no change made through another connection.
- The identities in that file were chosen by the first byte of their hash; another identity may be on the other side of the split.
- A figures row is one element, `BenchmarkMethod.<path>.<method>` or `BenchmarkTier.<path>.<tier>`, whose label is the name, the mark and each figure in turn. The other identifiers are `BenchmarkSelection`, `BenchmarkFit`, `BenchmarkPartial` and `BenchmarkMeal`.

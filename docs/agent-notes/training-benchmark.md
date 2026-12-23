# Training: benchmark arithmetic

How `specs/training/tasks.md` task 9 is built, and what is not obvious from the code. Sources: `Packages/MedataKit/Sources/Training/Benchmark/` and `Weighed/WeighedRecord.swift`; tests in `Tests/TrainingTests/BenchmarkTests.swift`.

## Scoring a meal

- `ScoredMeal` can be made only from a `WeighedRecord` whose `carbohydrate` is known; its initialiser gives nothing otherwise. That is how a sample without truth stays out of every sum (1.1, 1.2).
- `ScoredMeal.rows(attempt:time:estimate:weighed:)` holds every condition of 14.1 and 7.6 in one place: complete record, scoring side, every model `bundled`. The phone and `medata benchmark` both call it.
- `WeighedRecord.isComplete` asks only for grams. `carbohydrate` is also nil where a weighed food is not in the database, so such a meal is complete and still has no score; it is never scored with a food missing from its truth.
- A chosen blend is not among a food's recorded methods, so `rows` adds it. Without that row the meal would be in no tier figure.
- The row's tier is worked out again from the recorded order, total and confidence. `Estimate.tier` of a stored meal is the remote entry's, or nothing, once a remote answer is applied.

## Figures

- `benchmark(meals:attempts:)` gives a group for each path and method with a scored meal or with an attempt that could have chosen it, so a method can have a completion rate and a count of 0.
- Shares are from 0 to 1, the percentage error included. `interval` is half the interval's width.
- `ErrorFigures` gives the error figures of any group of meals, for a figure that is not for one path and method, such as the errors `medata compare` gives its verdict on.
- Below two scored meals every error figure is nil. The percentage error has its own count and can rest on one meal when the others weighed 0 g.
- `chosenCount` is how many of the group's meals showed that method, for the marked row of 14.1: the chosen method can differ from meal to meal on one path.

## Calibration split

- `CalibrationSplit.side` hashes the identity in upper case, as `UUID.uuidString` writes it and as every table stores it. A tool in another language has to use the same case; lower case gives other sides.
- The corpus index keeps the side a capture had at its first pull, so the Mac also leaves out a capture the index calls `fit` though its record was completed later.

# Training: `medata benchmark` and `medata compare`

`medata benchmark` scores every estimation method on the captures whose food was weighed. `medata compare` does it twice, with a candidate model, food database or calibration and with what the app carries, and gives a verdict on the difference. Sources: `Tools/medata/Sources/MedataTools/Benchmark/`; tests: `BenchmarkTests` and `CompareTests`. The rules are [training 8](../../specs/training/requirements.md#8-replay-and-the-benchmark-on-the-mac) and [6](../../specs/training/requirements.md#6-comparison-with-the-incumbent). The arithmetic is shared with the phone and is in [training-benchmark.md](training-benchmark.md).

Each capture falls by its identity on the *fit side*, used to fit calibration, or the *scoring side*, used to judge.

## Which captures

- `Corpus.weighedCaptures()` gives every capture with a weighed record or a stated amount. `WeighedCapture.standing` says what the index alone tells of it: a reason it is not scored, or nothing for one to replay. One capture has one reason, the first in the order of that function.
- `isEvidence` is wider than what is scored: a partial record and one on the fit side are replayed too, for the foods missed. Only a stub's capture and one used for training are left out of everything.
- The completion rate of `benchmark` reads `log_entries` and not the replays, so a model given changes the errors and not the rate. `compare` counts its own replays, as the log says nothing of a candidate.
- `fit side`, `no estimate` and `no weighed carbohydrate` are statuses in the table `captures` and not in `skipped`: the capture was read, and has no error for a reason that is not the tool's.

## Figures

- `ScoredMeal.rows` takes only `bundled` models. A host's meal is scored by setting its models' source to `bundled` first and is reported under `host` in the column `models`. The group is by the models the replay used, so a host's capture replayed with a model for each of the host's is in the group `bundled`.
- Shares are from 0 to 1, `mean_absolute_percentage_error` included. `percentage_meals` is how many meals that error is from.
- `depth_agreement` reads the log and not the replays: `captures` have usable depth, and `with_factor` of them have a factor. Without a reconstruction model the factor is absent.
- Neither table is written with rows for a path or a method nothing was measured for.

## Foods missed

- What was missed is asked of the replayed estimate; which rows a weighed food was is asked of the phone's estimate with the user's corrections, through `MealState`. A weighed food is joined to every row whose `weighedAs` it is, so a food weighed once for a merged row is one line.
- `unknown` needs every estimated row of the food to have been `Unknown food`; a row the user added was not estimated and does not count. It also needs an `Unknown food` in the replayed estimate, so with another segmenter a food is `unknown` only where that one also left something unnamed.
- A food the user called by the name of one that was found elsewhere on the plate is `unknown` all the same.
- A food added on the weighed sheet that no row was changed to is `not detected`, whether or not the food list has it.
- `grams` and `carbohydrate` are sums of what is known: a food of a partial record can have neither, and one the database does not have has no carbohydrate. Such foods come last.
- Only weighed captures are read. A food the user named on a meal that was not weighed is not in the table.

## Compare

- `Replay.usesRecorded` is false on both sides, so a model not given is none. A checkout with no `Segmenter.mlpackage` in `Medata/Resources/` leaves every capture `not replayable` unless a segmenter is given.
- The candidate starts as a copy of the incumbent, model objects included, so a file both sides use is compiled once and still run twice.
- The estimate order is the one each bundle holds, on both sides.
- A capture that one side cannot run is in neither side's figures. One that one side refuses is in the other's figures and not in the verdict.
- `figures` and `tiers` have a row for each figure, with `candidate`, `incumbent` and `difference`.
- `CompareCommand.run(resources:units:)` is what tests call, with the build's files in a temporary folder and `.cpuOnly`.

## Tests

- `Support/TestWeighed.swift` adds a capture to a corpus as a pull leaves it, with its log entry, weighed record, corrections and use. `TestFoods.attempt(on: .score)` gives an identity that is scored; a plain `UUID()` is on the fit side half of the time.
- `TestModelFile.package` makes an `.mlpackage` of a test's model file.

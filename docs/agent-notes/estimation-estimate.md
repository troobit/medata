# Estimation: confidence, the estimate, meal state and the estimator

How `specs/estimation/tasks.md` tasks 10–12 (phase `Estimate`) are built, and what is not obvious from the code. Sources: `Packages/MedataKit/Sources/Estimation/Pipeline/` (`Confidence`, `StandardConfidence`, `Estimate`, `Signals`, `Estimator`, `AttemptObserver`), `Meal/` (`Correction`, `MealState`, `MealEditor`) and `Remote/RemoteApplication.swift`. The volume step is in [estimation-volume.md](estimation-volume.md).

## Models and their roles

- `VolumeModelOutput.models` is `[ModelRun]` (role, identity), not `[ModelIdentity]`: the `meal_model` table needs each model's role, and the pipeline cannot tell it from the blobs. `ModelRole` (`segmenter`, `reconstruction`, `depth_completion`) is also `ShapeModelError.role`.
- `Estimate.stub` is computed from `models`, not stored: any run with source `stub`.

## Confidence

- `ConfidenceScoring.factors` takes the path and the tilt deviations as well as the scores, the top-down mask and the `VolumeResult`: the view and tilt factors need them and the volume result holds neither.
- Depth is taken as usable for the surface factor where `SurfaceFacts.source` is `depth`; `RestingSurface` finds the surface in depth exactly when depth is usable.
- Segmentation is 0 when no top-down pixel is a list food (an all-`Unknown food` capture), so the value is at most 0.1 after the 0.01 floor.
- The softmax is worked out as 1 ÷ Σ e^(s_k − s_assigned), over all 36 classes, for the mask's class (after merging), not the highest-scoring one.
- `Confidence.tier(chosen:order:carbohydrate:value:)` reads `order.bounds[chosen.rawValue]`; a method's and a blend's key is its name. A bound with no carbohydrate total gives no tier but keeps the bound.
- `Confidence.Tier` is nested so it does not clash with the app's `ConfidenceTier` (name and tint), which the review maps it to.

## The estimate

- `EstimatedFood.init(number:classIndex:food:result:others:)` is the `nutrients` stage for one food. Every detected food has a row, also one the chosen method gave no volume (a liquid left out): its figures are absent and its per-method volumes are kept, so `meal_food_method` has a row to hang on.
- `EstimatedFood.volume` is the measured volume by the chosen method, before any factor. For a blend it is the weighted mean of the measured volumes: `Calibrated.volume` with no food uses factor 1.
- Each nutrient is `mass × (value ÷ 100)` (`Composition.perGram`), and `MealState` multiplies the amount by the same per-gram value. An unchanged row's carbohydrate is therefore the estimate's to the bit, and choosing the estimated food again gives the estimated amount exactly. `(mass × value) ÷ 100` would differ in the last bit.
- `Calibrated.volume(by:order:measured:factor:)` is the one core. The volume step's result, a change of food (current database factors) and `Estimate.total(by:)` (recorded factors) all call it.
- `Estimate.totals` is stored, set by the estimator from `MealState(estimate:).totals`, so a later build's code cannot change a recorded total (8.6).
- Encoding an `Estimate` or `EstimateOutcome` gives the same bytes only with `JSONEncoder.OutputFormatting.sortedKeys`: `MethodVolumes.volumes`, `foodNotes`, `PathOrder.bounds` and blend weights are dictionaries, whose order changes between processes.

## Meal state

- `MealState` holds the `FoodDatabase` it folds with. A correction stores only a food key, so a recorded meal's corrected figures follow the database of the build that shows it; the estimate's own values do not.
- The plate mass sums the rows that have a carbohydrate value (5.7), not every row with an amount.
- `corrected` counts any removed row of the estimate whoever set it, because only the user removes; a model's added row the user removed counts too. Amounts are compared in whole grams, as the caption is.
- Remote `whole` sets `amountAtAll` to the model's grams whatever the fraction, and clears `amountIsUsers`. Grams of 0 give no carbohydrate per gram. `named` applies the rule of a change of food with `setBy` the model, so it keeps an amount the user set.
- A change of food on a row with no measured volume (an added row, or a remote-made row) keeps its amount.
- The change table's rules that need state from outside the fold (the next row number, one serving or 100 g, the stepper's grams) are `nextNumber`, `addition(of:)` and `stepGrams(of:)`.
- The `Unknown region` signal holds while an estimated `Unknown food` row is not removed and has neither a list food nor a carbohydrate value; naming it `Not in the database` keeps the signal.
- `MealEditor` holds the corrections and the state. Its review and meal-detail forms are in [estimation-meal-record.md](estimation-meal-record.md).
- `RemoteApplication` holds the way, the tag and a `RemoteAnswer`. `RemoteAnswer.validate` and `RemoteApplication.decide` are in [estimation-remote.md](estimation-remote.md).

## The estimator

- `Estimator(models:foodDatabase:order:buildStamp:log:)` takes the food database's bytes, decodes them once with `FoodDatabase.load` (it throws on another food list), and keeps the bytes for `AttemptContext`. The internal init takes any `VolumeMeasuring`, which the tests use with `FixedVolumes`.
- `ModelOutputs` holds the `foods` stage's `FoundFoods` and other foods as well as the scores and the volume step's output: `volume.prepare` needs the masks, so `foods` runs with the models, and `estimate` replays from the recorded masks without running `FoodFinder` again. `volume` is nil when `foods` refused.
- `run(_:)` returns an `AttemptRecord` and never throws. `CaptureModel` adds the remote record before it tells the observers.
- The estimator logs `estimate.refused` (`code` is the reason) and `estimate.failed` (`code` is the kind with spaces as underscores, so the line stays `key=value`; no `code` with no kind), both with the attempt's `id`. A `CancellationError` is not logged: the estimate was abandoned (2.7). The capture page must not log these again; it logs only the capture-stage refusals.
- A refusal from the volume step keeps the volume facts and every food's per-method volumes in the partial estimate; the `nutrients` and `confidence` stages do not run, so their durations are absent.
- `run` logs `model.source` once per model (`code` is the role, `source` is `bundled`, `stub` or `host`) and, at its end, `estimate.memory` with `available_mb`, the least of `MemoryWatch`'s readings. `os_proc_available_memory` answers 0 on the simulator and does not exist on the Mac, which `MemoryWatch` treats as no reading, so no line is logged there; tests set `Estimator.availableMemory`.
- `StageTimer` reports each start through the callback, then logs `stage.start`, and logs `stage.end` with `ms` in a `defer`, so a throwing stage still ends its line.
- `AttemptObservers` wraps the observers; a throw logs `observer.failed` at error level with the call's name as `code`.

## Tests

- `Support/Estimates.swift` builds estimates without models (depth at the volume given, `own` at twice it). `Support/Pipeline.swift` has `FixedVolumes`, `FixedSegmenter`, `Captures` (a grey PNG looking straight down) and `Captures.stubDepth`, the stub reconstruction as sensor depth with every pixel a reading, which makes the stub provider measure end to end.
- `EstimatorTests.estimationMakesNoNetworkRequest` scans the module's sources for `URLSession`, `URLRequest`, `NWConnection` and `import Network`.

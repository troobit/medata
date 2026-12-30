# Estimation: confidence, the estimate, meal state and the estimator

What happens to a capture once its photos are taken: the models run, then plain arithmetic turns volume into mass and carbohydrate, a confidence is worked out, and the result is an `Estimate`. The user's later corrections never change it: `MealState` is the estimate with the corrections applied in order. Sources: `Packages/MedataKit/Sources/Estimation/Pipeline/`, `Meal/` and `Remote/RemoteApplication.swift`; tests in `Tests/EstimationTests/`, on macOS with `swift test --filter EstimationTests`. The rules are [estimation 5](../../specs/estimation/requirements.md#5-mass-and-carbohydrate), [6](../../specs/estimation/requirements.md#6-confidence) and [10](../../specs/estimation/requirements.md#10-corrections).

A *method* is one way of getting a volume (`depth`, `card` …); the *order* ranks them, and the first the capture allows is *chosen*. Finding the foods is in [estimation-input-foods-models.md](estimation-input-foods-models.md) and the volume step in [estimation-volume.md](estimation-volume.md).

Numbers such as 6.2 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/estimation/decision_log.md).

## Confidence

- `ConfidenceScoring.factors` takes the top-down scores, both masks, the `VolumeResult` and `CaptureFacts` (the path and each photo's tilt deviation), because the view and tilt factors need what the `VolumeResult` does not hold. The view factor reads the masks (a food of the top-down mask with no pixel in the oblique mask), not the `topDownOnly` notes: a food holds one note, and a liquid's is its 4.7 one. It returns the factors in the order of the table of 6.2: `segmentation`, `view`, `scale`, `surface`, `occlusion`, `tilt`.
- The estimator takes the factor named `segmentation` as the segmentation factor and the product of every other factor as geometry, so another conformance may return more factors and each is kept.
- Segmentation reads the probability of the class the mask assigns, not the highest-scoring one, so a merged food lowers it. A photo with no list-food pixel gives 0, which `combine` takes as 0.01.
- "Depth is usable" for the surface factor is `SurfaceFacts.source == "depth"`.
- `Tier`'s raw values are the names shown (`High`, `Moderate`, `Low`, `Very low`), the same as the app's `ConfidenceTier` in `Medata/Shared/Components/DosePill.swift`, so one maps to the other by raw value.
- A bound is looked up by `OrderEntry.boundKey`: a method's or blend's name, or `remote:<model identifier>:<way>`. The tier comes from the bound only when the meal has a carbohydrate total; otherwise from the value, and `tierBound` stays empty.

## Estimate

- `Estimate` is the meal tables' columns as one value. `EstimatedFood.methods` has one row per method worked out, with `volume` empty where the method gave that food none.
- `EstimatedFood.volume` is `Calibrated.volume(food: nil, …)` for the chosen method: the measured volume, or for a blend the weighted mean of its methods' measured volumes.
- `Estimate.calibrated` rebuilds the methods' volumes from the food rows, in the order the first rows list them. `Estimate.total(by:)` uses the recorded factors, so a later food database changes no recorded meal's totals.
- `Calibrated.volume(number:method:factor:)` holds the blend arithmetic once; the form that takes a `Food` passes that food's factors.
- `scaleAtSurface` and "may be chosen" are in the `VolumeResult` and not in the `Estimate`. `AttemptRecord` holds both, the second as `choosable`: the methods that may be chosen, then the blends of the order whose methods were all worked out.
- `RecordedModel` is a role with a `ModelIdentity`. `VolumeModelOutput.models` holds these, because two identities alone do not say which shape model ran.
- `EstimateError` is the protocol whose `kind` a failure shows. `ShapeModelError` (which ends an estimate only for the segmenter, as `segmenter.failed` or `segmenter.timeout`) and `PhotoDecoder.Failure` (`photo.unreadable`) conform; any other throw has no kind.

## Meal state

- `MealState(estimate:corrections:database:)` is the fold. It keeps the estimate, the rows and the fraction, and nothing summed. It needs the food database for a change of food, an added food and a remote answer's closest food.
- A row has `estimated` and `current`, both `Values` (name, food key, grams at `All`, carbohydrate and fat per gram). `keepEstimate` copies one over the other.
- An added row has a number of its own: the `row` of its `add` change, which the caller takes from `nextRowNumber`. A remote answer's further foods are numbered the same way as the fold reaches them.
- An `add` or `amount` under a fraction stores grams ÷ fraction, so the row shows the grams given.
- `amount` on a row with no amount (an `Unknown food` with no food chosen) does nothing. A change that names a row or a food key that does not exist does nothing.
- `corrected` is true for any removed estimate row, whoever set it last: only the user removes. Amounts are compared in whole grams, as the row caption compares them, so a stepper that returns to the estimate clears the marker despite rounding in the arithmetic.
- The model tag and `corrected` compare amounts at `All`; the caption's `estimatedGrams` compares the amount shown, so under `½` every row shows its estimate.
- `MealState.whole` is the one rounding to whole grams and `MealState.sum` the one sum of unrounded figures. Both are public: `MealText.whole` calls the first, and the food lookup uses both.
- `MealState.Caption` holds values, not text; the app formats them.
- A whole answer with 0 g gives 0 carbohydrate per gram, not a division by zero.
- `Signals.of` reads the calibration signal from the estimate's recorded method rows, and the unknown-region signal from the current rows. A row named through `Not in the database` still has no food, so the signal stays.
- `MealEditor.apply` folds again from the estimate after each correction.

## Estimator

- `ModelOutputs` holds the scores, the `FoundFoods` and each food's other foods, and the volume step's output. `foods` runs in `runModels`, because `volume.prepare` needs the masks; `estimate` reads the recorded `FoundFoods` and does not run the food finder again.
- With `noFood`, `volume.prepare` does not run and `ModelOutputs.volume` is empty.
- The segmenter is asked of the provider before `segment.top` starts, so that stage times the photo alone (14.3).
- Each run of the segmenter in `segment.top` and `segment.oblique` is raced against the limit of the estimator's `ModelWait` (14.7). Decoding and letterboxing the photo are outside the race. A late segmenter runs on and holds back no shape model; the live view's runs are not raced.
- A throw gives `failed` with a `partial`: the estimate before anything is measured, which a remote answer can complete (12.8). Its masks are background everywhere, at `Letterbox.content` of each photo for the segmenter's input side, so a failed segmenter's are the size its own would be. `models` is the segmenter where a later step threw, and empty where the segmenter did. There is no `partial` where a photo cannot be read, or where the provider has no segmenter to take the side from.
- A capture closed while the segmenter runs ends at once with `CancellationError`.
- `Estimator(models:foodDatabase:order:wait:)` gives its `ModelWait` to the `StandardVolume` it makes. A caller that gives a `volume` gives the same `ModelWait` to both.
- A stage that throws still logs its `stage.end` and keeps its duration. After a refusal the later stages do not run and have no duration.
- `run` logs `estimate.model id=… code=<role> source=<source>` for each model the attempt ran, then `estimate.refused` or `estimate.failed` (with `code=none` where the error has no kind). `runModels` and `estimate` called on their own do neither. Nothing is logged for the models when `runModels` threw.
- `AttemptContext.foodDatabase` is `FoodDatabase.encoded()` of the database the estimator was given, not the bundled file's own bytes.
- `AttemptObservers` is what tells the observers; nothing in `Estimator` calls it. The capture flow does: with the input before anything runs, from `onStage` as each stage starts, and at the end.
- `Estimator.context` is what the next attempt is made with, for a caller that needs it before `run`.
- The totals as estimated are `MealState(estimate:).totals`, set after the rows are made.

## Tests

- `FixedVolumes`, `RuleSegmenter` and `RuleModels` are in `EstimatorTests.swift`. `RuleSegmenter` gives scores by a rule over the pixels.
- `TestMeal` (`Support/TestMeal.swift`) builds an `Estimate` by hand for the meal state and signals tests.
- The stub provider's estimate runs the stub segmenter at 641, on a 480 × 360 PNG.
- `SeededRandom` (in `SceneRenderer.swift`) conforms to `RandomNumberGenerator` through an extension in `MealStateTests.swift`.

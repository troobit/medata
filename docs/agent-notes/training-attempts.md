# Training: recording an attempt

An *attempt* is one capture and what the estimator made of it, recorded as a meal or not. While developer mode is on, `AttemptRecorder` keeps each one: a row in the estimation log and, where the storage allows, a capture bundle, the file with its photos, depth and model outputs. It runs after the result is on screen, so that nothing it does can delay or spoil an estimate. Sources: `Packages/MedataKit/Sources/Training/Attempt/AttemptRecorder.swift` and `Medata/App/BackgroundWork.swift`; tests: `AttemptRecorderTests`, `BundleStoreTests` (the launch) and `MedataUITests/EstimationLogTests` (the wiring). The rules are [training 11](../../specs/training/requirements.md#11-capture-bundles) and [12](../../specs/training/requirements.md#12-estimation-log), and the design's [`Training` module](../../specs/training/design.md#training-module-on-the-phone).

## The recorder

- `AttemptRecorder` is the one `AttemptObserver` of the capture flow, set in `AppData.init` on `CaptureServices.observers` before `CaptureModel` is made. With no database there is no observer.
- `CaptureModel.finished` calls it once the review or the refusal is the flow's state, after any remote answer. An estimate cancelled on the way, and a refusal the flow decides itself, never reach it.
- `record` starts a detached task and gives it back, so a test can wait for it. Developer mode, `captureBundles` and the free storage are read in that task.
- The log row is written first, because `BundleStore.write` keeps nothing for an attempt that has no row. The row starts as `off`, `skipped` or `pending`, and the store sets `written` in the write that places the file.
- The row's `shapeModels` is `AttemptRecord.shapeModels`, which has how each shape model ended after an estimate, a refusal and an error, with the bundles on or off. An error in the volume step leaves no `modelOutputs`, so `StandardVolume.prepare` throws its error in a `VolumeFailure` with the output until then, its runs included, and `Estimator.run` takes both out of it. A cancelled capture throws `CancellationError` as it is. The field is absent where no shape model was due.
- `mealRecorded` does nothing: `MealExtras` ties the row to the meal inside `recordMeal`, and `EstimationLogStore.insert` looks for the event where the recorder comes second.
- The two database writes are in functions that are not `async`. In an `async` one GRDB's asynchronous overload is chosen, which throws in a cancelled task, and then the row of a write cut short would stay `pending`.
- `captureBundles` is read with `object(forKey:) == nil || bool(forKey:)`, so it is on where nothing is stored and a launch argument (`-captureBundles NO`) works.

## Free storage and the background

- `freeBytes` reads `volumeAvailableCapacityForImportantUsage` after dropping the URL's cached values. Where the system gives no figure the write is tried.
- `BackgroundWork.run` holds a UIKit background task while the recorder's work runs. On expiry it cancels that work, `CaptureBundle.write` stops before its next entry, and the row becomes `failed`. `Training` has no UIKit, so the closure is given to the recorder.
- A row still `pending` at launch becomes `failed` in `BundleStore.cleanUp`, before a capture can add one.

## Log lines

`log_entry.failed` and `bundle.failed`, both in the category `training`, with the attempt's id and the error's domain and code. A cancelled write gives `code=Swift.CancellationError.1`. `bundle.started` and `bundle.written` are in [training-logging.md](training-logging.md).

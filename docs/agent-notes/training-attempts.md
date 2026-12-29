# Training: recording an attempt

An *attempt* is one capture and what the estimator made of it, recorded as a meal or not. While developer mode is on, `AttemptRecorder` keeps each one: a row in the estimation log and, where the storage allows, a capture bundle, the file with its photos, depth and model outputs. Both are written after the result is on screen. Before the estimate it stores the photos and depth alone, the *kept input*, so that a capture is not lost where iOS ends the app for the memory a model takes. Sources: `AttemptRecorder.swift` and `KeptInputs.swift` in `Packages/MedataKit/Sources/Training/Attempt/`, and `Medata/App/BackgroundWork.swift`; tests: `AttemptRecorderTests`, `KeptInputsTests`, `BundleStoreTests` (the launch) and `MedataUITests/EstimationLogTests` (the wiring). The rules are [training 11](../../specs/training/requirements.md#11-capture-bundles) and [12](../../specs/training/requirements.md#12-estimation-log), and the design's [`Training` module](../../specs/training/design.md#training-module-on-the-phone).

## The recorder

- `AttemptRecorder` is the one `AttemptObserver` of the capture flow, set in `AppData.init` on `CaptureServices.observers` before `CaptureModel` is made. With no database there is no observer.
- `CaptureModel.finished` calls `attemptFinished` once the review or the refusal is the flow's state, after any remote answer. An estimate cancelled on the way ends in `attemptCancelled` instead, and a refusal the flow decides itself reaches neither.
- `record` starts a detached task and gives it back, so a test can wait for it. Developer mode, `captureBundles` and the free storage are read in that task.
- The log row is written first, because `BundleStore.write` keeps nothing for an attempt that has no row. The row starts as `off`, `skipped` or `pending`, and the store sets `written` in the write that places the file.
- The row's `shapeModels` is `AttemptRecord.shapeModels`, which has how each shape model ended after an estimate, a refusal and an error, with the bundles on or off. An error in the volume step leaves no `modelOutputs`, so `StandardVolume.prepare` throws its error in a `VolumeFailure` with the output until then, its runs included, and `Estimator.run` takes both out of it. A cancelled capture throws `CancellationError` as it is. The field is absent where no shape model was due.
- The entry's `leastMemoryBytes` is `AttemptRecord.leastMemory`, which `CaptureModel.run` sets from `LeastMemory`. The estimator does not set it, so a replay and an interrupted attempt have none, and neither has a capture on the simulator.
- After the bundle of an attempt it is told of is written, the recorder publishes the outbox ([training-outbox.md](training-outbox.md)).
- `mealRecorded` does nothing: `MealExtras` ties the row to the meal inside `recordMeal`, and `EstimationLogStore.insert` looks for the event where the recorder comes second.
- The two database writes are in functions that are not `async`. In an `async` one GRDB's asynchronous overload is chosen, which throws in a cancelled task, and then the row of a write cut short would stay `pending`.
- `captureBundles` is read with `object(forKey:) == nil || bool(forKey:)`, so it is on where nothing is stored and a launch argument (`-captureBundles NO`) works.

## The kept input

- `attemptStarted` writes `developer/inputs/<attempt>.medatabundle` before the capture flow asks a model host or a model, and the estimate waits for it. `started` keeps the name of what started last in `<attempt>.stage` beside it; it only looks for a file where no input is kept.
- The mark becomes `ended` once the log row is in. A kept input with that mark and no row is one whose row was deleted, so nothing is made of it.
- Every path that settles the bundle removes the input: written, `off`, `skipped`, cancelled, developer mode off. A bundle write that throws leaves it.
- `AppData.init` lists `inputs/` after `BundleStore.cleanUp` and before `CaptureModel` is made, so `recover` never sees an input of this launch. It runs in the launch's own task, between `Inbox.process` and `Outbox.publish`.
- With no log row the attempt was interrupted, and it is recorded as any other, with the error `interrupted.<stage>`. With a `failed` row only the bundle is written, and the row keeps its result. The bundle has no model output in either case: `medata replay` needs `--segmenter` or `--bundled` for it.
- `take` moves the input to `tmp/` before it is read, so a recovery that ends the app is not begun again. One cut short by the background's time is lost too.
- Where the log row cannot be written the input stays with its last stage, and the next launch records the attempt as interrupted.
- `attempts()` lists by either file, so a mark left without its input is cleared at a launch.
- `EstimationLogTests.testAnEstimateTheAppsEndCutShortHasItsBundleAndItsEntryAtTheNextLaunch` ends the app during an estimate and opens it again; `ReplayTests.theBundleOfAnInterruptedAttemptReplaysWithASegmenterAlone` takes such a bundle through the Mac's replay.

## Free storage and the background

- `freeBytes` reads `volumeAvailableCapacityForImportantUsage` after dropping the URL's cached values. Where the system gives no figure the write is tried.
- `BackgroundWork.run` holds a UIKit background task while the recorder's work runs. On expiry it cancels that work, `CaptureBundle.write` stops before its next entry, and the row becomes `failed`. `Training` has no UIKit, so the closure is given to the recorder.
- A row still `pending` at launch becomes `failed` in `BundleStore.cleanUp`, before a capture can add one.

## Log lines

`log_entry.failed`, `bundle.failed` and `input.failed`, all in the category `training`, with the attempt's id and the error's domain and code. A cancelled write gives `code=Swift.CancellationError.1`. `bundle.started`, `bundle.written` and the kept input's lines are in [training-logging.md](training-logging.md).

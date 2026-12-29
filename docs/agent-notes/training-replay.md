# Training: `medata replay` and `medata parity`

`medata replay` runs the phone's estimator again on a pulled capture, from what the models gave on the phone or with another model or food database in their place. `medata parity` runs the models in this checkout on the captures the phone made with the same versions, and reports how far the two outputs differ. `benchmark`, `compare`, `remote-score`, `scale-threshold` and `order build` are built on `replay`. Sources: `Tools/medata/Sources/MedataTools/Replay/`; tests: `ReplayTests` and `ParityTests`. The rules are [training 8](../../specs/training/requirements.md#8-replay-and-the-benchmark-on-the-mac).

## Replay

- `Replay.run(_ bundle:)` gives an `AttemptRecord` from `Estimator.run`, whatever it is given; `Replay.report` makes the command's tables from it. A command that needs replays calls `run`; one that lets the user name models or a food database takes `ReplayOptions`.
- `Replay.runs` decides whether a model given is run, from its identity and the recorded one. `replay` runs one that differs and `parity` one that is the same. With `usesRecorded` false every model given runs and nothing the phone recorded is used, which is how `compare` makes its two sides.
- The estimator asks for its models as on the phone. `ReplayModels` gives it either the model given or one that gives back the recorded output, so the food finder and all the arithmetic run again. The photos are decoded and letterboxed too, and the result is not used.
- `ReplayVolume` gives the volume step its recorded output untouched where the masks are the recorded ones and no shape model is run. Otherwise `StandardVolume.prepare` runs, and places the points from two photos again from the photos as the Mac decodes them.
- `StandardVolume`'s record of the reconstruction (`RecordedReconstruction`, with the threshold) and the names of its outputs are internal to `Estimation`. `Replay.swift` has a private `Output` of the same two members and the names `reconstruction` and `completion`; `aModelGivenRunsAndTheOthersKeepWhatWasRecorded` fails when they part.
- The table `carbohydrate` is `Difference`, as in `parity`: absolute differences over the captures with both totals. It is there with something given too, where a difference is what was asked for.
- `Estimator` has no build stamp on the Mac, so an entry's `buildStamp` is empty. Its `bundle` is `written` and it has no `remote`.
- `CaptureBundle` throws one error for a newer format and for a damaged file, so the reason names both.
- A bundle whose food list is not the tool's is replayable with a segmenter and a food database for the tool's list.
- The limit for each model run is 30 s (`ModelWait.standard`), as on the phone; `ReplayOptions` sets another with `--wait`. The phone goes on without a shape model that passes it or throws; `MacVolume`, the volume step of `Replay` and of `DatasetSamples`, throws instead. The attempt is an error named like `reconstruction.timeout`, with no `modelOutputs`: `replay` says `no estimate` with that reason, `dataset-samples` counts the dish as `no estimate`, and `parity` counts each of the capture's models as `no output on the Mac to compare`, the segmenter included.
- Only runs made on the Mac count. A recorded output given back untouched may say that a model gave no answer on the phone, and replays to the phone's total. Where the masks differ, the volume step runs over what the phone's models gave, and a model that gave nothing there is none.
- `ModelWait` keeps only that a shape model failed, so `PrintingReconstruction` and `PrintingCompletion` print its error to standard error first. A segmenter's is not printed.
- On macOS 27.3 Depth Pro fails with a GPU timeout on every unit, and answers in 6.6 s on the CPU, the app's units for it.
- `Replay.run` makes a new estimator each time, so a late model does not hold back the next capture's. `DatasetSamples` keeps one estimator, so there every shape model is `busy`, and every dish `no estimate`, until the late one returns.

## Model files

- `GivenModels(segmenter:…compiledIn:units:)` compiles each file with `MLModel.compileModel(at:)`, loads it whole once, and wraps it with `BundledModels`, so the app's load checks hold. The load finds a file with unreadable weights before a capture is run: the checks read none.
- A model is kept for the whole command, with its weights.
- `ReplayOptions` gives every bundled model not named with `--bundled`. One of the version the capture's bundle names is still not run, as `Replay.runs` has it.
- The compute units are the app's unless `--units` names others. `compute_units` in `parity` is what Core ML was allowed to use, not what it chose for each layer. Tests give `.cpuOnly`.

## Parity

- The build's files are those in `Medata/Resources/` of the checkout the tool is built from. A build with none of them reports only counts.
- The reconstruction's reliability is not compared; `ownScaleReliability` of a replay has it.
- A pixel for which either depth image has no distance is left out, so `values` can be less than the image's size.

## Figures

- With the photo and scores of the phone's size (4032 × 3024, 104 × 481 × 641), made-up content and no shape model, two captures replay in 1.4 s and `parity` without the model's own time takes 0.5 s for one photo and 0.9 s for two, in a debug build on an M5 Pro.

## Tests

- `Support/TestCapture.swift` makes a capture of 160 × 120 with a HEIC photo and the depth of a dome, and runs the phone's `Estimator` over it with `TestModels`, whose identity and output a test sets. `TestCorpus.add` puts its bundle in a corpus.
- `TestModelFile.segmenter` writes a Core ML segmenter of one layer: white rice where the photo is bright.

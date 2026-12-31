# Estimation: capture input, food list and database, model protocols, detected foods, Core ML wrappers

The first half of an estimate, up to the list of foods: the captured photo and its geometry, the food list and food database, the segmenter that gives every pixel a food, and the step that turns those pixels into separate foods. The Core ML wrappers here load all three models, the two shape models included. The rules are [estimation 3](../../specs/estimation/requirements.md#3-detected-foods), [5](../../specs/estimation/requirements.md#5-mass-and-carbohydrate) and [15](../../specs/estimation/requirements.md#15-model-sources), and the design's [Geometry at the ARKit boundary](../../specs/estimation/design.md#geometry-at-the-arkit-boundary), [Segmenter](../../specs/estimation/design.md#segmenter), [Detected foods](../../specs/estimation/design.md#detected-foods) and [Mass, carbohydrate and the food database](../../specs/estimation/design.md#mass-carbohydrate-and-the-food-database).

Package sources: `Capture/`, `Foods/`, `Segmentation/` and `Pipeline/` in `Packages/MedataKit/Sources/Estimation/`; tests in `Tests/EstimationTests/`, all on macOS with `swift test --package-path Packages/MedataKit --filter EstimationTests`.

Numbers such as 14.4 are criteria of the [estimation requirements](../../specs/estimation/requirements.md), and `Q` numbers rows of the [decision log](../../specs/estimation/decision_log.md).

## Module

- `Estimation` depends on `Platform`, `Records` and GRDB; Core ML, Core Graphics and ImageIO are system frameworks and need no entry in `Package.swift`. `MedataKit` depends on it, so the app imports `Estimation` without a package dependency of its own.
- `EstimationTests` copies `Tests/EstimationTests/Fixtures/` as a resource; a fixture is read with `Bundle.module.url(forResource:withExtension:subdirectory: "Fixtures")`.

## Geometry (`Capture/Geometry.swift`, `CapturedFrame.swift`)

- `Vector3` is `SIMD3<Double>` from the standard library: `Codable` (a three-number array), `Sendable`, no `simd` import. `dot`, `cross`, `length` and `normalised` are internal extensions.
- `RigidTransform` stores where the unit axes go (`xAxis`, `yAxis`, `zAxis`) and a translation. A camera's viewing direction in the world is its pose's `zAxis`.
- `RigidTransform.between(first, second)` is `second.inverse() * first`: it takes a point in the first camera's frame to the second's.
- `CameraPose.init(arkitWorldFromCamera:)` is internal and keeps the matrix's unit. Its one caller is `CapturedFrame`'s ARKit initialiser, which multiplies the translation and the depth by 1,000. Nothing else can make a pose in metres.
- The ARKit initialiser takes plain arrays: intrinsics as three columns of three (`fx = [0][0]`, `fy = [1][1]`, `cx = [2][0]`, `cy = [2][1]`), the camera transform as four columns of four, depth as `SensorDepth` (metres and confidence bytes at the map's size). The depth map's lens parameters are the photo's scaled to the map's size, because ARKit's depth shows the same view.
- `DepthMap`, `DepthImage`, `ClassScores` and `FoodMask` hold their arrays as `Data`. A `[Float]` holding `NaN` cannot be encoded as JSON, and `Data` compares by bytes, so two maps with `NaN` in the same places are equal.
- `DepthMap.init(…sensorMetres:…)` turns anything that is not a positive, finite distance into `NaN`.
- `Orientation` says how the sensor image is turned to show it upright: `.right` is a quarter clockwise, a phone held upright.
- `CaptureSettings.estimateOrder` is `[MethodName]?`; `MethodName` is in `Volume/MethodName.swift`.
- `CardCorners` is four `PixelPoint`s in order round the outline; nothing checks the count.

## Food list and database

- `FoodList.version` is `2026-12-24.1`. A segmenter's `medata.foodListVersion` and a database's `food_list_version` must equal it.
- Food-list keys are snake case (`white_rice`, `boiled_potato`, `fruit_juice`); a key is the food's `id` in the database. `FoodList.channelNames` adds `background`, `unknown_food` and `unsupported_liquid`. Milk is index 96; the liquids start at 93 with water.
- `FoodDatabase` and its parts spell their snake-case keys in `CodingKeys`. A key strategy on the coder is not used: `convertToSnakeCase` rewrites dictionary keys too, and `Food.calibration` is keyed by method name.
- `FoodDatabase.load` decodes and checks the version, and that the first foods are the food list's keys and kinds in order. `FoodDatabase.decode` does not check.
- The 101 foods of the list come first in the file, then the further foods from CoFID by name. `food(at:)` is for a class of the segmenter and stops at the list's end, because 101 to 103 are `background`, `unknown_food` and `unsupported_liquid`. Anything that lists what the segmenter or a remote model may answer uses `FoodList` or the first `FoodList.foods.count` foods: `RemoteRequest.instructions` sends the list alone, and `RemoteAnswer` refuses a `closest` outside it.
- A further food's id is its record, `cofid_11_973` for `Bread, naan, retail`. Corrections hold the id and are folded with the bundled database each time a meal is read, so taking a record out of `groups.csv` undoes the changes of food that chose it.
- A further food has no calibration, five have a serving (two muffins, bagels, cola, lemonade), and `fibre` is absent for the 959 whose record gives none.
- `FoodIndex` sorts and folds the names once, in `MealServices`; both sheets search it with `foods(_:matching:)`, which follows typing and finds parts of words. `foods(named:)` is the food lookup's: whole words, compared by `FoodIndex.words`, which folds, drops words such as `of` and brings plurals to their singulars. Its words are for comparing and not for showing: `pie` is `py`. A name that is exactly the words is returned alone. One pair of names in the database has the same words, two orders of a pea and potato curry. The build sorts the file's further foods with it too, so the order needs no locale.
- The file is 1,580,021 bytes with 2,289 foods. In a release build on the Mac, beside a training run, `load` takes 16 ms, which `AppData.init` spends once; `FoodIndex` 7 ms to make, at most 2.5 ms for a search as typed and 0.3 ms for one by whole words; and `food(_ id:)`, which looks at each food in turn, at most 0.04 ms, so it has no table of ids. A phone has not been measured.
- `Tests/EstimationTests/Fixtures/FoodDatabase.json` and `Medata/Resources/FoodDatabase.json` are the same file, written by `medata food-db build` from `Tools/food_db/sources` ([the tool](training-medata-tool.md#food-db-build)). `Tools/bundle.py food-database <file>` puts it in the app and records its edition in `Config/bundled.json`; the fixture is copied by hand after it. No calibration is built in and every food's `calibration` is empty.
- Tests that work a figure out from the database (`MealStateTests`, `SignalsTests`, `EstimatorTests`) state it as a number, for white rice, pasta, apple, chicken and boiled potato; a changed record changes them.
- `Food.serving` is what the review steps by, and `Food.usual` the grams eaten at once, which only the food lookup reads; for rice they are 50 g and 173 g. Each names its table and record. 58 of the list's 101 foods have a serving, and 45 foods in all a usual serving.
- `Food.alcohol` is in 70 foods, dishes cooked with wine among them, and `Sourced.trace` on the carbohydrate of three: `Lager, standard`, `Lager, premium` and `Spirits, 40% volume`. The food lookup alone reads both; an estimate reads the marked 0 as it reads any other.
- The liquids but `milk`, and 36 solids for which the sources give no household unit, have no serving, so they step in grams.
- `Medata/Resources/` is a synchronised group, so the file is in the app's bundle with no project change.

## Photos, letterbox, model protocols, stubs

- `PhotoDecoder.decode` draws the image at its own size into an sRGB 8-bit context with interpolation off and returns RGB bytes. A PNG decodes to the exact bytes it was made from. No orientation is applied.
- `Letterbox.make` resamples by hand (pixel centres aligned, edges repeated), not with Core Graphics, so the same photo gives the same tensor on the phone and the Mac. `Sample` holds the two neighbours and the weight along one axis; the completion stub uses it too.
- `LetterboxedImage.values` are `Float`, planar (red, green, blue), `side × side` each. `content` is the photo's part of the square; `Letterbox.content(of:side:)` gives it alone.
- `ClassScores` holds `Float16` bits class by class, at `content`'s size, with the photo's size beside it. `Float16` does not exist on Intel Macs; the package builds on Apple silicon.
- `ModelProvider` has three throwing calls, `segmenter()`, `depthCompletion()` and `reconstruction()`; a throw is a failed load check, and `depthCompletion()` or `reconstruction()` returning nil is a build without that model, which is no failure (Q63). Each call gives a model that passed its load checks; its weights may load at its first prediction, and are let go with it before the next is asked for (14.4).
- `StubModels(hasReconstruction:hasDepthCompletion:)` is the stub provider. All three stubs have the identity `stub` / `stub`.
- `StubDisc` is the disc the segmenter and reconstruction stubs share: centred, radius 20 % of the width, tested at pixel centres. The dome is half an ellipsoid, 30 mm at the centre.
- The reconstruction and completion stubs take their size from `lens.size` and never decode the photo.
- The completion stub skips a neighbour with no weight, so a pixel with no distance empties only the output pixels that read it.
- `Medata/App/AppModels.swift` gives `StubModels()` under `MODEL_STUB` and nil otherwise.

## Detected foods

- `FoodFinder.find` runs steps 1 and 2 for each photo (`Photo`), then step 3 across the two, then numbers the foods from the top-down mask.
- Foods that touch stay separate foods (Q66). Only a food under 5 % of the food area is merged.
- Step 3 asks how many foods each photo has, not how many areas: two potatoes apart are one food. `Unknown food` counts as one.
- Step 2's shares and its list of small foods are fixed before any merge. Areas are 8-connected, borders are counted on 4-connected edges, and only neighbours that are food area count: background and unsupported liquid are no border.
- Unsupported liquid is not food area. It stays in the mask as class `FoodList.unsupportedLiquid`, has no share and no row, and sets `unsupportedLiquidSeen` from the top-down mask.
- `mergedAwayTop` and `mergedAwayOblique` are the food classes a photo had after step 1 and no longer has, sorted.
- `OtherFoods.rank` throws when the mask and scores differ in size; `OtherFoods.ranked` catches, logs `others.failed` at error level under `Capture` and gives none. `Unknown food`, and a food with no sampled pixel, have none.
- Sampled pixels are those with x and y both multiples of four, counted from the photo's corner, not from the food's.
- `Outlines.areas` gives paths and badge points in photo pixels (mask coordinates × `FoodMask.scale`). A path is the outer edge only, as the corners where it turns, clockwise as drawn; holes are not traced. Pixels touching at a corner are one area, and its path passes through that corner twice.
- The badge is the centre of the area's pixel farthest from any pixel outside it, the image's edge counting as outside; the first in row-major order among equals. `DistanceField.squaredToOutside` is the exact transform (Felzenszwalb and Huttenlocher), run on the area's bounding box.
- `ConnectedAreas.find` is the one flood fill: 8-connected, areas in row-major order of their first pixel.
- `RefusalReason` is in `Pipeline/RefusalReason.swift`.

## Core ML wrappers and the bundled provider

- `Pipeline/CoreMLModel.swift` is the seam: `CoreMLModel` is what a model declares (`DeclaredModel`: creator-defined metadata, and each input and output as `.image(size)`, `.array(shape:type:)`, `.double` or `.other`) and one prediction over `MLFeatureProvider`. `FileModel` is Core ML's; tests give `FakeModel`s.
- `FileModel` reads `declared` when it is made, from `MLModelAsset(url:)` and `modelDescription(completionHandler:)`, waiting on a semaphore: Core ML calls back on a queue of its own, so this returns on the main thread. It reads no weights. The weights load with `MLModel.load(contentsOf:configuration:)` at the first `prediction` and stay for as long as the `FileModel` does.
- With a 22 MB segmenter of 104 classes on an M5 Pro's CPU, making and checking it takes 4 ms, the first prediction with its load 0.18 s and a later one 0.08 s. The phone's first load, which readies the model for the neural engine, has not been timed.
- The load is one unstructured `Task` kept in a `Mutex`: predictions that arrive while it runs wait for it, a cancelled caller does not stop it for the others, and one that failed is dropped so that the next prediction loads again.
- `MLModel` and `MLModelConfiguration` are not `Sendable`, so both are held `nonisolated(unsafe)`; Core ML documents a loaded model as safe to predict with from several threads.
- A file whose weights are missing or damaged passes the load checks and throws at each prediction. On the live view that is `LiveReading.segmenterFailed`, which the page shows as the `error` pair `segmenter`; each live run tries the load again, and the pair goes when one succeeds (Q67).
- The metadata is `description.metadata[.creatorDefinedKey] as? [String: String]`. `CoreMLModelTests.aModelCoreMLLoadsIsReadForItsMetadataAndFormsAndRuns` proves it on a real model: `TinyModel` writes a one-layer `.mlmodel` as protocol-buffer bytes in the test (specification version 4, exact array mapping so a four-dimension array stays four), compiles it with `MLModel.compileModel(at:)` and loads it through `BundledModels.loadFile`.
- `ModelRefusal(role:reason:)` is the load-check throw. Reasons: `missing` (no file for the segmenter, the one model a build must carry), `noVersion`, `classCount`, `foodList`, `noThreshold`, and `input`/`output` for a declared form the wrapper cannot use. The design lists the last two with each model's load checks.
- `CoreMLSegmenter`: one input, a square array of three channels whose side is the last dimension; one output whose channel dimension (third from last) is the class count. The input array is made in the declared type (16-bit float for the contract) from `Letterbox`'s values. The output is read through its strides by `MLMultiArray.planes(cropTo:as:)`, cropped to the letterbox's `content`, and kept as `Float16`.
- `MLMultiArray.planes(cropTo:as:)` gives the last three dimensions (an array of two is one channel), leading dimensions at index 0, as packed `Data` of the asked type. It lays one `MLMultiArray` over the crop with the source's strides and one over the packed bytes, and Core ML's `transfer(to:)` copies and converts. `MLMultiArray.filled` writes through the strides in a loop: a `transfer` from an `MLShapedArray` of `Float` takes 70 ms for the segmenter's input, the loop 2 ms.
- On the iOS 27.3 simulator with `.all`, the bundled segmenter gives 0 for every score, with no error. Every pixel then has the first food, no background is left and the capture is refused `noSurface`. On the CPU it gives the Mac's scores, so `MLComputeUnits.working` is `.cpuOnly` there and `.all` on a phone.
- Core ML pads each 641-wide row of the segmenter's output to 672 values, on the CPU and on the neural engine, and gives no pixel buffer.
- **Size and time of the class scores** at 104 classes (4:3 photo, release build, M5 Pro, inference left out). Sizes and times grow with the number of classes; `Letterbox` and the decode do not.

  | | |
  | --- | --- |
  | Core ML's output array | 90 MB |
  | Kept in `ClassScores` | 64 MB, or about 35 MB under LZFSE |
  | `CoreMLSegmenter.scores(for:)` | 10 to 16 ms |
  | `FoodFinder.find` | 17 ms |
  | `OtherFoods.rank`, five foods | 4 ms |
  | `StandardConfidence.factors` | 34 ms |
  | `LiveFood` | 8 ms |
  | A live run, decode to `LiveFood` | 21 ms |
  | Peak beyond the output array, 1 photo | 67 MB |
  | The same, both photos of a 2-view estimate | 136 MB |

- Read the scores with `ClassScores.withScores`. `scores` copies them all.
- `Estimation` is compiled with `-O` in a Debug build too (`Packages/MedataKit/Package.swift`), so `make dev` can be used with real models. Without it the loops over the scores are 100 times slower: `FoodFinder.find` takes 3.6 s in place of 0.03 s at 104 classes, and a live run 2 s, longer than the 750 ms a sighting of food lasts. Xcode passes `-Onone` as well and the later `-O` counts. Stepping through `Estimation` in the debugger skips lines; take the setting out for that.
- For the highest class, Accelerate has nothing better than the loop: `vDSP_maxvi` pixel by pixel takes twice as long, and `BNNSDirectApplyReduction` with ArgMax 20 times as long and does not document how it breaks a tie.
- The shape models' `image` input must be a Core ML image of a fixed size; the wrappers make a 32-bit BGRA `CVPixelBuffer`, the photo resampled with `Letterbox`'s `Sample` at the top-left and black elsewhere. `ShapeModel.depth` crops the output to the photo's part at the output's size, multiplies by 1,000 and scales the photo's lens to that part.
- `focal` is the lens `fx` × the photo's scale into the input, given as a one-element array in the declared type or as a double, only where the model declares the input. The reconstruction wrapper reads `reliability` (array of one or double) and holds it to 0 to 1; the formula `1 − |f_model − f_phone| ÷ f_phone` is inside the exported package ([training-shape-export.md](training-shape-export.md)), and the test's fake does what the package does.
- The completion `prompt` is the depth map in metres at its own size, in the declared array's rank with leading 1s; a `NaN` distance is 0.
- `BundledModels` makes and checks the segmenter in its `init` (the result is kept, a throw included) and each shape model at each call, so a shape model's weights are let go with the wrapper. Each wrapper's `configuration` is the one place its compute units are set (every unit for the segmenter, the CPU alone for the reconstruction, estimation Q71, and for depth completion, training Q82); the provider passes it to the loader, which `theSegmenterIsLoadedOnce…` checks.
- `BundledModels(bundle:foodDatabaseFoodList:)` looks for `Segmenter.mlmodelc`, `Reconstruction.mlmodelc` and `DepthCompletion.mlmodelc`, the names Xcode compiles the `.mlpackage`s to. The build has all three. A build with no segmenter shows the `error` pair `segmenter`.
- Each model protocol has `licence: LicenceRecord?`, nil by default (stubs, host models); the wrappers decode `medata.licenceRecord`.

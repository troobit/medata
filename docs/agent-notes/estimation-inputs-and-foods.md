# Estimation: capture input, the food database, the models and detected foods

How `specs/estimation/tasks.md` tasks 1–4 (phase `Capture input, foods and stub models`) are built, and what is not obvious from the code. Package sources: `Packages/MedataKit/Sources/Estimation/`; tests in `Tests/EstimationTests/`.

## Module

- `Estimation` depends on `Platform`, `Records` and GRDB; `MedataKit` depends on it, so the app can `import Estimation` without linking another product. Core Graphics, ImageIO and simd are imported, not declared.
- `EstimationTests` reads its fixtures from the source folder through `#filePath` (`exclude: ["Fixtures"]` in the manifest), as `DosingTests` reads its golden files.
- `Float16` is used for the segmenter's input and scores. It exists on Apple silicon Macs and not on Intel ones, so `swift test` runs on Apple silicon only.

## Geometry and capture input

- `CameraPose.init(arkitWorldFromCamera:)` flips ARKit's +y and +z and nothing else: the translation keeps the units it was given. The ARKit form of `CapturedFrame.init` multiplies the translation and the depth by 1,000, so metres become millimetres in that one place.
- That initialiser takes `ARCamera.intrinsics` as a `simd_float3x3` (fx `[0][0]`, fy `[1][1]`, cx `[2][0]`, cy `[2][1]`), the transform as `simd_float4x4`, and depth as `ARKitDepth` (size, metres, confidence). The depth map's lens parameters are the image's scaled to the depth map's size.
- A depth value that is not above zero or not finite becomes NaN.
- `RigidTransform` holds a `simd_double3x3`, which is not `Codable`; its `Codable` writes the rotation as three columns. `SIMD3<Double>` is `Codable` as it is.
- `RigidTransform.between(from, to)` gives `to.inverse() * from`: a point in the `from` camera's frame taken to the `to` camera's.
- `Tilt.target(for:)` gives 0° or 25°; `Tilt.degrees` measures the camera's +z axis against `−World.up`.
- `CaptureInput` holds `path` and `CaptureSettings.path`, as the design's code does.
- `MethodName` is defined here, in `Volume/`, because `CaptureSettings.userOrder` needs it. It encodes as a bare string: the standard library's `RawRepresentable` coding is used, not a synthesised keyed one.

## Large arrays in `Codable` values

- `@Packed` (in `Packed.swift`) encodes an array of numbers as its bytes, base64 in JSON. JSON has no NaN, which depth maps hold, and a mask or score array is hundreds of thousands of values. `DepthMap`, `DepthImage`, `ClassScores` and `FoodMask` use it. The design writes `millimetres: Data`; the encoded form is the same.
- The bytes are the platform's own, little-endian on every Apple device.
- `DepthMap`'s `==` treats two NaNs as equal, so a round trip compares equal.

## Food list and food database

- `FoodList.keys` are the names of requirement 3.2 in snake case (`white_bread`, `boiled_potato`, `chips`, `white_fish`, `baked_beans`). The `research` branch used other keys for seven of them (`bread_white`, `potato_boiled`, `chips_fries`, …), so training's mappings must map to these. `FoodList.version` is `"1"`.
- `FoodList.isFoodArea` is a list food or `Unknown food`; `kind(of:)` is nil for the three special classes.
- `FoodDatabase` and its parts use explicit `CodingKeys` with snake-case names, and no key strategy. `JSONDecoder`'s `convertFromSnakeCase` also rewrites dictionary keys, which would change a method name with an underscore in `Food.calibration`.
- `licence` is `[LicenceRecord]`, as the estimation design's code gives it and as About takes it. The training design calls it the record; training's build encodes through this type either way.
- `Serving.step` is in units (0.5 of a potato), and `grams` is grams per unit. The design names the fields without units; the `research` servings had steps of 0.5 and 1 unit.
- `FoodDatabase.load` refuses a file whose `food_list_version`, food keys in order, or kinds differ from `FoodList` (`FoodDatabaseError.foodListDiffers`).
- The fixture `Tests/EstimationTests/Fixtures/FoodDatabase.json` takes its values and servings from `research:MedataCore/Sources/Foods/Resources/cofid_db.sqlite` (tables `foods` and `solid_servings`), and each value's source names that file and row. Its edition is `fixture`, it has no calibration lineage, and no food has a calibration factor. `Medata/Resources/FoodDatabase.json` is a copy of it until training's `bundle.py food-database` writes the real file.

## Photos and the segmenter's input

- `PhotoDecoder.decode` draws the image into an 8-bit context of its own colour space where that is RGB (sRGB otherwise), so the values are not converted, and keeps three bytes a pixel. Orientation metadata is not applied.
- `Letterbox.make` resamples in Swift, not with Core Graphics, so the result does not depend on the platform's drawing: bilinear between the four photo pixels nearest each square pixel's centre, clamped at the edges, with no smoothing before shrinking. The content size is the photo's scaled size rounded; `scale` is photo pixels per square pixel, and the scores and masks carry it.
- `LetterboxedImage.values` and `ClassScores.values` are channel- or class-major, then row-major.

## Model protocols and stubs

- `ModelProvider` is a protocol, because the design's `HostModels` (in `RemoteEstimation`) is one. `StubModels(withReconstruction:)` is the stub provider.
- Every stub's identity is `stub`, version `stub-1`.
- Stub segmenter: score 10 for the pixel's class and 0 for the rest; white rice where the pixel centre is within 20 % of the content width of the content's centre, background elsewhere.
- Stub reconstruction: a depth image at the photo's size (from the lens parameters), 350 mm everywhere except a spherical cap 30 mm high over the same disc. Pixel distances become millimetres at 350 mm through `fx`.
- Stub completion: each photo pixel takes the nearest depth-map pixel, NaN included.
- The app's provider is `AppModels.load` (`Medata/App/AppModels.swift`): `StubModels()` under `MODEL_STUB`, otherwise `BundledModels` ([estimation-models.md](estimation-models.md)). `CaptureServices.load` reads it.

## Detected foods

- `FoodFinder.classPerPixel` (step 1) runs class by class over the whole image, keeping a pixel's class only when a later one scores strictly higher, so ties go to the lower index.
- Step 2 is tested with integers, `largest × 10 ≥ area × 9`; step 3's small foods with `count × 20 < area`. A photo with no food area is not one food, so step 4 needs a food area in both photos.
- Areas (step 2's regions, step 3's areas, outlines) are 8-connected (`Areas`); the border in step 3 counts 4-connected pixel edges. Each small food's areas are found once, then given away in row-major order of their first pixels; a later area of the same food can border one just given away.
- `FoundFoods.merged` lists, for step 2, every other food-area class into the one food in index order, and for step 3 each `from → into` pair once. Step 4 is not listed.
- `unsupportedLiquidSeen` is set by unsupported liquid in either photo.
- `OtherFoods.rank` gives nothing for `Unknown food`, or when none of the food's pixels falls on the every-fourth-pixel grid. Its softmax runs over all 36 classes; only list foods of the same kind are averaged. `ranked` logs `others.failed` at error level, with no fields, and gives an empty list.
- `Outlines.areas` traces the outer pixel edges (holes are not traced) in mask pixels. At a corner where two pixels of the area touch diagonally, the trace follows the diagonal, so such a path visits that corner twice. The badge is the pixel with the largest 3-4 chamfer distance to the outside, ties to the one nearest the area's centroid, then the first in row-major order.
- `RefusalReason` is in `Pipeline/`; `noFood` is the only one `FoodFinder` gives.

## Timings

In a Debug build on the Mac, at the bundled segmenter's size (641 × 481 scores), `FoodFinder.find` took 0.9 s, `Outlines.areas` for one disc 1.1 s and `OtherFoods.rank` 0.02 s. A build for the phone with `make dev` is Debug too.

# Estimation: the volume step in 1-view

How `specs/estimation/tasks.md` tasks 5–9 (phase `Volume in 1-view`) are built, and what is not obvious from the code. Sources: `Packages/MedataKit/Sources/Estimation/Volume/` and `Pipeline/Calibrated.swift`; tests in `Tests/EstimationTests/`, on macOS with `swift test --filter EstimationTests`.

## Shared geometry

- `Plane` is in the top-down camera's frame: a unit `normal` on the camera's side (its z is negative) and `offset`, the camera's height above the plane. `height(of:)` is `normal · point + offset`. `scaled(by:)` multiplies the offset only.
- `PlaneFit.fit` is the one plane fit. The least-squares plane is `z = a·x + b·y + c`, least error in z, not in distance to the plane; the residual it reports is distance to the plane. Each trimming round judges every point again, about the median of the heights: a point is kept when its height is within 2.5 × 1.4826 × the median absolute deviation of the median. Measuring the deviation from the plane itself instead leaves one-sided outliers on a fifth of the points in.
- `DepthSampler` reads a depth image at the pixels of another image of the same view (the top-down mask everywhere), pixel centres aligned. `value` is bilinear over those of the four neighbours that hold a distance, with the weights made to sum to 1; a neighbour of no weight is not read. `init(readings:)` counts only the sensor's pixels at confidence 2. `nearestIsValid` is the "nearest depth-map pixel" of 4.11.
- A mask pixel's ray is `lens.scaled(to: mask.size).ray(x + 0.5, y + 0.5)`; a `DepthImage` carries its own lens, so `HeightGrid` needs no other.

## Depth use and the resting surface

- `DepthUse.coverage` is over food-area pixels (list foods and `Unknown food`). A mask with no food area has coverage 0.
- `RestingSurface.find` returns nothing for `noSurface`. `unevenSurface` is its `refusal` property, so the facts are there to record: the source is `depth` and the residual is above 20.
- Ring distances are from pixel centre to the nearest food pixel's centre (`DistanceField` with the food area as the outside), times the food's median depth ÷ the mask lens's `fx`. Inner is 8 to 25 mm inclusive, outer above 25 up to 60.
- In depth, a ring pixel needs its nearest depth-map pixel to be a reading. In the reconstruction it needs a distance.
- Sectors are eighths of a turn from the image's −x direction, about the food area's centroid in mask pixels.
- `plane(through:scale:)` is what each method calls for its own plane at the surface pixels (Decision 7). It gives nothing when the image has fewer than three of them.

## Height grid

- `HeightGrid.build` takes a depth image, a factor, a plane at that factor's scale and a mask. Cells are keyed by class, not by food number: a food's number rises with its class, so "ties to the lower number" is the lower class. `StandardVolume` maps class to number.
- The origin is on a cell corner, not a cell centre.
- A cell a food only partly covers counts whole. A box whose edges do not fall on cell edges reads up to one column of cells wide on each side; a box centred under the lens with even dimensions reads exactly. Measured on rendered scenes: a 60 × 40 × 30 mm box 10 cm off the axis reads 1.9 % high from 350 mm, so the design's fallback (a cell's height from the points nearest the plane's normal) is not built.
- Scaling the image (or the factor), the plane and the cell size by k gives the same cells and k³ the volume, exactly for a power of two.
- `heightSteps` counts each pair once, to the right and below. Where the boundary between two foods runs through a column of cells, the cells along it can alternate between the foods and add pairs.

## Estimate order and calibration

- `EstimateOrder.bundled(_:log:)` takes the file's bytes, or nothing. It logs `order.default` with `code=absent` (info) or `code=undecodable` (error). The app reads it once in `AppModels.estimateOrder`, touched in `MedataApp.init`.
- `EstimateOrder.path(_:userOrder:carried:)` gives the order a capture reads. `carried` is the step's method rows, so a method outside the table is appended to the user's order too.
- `EstimateOrder` and `OrderEntry` have hand-written coding: paths and weights are JSON objects keyed by name, and an entry is `{"method": …}`, `{"blend": …, "weights": …}` or `{"remote": …, "way": …}`. A path name the build does not know is dropped. `PathOrder` decodes without `bounds` or `setByUser`.
- A blend's weights are a dictionary, so "the first method it names" is the first of its methods in the order the step worked them out (the table's order), not the file's.
- `Calibrated.volume(food:number:method:)`: `number` finds the measured volume and `food` the factor, so a change of food asks again with the same number. A blend's mean is divided by the sum of its weights.

## StandardVolume

- Built with a `ModelProvider`, not with models, so each shape model is asked for, run and let go inside its own function before the next is asked for.
- The 30-second limit is checked after the model returns, against the injected `now`; a Core ML prediction cannot be stopped part-way. `model.end` is logged whatever became of the model.
- `ShapeModelError.kind` is `reconstruction.failed`, `reconstruction.timeout`, `depth_completion.failed` or `depth_completion.timeout`. A provider's throw while loading is `failed` too.
- The `reconstruction` blob is JSON of the model's output with its `scaleThreshold`, because `measure` reads nothing but the request and the blobs. The `completion` blob is JSON of a `DepthImage`. A blob that does not decode is treated as absent.
- A method is a `VolumeMethod`: a name and `surface(in:)`, which gives a depth image, a factor, a plane at that factor and whether it may be chosen, or nothing when it is not worked out. `StandardVolume.table` holds `depth`, `fused`, `scaled`, `own`; a test adds a row through `init(methods:)`.
- `depth`'s image is made at the mask's size: the sensor's readings, and at a food pixel with none among its four neighbours the reconstruction × the `scaled` factor.
- The depth map is smaller than the mask, so at a steep edge `depth` blends the food with the surface beside it and reads a few per cent wide (4 % on the 60 × 40 × 30 mm box with a map half the mask's size).
- A depth image offset by a constant from another is not the same shape: 5 mm farther makes a food 315 ÷ 310 larger across at 31 cm. `fused` offset by 5 mm reads 3.6 % above `depth`; from one shared plane it would read 19 % below.
- `ownScale` is the reconstruction's millimetres per top-down photo pixel at its own plane under the food area's centroid. `scaleAtSurface` is the same for the chosen method's plane.
- `noVolume` is decided without factors: a food counts when the chosen method, or every method of the chosen blend, gives it a volume.
- `ModelRole` (`segmenter`, `reconstruction`, `depth_completion`) is in `Pipeline/ModelProvider.swift`.

## Scene renderer (`Tests/EstimationTests/Support/SceneRenderer.swift`)

- The plane is horizontal in the world; solids (box, hemisphere, cone, cylinder) stand on it or `base` mm above it. A solid with no `food` is background, as a plate is.
- `SceneCamera.looking(atX:z:from:tilt:size:focal:)`: the default is 480 × 360 with a focal length of 350, so straight down from 350 mm a millimetre on the plane is a pixel.
- Depth, mask and photo are each cast at their own size, at pixel centres.
- A solid of no height is not seen: its top is at the plane's own distance. A flat food is painted onto the mask by the test.
- `DepthOptions`: `scale`, `offset`, `outlierShare` (40 to 120 mm either way, by the scene's seed), and `removed` / `lowConfidence` as closures over depth-map pixels.
- `Recorder` (same folder) is a list several tasks can add to, for log lines and model events.
- A property and a method of one name (`reconstruction` and `reconstruction()`) do not compile in one type, which a fake `ModelProvider` runs into.

## Tests that fail by themselves

- `DosingExportTests.whatWentWithADeletedReadingIsNotInTheArchive` failed once in a full `swift test` with `unable to open database` on `VACUUM INTO`, and passed on its own twice.

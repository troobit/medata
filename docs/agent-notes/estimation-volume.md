# Estimation: the volume step

How `specs/estimation/tasks.md` tasks 5–9 (phase `Volume in 1-view`) and 22–23 (phase `2-view`) are built, and what is not obvious from the code. Sources: `Packages/MedataKit/Sources/Estimation/Volume/` and `Pipeline/Calibrated.swift`, `Pipeline/EstimateError.swift`; tests in `Tests/EstimationTests/`. The capture input and the models are in [estimation-inputs-and-foods.md](estimation-inputs-and-foods.md).

## Reading depth

- Every depth image is read along the top-down mask's pixel rays (`MaskRays`): `((x + 0.5) × mask.scale − cx) ÷ fx` with the photo's lens. `DepthReader.bilinear` places the ray in an image through that image's own lens (`cx + fx × rx − 0.5`), so images of any size are read at the same places. Pixels with no value are left out and the rest weighted again.
- `DepthReader.readings` counts only confidence 2 and finite as a reading; `DepthUse.coverage` uses the nearest depth pixel, not bilinear.
- `DepthReader` is a closure, so `scaled(by:)` and `orElse(_:)` compose without copying arrays. `depth` is `sensor.orElse(scaledImage)`: a food pixel with no reading among its four neighbours takes the scaled reconstruction, or no point when there is none.
- Bilinear reading across a depth step makes "flying pixels": a mix of a food's top and the table puts the point farther along its diverging ray, outside the food's footprint. A 60 mm box with vertical walls reads about 7 % high from a 320 × 240 image and 0–3 % from the 256 × 192 sensor map, depending on where pixel edges fall against the mask. A dome reads within 0.2 %. Training's evaluation will see this on foods with steep edges.
- A constant offset in a depth image does not add to heights, because each method fits its own plane (Decision 7). It does widen the food: each point moves along its ray, so 5 mm at 350 mm gives about +3 % volume.

## Resting surface (`RestingSurface`, `PlaneFit`)

- The ring distance is an exact Euclidean distance transform (Felzenszwalb) on the mask grid, converted with `px × median food depth × mask.scale ÷ fx`. The rings are half-open: inner `8..<25` mm, outer `25..<60` mm.
- The surface comes from the sensor's readings where depth is usable, otherwise from the reconstruction at its own scale (`source` `depth` or `reconstruction`). With neither, or no median food depth (no distance at any food pixel), the result is `noSurface`.
- `PlaneFit` is PCA least squares (Jacobi eigenvectors), then 3 rounds dropping points beyond 2.5 × 1.4826 × MAD. Trimming stops when the spread is 0 or fewer than 3 points would remain. The residual is the RMS of the kept points' distances.
- The surface's pixels are found once. Each method fits its own plane through its own image at those pixels; the reconstruction's plane is fitted once at its own scale, and `scaled` multiplies it by the factor.

## Height grid (`HeightGrid`)

- The frame's origin is where the ray through the food area's centroid meets the plane; u is camera +x projected onto the plane, v = n × u. Cells are 2 mm.
- Points accumulate in pixel order and cells are summed in sorted order. Dictionary order differs between processes, so anything else breaks byte-equal replay.
- `volumes()` drops only volumes that are not above zero. Rounding noise makes a food over a flat table give about 1e-14 cm³, which is above zero. So `noVolume` arises when a food has no points, or when every cell's mean height is at or below the plane (clamped to exactly 0).
- The off-axis risk in task 7 did not occur: a box 10 cm off the axis is +1.65 % (8 % allowed), so heights are means over all the cell's points.

## Order and calibration

- `EstimateOrder.load(_:log:)` decodes `estimate-order.json` and logs `order.default` with `code=absent` (info) or `code=undecodable` (error). `CaptureServices.load` calls it at launch.
- `PathOrder.chosen(from:)` passes over remote entries; a method entry needs `mayBeChosen`; a blend needs every method it names worked out. Blend weights decode in the order of the parts of the name split on `+`, unnamed ones after by name.
- `Calibrated.factor` is 1 for a liquid, for `Unknown food` and where the food has no factor for the method. A blend is the weighted mean of calibrated volumes, nil if any part is missing.

## `StandardVolume`

- `prepare` runs the reconstruction (when there is a model), then the completion (only when depth is usable), one after the other. Each runs under `Deadline.value` with `modelLimit` (30 s) on the injected clock, between `model.start` and `model.end` log lines. A throw becomes `ShapeModelError(failure: .failed)`, the limit `.timedOut`; cancellation is passed on as it is. A task group would not do: it returns only when its children finish, and a Core ML prediction does not stop when cancelled, so the estimate would wait past the limit.
- Blobs are JSON with sorted keys, named `reconstruction` and `completion`. The reconstruction blob also records the model's `scaleThreshold`, so `measure` replays from the record alone whichever model made it.
- `measure` refuses in this order: `noSurface`, `unevenSurface` (residual above 20 mm with usable depth), `noScale` (or `noCard` on the 2-view path) when no entry may be chosen, then `noVolume`. `ownScaleReliability` and `depthCoverage` are set before any refusal.
- `ownScale` and `scaleAtSurface` are millimetres per top-down photo pixel, `z ÷ fx` where a plane meets the ray through the food centroid: the reconstruction's plane at its own scale, and the chosen method's plane.
- For a chosen blend, `heightSteps` and `scaleAtSurface` come from the first method it names. `foodNotes` and `noVolume` use the foods every named method gives a volume.
- The method table is `MethodRow.table` (`depth`, `fused`, `scaled`, `card`, `stereo`, `own`); a new method is one more `MethodRow`. The internal `init(…rows:…)` lets tests add a row; a row outside the order is recorded and never chosen. Settings › Capture lists the table's methods, so a new row changes `CaptureSettingsTests.defaultOrder`.

## Two photos

- `card` and `stereo` are the reconstruction scaled by a factor (`MethodInputs.reconstruction(at:)`, as `scaled` is): `card` by the median of plane depth ÷ reconstruction distance over the mask pixels whose centre is inside the card's corners, `stereo` by the median over the placed points, worked out from 20 points (`stereoPointsNeeded`). Both are 2-view only; `card` needs `CardPose.solve` to pass.
- `CardPose.solve` checks in order: `cut` (a corner within 8 px of the frame's edge), `shape` (side ratio more than 6 % from 85.60 ÷ 53.98), `tilted` (plane normal more than 10° from up). `CardPose.place` is the same placement without the checks; card blanking uses it. The homography is Heckbert's square-to-quadrilateral; the scale is sqrt(‖m1‖‖m2‖ ÷ card area).
- `StereoPoints.place` runs in `prepare` (2-view with an oblique view) and is recorded as the `stereo` blob, so `measure` replays it. It returns no points when the two session generations differ. Candidates are searched forward from the top-down photo along 256 inverse depths through the homography of a horizontal plane, then searched back from the oblique match; a candidate is kept only where the back search lands within 2 px of it. Without the back search, 9 of 344 points in the box scene were wrong by up to 127 mm (the surface behind the box, hidden in the oblique, or a patch across the box's edge) while the median error was 0.04 mm.
- `StereoPoints` takes several seconds per call in a Debug build (package tests, the simulator). A 2-view capture with the fixed frame and the stub models takes about 6 s from the first tap to the review in `CaptureModelTests` on the simulator.
- The carve (`HeightGrid.carved(by:foods:)`): each column is cut into 2 mm steps (`columnStep`; `stepHeight`, 10, is the occlusion threshold and unrelated). A step counts if its centre projects onto any food of the oblique mask, or outside the oblique frame; a column keeps its height only where every step counts, else it drops to 0. `HeightGrid` stores its `origin`, `u`, `v` and `normal` for this. Foods absent from the oblique mask are not carved and get `topDownOnly`; a liquid's note takes precedence.

## Test support

- `SceneRenderer` traces analytic solids (box, hemisphere, cone, cylinder) on a plane. With `SceneCamera.down()` (350 mm, fx 720, 960 × 720), `Solid.at.x` is photo +x and `at.y` is photo +y. `DepthOptions.removed` and `lowered` take photo pixels. Its classes are `nil` for background solids such as a plate.
- `DepthOptions` holds closures and is not `Sendable`, so a shared one in a test is a computed `static var`, not a `static let`.
- `VolumeCapture` builds a request and the two model outputs from scenes: the mask from one scene, every depth image from `surfaces`, the reconstruction from `reconstructionScene` at `ownScale` (0.8) and the 320 × 240 model lens. Its `reconstruction` and `completion` are `var`s, so a test can replace either.
- 2-view tests: `TwoViewCapture` (`Support/VolumeCapture.swift`) renders both views from one scene, prepares the model outputs from a 1-view copy and adds the `stereo` blob; `Poses.oblique` and `SceneCamera.oblique` give the 25° view; `SceneRenderer.photo` is a PNG and `cardCornersInCamera` gives a scene card's pixel corners.
- `ImmediateClock` ends every sleep at once. It is used only where a model hangs, because it would make every limit pass at once.
- The volume tests do seconds of synchronous work each on Swift Testing's shared thread pool. Under a full `swift test`, `GlucoseTests`' `theDisputedCountFollowsAMarkBeingSetAndAMarkedReadingBeingDeleted`, which waits at most 5 s for an observation, sometimes fails, with or without these suites; it passes on its own.

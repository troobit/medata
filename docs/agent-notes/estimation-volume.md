# Estimation: the volume step

The volume step turns a capture into the volume of each food. It gets the food's surface as a depth image, finds the table or plate under it, and adds up the height between the two. The surface can come from the depth sensor or from a *shape model*: the *reconstruction* model works it out from the photo, the *depth-completion* model fills in the sensor's reading. The scale can come from the sensor, a bank card in the picture or a second photo (*2-view*). Each combination is a *method*, every one the capture allows is worked out, and the *estimate order* says which is shown. Without shape models in the build only `depth` can be worked out, unless a model host supplies one.

Sources: `Packages/MedataKit/Sources/Estimation/Volume/` and `Pipeline/Calibrated.swift`; tests in `Tests/EstimationTests/`, on macOS with `swift test --package-path Packages/MedataKit --filter EstimationTests`. The rules are [estimation 4](../../specs/estimation/requirements.md#4-scale-and-volume), and the design's [Inside the volume step](../../specs/estimation/design.md#inside-the-volume-step), which has the table of methods.

Numbers such as 4.11 are criteria of the [estimation requirements](../../specs/estimation/requirements.md), and `Q` numbers rows of the [decision log](../../specs/estimation/decision_log.md).

## Shared geometry

- `Plane` is in the top-down camera's frame: a unit `normal` on the camera's side (its z is negative) and `offset`, the camera's height above the plane. `height(of:)` is `normal · point + offset`. `scaled(by:)` multiplies the offset only.
- `PlaneFit.fit` is the one plane fit. The least-squares plane is `z = a·x + b·y + c`, least error in z, not in distance to the plane; the residual it reports is distance to the plane. Each trimming round judges every point again, about the median of the heights: a point is kept when its height is within 2.5 × 1.4826 × the median absolute deviation of the median. Measuring the deviation from the plane itself instead leaves one-sided outliers on a fifth of the points in.
- `DepthSampler` reads a depth image at the pixels of another image of the same view (the top-down mask everywhere), pixel centres aligned. `value` is bilinear over those of the four neighbours that hold a distance, with the weights made to sum to 1; a neighbour of no weight is not read. `init(readings:)` counts only the sensor's pixels at confidence 2; the `init` for a `DepthMap` with no label counts every pixel with a distance. `nearestIsValid` is the "nearest depth-map pixel" of 4.11.
- A mask pixel's ray is `lens.scaled(to: mask.size).ray(x + 0.5, y + 0.5)`; a `DepthImage` carries its own lens, so `HeightGrid` needs no other.

## Depth use and the resting surface

- `DepthUse.coverage` is over food-area pixels (list foods and `Unknown food`). A mask with no food area has coverage 0.
- `RestingSurface.find` returns nothing for `noSurface`. `unevenSurface` is its `refusal` property, so the facts are there to record: the source is `depth` and the residual is above 20.
- Ring distances are from pixel centre to the nearest food pixel's centre (`DistanceField` with the food area as the outside), times the food's median depth ÷ the mask lens's `fx`. Inner is 8 to 25 mm inclusive, outer above 25 up to 60.
- In depth, a ring pixel needs its nearest depth-map pixel to be a reading. In the reconstruction it needs a distance.
- Sectors are eighths of a turn from the image's −x direction, about the food area's centroid in mask pixels.
- `plane(through:scale:)` is what each method calls for its own plane at the surface pixels (Decision 7). It gives nothing when the image has fewer than three of them.
- The ring's plane sits above the level food rests at on a dish, because a dish rises round the food, so a volume on a plate reads low. A cell counted whole reads high and hides part of it. Two changes were measured with `medata shape-volumes` and neither is built: **level**, the plane moved along its normal until 20 % of the ring's points lie below it, and **grid**, a cell counted for the share of it the food covers. Median error of the volume in sensor depth, with the median signed error in brackets:

  | | Present | Grid | Level | Both |
  | --- | --- | --- | --- | --- |
  | 514 Nutrition5k plates | 16.3 % (−14.9) | 18.3 % (−18.0) | 13.2 % (+8.8) | 11.6 % (+5.3) |
  | 178 simulated scenes on a flat plate or bare table | 9.5 % (+9.5) | 9.5 % (+9.5) | 14.2 % (+14.2) | 14.2 % (+14.2) |

  Both together are better on plates, by a paired 8.0 points (6.6 to 9.9), and 4.7 points worse on a flat surface, where 2 was the most allowed. The grid alone is worse on plates by 1.9 points (1.7 to 2.1). The 20 % was chosen on 577 other plates and 179 other flat scenes; there every share from 5 to 30 % read 12.1 to 17.7 % on a flat surface, against 9.4 % for the present plane. The plates are of 7 models, all of them among both the 577 and the 514, so the figures do not say how a new plate model reads. The plates' true volume is the food's height over the shape of the empty plate, put together from the parts seen on other dishes; it is not a weighed volume. The change was not tried on a reconstruction at 20 %.

## Height grid

- `HeightGrid.build` takes a depth image, a factor, a plane at that factor's scale and a mask. Cells are keyed by class, not by food number: a food's number rises with its class, so "ties to the lower number" is the lower class. `StandardVolume` maps class to number.
- The origin is on a cell corner, not a cell centre.
- A cell a food only partly covers counts whole. A box whose edges do not fall on cell edges reads up to one column of cells wide on each side; a box centred under the lens with even dimensions reads exactly. Measured on rendered scenes: a 60 × 40 × 30 mm box 10 cm off the axis reads 1.9 % high from 350 mm, so the design's fallback (a cell's height from the points nearest the plane's normal) is not built.
- Scaling the image (or the factor), the plane and the cell size by k gives the same cells and k³ the volume, exactly for a power of two.
- `heightSteps` counts each pair once, to the right and below. Where the boundary between two foods runs through a column of cells, the cells along it can alternate between the foods and add pairs.

## Estimate order and calibration

- `EstimateOrder.bundled(_:log:)` takes the file's bytes, or nothing. It logs `order.default` with `code=absent` (info) or `code=undecodable` (error). The app reads it once in `AppModels.estimateOrder`, touched in `AppData.init`.
- `EstimateOrder.path(_:userOrder:carried:)` gives the order a capture reads. `carried` is the step's method rows, so a method outside the table is appended to the user's order too.
- `EstimateOrder` and `OrderEntry` have hand-written coding: paths and weights are JSON objects keyed by name, and an entry is `{"method": …}`, `{"blend": …, "weights": …}` or `{"remote": …, "way": …}`. A path name the build does not know is dropped. `PathOrder` decodes without `bounds` or `setByUser`.
- A blend's weights are a dictionary, so "the first method it names" is the first of its methods in the order the step worked them out (the table's order), not the file's.
- `Calibrated.volume(food:number:method:)`: `number` finds the measured volume and `food` the factor, so a change of food asks again with the same number. A blend's mean is divided by the sum of its weights.

## StandardVolume

- Built with a `ModelProvider`, not with models, so each shape model is asked for, run and let go inside its own function before the next is asked for.
- Each shape model's run is raced against the limit of the `ModelWait` given to `init` (`Pipeline/ModelWait.swift`), 30 seconds unless its closure says otherwise, asked as each run starts. The provider is asked for the model inside the raced work, so loading its weights counts, and nothing outside that work holds the model.
- A shape model that throws, in loading or running, or is late gives no blob and no `RecordedModel`, and `prepare` goes on (7.7). `VolumeModelOutput.runs` has a `ModelRun` for each one that was due: `answered`, `failed`, `timeout` or `busy`, with the time waited for it.
- A Core ML prediction cannot be stopped part-way, so a model past its limit, or whose capture was closed, holds its memory until its prediction returns, which can be during a later capture. `ModelWait.claim` takes the one place there is for a shape model, checking and taking it in one step under a lock, and the raced work gives it back when the model has returned and been let go, whether it answered or threw. Meanwhile every other shape model is `busy` (14.8). The limit is asked before the place is taken, and `ModelWait.nextLimit` throws for a capture closed meanwhile: past `claim`, only the raced work gives the place back, so nothing between them may throw.
- Only steps that share one `ModelWait` hold each other back. `StandardVolume` and `Estimator` each make their own where none is given.
- Whether the build carries a `busy` model is learnt by asking the provider for it, which reads the file's description and no weights. One the build lacks is not due and has no `ModelRun`.
- A `prepare` that is cancelled ends at once with `CancellationError`, even where the model itself threw, so it is never `failed`. `Estimator.run` makes it `failed` with no kind and logs `estimate.failed code=none`; `CaptureModel` drops the outcome.
- Any other error in `prepare` comes as a `VolumeFailure`, with the `output` until then and the error as its `cause`. `Estimator.run` keeps its runs in `AttemptRecord.shapeModels` and its models in the failure's `partial`, and names the failure by the cause.
- `model.end` has the time waited and `result`; a `busy` model logs that line alone. The line has no `result` where the capture was closed.
- The `reconstruction` blob is JSON of the model's output with its `scaleThreshold`, because `measure` reads nothing but the request and the blobs. The `completion` blob is JSON of a `DepthImage`. A blob that does not decode is treated as absent.
- With neither shape model `prepare` gives no blob in 1-view, `depth` is the only method worked out, and a capture without usable depth is refused `noSurface`. `depthCoverage` and the scale factor of the confidence are the only signs of how much of the food had no reading.
- The `model.start` and `model.end` lines of a shape model are logged before it is asked for, so a build without the model logs the pair with `ms=0` and no `result`. `estimate.model` names only the models that ran.
- A method is a `VolumeMethod`: a name and `surface(in:)`, which gives a depth image, a factor, a plane at that factor and whether it may be chosen, or nothing when it is not worked out. `StandardVolume.table` holds the six methods in the table's order; a test adds a row through `init(methods:)`.
- `depth`'s image is made at the mask's size: the sensor's readings, and at a food pixel with none among its four neighbours the reconstruction × the `scaled` factor or, with no reconstruction, the sensor's own distance at whatever confidence it has (Q65). Only a pixel where the sensor gave no distance has no height, and the food reads low by its share. This is the one place a distance below the highest confidence is used.
- The depth map is smaller than the mask, so at a steep edge `depth` blends the food with the surface beside it and reads a few per cent wide (4 % on the 60 × 40 × 30 mm box with a map half the mask's size).
- A depth image offset by a constant from another is not the same shape: 5 mm farther makes a food 315 ÷ 310 larger across at 31 cm. `fused` offset by 5 mm reads 3.6 % above `depth`; from one shared plane it would read 19 % below.
- `ownScale` is the reconstruction's millimetres per top-down photo pixel at its own plane under the food area's centroid. `scaleAtSurface` is the same for the chosen method's plane.
- `noVolume` is decided without factors: a food counts when the chosen method, or every method of the chosen blend, gives it a volume.
- `ModelRole` (`segmenter`, `reconstruction`, `depth_completion`) is in `Pipeline/ModelProvider.swift`.

## Points placed from two photos (`StereoPoints`)

- `place(top:oblique:surface:card:)` takes the two `ViewInput`s, the surface pixels (indices into the top-down mask) and the card. `prepare` finds the resting surface itself to give them, with the reconstruction it has just run, so `RestingSurface.find` runs in `prepare` and again in `measure`.
- `isPair(top:oblique:)` is the one check before anything is placed: the same `ViewInput.sessionGeneration`, which is the frame's, and at least `leastMove` (50 mm) between the two camera positions (Q59).
- The `stereo` blob is JSON of the points with sorted keys, and no bytes at all where none was placed. A plain `JSONEncoder` does not keep one key order between two encodings in one process, and the byte-equality test failed once in a full run before the keys were sorted. `decoded` gives an empty list for that, so `stereoPoints` is 0 in 2-view and nil in 1-view.
- A point's `pixel` is in top-down photo pixels, at the centre of its pixel of the 640-wide grey image.
- `GreyImage.resized(toWidth:)` averages a wider image down (each pixel the mean of what it covers) and spreads a narrower one bilinearly. Luma is `(77 r + 150 g + 29 b + 128) >> 8`.
- Corner strength is from central differences; a corner needs a strength above 0, so a flat image gives none. "At least 8 pixels apart" is a distance of 8 or more between centres.
- The surface pixels' bounding box grows by 10 % of its size about its centre, 5 % a side.
- A patch pixel's ray is laid on the horizontal plane through the corner's point at the depth tried, taken to the oblique camera by `RigidTransform.between` and read bilinearly.
- A depth at which the patch leaves the other photo has no score (`NaN`), so it is neither the best nor a rival. The line is about 235 pixels long at 640 wide with the cameras 25° apart at 35 cm, so many corners are out of view at the near depths and in view at their own.
- `Search` runs either way. Each match is searched back from the pixel that holds it, which needs its whole patch inside the oblique photo, and has to return within 2 pixels of the corner. A lookalike elsewhere on the line is caught this way even where the corner's own match is hidden, because the way back leads to the lookalike's own place in the top-down photo.
- A corner whose own match is out of view can still take a false one that the search back accepts. `stereo` uses a median, so the tests ask for the median and for no more than 1 point in 100 over 2 % off.
- A best score at the first or last depth is not accepted. The parabola needs a score on both sides of the best; without both, the depth is the best one's own.
- A camera tilted where it stands sees every depth at the same place, so any depth matches. The fixed frame source's two photos are at one pose, so a stub 2-view capture places no points and does not work out `stereo`.
- The tests' scenes are 640 × 480 at a focal length of 467; a rendered photo takes a second or two, so the pairs are static and rendered once.

## The card and the 2-view methods

- `CardPose.solve` builds the homography from the unit square to the four corners in closed form. `K⁻¹h₁` and `K⁻¹h₂` are the card's two sides at one unknown scale; the scale is `√(85.60 × 53.98 ÷ (‖K⁻¹h₁‖ × ‖K⁻¹h₂‖))`, so neither side is taken as the long one and the corners may start anywhere and run either way round. The plane passes through the card's centre.
- `MethodCapture.cardFactor` and `stereoFactor` are worked out in `measure`, as `scaledFactor` is; the two rows of the table only read them. Both are nil in 1-view.
- The card factor reads the mask pixels whose centres are inside the card's outline as found, not grown.
- The stereo factor reads the reconstruction at the mask pixel that holds each point.
- A user's order has `card` and `stereo` appended like any method the build carries.

## The oblique carve

- `HeightGrid.frame` holds the grid's origin, its two axes and the normal, in the top-down camera's frame; a grid with no cells has none.
- `volumes(carvedBy:)` takes a `HeightGrid.Carve` made from the two `ViewInput`s. A step's centre behind the oblique camera counts, as one outside the frame does.
- A food with no pixel in the oblique mask is summed whole by `volumes` and noted `topDownOnly` by `StandardVolume`. A liquid's note (`liquidMeasured`, `liquidLeftOut`) replaces `topDownOnly`, since a food has one note; the view factor reads the masks for that reason.
- The grid is in the method's own scale and the camera positions are real, so a method whose scale is wrong is carved in the wrong place: a reconstruction at 0.8 of the truth reads below 0.8³ of the volume.
- A box seen whole in both photos loses under 3 % to the carve. A box 60 mm wide carved by the outline of one 40 mm wide keeps 48 cm³ and up to 8 % more, which is what stands behind the narrow box from the oblique camera.

## Scene renderer (`Tests/EstimationTests/Support/SceneRenderer.swift`)

- The plane is horizontal in the world; solids (box, hemisphere, cone, cylinder) stand on it or `base` mm above it. A solid with no `food` is background, as a plate is.
- `SceneRenderer.view(sessionGeneration:)` gives a `ViewInput` with no photo. A 2-view `measure` test takes the shape models' blobs from `prepare` on a 1-view copy of the request and sets the `stereo` blob by hand (`TwoViewVolumeTests.measured`); `prepare` in 2-view decodes both photos.
- `SceneCamera.looking(atX:z:from:tilt:size:focal:)`: the default is 480 × 360 with a focal length of 350, so straight down from 350 mm a millimetre on the plane is a pixel.
- Depth, mask and photo are each cast at their own size, at pixel centres.
- A solid of no height is not seen: its top is at the plane's own distance. A flat food is painted onto the mask by the test.
- `DepthOptions`: `scale`, `offset`, `outlierShare` (40 to 120 mm either way, by the scene's seed), and `removed` / `lowConfidence` as closures over depth-map pixels.
- `Recorder` (same folder) is a list several tasks can add to, for log lines and model events.
- A property and a method of one name (`reconstruction` and `reconstruction()`) do not compile in one type, which a fake `ModelProvider` runs into.

# Estimation — Design

## Overview

Estimation is the capture surface, the on-device pipeline that turns a capture into an estimate, the meal record with its corrections, the review and meal detail pages, and the optional remote request. Requirement numbers refer to [requirements.md](requirements.md); `platform`, `records`, `dosing` and `training` numbers are linked.

Three rules shape everything below:

- **The estimate is a pure function of recorded values.** The pipeline is split into steps that run a model and steps that only compute. A model's output is a plain value that is recorded; everything after it is a synchronous function of the capture input, the model outputs and the data files a build ships (4.9, [training 8.2](../training/requirements.md#8.2), [training 11.2](../training/requirements.md#11.2)).
- **ARKit stops at one type.** The app converts each camera frame to a `CapturedFrame` value. Nothing in `MedataKit` imports ARKit, reads a clock, a setting or a random number during an estimate.
- **Volume measurement is one replaceable step.** The pipeline calls it through one protocol, `VolumeMeasuring`. Its one conformance, `StandardVolume`, treats every method as a depth image, a scale and a resting surface.

No precedence between volume methods, or between the on-device estimate and a remote answer, is written in this design or in code. The step that chooses reports its choice and the order it used, and both are recorded.

## Architecture

### Where the code lives

| Location | Holds | Imports |
| --- | --- | --- |
| `Medata/Pages/Capture/` | `CapturePage`, `CaptureSession` (the AR session), `CardDetector`, `CameraPreview`, the shutter, level, telemetry and status views, `EstimatingOverlay`, `RefusalOverlay` | ARKit, RealityKit, SwiftUI, `Estimation` |
| `Medata/Pages/Capture/MealReview/` | `MealReviewPage` | SwiftUI, `Estimation` |
| `Medata/Pages/MealDetail/` | `MealDetailPage` | SwiftUI, `Estimation` |
| `Medata/Pages/ChangeFood/` | `ChangeFoodSheet`, which also serves `Add a food` | SwiftUI, `Estimation` |
| `Medata/Pages/Settings/Capture`, `Settings/RemoteEstimation` | The two settings screens | SwiftUI, `Estimation` |
| `Medata/Shared/Components/` | `TotalBlock`, `CorrectedMarker`, `ModelTag`, `OutlinedPhoto`, `FoodRow`, `SignalRow` ([components.md](../platform/visual/components.md), shared elements) | SwiftUI, `Estimation` |
| `Medata/Resources/` | `Segmenter.mlpackage`, `Reconstruction.mlpackage`, `DepthCompletion.mlpackage`, `FoodDatabase.json`, `estimate-order.json`, `remote-models.json` | — |
| `Packages/MedataKit/Sources/Estimation/` | Everything else in this design | Core ML, Core Graphics, ImageIO, GRDB, `Platform`, `Records` |
| `Packages/MedataKit/Sources/RemoteEstimation/` | `ProviderClient` for each provider; `HostModels`, the model host's client | `Platform`, `Estimation` |
| `Packages/MedataKit/Sources/MedataKit/` | `recordMeal`, which spans modules; a meal is deleted by Records' `RecordDeletion` | all modules |

The AR session lives in the app target, in the Capture page's folder, because only that page uses it ([platform 10.2](../platform/requirements.md#10.2)). It is thin: it owns `ARSession`, converts frames, sets the torch and feeds the flow. Every decision it could make is made by `CaptureFlow` in the package, which is tested on macOS.

`Estimation` is one module with these folders:

| Folder | Holds |
| --- | --- |
| `Capture/` | `CapturedFrame` and its geometry types, `ShutterGate`, `CaptureFlow`, `CardBlanking` (a pure function over the frame's pixels) |
| `Segmentation/` | `FoodList`, `SegmenterModel`, `CoreMLSegmenter`, `Letterbox`, `FoodFinder` (3.3 to 3.5), `OtherFoods` (3.8), `FoodMask`, `Outlines` |
| `Volume/` | `VolumeMeasuring` and the value types at its seam, `StandardVolume`, the shape-model protocols and their Core ML wrappers, `DepthUse`, `RestingSurface`, `CardPose`, `StereoPoints`, `HeightGrid`, `EstimateOrder` |
| `Foods/` | `FoodDatabase`, `FoodIndex` |
| `Pipeline/` | `Estimator`, `ModelProvider`, `Estimate`, `Refusal`, `Calibrated`, `Confidence`, `StandardConfidence`, `Signals`, `AttemptObserver`, `TensorFile` |
| `Meal/` | The schema, `MealStore`, `Correction`, `MealState`, `MealEditor`, `Shortlist` |
| `Remote/` | `RemoteModelList`, `RemoteRequest`, `RemoteAnswer`, `RemoteRunner`, `RemoteApplication`, `RemoteEstimating` |

### Data flow of one capture

```text
ARFrame ──CaptureSession──▶ CapturedFrame ──CaptureFlow──▶ CaptureInput
                                                              │
                              Estimator.runModels (async)     ▼
                              segmenter, foods, VolumeMeasuring.prepare ──▶ ModelOutputs (recorded)
                                                              │
                              Estimator.estimate (pure, synchronous)
                              foods ▶ volume ▶ nutrients ▶ confidence ──▶ EstimateOutcome
                                                              │
                              RemoteRunner (optional, through RemoteEstimating)
                                                              ▼
                                               MealDraft ──Record──▶ MealStore + ArtefactStore
```

`CaptureInput` and `ModelOutputs` are `Codable` and hold everything `Estimator.estimate` reads besides the build's data files. A capture bundle is those two values with the versions the estimate records ([training 11.2](../training/requirements.md#11.2)). `Estimator.run(_:)` composes `runModels` and `estimate` and returns the `AttemptRecord`; the capture flow and training's tool both call it. Replay on the Mac calls the same `Estimator.estimate` with the recorded `ModelOutputs`, or calls `runModels` first when it is given another model ([training 8.1](../training/requirements.md#8.1)).

### Pipeline stages

The stages run in this order. Each logs one line at its start and one at its end (2.8). The stage name is the log line's `code`.

| Stage | Kind | Does | Criteria |
| --- | --- | --- | --- |
| `segment.top`, `segment.oblique` | model | Letterbox the photo, run the segmenter, give class scores | 3.1, 14.3 |
| `foods` | pure, run with the models | Class per pixel, merging, one food per class, other foods; `no food` refusal | 3.3 to 3.9 |
| `volume.prepare` | model | The shape models and the points placed from two photos; its output is opaque to the pipeline | 4.1, 4.20, 4.21, 14.6 |
| `volume.measure` | pure | Per-food volumes by every method worked out, the chosen method, surface facts, refusals | 4.2 to 4.23 |
| `nutrients` | pure | Calibration factor, blends, mass, composition, totals | 4.8, 4.22, 5.1, 5.2, 5.7, 5.8 |
| `confidence` | pure | Factors, value, tier | 6.1, 6.3, 6.4 |
| `remote` | network | One request, awaited up to the timeout | section 12 |

### Determinism

| Source of variation | How it is removed |
| --- | --- |
| Model arithmetic | Each model's output is recorded in `ModelOutputs`; the pure stages never run a model. Compute units are set in one place (`CoreMLSegmenter.configuration`) and are the same for every capture of a build. |
| Photo pixels | A photo is encoded once, at capture. Every stage, the stored artefact, the bundle and the remote request decode that one `Data` through `PhotoDecoder`. |
| Floating point in pure stages | `Double` throughout, fixed iteration order (foods by food-list index, pixels row-major, methods in the order the volume step returns them), no parallel reduction. |
| Ties | Every ranking names its tie-break; each is the lower food-list index. |
| Settings | Read once at the shutter tap into `CaptureSettings`, part of `CaptureInput`. No stage reads `UserDefaults`. |
| Time and identity | The attempt's identifier and the photo instants are in `CaptureInput`. No stage reads a clock except to time itself for the log. |
| Developer mode | No type in `Estimation` reads `DeveloperMode` ([platform 4.9](../platform/requirements.md#4.9)). Collectors receive the input before the estimate and an `AttemptRecord` after the result is shown; nothing they return reaches the estimator. |

## Components and Interfaces

### Geometry at the ARKit boundary

One convention holds everywhere in `MedataKit`. The conversion from ARKit's is one pure initialiser, tested on macOS.

| Quantity | Convention |
| --- | --- |
| Length | Millimetres, `Double`. ARKit's metres are multiplied by 1,000 once, in `CapturedFrame.init`. |
| World frame | ARKit's gravity-aligned world: +y is up. Up is the constant `World.up`, never a per-frame field. |
| Camera frame | The image's: +x right, +y down, +z forward, origin at the lens. ARKit's camera axes (+y up, +z backward) are flipped once, in `CameraPose.init(arkitWorldFromCamera:)`. |
| Pose | `worldFromCamera`, a rigid transform. `RigidTransform.inverse()` is the only inverse; the transform from one photo's camera to the other's is `oblique.pose.inverse() * top.pose`, computed by `RigidTransform.between(_:_:)` and nowhere else. |
| Lens parameters | `fx, fy, cx, cy` in pixels of the image they belong to, with that image's width and height. A depth map carries its own. |
| Depth | Distance along +z in millimetres, row-major `Float32`, with the sensor's confidence (0, 1 or 2) as one byte per pixel beside it. A pixel the sensor gives no distance for is `NaN`, never 0. |
| Tilt | The angle in degrees between the camera's +z axis and `−World.up`: 0° looking straight down. Computed from the pose by `Tilt.degrees(_:)`, the one definition the telemetry line, the gate and the estimate share. |
| Level deviation | The tilt from the awaited photo's target as two angles in degrees in the screen's axes: x right, y down, z into the scene. `g` is `−World.up` in the camera frame with its x and y turned from the image's axes to the screen's by the frame's `displayOrientation`: `.up` (x, y), `.right` (−y, x), `.down` (−x, −y), `.left` (y, −x). Then `across = asin(g.x)` and `along = atan2(g.y, g.z) − target`. Both are 0 on target, which for the oblique photo is the screen's top edge raised 25°, whichever way the phone is turned; raising the screen's right edge makes `across` negative, raising its top edge makes `along` positive. Computed by `Tilt.deviation(_:target:orientation:)` and read only by the level. |
| Session | Every frame carries `sessionGeneration`, which `CaptureSession` raises each time it starts or restarts tracking. Two photos pair only when theirs match. |
| Image orientation | Pixels, masks, outlines and lens parameters are in sensor orientation. `displayOrientation` is used only to draw. It is the session's `viewRotationAngle` when the frame arrives: 0° is `.up`, 90° `.right`, 180° `.down` and 270° `.left`; until the session has an angle it is `.right`, portrait. |

```swift
public struct CapturedFrame: Sendable, Codable {
    public var role: PhotoRole                 // .topDown | .oblique
    public var takenAt: Date                   // the meal's time for the top-down photo (8.1)
    public var photo: Data                     // HEIC, encoded once, after any card is blanked; no location or device metadata
    public var size: PixelSize
    public var lens: LensParameters
    public var pose: CameraPose
    public var depth: DepthMap?                // absent where the phone gave none
    public var sessionGeneration: Int
    public var displayOrientation: Orientation
}

public struct CaptureInput: Sendable, Codable {
    public var attempt: UUID
    public var path: CapturePath               // .oneView | .twoView
    public var top: CapturedFrame
    public var oblique: CapturedFrame?
    public var card: CardCorners?              // top-down corners from `CardDetector`, 2-view only (4.16)
    public var settings: CaptureSettings       // path, hasDepthSensor, obliqueTiltUnlocked, the user's estimate order where set
}
```

The photo is the AR frame's own image, so its pose, lens parameters and depth belong to the same instant.

### Capture surface

`CaptureSession` (app target) is the only type that touches ARKit. The page takes its frames through `FrameSource`, a protocol with one stream of `CapturedFrame`s and the torch, tracking and photo calls; `CaptureSession` is its conformer on a phone, and under `MODEL_STUB` on the simulator a `FixedFrameSource` gives one stored frame, so the app's tests can take a photo.

| Criterion | Mechanism |
| --- | --- |
| 1.1, 13.1 | `UserDefaults` key `capturePath`, default `oneView`. The path control and Settings › Capture bind to the same key. |
| 1.2 | The torch is set on the session's `configurableCaptureDeviceForPrimaryCamera`. `CapturePage` holds `torchOn` as view state, false whenever the page appears; taking a photo does not touch it. |
| 1.3, 1.4 | Each frame's tilt, level deviation and distance are published at most 10 times a second to the level and the telemetry line. The level is `onTarget` while the deviation's length, `hypot(across, along)`, is 5° or less, otherwise `offTarget`; it is not an input to the gate. The bubble is drawn at `−(across, along)`, scaled so that 15° reaches the ring and held there beyond it, so it moves toward the raised edge as [capture.md](../platform/visual/pages/capture.md) says, in portrait and landscape. |
| 1.5 | The live segmenter (below) gives the food pixels of a recent frame. Distance is the median depth over those pixels where the frame has depth, and otherwise the distance to the point where a ray through the food area's centre meets the horizontal plane ARKit estimates. While no food is in view the same measurement is taken at the frame's centre. |
| 1.6 | `CaptureFlow.status` returns one status by the priority of [capture.md](../platform/visual/pages/capture.md). Tracking is established when ARKit reports normal tracking; `Initialising` shows until it first does, `hold steady` when it stops. |
| 1.7 | Camera permission is asked when the page first appears ([platform 3.4](../platform/requirements.md#3.4)). When denied, the flow is in `denied`: the page shows `PermissionNotice` with `Camera access denied` and `Open Settings`, disables the shutter, path control and torch, and keeps `Close`. |
| 1.8 | The session runs only while the page is presented and the scene phase is active; `pause()` is called in the same main-actor turn that sees either end. What needs the running camera ends with it, as the event `cameraStopped`: a top-down photo held for a 2-view capture and a photo being taken are dropped. On return the session runs again and `sessionGeneration` rises. An estimate needs no camera, so it goes on while the phase is `inactive`, as under Control Centre, Notification Centre or the app switcher; the phase `background` is the app leaving the foreground, sent as `leftForeground` (2.7). |
| 1.9 | `CaptureModel` starts with the scene taken as not active, and `CapturePage` reads the scene phase as it appears (`onChange(of: scenePhase, initial: true)`), so a page presented by a link or launcher while the app is still in the background asks for the camera and runs nothing until the phase is `active`, and runs only once access is granted. `CameraPreview` is in the hierarchy only while the session runs, so no camera view renders in a scene that is not in the foreground, and each start makes a new one. |
| 14.1 | The preview is a RealityKit `RealityView` with `camera = .spatialTracking`, no entities, and `renderingEffects` for motion blur, depth of field and camera grain disabled. It draws the capture's own `ARSession`: `CaptureSession` runs that session itself and holds a `SpatialTrackingSession`, and the `RealityView`'s `make` closure awaits `run(_:session:arConfiguration:)` with that session, its world-tracking configuration, `tracking: [.camera]` and no scene understanding before it sets the camera. The call belongs in `make`: RealityKit takes an app's session only for a `RealityView` that exists, and one whose camera is set with no session given starts a default one of its own, which would compete for the camera (Q64). That call is in the device SDK alone, so it is compiled out for the simulator, where ARKit does not run. Leaving pauses the `ARSession` and stops the `SpatialTrackingSession`. SceneKit, and with it `ARSCNView`, is deprecated from iOS 26 and is not used; the compiler gives no warning for it on iOS, so a lint rule refuses `import SceneKit`, `ARSCNView` and `SCNView`. No ARKit call that takes a `UIInterfaceOrientation` is used; those are deprecated from iOS 27 in favour of the view rotation angle. Frame conversion, encoding and live segmentation run off the main actor, with at most one live segmentation in flight. |

**Live segmenter.** While the flow is `live`, the bundled segmenter runs on the newest frame whenever the previous run has finished, at most four times a second. Each run gives the gate `foodSeenAt` when the frame has food area and gives 1.5 its food pixels. While the last run threw, the surface shows the `error` pair `segmenter` and the shutter is disabled (Q67). `CardDetector` gives `cardSeenAt` the same way, on the captures [the card](#the-card-415-416-and-the-card-row-of-21) section names.

### Shutter gate and capture flow

`ShutterGate.failing(_ input: GateInput) -> [ShutterCondition]` returns the failing conditions in the order of the table in section 2. The shutter is enabled when it is empty (2.1); the first element names the chip (2.2).

```swift
public struct GateInput: Sendable {
    public var awaiting: PhotoRole
    public var path: CapturePath
    public var trackingEstablished: Bool
    public var busy: Bool                      // a photo is being taken or an estimate is running
    public var distance: Double?               // mm, to the food
    public var tilt: Double                    // degrees
    public var foodSeenAt: Date?, cardSeenAt: Date?, at: Date
    public var hasDepthSensor: Bool
    public var obliqueTiltUnlocked: Bool       // DeveloperMode.isOn && the stored switch, combined by CapturePage (13.9)
}
public enum ShutterCondition: String, Sendable { case tracking, busy, tooClose, tooFar, noFood, tilt, noCard }
```

`hasDepthSensor` is what `CaptureSession` reports; `Depth sensor off` (13.11) makes it report false.

`CaptureFlow` is a value-type state machine: `mutating func handle(_ event: Event) -> [Effect]`. It holds no timers and calls nothing; `CapturePage` performs the effects.

| State | Shows |
| --- | --- |
| `denied` | 1.7 |
| `live(awaiting, heldTop?)` | The camera; in 2-view the awaited photo's name and, once the top-down is held, its thumbnail (2.4) |
| `taking(awaiting, heldTop?)` | `Capturing` |
| `estimating(input, phase)` | The frozen photos blurred and dimmed, `EstimatingMark`, `Estimating` and the step in progress beneath it. The phase is `device(step)` or `remote(tag)`. The step follows the pipeline's `stage.start` events: `Finding food` for the two `segment` stages and `foods`, `Measuring` for `volume.prepare` and `volume.measure`, `Working out` for `nutrients` and `confidence`; in `remote` it is the tag (2.5, 12.7). `Estimator.runModels` reports each stage's start to the flow as a `stageStarted` event, which changes only the phase. While the flow is in this state the page sets `UIApplication.isIdleTimerDisabled`, and clears it on leaving it, however it is left (2.9) |
| `refused(refusal, heldTop?)` | `RefusalOverlay` on the frozen photo (7.2) |
| `review(draft)` | `MealReviewPage`, pushed with no interaction (2.6) |

| Event | In state | Result | Criterion |
| --- | --- | --- | --- |
| `shutterTapped`, gate empty, more photos to take | `live` | `taking`; effects `logFired`, `takePhoto` | 2.1, 2.4 |
| `shutterTapped`, gate empty, last photo | `live` | `estimating(device)` at once, with the frozen frame; effects `logFired`, `takePhoto`, then `startEstimate` when the frame arrives | 2.5, 14.1 |
| `shutterTapped`, gate not empty | `live`, `taking` | No change; effects `warningHaptic`, `showChip(first, 1.5 s)`, `logBlocked(first)` | 2.2, 2.3, 2.8 |
| `shutterTapped` | any other | Ignored | 2.3 |
| `photoTaken(top, card)` in 2-view | `taking` | `live(oblique, heldTop)`; the card found in the frame is kept for the capture's input | 2.4, 4.16 |
| `photoTaken(oblique)` | `estimating` | A capture-stage refusal (below) or `startEstimate` | 7.1 |
| `trackingLost` | `live(oblique, heldTop)` | Marks the held photo's pair as broken | 7.1 |
| `stageStarted(stage)` | `estimating(device)` | The phase's step changes | 2.5 |
| `estimateFinished(outcome)` | `estimating(device)` | `review`, `refused`, or `estimating(remote)` where a request is due | 2.6, 12.1 |
| `remoteFinished(result)` | `estimating(remote)` | `review`, or `refused` where the refusal stands | 12.7, 12.8 |
| `cameraStopped` | `live`, `taking`, `estimating` before its photo has arrived | `live(topDown)` with nothing held | 1.8 |
| `cameraStopped` | `estimating` with its photo, `refused`, `review` | No change | 2.7, 9.9 |
| `closed`, `leftForeground` | `estimating` | Effect `cancelEstimate`; the next state is `live(topDown)` with nothing held | 2.7 |
| `retry` | `refused` | `live` at the refusal's photo; the top-down is kept when the refusal is for the oblique photo and its session generation is still current | 7.3 |
| `cancel` | `refused` | `live(topDown)`, nothing held | 7.3 |
| `useTwoView` | `refused`, 1-view | Sets the path to 2-view; `live(topDown)` | 7.3 |
| `retake` | `review` | `live(topDown)`; the draft is dropped | 9.6, 10.13 |
| `discard`, `recorded` | `review` | Effect `closeSurface` | 9.5, 10.13 |

Because every transition is taken synchronously in `handle`, a second tap arrives in `taking` or `estimating` and takes no photo (2.3).

Capture-stage refusals are decided by the flow when the oblique photo arrives, before the estimator runs: `tooTilted` when its tilt is more than 30° from 25°, which can happen only with `Oblique tilt unlocked`, and `trackingLost` when the pair was marked broken or the two session generations differ.

`CapturePage` calls `router.setHoldsWork(true, for: .capture)` in `estimating` and `review`, and false otherwise ([platform 6.10](../platform/requirements.md#6.10), 9.6).

**Log trail (2.8).** `Log(category: "Capture")`, all at `info`: `shutter.fired` with `.id(attempt)` and `.code(role)`; `shutter.blocked` with `.code(condition)`; `stage.start` with `.id(attempt)` and `.code(stage)`; `stage.end` with the same and `.ms(duration)`; `estimate.refused` with `.code(reason)`; `estimate.failed` with `.code(kind)` (7.2). Telemetry and live segmentation log nothing above `debug` ([platform 5.3](../platform/requirements.md#5.3)), but for a live run that throws: `capture.unavailable` with `.code(segmenter)`, at `error`, once for each time the pair comes up. Inside `volume.prepare`, each shape model logs `model.start` and `model.end` with `.code(role)` and `.ms(duration)`, and the end line its `result` (14.6, 7.7); one that is `busy` logs the end line alone. After the stages, `estimate.model` logs each model the attempt ran with `.id(attempt)`, `.code(role)` and its `source` (15.1). After each estimate, `estimate.memory` logs with `.id(attempt)` the least memory left to the app during it, in `bytes`, read from `os_proc_available_memory` when the estimate starts and ends and every 50 ms between (14.4).

### Segmenter

```swift
public protocol SegmenterModel: Sendable {
    var identity: ModelIdentity { get }        // source (bundled | stub | host) and version (15.1)
    var foodListVersion: String { get }
    var inputSide: Int { get }
    func scores(for input: LetterboxedImage) async throws -> ClassScores
}
```

The first build's model is the one trained on the `archive/research` tag ([training Q34](../training/decision_log.md)). Its contract, which `CoreMLSegmenter` implements:

| Item | Contract |
| --- | --- |
| File | `Segmenter.mlpackage` |
| Input | One square image tensor, three channels, 16-bit float. The side is read from the model's input constraint, never assumed; the bundled model's is 641. |
| Preprocessing (`Letterbox`) | Scale the photo to fit the side with its aspect kept, bilinear; place it at the top-left; subtract the mean (0.485, 0.456, 0.406) and divide by the deviation (0.229, 0.224, 0.225) per channel; fill the rest with the value black takes after that normalisation. |
| Output | One score per class per pixel, `FoodList.classCount` classes (104) at the input's resolution. The array is read through its strides, never as a dense buffer. |
| Class order | The solid foods, then the liquids, in the order of 3.2; then background, `Unknown food` and unsupported liquid. `FoodList` holds this order and its version, and every class number is worked out from its length. |
| Metadata | `medata.modelVersion`: the first 12 hexadecimal digits of the checkpoint's SHA-256 ([training 3.2](../training/requirements.md#3.2)). `medata.foodListVersion` and `medata.licenceRecord` carry the food-list version and the licence record ([training 4.1](../training/requirements.md#4.1)). |
| Load checks | The model is refused when it has no version, when its class count is not `FoodList.classCount`, when its food-list version differs from `FoodList.version` or the food database's, or when it has other than one input, a square array of three channels. |

`ClassScores` keeps the scores as 16-bit floats exactly as the model gave them, cropped to the photo's part of the square. It is the segmenter's entry in `ModelOutputs`. At 641 a side and 104 classes the model's array is 90 MB and the kept scores of a 4:3 photo are 64 MB, so a stage reads the scores where they lie and copies none.

### Detected foods

`FoodFinder.find(top:oblique:) -> FoundFoods` is pure. A photo's **food area** is its pixels whose class is a food in the food list or `Unknown food`.

| Step | Rule | Criterion |
| --- | --- | --- |
| 1. Class per pixel | The highest-scoring class; ties to the lower index. | 3.1 |
| 2. Small foods | Each food's share of the food area is taken once. Foods under 5 % are handled in rising order of share. Each connected area (8-connected) of such a food goes to the food that shares the longest border with it (4-connected edges, ties to the lower index); an area that touches no other food stays. Foods of 5 % or more keep their pixels, whether they touch or not. | 3.4, 3.5 |
| 3. Two photos | When each photo has exactly one food after step 2, the oblique photo takes the top-down photo's food, unless the top-down's is `Unknown food` and the oblique's is from the list, when both take the oblique's. | 3.5 |
| 4. Foods | One `DetectedFood` per class left in the top-down mask, numbered from 1 by food-list index with `Unknown food` last. Unsupported liquid gives no food and sets `unsupportedLiquidSeen`. | 3.3, 3.7, 3.6 |
| 5. Refusal | `noFood` when the top-down photo has no food area. | 7.1 |

The masks after step 3 are the `FoodMask`s: one 8-bit class index per pixel, at the scores' resolution, mapped to the photo by a single scale. They are what the volume step measures from, what `Outlines` draws from and what is stored (3.9).

**Other foods (3.8).** For each detected food from the list, `OtherFoods.rank` takes the softmax of the scores at every fourth pixel of the food's top-down area in both axes, averages each class of the same kind (solid or liquid) other than the food itself, and keeps the five highest, ties to the lower index, each with its mean in thousandths. Classes of the other kind, background and the two special classes are left out before ranking, not after. The call is wrapped: a failure logs `others.failed` and gives an empty list.

**Outlines.** `Outlines.areas(of:in:)` takes one class or a set of classes, traces each connected area of their pixels together in a mask as a closed path, and gives the point inside it farthest from its edge, where the numbered badge sits (9.2). Over the classes of a merged row's parts, parts that touch are one area with one badge (9.10). `OutlinedPhoto` draws the areas with `Canvas` ([The photo of merged rows](#the-photo-of-merged-rows)).

### The volume step

The pipeline knows only these types.

```swift
public protocol VolumeMeasuring: Sendable {
    /// Runs any model the step needs. Its result is recorded and passed back unchanged.
    func prepare(_ request: VolumeRequest) async throws -> VolumeModelOutput
    /// Pure and synchronous: the same request and model output always give the same result.
    func measure(_ request: VolumeRequest, _ models: VolumeModelOutput) -> VolumeResult
}

public struct VolumeRequest: Sendable, Codable {
    public var path: CapturePath
    public var top: ViewInput                  // photo, size, lens, pose, depth?, mask
    public var oblique: ViewInput?
    public var foods: [VolumeFood]             // number, food-list index, kind (solid | liquid | unknown)
    public var card: CardCorners?
    public var hasDepthSensor: Bool
    public var userOrder: [MethodName]?        // 13.12
}

public struct VolumeModelOutput: Sendable, Codable {
    public var models: [RecordedModel]         // role, source and version of each model run
    public var blobs: [String: Data]           // named, opaque to the pipeline
    public var runs: [ModelRun]?               // each shape model that was due: its role, result and milliseconds (14.7)
}

public struct MethodName: RawRepresentable, Hashable, Sendable, Codable { public var rawValue: String }

public struct MethodVolumes: Sendable, Codable {
    public var method: MethodName
    public var volumes: [Int: Double]          // food number → measured cm³, before any calibration factor; a food the method gives no volume is absent
    public var mayBeChosen: Bool
}

public struct VolumeResult: Sendable, Codable {
    public var methods: [MethodVolumes]        // every method worked out, any number, in a fixed order
    public var chosen: MethodName?             // nil exactly when refusal is set
    public var order: PathOrder                // the path's estimate order as the step read it, with any blend's weights
    public var refusal: RefusalReason?
    public var surface: SurfaceFacts?
    public var depthCoverage: Double?          // share of the food area with a depth reading
    public var depthScaleFactor: Double?       // the factor of 4.12
    public var ownScale: Double?
    public var ownScaleReliability: Double?
    public var scaleAtSurface: Double?         // mm per top-down pixel at the resting surface, for 12.2
    public var stereoPoints: Int?              // points placed from two photos (4.21); nil in 1-view
    public var foodNotes: [Int: FoodNote]      // .topDownOnly, .liquidLeftOut, .liquidMeasured
    public var heightSteps: Int                // pairs of adjacent cells of different foods more than 10 mm apart, chosen method (6.2)
}

public struct SurfaceFacts: Sendable, Codable {
    public var kind: SurfaceKind               // .resting | .surrounding (4.3)
    public var source: String                  // `depth` or `reconstruction`
    public var residual: Double?               // mm, root mean square point-to-surface distance; absent when not fitted to points
}
```

| Property of the seam | Reason |
| --- | --- |
| Methods are a list keyed by `MethodName`, a string | A method is added or removed without changing a type, a table or a column (Q31). |
| `chosen` and `order` come out of the step | The pipeline holds no ranking; it copies both to the record (4.17 to 4.19, Decision 6). |
| Volumes are measured volumes, uncalibrated | The factor is looked up by food and method in the `nutrients` stage, so a change of food reuses the measured volume (10.5). |
| `prepare` and `measure` are separate | The model's output is recorded; `measure` replays exactly. |
| `SurfaceFacts` says what kind of surface it is, where it came from and a true residual | A stand-in surface cannot pass as a fitted one. |
| Poses, lens parameters and depth arrive in the one convention above, with both poses whole | Nothing inside the step converts units or axes, and the pair can be measured again from a bundle. |
| A refusal carries whatever facts were worked out | The estimation log records them ([training 12.2](../training/requirements.md#12.2)). |

`RefusalReason` is one closed enum for the whole table of section 7, because each case has a chip and a hint in [capture-error.md](../platform/visual/pages/capture-error.md): `tooTilted`, `trackingLost`, `noFood`, `noSurface`, `unevenSurface`, `noScale`, `noCard`, `noVolume`. Each case carries `stage` (capture or estimate), `allowsRemoteWithoutVolumes` (the table's last column) and `retakes` (the photo `Retry` returns to: the oblique for the two capture-stage cases, the top-down otherwise). The volume step returns only the last five.

### Inside the volume step

`StandardVolume` is the one conformance of `VolumeMeasuring`, in `Volume/`. It is built with the shape models and the build's estimate order; the user's order, where set, arrives in the request. Every method is the same three things: a **depth image** of the top-down photo (distance along +z in millimetres at every pixel, with its own lens parameters), a **scale** that multiplies it, and the **resting surface** as that scaled image shows it. One integrator turns those into volumes, so a new method (4.23) is a new row of the method table below and nothing else.

`prepare` does everything that runs a model or reads photo pixels. `measure` reads only the request's masks, depth, poses and card corners, and `prepare`'s recorded output.

| Blob in `VolumeModelOutput` | Made by | When | Holds |
| --- | --- | --- | --- |
| `reconstruction` | `ReconstructionModel` | a reconstruction model is available | A depth image at the model's own scale, and its reliability value (4.1, 4.14) |
| `completion` | `DepthCompletionModel` | depth is usable and a depth-completion model is available | A depth image at depth's scale (4.20) |
| `stereo` | `StereoPoints.place` | 2-view | The placed points (4.21); no bytes where none was placed |

The shape models run one after the other, each loaded, run and released before the next, so no two are held at once (14.4).

#### Shape models

```swift
public protocol ReconstructionModel: Sendable {
    var identity: ModelIdentity { get }
    var scaleThreshold: Double { get }                 // shipped with the model (training 16.6)
    func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction
}
public protocol DepthCompletionModel: Sendable {
    var identity: ModelIdentity { get }
    func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage
}
public struct DepthImage: Sendable, Codable { public var size: PixelSize; public var lens: LensParameters; public var millimetres: Data }   // row-major Float32; NaN where the model gives none
public struct Reconstruction: Sendable, Codable { public var depth: DepthImage; public var reliability: Double }   // 0 to 1
```

| Item | Reconstruction model | Depth-completion model |
| --- | --- | --- |
| First model | Depth Pro 2 L, the published checkpoint, exported and bundled without further training (Q42, Q72); the phone's focal length is its `focal` input. It estimates none itself, so its `reliability` is 0 and its threshold 2, and `own` is never chosen | Prompt Depth Anything Small, the published checkpoint, bundled without further training (Q42) |
| File | `Reconstruction.mlpackage` | `DepthCompletion.mlpackage` |
| Inputs | `image`: RGB, the size the model's input constraint states; `focal`: the lens `fx` in pixels of that image, where the model declares the input | `image` as for the reconstruction; `prompt`: the sensor's depth map in metres at its own size, every reading, whatever its confidence |
| Outputs | `depth` in metres; `reliability`, one value from 0 to 1 | `depth` in metres |
| Preprocessing | The photo is scaled to the input size with its aspect kept, bilinear, placed at the top-left, and the rest is black. Normalisation is inside the model file | The same; a sensor pixel with no distance is 0 in `prompt`, and the model file fills it in from the readings nearest to it before the network sees it ([training Q61](../training/decision_log.md)). With no reading at all `depth` is infinite at every pixel, and a distance that is not finite is none |
| Metadata | `medata.modelVersion`, `medata.licenceRecord`, `medata.scaleThreshold` ([training 16.2](../training/requirements.md#16.2)) | `medata.modelVersion`, `medata.licenceRecord` |
| Load checks | Refused with no version, no threshold, an output that is not one depth channel, no `reliability` output, or no `image` input of a fixed size | Refused with no version, a `depth` output that is not one depth channel, no `prompt` array, or no `image` input of a fixed size |

Each wrapper keeps the part of the output that the photo covers, converts metres to millimetres once and scales the photo's lens parameters to that part's size. The reconstruction wrapper holds the reliability to 0 to 1. Compute units are set once per model, as for the segmenter: the CPU alone for the reconstruction model (Q71) and for the depth-completion model ([training Q82](../training/decision_log.md)). The reliability value has no meaning fixed here beyond "higher is more trustworthy": the threshold is found by measurement against depth ([training 16.6](../training/requirements.md#16.6)), so a value that predicts nothing yields a threshold no capture reaches and `own` is never chosen.

A build may carry either shape model, both or neither. One it does not carry takes its methods away and nothing else (Q63): with neither, a capture with usable depth is measured by `depth`, and one without is refused `noSurface`.

**Waiting for a model (7.7, 13.13, 14.7, 14.8).** Each run of a model, the loading of its weights included, is raced against a limit with `Deadline`. `ModelWait` in `Pipeline/` gives the limit in force, from a closure the app makes it with, asked as each run starts: the stored `modelWait` while `DeveloperMode.isOn`, and otherwise 30 seconds, `ModelWait.standard`. The app makes one `ModelWait` and gives it to every `Estimator` and `StandardVolume`, those over a model host's answer included.

A Core ML load or prediction cannot be stopped part-way, so a model past its limit is no longer waited for and holds its memory until it returns. `ModelWait` therefore also holds which shape model is still running, whether it passed its limit or its capture was closed. While one is, no shape model starts: not the next of the same capture, and not one of a later capture.

| A shape model | `prepare` | `ModelRun.result` |
| --- | --- | --- |
| Answers in time | Adds its blob and its `RecordedModel` | `answered` |
| Throws, in loading or running | Goes on with neither | `failed` |
| Passes the limit | Goes on with neither | `timeout` |
| Is due while another still runs | Goes on with neither | `busy` |

`measure` finds no blob and works out the methods that are left, exactly as for a build without the model (Q63). With usable depth, `depth` is always left. `VolumeModelOutput.runs` holds one `ModelRun(role, result, milliseconds)` for each shape model the build carries that was due; training's log entry shows it ([training 12.2](../training/requirements.md#12.2)) and `Estimate` does not. The field is optional where it is read, so a bundle without it still opens.

The segmenter's run in `segment.top` and `segment.oblique` is raced the same way and throws `segmenter.timeout` at the limit, because nothing can be measured without a mask. The live view's runs are not raced.

#### Depth use (4.11, 13.11)

`DepthUse.coverage(mask:depth:)` is the share of the top-down food area whose nearest depth-map pixel has the sensor's highest confidence. Depth is usable when `hasDepthSensor`, the top-down frame has a depth map, and coverage is at least 0.30. A depth **reading** below means a depth-map pixel at the highest confidence; every other pixel is treated as having none, and only the `depth` row of the method table ever takes the distance there. `DepthMap` carries the confidence as one byte per pixel (0, 1 or 2) beside the distances.

`Depth sensor off` is applied in `CaptureSession`: while `DeveloperMode.isOn` and the stored switch are both true it starts the session without the scene-depth frame semantic and reports `hasDepthSensor` false, so no depth is captured and every later rule sees a phone with none.

#### The resting surface (4.2, 4.3, 4.12, 4.13)

`RestingSurface.find` works on one depth image: the sensor's depth where depth is usable, otherwise the reconstruction at its own scale.

| Step | Rule |
| --- | --- |
| 1. Ring | The exact distance from every pixel to the top-down food area, in millimetres at the food's median depth. The **inner ring** is the pixels 8 to 25 mm out whose class is background and which lie outside the card; where depth is usable, only those with a reading. The **outer ring** is the same from 25 to 60 mm. |
| 2. Which ring | Eight equal sectors about the food area's centroid. A ring is **sufficient** when at least five sectors hold 20 or more of its pixels. The inner ring, where sufficient, gives kind `resting`; otherwise the outer ring, where sufficient, gives kind `surrounding` (4.3); otherwise the refusal `noSurface`. |
| 3. Plane | A least-squares plane through the ring's points, then three rounds that drop points farther than 2.5 scaled median absolute deviations from the plane and fit again. No random sampling. |
| 4. Residual | The root mean square distance to the plane of the points kept in the last round. With usable depth, above 20 mm it is the refusal `unevenSurface`. |

The chosen ring's pixel set is the capture's **surface pixels**. They say which physical surface the food rests on, and every method uses them (Decision 7). `depth` and `fused` each fit a plane, by step 3, through their own depth image at the surface pixels. The reconstruction's plane is fitted once, at its own scale, and scaled with it for `scaled`, `card`, `stereo` and `own`. A method's heights are therefore measured from the resting surface as that method sees it, and an offset between two depth sources never becomes height. `SurfaceFacts` records the kind, the source (`depth` or `reconstruction`) and the residual of the fit that found the surface pixels. With depth not usable and no reconstruction available there is nothing to find the surface in, and the refusal is `noSurface`.

#### Scale

Each method multiplies its depth image by one factor about the lens.

| Scale | Factor |
| --- | --- |
| depth | 1 |
| own | 1 |
| `scaled` | The median, over food pixels with a depth reading, of depth's distance divided by the reconstruction's at that pixel. It is the factor 4.12 records. |
| `card` | `CardPose.solve` gives the card's plane in the top-down camera from its four corners, the lens parameters and the ID-1 dimensions (the homography of a planar rectangle, decomposed in closed form). The factor is the median, over the pixels inside the card, of the card plane's depth divided by the reconstruction's. The card is rejected, and the method not worked out, when the ratio of the plane's two side lengths, ‖K⁻¹h₁‖ ÷ ‖K⁻¹h₂‖ for the homography's first two columns, differs from 85.60 ÷ 53.98 by more than 6 %, when its normal is more than 10° from `World.up`, or when a corner lies within 8 pixels of the photo's edge (4.15). |
| `stereo` | The median, over the placed points, of the point's depth divided by the reconstruction's at its pixel. |

#### Points placed from two photos (4.21)

`StereoPoints.place(top:oblique:)` runs in `prepare` and needs no learned matcher; the two camera positions are known, so a point's match can lie only along one line.

| Step | Rule |
| --- | --- |
| 1. Candidates | Both photos as 8-bit grey, 640 pixels wide. In the top-down photo, the strongest 400 corners (smaller eigenvalue of the 7 × 7 structure tensor) at least 8 pixels apart, inside the food area or the surface pixels' bounding box grown by 10 %. Corners inside the card's blanked area, grown by 15 %, are left out. |
| 2. Search | For each candidate, 256 depths from 200 to 600 mm, evenly spaced in inverse depth. At each depth the candidate's 11 × 11 patch is compared with the oblique photo through the homography of a horizontal plane at that depth, by zero-mean normalised cross-correlation. A depth at which the patch leaves the oblique photo is passed over. |
| 3. Accept | The best score is at least 0.80, it is not at the first or the last depth, and no score at a depth whose match lies more than 2 pixels away along the search line exceeds 0.90 of it. The match is then searched back: steps 2 and 3 run from the oblique photo's pixel that holds it, over the top-down photo, and must accept a match within 2 pixels of the candidate. The depth is refined by a parabola through the best score and its neighbours, where both were compared. |
| 4. Result | Each accepted candidate as its top-down pixel and its depth in millimetres. The count is recorded on the estimate (8.2). |

`stereo` is worked out when the count is 20 or more (Q39). Nothing is placed, and the blob is empty, when the two frames' session generations differ or the two camera positions are less than 50 mm apart (Q59).

#### Methods

| Method | Depth image | Scale | Worked out when | May be chosen when |
| --- | --- | --- | --- | --- |
| `depth` | The sensor's depth, sampled bilinearly from readings only; at a top-down food pixel with no reading among its four neighbours, the `scaled` image where there is a reconstruction, and otherwise the sensor's own distance there, whatever its confidence (Q65); no point where the sensor gave none | depth | depth is usable | worked out |
| `fused` | The `completion` blob | depth | depth is usable, and there is a completion | worked out |
| `scaled` | The reconstruction | `scaled` | depth is usable | worked out |
| `card` | The reconstruction | `card` | 2-view, and the request has card corners that pass `CardPose` | worked out |
| `stereo` | The reconstruction | `stereo` | 2-view, and 20 or more points were placed | worked out |
| `own` | The reconstruction | own | always | the reliability value is at or above `scaleThreshold` (4.14) |

`scaled`, `card`, `stereo` and `own` are worked out only where a reconstruction is available. `measure` returns the methods in this order, which is also the order of `VolumeResult.methods`.

#### From surface to volume (4.4 to 4.7)

`HeightGrid.build` and `HeightGrid.volumes` are one implementation used by every method.

| Step | Rule | Criterion |
| --- | --- | --- |
| 1. Frame | Origin where the ray through the food area's centroid meets the method's plane; two axes in the plane, the first the projection of the camera's +x; the third the plane's normal toward the camera. Square cells of 2 mm. | 4.1 |
| 2. Fill | Every top-down mask pixel of a detected food gives one point from the method's scaled depth image, sampled bilinearly. The point falls in one cell and adds its height above the plane to that cell's sum for its food. | 4.4 |
| 3. Cells | A cell belongs to the food with the most points in it, ties to the lower number. Its height is the mean of that food's heights, or 0 where the mean is negative. A cell no point reached holds nothing. | 4.2, 4.5 |
| 4. 1-view volume | For each food, the sum of height × 4 mm² over its cells, in cm³. | 4.4 |
| 5. 2-view volume | Each cell's column is cut into 2 mm steps from the plane up, the last one partial. A step counts when its centre, taken to the oblique camera by `RigidTransform.between` and projected with the oblique lens parameters, lands on an oblique mask pixel of any food, or outside the oblique photo's frame. A food standing behind another is therefore kept; only what would be seen against the resting surface or the background is cut. | 4.5 |
| 6. One photo only | A food with no pixel in the oblique mask is measured by step 4 and noted `topDownOnly`. A food only in the oblique mask has no cells and no row. | 4.6 |
| 7. Liquids | A liquid is measured like any food. Where its volume by a method is zero it is absent from that method's volumes; where it is absent from the chosen method's it is noted `liquidLeftOut`, otherwise `liquidMeasured`. | 4.7, 7.5 |

A column belongs to one food, so no space is counted twice. Because a method's plane and depth image carry the same scale, a method whose scale is wrong is carved wrongly as well; that is part of what its weighed error measures.

`scaleAtSurface`, for the remote request (12.2), is the chosen method's millimetres per top-down pixel at the plane under the food area's centroid.

#### The estimate order and the chosen method (4.17 to 4.19, 4.22)

`estimate-order.json` is bundled in `Resources/` and written by training's bundling command ([training 16.11](../training/requirements.md#16.11)). It is decoded once at launch; a build without the file, or a path absent from it, uses the default order. The first build ships no file: the order command comes after it ([training](../training/decision_log.md) Q42).

```json
{
  "version": "2026-12-17.1",
  "paths": {
    "oneView": {
      "entries": [
        { "method": "depth" },
        { "blend": "depth+fused", "weights": { "depth": 0.5, "fused": 0.5 } },
        { "remote": "claude-sonnet-5-5", "way": "named" }
      ],
      "bounds": { "depth": 0.18, "remote:claude-sonnet-5-5:named": 0.22 }
    }
  }
}
```

```swift
public struct EstimateOrder: Sendable, Codable { public var version: String; public var paths: [CapturePath: PathOrder] }
public struct PathOrder: Sendable, Codable {
    public var entries: [OrderEntry]           // .method(name) | .blend(name, weights) | .remote(modelIdentifier, way)
    public var bounds: [String: Double]        // measured bound by entry (training 16.15)
    public var setByUser: Bool
}
```

| Rule | Mechanism |
| --- | --- |
| Default order | `EstimateOrder.default`: `depth`, `fused`, `scaled`, `card`, `stereo`, `own`; no blend, no remote entry, no bound (4.18) |
| The user's order | `UserDefaults` key `estimateOrder`, a list of method names, absent until the user rearranges the list. Read at the shutter tap into `CaptureSettings`. While present it is the order for both paths: its names in the user's sequence, then any method the build carries that it lacks, with no blend and no remote entry. `PathOrder.setByUser` is true and is recorded (13.12, 8.2). Bounds are still read from the build's file |
| Chosen method | The first `method` or `blend` entry of the path's order that may be chosen for the capture. Remote entries are passed over. `VolumeResult.chosen` is its name and `VolumeResult.order` the path's entries as read (4.17) |
| A method not in the order | Worked out and recorded, never chosen |
| Blend | May be chosen when every method it names was worked out. It has no `MethodVolumes` of its own: `Calibrated.volume(food:method:)` in the `nutrients` stage returns, for a blend, the weighted mean of its methods' calibrated volumes for that food, and nothing where any of them has none (4.22). The record keeps the weights with the order (8.2) |
| Changed by nothing else | The bundled file has no writer in the app, and `estimateOrder` is written only by the Capture settings screen (4.19) |

`Calibrated.volume` is the one place a measured volume meets its factor (4.8): measured volume × `food.calibration[method].factor`, with factor 1 for a liquid, for `Unknown food` and for a food with no entry for the method. A change of food calls it again with the chosen food (10.5).

#### Refusals from the volume step

Checked in this order; the first that holds is returned, with whatever was worked out before it.

| Reason | Condition |
| --- | --- |
| `noSurface` | Neither ring is sufficient |
| `unevenSurface` | Depth is usable and the residual exceeds 20 mm |
| `noScale` | 1-view, and no entry of the order may be chosen |
| `noCard` | 2-view, and no entry of the order may be chosen |
| `noVolume` | No food has a volume above zero by the chosen method |

#### Confidence (section 6)

`StandardConfidence` is the one conformance of `ConfidenceScoring`, whose single function takes the scores, the masks, the `VolumeResult` and the capture's path and tilt deviations, and returns the named factors of 6.2.

| Factor | Mechanism |
| --- | --- |
| Segmentation | The mean, over top-down pixels whose class is a list food, of the softmax probability of that class |
| View | From the path and the masks: in 2-view, 0.75 where a food of the top-down mask has no pixel in the oblique mask, the rule that notes it `topDownOnly`. The masks are read, not the notes, because a liquid carries its 4.7 note in their place |
| Scale | From the chosen method and the depth coverage; a blend takes the lowest value among its methods; a method outside the table of 6.2 takes 0.35 |
| Surface | With usable depth, e^(−residual ÷ 5 mm); otherwise 0.80. Multiplied by 0.8 for kind `surrounding` |
| Occlusion | 0.80 in 1-view when five or more pairs of edge-adjacent cells of the chosen method's grid belong to different foods and differ in height by more than 10 mm; for a blend, the grid of the first method it names. Otherwise 1.00 |
| Tilt | The cosine of the larger of the two photos' deviations from their targets |

The tier (6.3) is set in the `confidence` stage: where the order holds a bound for the chosen entry on the capture's path, from bound × the carbohydrate total; otherwise from the confidence value. When a remote answer is applied, `MealDraft.apply` sets the tier from the bound of that remote entry, or to none where the order holds no bound for it (6.4). The record keeps the bound used.

#### The card (4.15, 4.16, and the card row of 2.1)

`CardDetector` is in the app target beside `CaptureSession`, because it uses Vision. It runs `VNDetectRectanglesRequest` with `minimumAspectRatio` 0.55 and `maximumAspectRatio` 0.72 (Vision's ratio is the shorter side over the longer), `minimumSize` 0.04 and `maximumObservations` 8, and returns the quadrilateral of highest confidence whose longer side is 4 % to 40 % of the frame's width.

| Use | Mechanism |
| --- | --- |
| Live | On a phone with no depth sensor in 2-view, while the top-down photo is awaited, the detector runs on the newest frame at most four times a second and gives the gate `cardSeenAt` (2.1). On any other capture it does not run live. |
| At the photo | For the top-down photo of every 2-view capture, the detector runs on the frame taken. Corners found go into `CaptureInput.card`; whether they are a valid card is `CardPose`'s check in `measure`. |
| Blanking | Before a photo is encoded, the card's quadrilateral grown by 5 % about its centre is filled with one flat grey, whether or not it passes `CardPose`. In the oblique photo the quadrilateral is the top-down card's corners, placed on the card's plane by `CardPose` and projected through the tracked camera positions, grown by 15 %; the detector also runs on the oblique frame and any quadrilateral it finds there is filled too. The photo is encoded once, after blanking, so the stored photo, the bundle and the remote request can hold nothing printed on a card (4.16). |
| Kept | `card.json` holds the top-down corners (8.3). |

In 1-view no detector runs and no card is used.

#### Applying a remote answer (12.4, 12.12, 10.13)

`RemoteApplication.decide(order:chosen:model:)` reads the path's order. Among the selected model's entries placed above the chosen method's entry, it returns the way of the highest: the answer is applied in that way before the review, and the record's `applied` is `order`. With none above, the answer is held in the draft; `Use <model tag>` shows while it is held and applies it in the way of the model's highest entry anywhere in the order, or `whole` where the order holds neither, with `applied` set to `user`. `Change.remote` carries the way: `whole` sets name, grams and carbohydrate and adds the further foods; `named` sets the food from the answer's `closest`, where given, by the rule of a `food` change, and adds no row.

#### Model sources (section 15)

`ModelProvider` gives the pipeline its three models. The source of each is recorded with its output (15.1).

| Source | Mechanism |
| --- | --- |
| `bundled` | The Core ML wrappers above, given by `BundledModels` from the build's compiled model files. The load checks read what a file declares from its description (`MLModelAsset`) and load no weights, so opening the app loads no model. The weights are loaded off the main actor with `MLModel.load` at the model's first prediction, or by `CoreMLModel.load()` for a caller that times the load apart ([training](../training/design.md#phone-runner)). The segmenter is made once and kept, since the live view runs it too; each shape model is made at each call and let go after it, and its weights with it (14.4). A shape model whose file the build lacks is given as none, which is not a failure (Q63); a missing segmenter is one. Each wrapper's licence record is what About shows ([platform 8.4](../platform/requirements.md#8.4)) |
| `stub` | The stub types are always compiled, so package tests use them; under `MODEL_STUB` the app's provider gives a stub for every model ([platform 4.2](../platform/requirements.md#4.2)). The segmenter stub gives white rice over a disc at the photo's centre with a radius of 20 % of its width, and background elsewhere. The reconstruction stub gives a flat surface 350 mm away with a dome 30 mm high over that disc, and reliability 1 with threshold 0, so `own` may be chosen on any phone. The completion stub gives the sensor's depth resampled to the photo's size. |
| `host` | While `DeveloperMode.isOn` and `Model host` is on, the app gives the pipeline `HostModels`, a `ModelProvider` in `RemoteEstimation` that wraps the bundled models; `Estimation` itself makes no request. One request per capture, `POST http://<address>/v1/shape`, carries the photos, the depth with its confidence where captured, and the lens parameters, as multipart parts (15.3). The answer holds any of `reconstruction` (depth image and reliability, with the served model's threshold), `completion` and `segmentation`, each with the model's name and version, in the bundled models' output form ([training 17.2](../training/requirements.md#17.2)). The app's Info.plist allows plain HTTP to local addresses only (`NSAllowsLocalNetworking`). |
| Host request | Parts `top` and, in 2-view, `oblique`: the photos as HEIC. `depth`, where the top-down photo has it: a tensor file ([training design](../training/design.md)) with `depth` (`float32`, metres, height × width) and `confidence` (`uint8`). `lens`: a JSON object of `fx`, `fy`, `cx`, `cy` and `size` for each of `top`, `oblique` and `depth` present. |
| Host answer | `models`: a JSON object whose `models` lists each model served by `role` (`reconstruction`, `completion`, `segmentation`), `name` and `version`, the reconstruction with `reliability` and `scaleThreshold`. One tensor file for each, in a part named by the role: `reconstruction` and `completion` hold `depth` (metres, height × width, for the top-down photo's view); `segmentation` holds `top` and, in 2-view, `oblique` (`FoodList.classCount` × side × side, the photo placed as the segmenter's input places it). A tensor file's header is a JSON list of objects with `name`, `shape`, `type` and `range`, the last being where the tensor's bytes begin and end after the header. The recorded version is the name and version together. |
| Local network only | Before sending, the address is resolved; the request is made only when every resolved address is private (10/8, 172.16/12, 192.168/16), link-local, or a `.local` name on the current interface. The request goes to an address that was checked, and no redirect is followed. Otherwise the bundled models are used and `host.refused` is logged with `.code(not_local)` (15.4). |
| Fallback | For each model the answer lacks, or when no valid answer arrives within 10 seconds, the bundled model runs where the build has one, its source recorded as `bundled`; with none, the capture goes on without that model; and `host.failed` is logged with the reason; nothing is shown (15.6). |

Everything after a model's output is the same code whatever its source (15.5).

### Mass, carbohydrate and the food database

**Runtime form (5.3 to 5.6).** The food database is one bundled file, `FoodDatabase.json`, decoded once at launch into an immutable `FoodDatabase` and passed to the `Estimator`. The food-database command of [training 7.9](../training/requirements.md#7.9) writes it with snake-case, sorted keys so that the same inputs give the same bytes ([training 7.10](../training/requirements.md#7.10)).

```swift
public struct FoodDatabase: Sendable, Codable {
    public var edition: String
    public var foodListVersion: String
    public var sources: [SourceTable]          // each source table's dataset and version (training 7.9)
    public var calibration: CalibrationLineage?   // absent where none was built in
    public var licence: [LicenceRecord]        // read by About (platform 8.4)
    public var foods: [Food]                   // the food list's, in its order, then the further foods by name
}
public struct Food: Sendable, Codable, Identifiable {
    public var id: String                      // the food-list key, "white_rice", or the record, "cofid_11_973"
    public var name: String                    // as shown
    public var kind: FoodKind                  // .solid | .liquid
    public var density: Sourced<Double>        // g/cm³ as served (5.5)
    public var energy, carbohydrate, protein, fat: Sourced<Double>   // per 100 g; energy in kJ (5.3)
    public var fibre: Sourced<Double>?         // absent where the source has none
    public var alcohol: Sourced<Double>?       // g per 100 g; absent for a food with none, for the food lookup (lookup 2.8)
    public var serving: Serving?               // unit, plural, grams per unit, step, source (5.6)
    public var usual: Sourced<Double>?         // grams usually eaten at once, for the food lookup (lookup 2.1)
    public var calibration: [String: CalibrationFactor]   // by method name
}
public struct Sourced<Value>: Sendable, Codable { public var value: Value; public var source: String; public var conversion: String?; public var trace: Bool? }
public struct CalibrationFactor: Sendable, Codable { public var factor: Double; public var status: CalibrationStatus; public var deviceVerified: Bool }
```

`source` names the table and its record, as `CoFID 2021, 11-720`, a serving's included; `conversion` is set where a value was converted to available carbohydrate in monosaccharide equivalents (5.4). `trace` is true on the carbohydrate of a drink with alcohol whose table gives it as a trace, and absent on every other value: an estimate reads the 0 beside it, and only the food lookup looks at the mark (lookup 2.9). The app does no conversion. Loading fails, and so does the launch of the capture surface with the `error` pair, when the file's food list differs from `FoodList`: its version, or its first foods, key for key. `food(at:)` answers for a class of the segmenter and gives nothing for background, `Unknown food` or unsupported liquid, whose numbers lie where the further foods begin.

**Further foods (5.3, 5.5).** They follow the food list's in the file and are ordinary `Food`s, so choosing, adding, stepping and summing treat every food alike. They come from CoFID by group: the rows of [`groups.csv`](../../Tools/food_db/sources/groups.csv) pick a group's records, all of them or those whose name holds a phrase, and give them a kind and a density, which is the middle one of the food list's foods most like them or a record of its own; or leave them out. Raw meat, raw fish, flours, dry pasta and other records that are not eaten as described are left out, as is a record that is by itself a food of the food list; one that is only mixed into such a food stays. A dry cereal has the density it has dry, because the food list's `cereal` is measured with its milk. The source of a middle density names its foods, as `middle density of White bread, Wholemeal bread, Flatbread`. A further food has no calibration factor, has a serving only where `servings.csv` gives one, and is shown by CoFID's own name.

**Composition (5.3, 5.4).** [`composition.csv`](../../Tools/food_db/sources/composition.csv) names the record behind each food's energy, carbohydrate, protein, fat and fibre, with its values per 100 g; `Tr` in the source is 0.

| Case | Rule |
| --- | --- |
| Several records fit the food | The plain form as it is eaten, and among those the one nearest the middle for carbohydrate that holds every value |
| Several rows with `grams` | The food is those records mixed in those weights, to one decimal place: `cereal` is 37.5 g of wheat biscuits with 125 ml (128.75 g) of semi-skimmed milk, 20.0 g of carbohydrate per 100 g. Its source reads `CoFID 2021, 37.5 g of 11-773 with 128.75 g of 12-313` |
| A value the first row leaves empty | The next row of the food that has it, with its own source |

Densities, servings and calibration factors do not come from this file.

**The `nutrients` stage.** For each detected food with a volume by the chosen method:

| Value | Computation | Criterion |
| --- | --- | --- |
| Volume | `Calibrated.volume(food:method:)` for the chosen method: measured volume × the food's factor for it, or the blend of its methods' | 4.8, 4.22, 8.2 |
| Mass | that volume × density | 5.1 |
| Each nutrient | mass × value per 100 g ÷ 100 | 5.1 |
| `Unknown food` | Volume only; mass and every nutrient absent | 3.6 |
| Totals | `MealState.totals` (below), so the estimate and a corrected meal are summed by one function | 5.7, 5.8 |

Values are stored as `Double`, unrounded. Rounding happens only in `Shared/Formatters`: grams and cm³ to the nearest whole number, servings to the nearest half unit (5.2, 9.4).

### Estimate, confidence and signals

```swift
public enum EstimateOutcome: Sendable, Codable {
    case estimate(Estimate)
    case refused(RefusalReason, partial: Estimate?)     // partial holds what was worked out before the refusal
    case failed(kind: String?, partial: Estimate?)      // a thrown error; shown with the `error` pair (7.2); partial holds what is known of the capture
}
```

`Estimate` holds exactly the fields of 8.2, in the shape of the tables under Data Models, plus the two `FoodMask`s. `Estimate.total(by:)` gives the carbohydrate total any one worked-out method's volumes would give, through `Calibrated.volume` and the recorded densities and compositions; training's benchmark scores every method with it ([training 14.1](../training/requirements.md#14.1)). `FoundFoods` lists the classes merged away by steps 2 and 3, which replay reads ([training 8.12](../training/requirements.md#8.12)).

`Confidence.combine(segmentation:geometry:)` returns the geometric mean of the two factors, each raised to at least 0.01, and the tier by the thresholds of 6.3. It is called once, in the `confidence` stage; no correction and no remote answer calls it (6.4). A meal made without measurements has no `Confidence` value. The factors come from `StandardConfidence`, which receives the scores, the masks and the `VolumeResult`; the record keeps every named factor it returns.

`Signals.of(_ state: MealState) -> [Signal]` is a pure function of the meal as estimated and its current rows, giving the rows of the second table of section 7 in that table's order (7.5). The calibration signal reads the chosen method's `CalibrationFactor` on each solid list food as recorded. `SignalRow` takes its copy from [meal-review.md](../platform/visual/pages/meal-review.md).

A meal is a stub meal when any of its models has the source `stub`; the record keeps the flag and `MealDetailPage` shows `Placeholder estimate` beside the total (7.6).

### Refusal overlay

`RefusalOverlay` takes a `Refusal`: a `RefusalReason`, or `.error(kind: String?)` for a thrown failure. The chip and hint come from [capture-error.md](../platform/visual/pages/capture-error.md). `EstimateError.kind` gives the kind in at most three words; an error with none shows `no reason given` (7.2). The actions send `retry`, `cancel` and, in 1-view, `useTwoView` to the flow (7.3).

### Meal state and corrections

Corrections are an append-only list beside the estimate. What a surface shows is `MealState`, a fold of the estimate and the corrections in order. Nothing stored is updated in place (10.1, 8.6, product rule 9).

```swift
public struct Correction: Sendable, Codable {
    public var id: UUID
    public var at: Date
    public var author: Author                  // .user | .model(identifier: String)
    public var change: Change
}
public enum Change: Sendable, Codable {
    case food(row: Int, to: FoodChoice, from: ChoiceSource)     // 10.5, 10.6, 10.7
    case amount(row: Int, grams: Double)                        // 10.8
    case remove(row: Int), restore(row: Int)                    // 10.10, 10.2
    case keepEstimate(row: Int)                                 // `Keep <estimated name>` (10.2)
    case add(row: Int, food: String, grams: Double)             // 10.12
    case portion(Fraction)                                      // .all | .threeQuarters | .half | .quarter (10.9)
    case split(rows: [Int]), merge(rows: [Int])                 // 10.17
    case remote(RemoteApplication)                              // one correction for a whole answer (12.4)
}
public enum FoodChoice: Sendable, Codable { case listed(String), named(String) }   // named: `Not in the database`
public enum ChoiceSource: Sendable, Codable { case shortlist(position: Int, heading: Heading), allFoods }
```

Each row of `MealState` holds:

| Field | Meaning |
| --- | --- |
| `number`, `estimated` | The row's number and its values as estimated; absent on an added row |
| `name`, `food` | The current name and, where there is one, the list food that gives its serving, kind and fat |
| `amountAtAll` | Grams at `All`, absent for `Unknown food` with no food chosen |
| `amountIsUsers` | The user set the amount (10.5 keeps it) |
| `carbohydratePerGram`, `fatPerGram` | What amount is multiplied by; absent where the row has no value |
| `removed`, `added` | 10.10, 10.12 |
| `isTyped` | The name was typed (`Not in the database`), so `food` gives only the figures and is not what the food is. Held with the name, so whatever sets the name sets it |
| `isSplit` | The row was split from the others of its food (10.17). A change of the row's food clears it, whoever makes the change |
| `setBy` | `.estimate`, `.user` or `.model(tag)`: who last set the row's name or amount |

The state also holds the fraction in effect. A row's amount is `amountAtAll × fraction`; its carbohydrate and fat are amount × the per-gram value (10.8, 5.8).

| Change | Effect on the state | Criterion |
| --- | --- | --- |
| `food`, listed | Name and food change. `amountAtAll` becomes measured volume × the chosen food's factor for the chosen method × its density, unless `amountIsUsers`; the per-gram values become the chosen food's. `setBy` is the user. | 10.5, 10.11 |
| `food`, named | Name changes; food, amount and per-gram values stay as they were. | 10.7 |
| `amount` | `amountAtAll` becomes grams ÷ the fraction in effect, so the row shows the grams entered; `amountIsUsers` is set. Clamped to 0 to 9,999 g. | 10.8, 10.9 |
| `remove`, `restore` | Sets or clears `removed`; nothing else changes. | 10.10, 11.4 |
| `keepEstimate` | Name, food, amount and per-gram values return to `estimated`; `setBy` is the estimate. The correction stays in the list. | 10.2 |
| `add` | A row after every existing one, at one serving or 100 g. | 10.12 |
| `portion` | Replaces the fraction. | 10.9 |
| `split`, `merge` | Sets or clears `isSplit` on the rows named; nothing else changes, `setBy` included. | 10.17, 11.5 |
| `remote` | Each numbered row takes the answer's name, closest food, grams and carbohydrate; its per-gram carbohydrate is the answer's carbohydrate ÷ grams and its per-gram fat the closest food's, or absent. Each further food becomes an added row holding the answer's outline. `setBy` is the model. | 12.4, 12.5, 5.8 |

Derived from the state, each by one function:

| Value | Rule | Criterion |
| --- | --- | --- |
| `totals` | Sum of carbohydrate, of mass and of fat over rows not removed that have the value; each absent when no row has it | 5.7, 5.8 |
| `estimatedTotal` | The same function over the estimate with no corrections | 11.1 |
| `corrected` | The fraction is not `All`; or some estimated row is removed, or has `setBy == .user` and another name than `estimated`; or an added row by the user is not removed; or the amounts of a food differ from the estimate. Amounts are judged by the sum over the rows of one food, merged or split, as the user sets it and the caption compares it: where the user set one of them, the whole grams of the sum against those of the estimates added up, leaving out rows a model set. `split` and `merge` alone never change it | 11.5 |
| `modelTag` | The tag of the first row with `setBy == .model` whose name, whole grams and whole grams of carbohydrate do not all equal the on-device row's | 11.5, 12.11 |
| `shown` | The rows as the pages show them, those of one food merged ([Merged rows](#merged-rows)) | 10.15 |
| `foods` | The rows not removed, one entry for each food whether its rows are merged or split; `foodNames` is their names | 10.19 |
| Row caption | Of a shown row: `N merged`, or `added` on an added row that is not merged; `estimated N g` when the row's whole grams differ from the whole grams of its parts' estimates added up, over the parts that have one; after the name, the tag of the lowest-numbered part that has one under the `modelTag` test | 10.8, 10.12, 10.15, 10.18, 12.11 |

A change followed by its opposite gives the earlier state, because the fold stores no totals (11.3).

#### Merged rows

The fold and the totals work on single rows. `MealState.shown` groups the rows for display, and nothing of a merge is stored (10.19).

```swift
extension MealState {
    /// A row of the page: one row, or those of one food.
    public struct ShownRow: Sendable, Equatable, Identifiable {
        public let parts: [Row]          // in numbered order, never empty
        public let offersMerge: Bool     // its food's rows are split (10.17)
        public var number: Int           // the first part's, and its id
        public var isMerged: Bool        // more than one part
    }
    public var shown: [ShownRow]
    public var foods: [ShownRow]                                                  // as if nothing were split
    public func shown(holding number: Int) -> ShownRow?                           // by the number of any part
    public func amounts(_ grams: Double, of row: ShownRow) -> [Change]             // 10.18
    public func merges(changing row: ShownRow?) -> [SameFood: Int]                 // 10.16; nil for `Add a food`
}
```

**The same food (10.15).** `SameFood` is a name and a database food. For a typed name the database food is left out, so one typed name is one food whatever its rows were before. A food from the database has the database's name, so its identifier decides. A food a remote model gave whole has the model's own name, and its `food` is only the closest of the food list; two such rows are one food where both are equal, so `sourdough` and `garlic bread`, both closest to bread, stay two rows. `Unknown food` with no food chosen has no `SameFood`.

**Grouping.** Rows not removed are grouped by `SameFood`, and removed rows apart from them by the same rule. A group with two or more rows marked `isSplit` shows every row by itself, each with `Merge` where the row is not removed; any other group is one shown row. So a further row of a split food stays apart beside the others, and one split row left alone merges with the next of its food (10.17). Shown rows are in the order of their numbers. `split` names the parts of the merged row; `merge` names every row not removed of the food.

**What a merged row shows.** Its name and food are the first part's. Its amount, carbohydrate and volume are each the sum over the parts that have the value, absent where none has. `foodKind` is that of the first part that has one.

**Acting on it (10.18).** `food`, `remove` and `restore` are one change for each part, in numbered order. An amount goes to the parts that have one: with the total clamped to 0 to 9,999 g, each takes the total × its grams ÷ the sum of their grams, or an equal share where that sum is 0, and the last takes what is left. The shares are not rounded, so the parts add up to the grams entered and keep their proportions through repeated steps; after `Split` each row rounds its own grams for display.

**Seen beforehand (10.16).** `merges(changing:)` gives, for each food of the rows not removed other than the parts of `row`, the number of the shown row a choice of it would join. It leaves out the food of `row` itself and each food whose rows are split.

`MealEditor` is the one `@Observable` model behind both pages. It holds a `MealState` and applies the corrections of one action through `apply(_: [Correction])`; an action on a row that is not merged is a list of one. On the review it appends them to the draft; on meal detail it calls `MealStore.append` with all of them first and updates its state when the write returns (10.1, 11.2). `state(with: [Change])` is the state with further changes that are not applied.

**Shortlist (10.3, 10.4).** `Shortlist.make(for row:, db:) -> (heading: Heading?, foods: [Food])` takes a shown row and works from its lowest-numbered part that was estimated. It takes, first, the foods the user chose in `food` corrections on recorded meals for rows with the same estimated food, most recent first, and then the row's other foods (3.8) in rank order; it drops repeats, the row's current food and foods of the other kind, and keeps five. The heading is `Recent` when every entry came from the first source, otherwise `Suggested`; an empty shortlist has no section. A further food the user chose is offered under `Recent` like any other. `All foods` lists the database's foods of the row's kind through `.searchable`, and an `Unknown food` row's lists both kinds. `FoodIndex` holds them sorted by name, once for the app: `foods(_ kind:, matching text:)` splits what is typed into words at spaces and punctuation and matches each anywhere in the name, without case or accents. `Add a food` is the same list of the solid foods.

### Meal review and meal detail

| Criterion | Mechanism |
| --- | --- |
| 9.1, 11.1 | Both pages are a `List` of the same shared elements: `OutlinedPhoto`, `TotalBlock` (total, markers, dosing's suggested-dose pill, mass line), `SignalRow`s, `FoodRow`s, `Add a food`. The review adds `SaveButton`; meal detail adds the `estimated N g` line and the capture line. `TotalBlock` draws nothing for an absent total. |
| 9.2, 9.3 | `OutlinedPhoto` strokes each area's path and draws its badge. A food with no volume has no path. Selection is view state: the selected row's areas stay clear and a dimming layer covers the rest. Foods a remote model added draw the outline held in their correction. |
| 9.10 | [The photo of merged rows](#the-photo-of-merged-rows) |
| 9.4, 10.8 | `FoodRow` shows the number, name, amount, carbohydrate, a `Stepper` and, on tapping the amount, the shared number field for whole grams, which the list scrolls to its middle, clear of the number pad and its `Done`. The page holds the open editor (`GramEditing`: the shown row, the state it was opened in and what is typed) and shows the state with the typed amount applied, so the row, the totals and `Record N g` follow the typing. Closing the editor applies what was typed as the `amount` changes of `MealState.amounts`, worked out from the state it was opened in, or none where the whole grams are unchanged; on a merged row the editor so holds the sum, and typing `1` on the way to `150` does not lose the parts' proportions. It closes on `Done` and before `Record`, any other change, another row's editor, `Save as quick-add`, `Use <model tag>` and leaving meal detail, for another page or for another app (10.1). The stepper sends the same changes for the row's amount plus or minus the serving step in grams, or 10 g. Rows are ordered by number. |
| 10.12 | `Add a food` applies `add` with `nextRowNumber` and opens the editor on the shown row that holds that number: the new row, or the merged row with the whole amount, the new part counted. |
| 10.15, 10.17 | `MealContent` makes one `FoodRow` for each of `MealState.shown`. `Split` and `Merge` are buttons of the row beneath its name and caption, on rows not removed. From the text size xxLarge the amount and stepper stand beneath the name, not beside it. Each closes the gram editor first, like any other change. |
| 10.16 | Both sheets are given `MealState.merges(changing:)` as they open. `Merges with row N` stands beneath the food's name in the shortlist and in the list of foods, searched or not, beneath `Keep <estimated name>`, and beneath `Not in the database` while the text typed is the typed name of another row. The add-food sheet of `Weighed mass` is given none. |
| 9.5 | `SaveButton` with the label `Record N g`, or `Record`, and the write below. On success the page sends `recorded` to the flow, the cover closes, and the meal's identifier is passed to the closure the app shell supplies; whether the insulin sheet opens is [dosing 8.6](../dosing/requirements.md#8.6). |
| 9.6, 9.9 | The draft lives in the flow's `review` state, in memory only. The page reads nothing from `CaptureSession`, so `Record`, `Retake` and `Discard` do not depend on the camera. |
| 9.7 | Signals and food rows come after `SaveButton` in scroll order, and the photo takes the height the first screen has left. |
| 9.8 | The stepper is on the row; choosing a shortlist entry closes the sheet; `Portion eaten` is an inline `Picker` in the page's `Menu`. |
| 10.3 | Tapping a row presents `ChangeFoodSheet` with `.pageSheet`, for the shown row. `Keep` is left out for a merged row (10.18). While its search field holds a word, the list has `Not in the database` and then the foods found, so that they are above the keyboard; the shortlist, `Keep` and `Remove` return when the search is cleared. |
| 10.13, 11.2 | The menus hold the entries the requirements list. `Weighed mass` is a slot the training spec fills. |
| 10.14 | `Save as quick-add` shows an alert with one text field, filled by `QuickAddName.make(_:)` from `MealState.foodNames`, which gives at most 40 characters, and calls the Records preset store. The alert's `Save` is disabled while `Presets.validated` refuses the name, as in the preset editor. The menu entry is disabled when the total is absent or outside 1 to 999 g. |
| 11.2 | `Delete` calls `RecordDeletion.delete` for the meal's event and pops the page. |
| 11.3 | Both pages, the Records row and the Graph row read the meal through database observation ([records 1.4](../records/requirements.md#1.4)). |
| 6.5 | The pages pass the tier to dosing's pill and use it nowhere else. |
| 10.19 | The event's food names, `Save as quick-add`, a note's foods and the weighed-mass sheet read `MealState.foods`. |

#### The photo of merged rows

`PhotoOutlines` traces each food by itself once, as the page is made. `OutlinedPhoto` takes `MealState.shown`, and when the parts of its rows change it traces each merged row over the classes of its parts, keeping the result until they change again. A single row uses its food's own areas, so `Split` brings back each part's outline and number.

| Matter | Rule |
| --- | --- |
| Number | Each area's badge has the shown row's number |
| A part a remote model outlined | Its outline is a polygon and has no pixels in the mask. A row with such a part strokes the union (`Path.union`) of its areas and polygons, so parts that touch have no line between them; each keeps its badge |
| Tap | The mask's class under the touch gives the part. Where the mask has no food there, the last polygon that contains the point does. No part clears the selection |
| Selection | The number of the part tapped. The shown row that holds it is the selected one, so a row stays selected as it merges, and after `Split` the part that was tapped is |
| Line between parts | While a merged row is selected, each part's own outline is stroked as well, thinner than the outline of the whole, so the line where two parts meet shows. It is not drawn otherwise. The parts keep the one number |
| Dimming | One path filled by the even-odd rule. It starts as the photo, and each area, from the top one down, is added where the path does not yet have it as it should be, read at the area's badge: clear for the selected row, dimmed for any other. A food enclosed by the selected row is so dimmed, and a part of the row within that food is clear |
| Removed | A removed shown row is drawn dimmed, as its row is |

The photo's accessibility value is `outlined 1 3 4, selected 1`: the number of each shown row that has an outline, once each and in order, and the selected row's number or `none`. While the selected row is merged, `, 2 parts` follows, with its number of parts. A `FoodRow`'s identifiers end in the shown row's number, and `FoodSplit.<n>` and `FoodMerge.<n>` are the two buttons. The caption is part of the label of `FoodRow.<n>`, and `Merges with row N` is the accessibility value of the food's button, whose label stays the food's name.

### Recording a meal

`MealDraft` is the estimate, its masks, the capture input, the corrections made in the review and the remote record. `MedataKit.recordMeal(_ draft:, extras:)` is the write behind `Record`:

1. The meal's identifier is the attempt's ([training 11.3](../training/requirements.md#11.3)). Write each artefact with `ArtefactStore.write`; a failure is logged and the write goes on (8.4).
2. In one database transaction: insert the meal event through `Records` with the top-down photo's `takenAt` as its time, call `MealStore.insert(draft, event:, db)`, and run `extras`, through which training adds a weighed record ([training 13.4](../training/requirements.md#13.4)).
3. If the transaction throws, call `ArtefactStore.deleteAll(meal:)` and rethrow; `SaveButton` keeps the review open and shows the failure ([platform 6.16](../platform/requirements.md#6.16)).

Before step 1 nothing about the estimate is on disk (8.5). A meal is deleted only through `RecordDeletion.delete` ([records design](../records/design.md)): the event's delete cascades to every table below, and the meal's files and what developer mode collected about it are removed after the commit (8.8).

```swift
public struct MealStore: Sendable {
    public func insert(_ draft: MealDraft, event: UUID, _ db: Database) throws
    public func append(_ corrections: [Correction], to meal: UUID) throws  // all in one transaction; also updates the event's summary
    public func meal(_ id: UUID) throws -> RecordedMeal?                   // estimate, corrections, remote record
    public func observe(_ id: UUID) -> AsyncStream<RecordedMeal?>
}
```

`insert` and `append` also write the meal's row summary to its event, through `EventLog.insert` and `update`: the displayed total, or NULL, as `value`, and the plate mass, `MealState.foodNames`, `corrected`, the model tag and the tier as `detail` keys, computed from `MealState`. The Records row, the Graph and dosing read the event; none of them folds corrections (8.7, 11.5).

**Observers.** `AttemptObserver` has five calls. The capture flow awaits `attemptStarted(_ input: CaptureInput, context: AttemptContext)` before anything of the estimate runs, the model host's request included, and sends one of `attemptFinished(_ record: AttemptRecord)`, after the result is on screen, and `attemptCancelled(attempt:)`, from the estimate's task once it is cancelled. `started(_ stage: String, attempt:)` is synchronous and comes before each stage runs, from `Estimator.run(_:onStage:)`, and before the remote request, as `remote`. `mealRecorded(attempt:)` follows `Record`. `AttemptRecord`, the one value training's recorder and replay take ([training design](../training/design.md)), holds the `CaptureInput`, the `ModelOutputs`, the `EstimateOutcome`, `choosable` (the methods, and the blends of the order, that could have been chosen), each stage's duration, the remote record, the least memory left to the app, and `context`: the food database's bytes and edition, the estimate order used, the food-list version and the build stamp. `Estimator.context` is that value for the next attempt. Training's collectors conform; a throw from one is logged and dropped (product rule 14).

### Remote estimation

`Estimation` builds the request, validates the answer, keeps time and records. `RemoteEstimation` only carries the request to a provider. `Estimation` reaches it through a protocol the app injects, so the module table holds.

```swift
public protocol RemoteEstimating: Sendable {
    func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply
}
public struct RemoteRequest: Sendable, Codable {
    public var wordingVersion: String
    public var instructions: String            // fixed text for that version, with the food-list names
    public var image: Data                     // JPEG, no metadata
    public var path: CapturePath
    public var foods: [NumberedVolume]         // number and cm³; empty after a refusal
    public var scaleAtSurface: Double?         // mm per pixel; absent after a refusal
}
public struct RemoteReply: Sendable {
    public var outcome: RemoteOutcome          // answered | invalid | rate_limited | refused | network_error
    public var body: String?                   // the model's answer text
    public var reportedModel: String?
    public var inputTokens: Int?, outputTokens: Int?
    public var reason: String?                 // the provider's words for `refused`
}
```

| Criterion | Mechanism |
| --- | --- |
| 12.1 | `RemoteRunner.due(settings:outcome:)` is true when the switch is on, a key is stored for the selected entry's provider, and the outcome is an estimate, a refusal with `allowsRemoteWithoutVolumes`, or a failure. The runner is called once per attempt and has no retry. |
| 12.2 | `RequestImage.render` decodes the top-down photo, draws it upright with the outlines and badges from the same `Outlines` paths the review draws, for each food with a measured volume, scales it to at most 1,568 px on its longest side and encodes a JPEG with no metadata. `scaleAtSurface` is per pixel of that image. The request has no field for a food name, mass or carbohydrate. |
| 12.3 | The answer is JSON: `foods`, each with `number`, `name`, `closest` (a food-list key or null), `grams`, `carbohydrate`; and optional `added`, each with the same but no number and an `outline` of at least three points, each an `x` and a `y` in the unit square of the image sent, which `RemoteRunner` turns back to the photo as it is kept. `RemoteAnswer.validate` rejects anything that does not parse, a number that was not sent or is missing or repeated, an empty name, a `closest` outside the food list, and grams or carbohydrate that are not finite, are negative, exceed 9,999 or have carbohydrate above grams; and an answer that names no food. |
| 12.4 | `MealDraft.apply(answer:, way:, by:)` appends one `remote` correction. `RemoteApplication.decide` says whether it is called before the review appears, and in which way. |
| 12.6 | The answer becomes a correction; no code path from it reaches the masks, the `VolumeResult`, the confidence or the degraded mark. |
| 12.7, 13.10 | The runner races the send against the timeout read at the shutter tap. At the timeout it cancels the send and returns `timeout`; a cancelled send's result is dropped. The flow shows `estimating(remote(tag))` meanwhile and then the on-device result. |
| 12.8 | After a refusal or a failure the request has no volumes and no scale. A failure's `partial` is the estimate before anything is measured: the path, the tilts, the build's versions, the models that answered, and a mask that is background everywhere, at the segmenter's mask size, so that the meal is stored as any other. A photo that cannot be read cannot be drawn for the request, so none is sent and the error stands. A valid answer, whose foods are all in `added`, builds an `Estimate` with rows of origin `remote`, no volumes, no confidence, no tier and the degraded mark `measurements`, and the one `remote` correction, `whole` and applied by `order`, that holds their tag and outlines; its rows have no `estimated` values to return to, so `Keep` is not offered. Any other result leaves the refusal or the error. |
| 12.9 | `RemoteRecord`, in the `meal_remote` table below. Time taken is measured by the runner. |
| 12.10 | Only `RemoteRunner` holds a `RemoteEstimating`, and only `CaptureFlow`'s `startRemote` effect calls it. |
| 12.11 | The tag is copied from the selected entry into the record and the correction when the answer is made. |
| 13.5 | A client sends the entry's identifier verbatim and has no fallback. A reply's `reportedModel` is that identifier, alone or followed by `-` and a date (`YYYY-MM-DD`), which names a dated version of the same model; any other reply is `invalid`. |

Each `ProviderClient` is given its key when it is made: the app reads it with `Credentials.get` (`CredentialKey.remoteAnthropic`, `.remoteOpenAI`), and training's tool on the Mac reads it from the environment. It sends to the provider's own endpoint with no device or user identifier ([platform 2.4](../platform/requirements.md#2.4)) and follows no redirect, so the key and the photo go to no other address (12.1); a redirect is a `networkError`. `NoRedirects` is the one session delegate for this and the model host. It maps the provider's errors to a `RemoteOutcome`. A rejected key and a failed payment are `refused`. The client also carries the food lookup's request, of text with no photo ([lookup design](../lookup/design.md#online)).

### Settings

| Criterion | Mechanism |
| --- | --- |
| 13.1 | Settings › Capture holds one `Picker` bound to `capturePath`. |
| 13.12 | Below it, `Estimate order`: a `List` of the methods in the build's method table (`StandardVolume.table`) in the order in effect, with `.onMove` and an always-active edit mode so rows drag without a further tap, and a `Reset` button that removes `estimateOrder`. Moving a row writes the whole list. |
| 13.2 | `remoteEstimation.on`, default false. It is read at the shutter tap only. |
| 13.3, 13.4 | `remote-models.json` decodes to `RemoteModelList`: entries with `id`, `provider`, `modelIdentifier`, `displayName`, `tag` and `isDefault`; a file that does not mark exactly one default is refused. The screen shows a `Picker` over it and a `SecureField` per provider, written with `Credentials.set` when the field is committed. `remoteEstimation.model` keeps the selected entry's `id`. |
| 13.6 | The screen shows `A key is needed` when `Credentials.get` returns nil for the selected entry's provider. |
| 13.7 | A `refused` reply stores its `reason` under `remoteEstimation.lastRefusal`; an `answered` reply clears it. The screen shows it while present. |
| 13.8 | `RemoteEstimationStatus` (on, provider name, display name) is what the Settings row and About read. |
| 13.9 | `obliqueTiltUnlocked`, default false, shown in the Developer screen's slot. `CapturePage` passes `DeveloperMode.isOn && obliqueTiltUnlocked` to the gate. |
| 13.10 | `remoteEstimation.timeout`, default 15, a `Stepper` from 5 to 60 in steps of 5. |
| 13.11 | `depthSensorOff`, default false, in the Developer screen's slot; read by `CaptureSession` when it starts. |
| 13.13 | `modelWait`, in seconds, default 30, in the Developer screen's slot: one `Picker` labelled `Model wait`, in the list's own style, over the five values. |
| 15.2 | `modelHost.on`, default false, and `modelHost.address`, in the Developer screen's slot; read at the shutter tap. |

## Data Models

### Tables

The `Estimation` schema function creates these. Every table's `event` column references `event(id)` with `ON DELETE CASCADE`, and is the first column of that table's primary key, so each cascade is an index lookup. All are `records` in `SchemaCatalogue`. Text columns hold the raw values named; a column with no value is `NULL`, never 0 (product rule 10).

| Table | Columns |
| --- | --- |
| `meal` | `event` (key; also the attempt's identity), `path`, `chosen_method`, `estimate_order` (JSON: the path's entries as read, with any blend's weights and whether the user set it), `carbohydrate`, `plate_mass`, `fat` (totals as estimated), `confidence`, `tier`, `segmentation_factor`, `geometry_factor`, `tilt_deviation_top`, `tilt_deviation_oblique`, `tier_bound`, `surface_kind`, `surface_source`, `surface_residual`, `depth_coverage`, `depth_scale_factor`, `own_scale`, `own_scale_reliability`, `stereo_points`, `degraded`, `unsupported_liquid`, `stub`, `food_list_version`, `food_database_edition`, `build_stamp`, `segmenter_input_side`, `photo_width`, `photo_height` |
| `meal_model` | `event`, `role` (`segmenter`, `reconstruction`, `depth_completion`), `source`, `version` |
| `meal_factor` | `event`, `name`, `value`: one row per named confidence factor |
| `meal_food` | `event`, `number`, `origin` (`device` or `remote`), `food` (list key or `NULL`), `name`, `kind`, `volume` (measured, chosen method), `mass`, `carbohydrate`, `protein`, `fat`, `fibre`, `energy`, `density`, `composition` (JSON: the density and per-100 g values used, each with its source), `note` |
| `meal_food_method` | `event`, `number`, `method`, `volume`, `factor`, `status`, `device_verified`: one row per food per method worked out |
| `meal_food_other` | `event`, `number`, `rank`, `food`, `thousandths` |
| `meal_correction` | `id`, `event`, `sequence`, `at`, `author`, `kind`, `row` (`NULL` for `portion`, `remote`, `split` and `merge`), `payload` (JSON of the `Change`) |
| `meal_remote` | `event` (key), `provider`, `model_identifier`, `tag`, `wording_version`, `sent_at`, `duration_ms`, `input_tokens`, `output_tokens`, `answer` (the answer text), `outcome`, `applied` (`order`, `user` or `NULL`), `way` (`whole`, `named` or `NULL`), `reason` |

`meal`, `meal_model`, `meal_factor`, `meal_food`, `meal_food_method` and `meal_food_other` are written once by `insert` and have no update statement in the module (8.6). `meal_correction` is insert-only. `meal_remote` is written once; `applied` is part of that write for a review, and no later path changes it.

Because an action on a merged row is one correction for each part, whatever reads corrections row by row reads it as it reads any other: `recentChoices`, and `derive` and `remote-score` on the Mac, which pass over `split` and `merge`. The weighed-mass sheet lists each food once, under the row's `weighedAs`: the typed name, or else its database food, or else its name. `derive` joins the food's grams to the volume of all of the food's regions, and `benchmark` joins them to all of its rows, so a food weighed once is one sample and one line. In the benchmark's table of foods missed, a food counts as `unknown` only where every estimated row of it was `Unknown food`.

Methods, models and confidence factors are rows, so their number is not fixed by the schema.

### Artefacts

Written through `ArtefactStore` under the meal's identifier (8.3).

| Name | Contents |
| --- | --- |
| `top.heic`, `oblique.heic` | The photos as captured and encoded once, after card blanking (4.16) |
| `top.depth`, `oblique.depth` | A 16-byte header of width, height and two reserved `UInt32`, then row-major little-endian `Float32` millimetres, then one confidence byte per pixel |
| `top.mask.png`, `oblique.mask.png` | 8-bit greyscale PNG; each pixel is the class's food-list index |
| `card.json` | The card's four corner positions in top-down photo pixels, where a card was found |

A page asks `ArtefactStore.url(meal:name:)`: with no photo `OutlinedPhoto` shows its placeholder, and with no mask it shows the photo alone (8.4).

### Settings and bundled data

| Store | Keys or file |
| --- | --- |
| `UserDefaults.standard` | `capturePath`, `remoteEstimation.on`, `remoteEstimation.model`, `remoteEstimation.timeout`, `remoteEstimation.lastRefusal`, `obliqueTiltUnlocked`, `estimateOrder`, `depthSensorOff`, `modelWait`, `modelHost.on`, `modelHost.address` |
| Keychain | `CredentialKey.remoteAnthropic`, `.remoteOpenAI` |
| `Resources/` | `Segmenter.mlpackage`, `Reconstruction.mlpackage`, `DepthCompletion.mlpackage`, `FoodDatabase.json`, `estimate-order.json`, `remote-models.json` |

## Error Handling

| Condition | Behaviour |
| --- | --- |
| A refusal of section 7 | `refused` state with its chip and hint; logged as `estimate.refused` |
| Any other throw in `runModels` or `estimate` | The remote request where one is due (12.1); otherwise, or with no valid answer, `refused(.error(kind))` with the `error` pair; logged as `estimate.failed` with the kind (7.2) |
| `OtherFoods` throws | Empty list; the estimate proceeds (3.8) |
| An artefact write fails | Logged; the meal is recorded without it (8.4) |
| The `Record` transaction fails | Artefacts removed; the review stays open with `Couldn't save` |
| A correction's write fails in meal detail | The state is not changed and the page shows `Couldn't save` beneath the row, and none of an action's corrections is stored; beneath the shown row that holds the first row named, for a merged row, `Split` and `Merge`; beneath `Add a food` where the food could not be added, and beneath the total for `Portion eaten` |
| Remote timeout, failure or invalid answer | The on-device result shows with no error; the outcome is in the remote record (12.7) |
| An observer throws | Logged and dropped |
| The segmenter, the food database, or a shape model that is present fails its load checks, or the build has no segmenter or no food database | The capture surface shows the `error` pair on opening and the shutter is disabled. A build with no reconstruction model, no depth-completion model or neither is not a failure |
| The segmenter throws on the live view, as one whose weights are damaged does at its first prediction | The `error` pair over the camera and the shutter disabled, until a run succeeds; logged as `capture.unavailable` (Q67) |
| In an estimate, a shape model fails to load, throws or passes its limit | The estimate goes on without it (7.7); `model.end` is logged with the result and the time |
| In an estimate, the segmenter fails to load, throws or passes its limit | `estimate.failed` is logged with `segmenter.failed` or `segmenter.timeout`; the remote request is sent where one is due (12.1), and otherwise, or with no valid answer, `refused(.error(kind))` |
| The model host is refused, fails or is late | The bundled model runs; logged; nothing shown (15.6) |
| `estimate-order.json` is absent or does not decode | The default order for every path; logged once at launch |

## Risks and Assumptions

- Risk: Core ML on the neural engine does not give bit-identical scores for the same photo on the same phone | Verify: device check 1 below | If wrong: `CoreMLSegmenter.configuration` is set to CPU only and 14.3 is measured again.
- Risk: the torch cannot be held on while the AR session runs on every supported phone | Verify: device check 4 | If wrong: the torch is set through the capture device ARKit exposes after each session start.
- Risk: the `research` segmenter was trained on upright images and loses accuracy on sensor-orientation input | Verify: device check 2 | If wrong: `Letterbox` turns the photo upright first and `FoodMask` records the turn; geometry stays in sensor coordinates.
- Risk: the tracked camera positions are not accurate enough at 25 to 50 cm for `stereo` and for the oblique carve, so points are misplaced and the carve removes real food | Verify: on the first 2-view captures with a card, replay reports the distance between the top-down card's corners projected into the oblique photo and the card seen there, and the spread of the `stereo` factor against the `card` factor | If wrong: the oblique outline is grown by the measured projection error before the carve, and `stereo` stays below `card` in the order.
- Risk: `StereoPoints` places fewer than 20 points on plain or glossy food | Verify: the count recorded on every 2-view meal, reported by the benchmark | If wrong: the search is replaced by a learned matcher behind the same function, whose output is recorded in the same blob.
- Risk: no single-photo model gives a usable shape at plate distance without training. On 13 captures from the `research` corpus the three published models tried, each sized by the sensor, gave a median volume 40 to 80 % away from the sensor's, against 7 % for the depth-completion model (Q42) | Verify: reconstruction evaluation on corpus captures with depth ([training 16.4](../training/requirements.md#16.4)) | If wrong: `scaled`, `card`, `stereo` and `own` stay recorded and unchosen on phones with depth, and a phone without depth is served only as well as the model allows until a trained one replaces it.
- Risk: a shape model exceeds 30 seconds or the app's memory on the reference device; the reconstruction model is the likelier of the two, being the larger network. On the CPU, with the camera off, Depth Pro 2 L takes 8 to 11 s and at most 1.18 GB in the phone runner, and depth completion 1.6 to 2.0 s in the app. In the app the whole estimate takes 8 to 16 s with the camera off (18 estimates). With the camera on, four estimates of one plate took 16 to 22 s, of which Depth Pro 2 L was 13 to 19 s, and left at least 1.11 GB | Verify: device checks 9 and 15, as soon as the package exists | If wrong: the export's input size is reduced ([training 16.2](../training/requirements.md#16.2)); if it still cannot run, the build carries no reconstruction model and the rules for that case apply.
- Risk: summing from the pixels over-reads a tall food seen from the side, because its wall adds points beyond its footprint; a simulated box 10 cm off the axis read 5 to 6 % high | Verify: device check 19, with the box off-centre | If wrong: a cell's height is taken from the points nearest the plane's normal through it.
- Risk: the `card` factor reads the reconstruction at the card's pixels, which are blanked grey before any model sees the photo | Verify: replay of the first 2-view captures with a card and depth, comparing the `card` factor with the `scaled` one | If wrong: the factor is read from the surface pixels beside the card instead.
- Risk: Vision's rectangle detector misses a card on a patterned table, or returns a plate mat | Verify: device check 16 | If wrong: `CardPose`'s checks already reject a wrong rectangle; a missed card leaves `card` not worked out, and its face unblanked in the photo, which check 16 counts.
- Assumption: ImageIO decodes one HEIC to the same pixels on the phone and the Mac closely enough for [training 8.2](../training/requirements.md#8.2). Replay with a bundle's own models reads the recorded scores, so the assumption matters only when a model is run again.

## Testing Strategy

Package tests use Swift Testing and run on macOS with `swift test`. Fixtures are synthetic score arrays and recorded `CaptureInput` and `ModelOutputs` values; the pipeline's tests use a test double for the volume step, `FixedVolumes`, that returns a `VolumeResult` given to it, and `StandardVolume`'s own tests use rendered scenes: a plane with a solid of known volume on it, seen through a pinhole camera at a stated pose.

| Area | Tests |
| --- | --- |
| Geometry | `RigidTransform.inverse()` composed with the original is the identity for rotated poses; `between` of two downward poses 25° apart gives 25°; the ARKit initialiser converts metres and flips axes; `Tilt` is 0° looking down and 25° at the oblique target; `Tilt.deviation`, in each of the four orientations, is (0, 0) on each target, gives `along` +10° for the screen's top edge raised 10° past the target and −10° for it lowered, `across` −10° for its right edge raised 10° and +10° for the left, and a length within 0.1° of `Tilt.degrees` for the top-down target up to 15°. |
| `ShutterGate` | One case per row of the table in section 2, each boundary included (25 and 50 cm, ±15°, 750 ms); the failing list keeps the table's order; the card row applies only in 2-view, top-down, with no depth sensor; the unlock removes only the tilt row. |
| `CaptureFlow` | One test per row of the transition table; each stage maps to its step text. A property test drives it with seeded random events and checks: at most one `takePhoto` between `live` states; no `startEstimate` while the gate fails; `closed` or `leftForeground` in `estimating` always ends in `live(topDown)` with nothing held; `cameraStopped` leaves an estimate that has its photo as it was; every blocked tap yields exactly one `logBlocked`. |
| `Letterbox`, `CoreMLSegmenter` | Padding equals normalised black; a row-padded output array is read through its strides; a model with no version, one class too few or another food-list version is refused; a file with its weights removed passes its load checks and throws at its first prediction; two first predictions at once load it once. |
| `FoodFinder` | Two foods that touch both staying; the 5 % boundary; a small food inside another merged; a small food in two areas going to two neighbours; an isolated small area staying; the only food never merged; each 2-view case of step 3, and two photos left alone where either has two foods; unsupported liquid giving no food; the same input giving byte-equal masks. |
| `OtherFoods` | Five at most, same kind only, the food itself excluded, background never ranked; a thrown error gives an empty list and an estimate. |
| `FoodDatabase` | Every food-list entry present with every value and source; the further foods after them, by name, each with a density and a source for it, no id twice, and none for a class number past the food list; every composition source names a record; energy of the food list's foods is within 3 % or 4 kJ of 17 × protein + 37 × fat + 16 × carbohydrate, as CoFID works it out, beer and wine apart for their alcohol; a file for another food list fails to load. |
| `Estimator.estimate` | Run twice on one fixture, the encoded outcomes are byte-equal; a recorded phone fixture gives the recorded total to 1 g; an `Unknown food` capture gives one row with volume and no mass; a fixture whose `FixedVolumes` names an unfamiliar method and five methods is recorded whole; with depth and neither shape model, a 1-view and a 2-view capture each give an estimate by `depth` that records the segmenter alone, and without usable depth each is refused `noSurface`. |
| `MealState` | Each row of the change table; the fraction replaces and never compounds; an amount set under `½` shows as set; a change then its opposite restores the totals; `corrected` and `modelTag` for each case of 11.5 and 12.11; totals absent when no row has a value. A property test applies seeded random corrections, `split` and `merge` among them, and checks that the estimate's values never change, no amount is below zero, every row is in exactly one shown row, the shown amounts add up to those of the rows, and the totals are the same with every `split` and `merge` left out. |
| Merged rows | Two rows merge by a change of food, `add`, `restore`, a named and a whole answer, and one typed name over two different foods; two names with one closest food do not, nor do a typed and a listed food of one name, `Unknown food` rows, or a removed row with one that is not. The number, name, sums and caption, with a part that has no amount. `split` then `merge`; a split row changed to another food and back; a further row of a split food. A change of food takes each part from its own volume. An amount shared in proportion, equally from 0 g, under a fraction, over a part with no amount, and adding up. `merges(changing:)` agrees with what the choice then does. Amounts are `corrected` by the sum over a food's rows, and `split` and `merge` never change `corrected`. |
| `Outlines` | Two classes that touch traced together are one area with one badge; apart they are two; one class gives what it gives by itself. |
| `Shortlist` | Recent before suggested, most recent first, five at most, same kind, the heading rule, the empty case; a merged row takes its lowest-numbered estimated part's. |
| `FoodIndex` | Every food of the kind by name for an empty search; words in any order and in any case; names that begin with the first word before the rest; no food of the other kind. The search by whole words is the [lookup's](../lookup/design.md#matching-words). |
| `MealStore` | Insert then read gives an equal value, `split` and `merge` included; two corrections appended of which the second fails leave neither, and the event as it was; the event names a food once, merged or split; a failed transaction leaves no row; deleting the event leaves no row in any table; no update statement exists for the as-estimated tables (a test scans the module's SQL). |
| `DepthUse` | Coverage counts only highest-confidence pixels; 0.30 is usable and just under is not; no sensor, no depth map and `Depth sensor off` each give not usable. |
| `RestingSurface` | A tilted plane is recovered to 0.1 mm and 0.1°; a plate on a table gives the plate, not the table; a ring with four empty sectors falls to the outer ring and reports `surrounding`; neither ring sufficient gives `noSurface`; a residual of 20 mm passes and just above refuses; outliers on 20 % of the ring do not move the plane by 1 mm. |
| Scale | `scaled` recovers a known factor from a reconstruction shrunk by it; `CardPose` recovers a card's plane at 25, 35 and 50 cm and at 20° of tilt to 1 mm, and rejects a square, a tilted card and one cut by the frame; `stereo` recovers a known factor from 20 points and is not worked out from 19. |
| `StereoPoints` | Two rendered views of a textured plane and box, 25° apart: at least 20 points, the median of depth ÷ true depth within 0.1 % of 1 and no more than 1 point in 100 over 2 % off; a corner whose patch is out of the oblique photo at some depths and in it at its own is placed; a corner whose true match is hidden, with a lookalike on its line, is not placed; a second camera tilted 25° less than 50 mm from the first places none; a blank scene places none; the same input gives byte-equal output. |
| `HeightGrid` | A hemisphere, a box and a cone on a plane under the lens each give their volume to 2 % from 25, 35 and 50 cm, and a box 10 cm off the axis to 8 %; two touching foods share no cell and sum to the whole; nothing below the plane counts; in 2-view a box wider than its oblique outline loses exactly the part outside it; a food absent from the oblique mask keeps its 1-view volume and is noted. Property tests over seeded random scenes: the carve never increases a volume; in 1-view, scaling the depth image, its factor and the cell size together by k multiplies every volume by k³; the same input gives byte-equal volumes. |
| Methods | Each row of the method table: worked out and chosen exactly when it says, for depth usable and not, 1-view and 2-view, card present and not; `depth` falls back only at food pixels with no reading, to `scaled` and, with no reconstruction, to the sensor's own distance, with no point where there is none, and coverage is the same for both; `own` may be chosen at the threshold and not just below. |
| `EstimateOrder` | The default when the file or the path is absent; the user's order replaces it for both paths, drops blends and remote entries, and appends methods it lacks; the first allowed entry is chosen and remote entries are passed over; a method outside the order is recorded and never chosen; a blend needs all its methods and gives their weighted mean of calibrated volumes; each refusal of the volume step in its order. |
| `StandardConfidence` | Each row of the table of 6.2 at its boundaries; the tier from a bound at 10, 20 and 40 g and from the value at 0.75, 0.50 and 0.20; a remote answer applied takes its entry's bound or no tier. |
| `RemoteApplication` | Applied before the review only with an entry above the chosen method, in the higher entry's way; held otherwise; `Use` takes the higher entry's way, or whole with none. |
| `ModelProvider`, `HostModels` | Stub outputs give a recordable estimate with every source `stub`; a public address is refused; a late, partial or invalid answer falls back per model and records `bundled`; the request holds only photos, depth and lens parameters. |
| Card blanking | The encoded top-down and oblique photos have one flat value over the card's area; with no card found the photo is unchanged. |
| `RemoteAnswer.validate` | One case per rejection rule, and the smallest valid answer. |
| `RemoteRunner` | Not due with the switch off, with no key, and after a refusal that does not allow it; a reply after the timeout is dropped and recorded as `timeout`; one send per attempt; a reply from the entry's identifier or a dated version of it is taken and one from any other model is `invalid`; the request after a refusal has no volumes and no scale; the encoded request contains no food name, mass or carbohydrate. |
| `ModelWait` | 30 seconds with developer mode off, whatever is stored; the stored value with it on, and 30 seconds where none is stored; a change reaches the next run; while a shape model that ran out of time still runs, the next is `busy`, in the same capture and in the next, and starts again once it has returned. |
| A model that does not answer | For each shape model, failed, late and busy: with usable depth a 1-view and a 2-view capture each give an estimate by `depth`, equal to that of a build without the model, and the run's result is recorded; with no usable depth and no reconstruction the refusal is `noSurface`. A late segmenter ends the estimate with `segmenter.timeout`. |
| Remote after a failure | Due after `segmenter.failed` and `segmenter.timeout`; a valid answer gives a degraded meal that is recorded and read back; no answer leaves the error; nothing is sent for a photo that cannot be read. |
| `ProviderClient` | Against a stubbed URL protocol: each provider error maps to its outcome; a redirect is not followed and nothing reaches the address it names; the key never appears in a log line. |

App tests run on the simulator with a Debug stub build.

| Area | Tests |
| --- | --- |
| Review (UI test) | The four jobs of 9.8 within their interaction counts; `Record` closes the cover and the meal is in Records; `Retake` and `Discard` leave no row and no file; a throwing write keeps the review open; grams typed with no `Done` are what `Record` shows and writes, and stay when another row's editor opens; `Save as quick-add` cannot be saved with an empty name or one of 41 characters; choosing a food marked `Merges with row 1` leaves one row with the sum, tapping either area selects it, and `Split` and `Merge` take it apart and join it; `Add a food` of a food already there opens the editor on the merged row. |
| Meal detail (UI test) | Each correction changes the Records row without a reload; remove then restore returns the total; grams typed with no `Done` are written on leaving the page and on leaving the app; a food that cannot be added shows `Couldn't save` beneath `Add a food`; a merged row's amount writes a correction for each part, and one that cannot be written changes nothing and shows `Couldn't save` beneath the merged row; `Delete` removes the meal's directory. |
| Layout | At the reference device's size, the review with four foods and every signal shows the photo, total, pill, mass line and `Record` without scrolling (9.7). |
| Settings (UI test) | The path set in Settings shows on the capture surface and survives a relaunch; a method dragged to the top of `Estimate order` is the chosen method of the next stub capture, and `Reset` restores the default; the timeout steps from 5 to 60; the key notice shows and clears; `Model wait` shows only with developer mode on, starts at 30 seconds, and keeps the value chosen over a relaunch. |
| Stub meal | A stub capture is recorded with the stub flag and shows `Placeholder estimate` in meal detail only. |

Checked on the phone once the app is built:

1. The same stored photo segmented ten times gives identical scores.
2. Segmentation of one plate in portrait and in landscape.
3. The segmenter takes no more than 250 ms a photo (14.3), measured from the `segment.top` log lines over 20 captures.
4. The torch stays on through both photos of a 2-view capture and is off on reopening (1.2).
5. The preview holds 30 frames a second with the live segmenter running, by Instruments' frame-rate track over one minute (14.1).
6. The estimating state appears within 100 ms of the tap, from a 240 frames-a-second recording of the screen (14.1).
7. The camera indicator goes out within 200 ms of closing the surface and of leaving the app; returning restores the preview (1.8).
8. With remote estimation on and a timeout of 5 seconds, the review appears no more than 5 seconds after the last on-device stage ends, from the `stage.end` lines (14.2).
9. With developer mode off, 20 estimates in a row on each capture path, depth used and not used, complete without the system ending the app; the peak memory and the least memory left to the app (`os_proc_available_memory`) are reported for each path, by Instruments' allocations track (14.4).
10. An estimate completes in aeroplane mode (14.5).
11. Distance reads within 2 cm of a tape measure at 25, 35 and 50 cm, with food off-centre in the frame (1.5).
12. Locking the phone during the review, then `Record`, records the meal (9.9).
13. A bundle pulled from the phone replays on the Mac to the recorded total ([training 8.2](../training/requirements.md#8.2)).
14. With a real key: an answer inside the timeout, a timeout at 5 seconds, and a rejected key showing its reason in Settings (12.7, 13.7).
15. Each shape model takes no more than 30 seconds, from its own start and end lines inside `volume.prepare` over 20 captures, and the estimating state names each step as it runs (14.6, 2.5). With developer mode on and `Model wait` raised, one that takes longer is waited for up to that time, and the Estimation log shows its time or that it ran out of time (14.7).
16. Ten 2-view captures with a card on different tables: the card is found, both stored photos show it blanked, and `card` is worked out (4.15, 4.16).
17. With `Depth sensor off`, a capture stores no depth and works out no depth method; in 2-view the shutter asks for the card (13.11, 2.1).
18. With `Model host` on and the Mac serving, the estimate records `host`; with the Mac off it records `bundled` within 10 seconds and shows nothing (15.6).
19. A box of known size measured by every method in 1-view and 2-view, with the volumes read from the estimation log.
20. Opened by the small widget's 📷, the Capture control and Siri, from a cold start and from the background: the live camera shows once the app is in the foreground, it stays upright and undistorted as the phone turns between portrait and landscape, the session is not interrupted, and the console holds no `Rendering a window … requires it to be in a foreground scene` line (1.9, 14.1).
21. Tipping each edge of the phone up in turn, in portrait and in landscape, moves the level's bubble toward that edge, and the bubble sits at the centre with the ring green when the phone is level, and at 25° forward for the oblique photo (1.3).
22. A symbolic breakpoint on `-[UIApplication statusBarOrientation]` and `-[UIApplication isStatusBarHidden]` stops in no Medata frame while the capture surface opens, runs and closes.
23. Control Centre opened and closed during an estimate leaves the estimate running to its review; going to the Home Screen during one abandons it, and the live camera shows on return (1.8, 2.7).
24. With the build's own model files, the app opens to Home as fast as a stub build does, and Instruments' Core ML track shows no model loaded before the capture surface opens.

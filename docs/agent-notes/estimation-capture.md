# Estimation: the capture surface

How `specs/estimation/tasks.md` tasks 15–17 (phase `Capture surface`) and 24 (the 2-view capture) are built, and what is not obvious from the code. Package sources: `Packages/MedataKit/Sources/Estimation/Capture/` (`ShutterGate`, `CaptureFlow`, `FoodDistance`, `LiveRate`, `LiveSegmentation`, `CardBlanking`). App sources: `Medata/Pages/Capture/`. The estimator itself is in [estimation-estimate.md](estimation-estimate.md).

## Shutter gate and flow (package)

- `ShutterGate.failing` returns the failing conditions in the table's order; the first names the chip. A nil distance (nothing measured) fails as `tooFar`. `noFood` applies to the top-down photo only, `tilt` to the oblique only (unless unlocked), `noCard` to the top-down of a 2-view capture on a phone with no depth sensor.
- `CaptureFlow` is a value type; `handle(_:)` returns effects and calls nothing. A tap in `taking` is blocked as `busy` (logged, chip `wait`); a tap in any state but `live` and `taking` is ignored and logs nothing, which is why the shutter is hidden while estimating.
- `refused` carries the `CapturedFrame` it is about, not only the photo bytes, so the overlay can draw it upright with the frame's display orientation.
- `estimating` starts at the tap on the last photo, before the photo arrives (`input` nil until then). A photo failure in that window becomes `refused(.error(kind))`; the model logs `estimate.failed` for it, since the estimator never ran.
- `CaptureFlowTests.randomEventsKeepTheFlowsPromises` drives the flow with seeded random events (seeds 1…40, 300 steps); `Support/Flows.swift` holds the fixtures.

## Live view (package)

- `FoodDistance.measure`: the median of the finite depth readings at the food pixels (or the frame's centre with no food); with none, the distance along the ray through the centre of those pixels to the plane `y = planeHeight` (mm), nil if the plane is not in front. `FoodDistance.centre(food:photo:)` is the image point the app raycasts from.
- `DepthMap(arkit:imageLens:)` is the one metres-to-millimetres conversion for the photo and the live view alike; `CapturedFrame`'s ARKit initialiser calls it.
- `Throttle(interval:)` and `LiveRuns` (one run in flight, at most every 0.25 s) are plain values; `CaptureSession` keeps them in a `Mutex`.

## The card (package and app)

- `CardDetector` (app, Vision) runs `VNDetectRectanglesRequest` with orientation `.up` on the sensor-oriented image and maps Vision's bottom-left normalised corners to top-left pixels; `CardFilter` (package) picks the card. A printed band running across a card's whole width breaks its outline and Vision finds nothing, which is why the fixed source's bands stop short of the edges.
- `CardBlanking` (package, pure): `areas(found:lens:pose:top:)` gives the found card grown 5 % and, with a held top-down that has a card, that card placed with `CardPose.place` and projected into this photo, grown 15 %. `encode` blanks to grey 128 and encodes once (HEIC; the fixed source passes `public.png`). With no areas the image is encoded unchanged.
- `takePhoto(_:findsCard:top:)` returns `TakenPhoto` (frame and the card found in it). The model passes `findsCard` = 2-view and, for the oblique, the held top from the `estimating` state; the flow keeps the card only from the top-down, as `HeldTop.card`, which becomes `CaptureInput.card`.
- Live detection: the model sets `source.detectsCards` after every event to 2-view, `live` awaiting the top-down, and no depth sensor. `FrameProcessor` runs it with its own `LiveRuns` (one run in flight, at most four a second) and publishes `cardSeenAt`.

## App: sources of frames

- `FrameSource` (protocol, main actor): `CaptureSession` on a phone, `FixedFrameSource` (Debug only) on the simulator under `MODEL_STUB`. `CaptureServices.makeSource` chooses with `#if MODEL_STUB && targetEnvironment(simulator)`.
- `CaptureSession` is the only ARKit type. `FrameProcessor` is the `nonisolated` delegate on its own queue, with its state in a `Mutex`. Readings are published at most ten times a second and whenever tracking changes, hopped to the main actor, and dropped if the session stopped meanwhile. The live segmenter runs only while `segmentsLive` is on, which the model sets after every event to whether the flow is `live`, so it does not compete with an estimate. A run holds one `capturedImage` buffer while it runs in a detached task; its result counts only for the session generation it began in. The torch is set again after every `start`, because a running session may take the camera back to its own settings (phone check 4). `Depth sensor off` is read at `start`.
- `CaptureSession` is checked only by compiling: the simulator has no AR camera. Distance with no scene depth uses a raycast (`.estimatedPlane`, horizontal) at the food's centre for the plane height.
- `FixedFrameSource`: a 640×480 PNG plate (the photo decoder reads PNG as it does HEIC), depth from the stub reconstruction's dome, tracking normal, food 35 cm away. Each photo is taken at its role's tilt (0° or 25°). The aim, which the readings' tilt follows, moves to the oblique after a top-down photo and back after an oblique photo or a `start`; after a 1-view capture the readings show 25° until the camera starts again. `MEDATA_CAPTURE` (comma list): `denied`, `distance=<mm>`, `tilt=<deg>` (top-down tilt), `nodepth`, `card` (a card drawn at `FixedFrameSource.card`, 16–138 × 16–93 px, which "detection" returns as is, and `cardSeenAt` while `detectsCards`), `lose` (tracking lost once, in a task started by the first top-down photo, so it arrives after the page holds the photo). `Depth sensor off` with developer mode on also gives no depth, as on the phone. `loseTracking()` reports lost tracking once, for the model tests. The source's `image` is what the preview draws.

## App: the page and its model

- `CaptureModel` (`@MainActor @Observable`) holds the flow, the readings, the chip, `torchOn` and the counters the view reacts to (`warnings` for the haptic, `closings` for `closeSurface`), and performs the effects.
- The camera runs while the page is showing, the scene is `active` and access is granted (`updateSession`). Any scene phase but `active` pauses it in the same turn; only `.background` also sends `leftForeground`. A held top-down is dropped on return because `start` raises the generation and `sessionStarted` drops a held photo of another one. Access is asked on every appearance and again on return to `active` (it may have changed in Settings); the system asks only the first time.
- `CaptureScreen`'s `.task` is `appeared()` and `onDisappear` is `disappeared()`, which sends `closed`. Pushing the review also makes the page disappear: the camera pauses and `closed` is a no-op in `review`. Going back from the review is `retake`, and the page appears again with the torch off.
- `CapturePage` makes the model in `onAppear`, not as a `@State` initial value: `RootTabs` is rebuilt whenever router state changes (`setHoldsWork` is one), and each rebuild would make a new camera to throw away.
- The estimator runs in `Task.detached`; each stage start hops back as `stageStarted`. `finished` acts only while the flow still runs that attempt, so an abandoned estimate's result is dropped and the observers are not told. Observers are told off the main actor after the outcome is shown.
- `startRemote` runs `RemoteRunner` and answers `remoteFinished` with the draft it leads to ([estimation-remote.md](estimation-remote.md)). The user's estimate order and `Oblique tilt unlocked` are read by the model (see [estimation-meal-pages.md](estimation-meal-pages.md), Settings › Capture).
- The shutter takes a tap while the gate fails (to show the chip) and is drawn dimmed; it is truly disabled only when access is denied or there is no estimator.
- `CaptureServices.load` decodes `FoodDatabase.json` and `estimate-order.json` once at launch. It takes `AppModels.load`'s result; with no models it still decodes the database for About's licence records. Failure kinds shown in the `error` pair: a model's (`no segmenter`, `segmenter invalid`, and so on, [estimation-models.md](estimation-models.md)), `no food database`, `food database invalid`; each is logged once as `estimator.unavailable` at `error`. A `make debug` build (no stub) shows `no segmenter` while `Medata/Resources` has no model files.
- Licence records reach About through `RootTabs` (`capture.foodDatabaseLicences`) and `SettingsPage(foodDatabaseLicences:)`.
- The review is `MealReviewPage` ([estimation-meal-pages.md](estimation-meal-pages.md)), pushed with `navigationDestination(isPresented:)` on the flow's `review` state when `MealServices` exists.
- `ScriptedEstimates.next()` gives `.outcome` or `.reshaped(ScriptedMeal)`; `meal=four` and `meal=unknown` reshape the real stub estimate after it runs (`CaptureModel.run(_:reshape:)`).

## Tests

- `MedataTests/CaptureModelTests`: the model with `FixedFrameSource` and a real `Estimator` over `StubModels` (and a segmenter that throws for `estimate.failed`). `Log(category:observer:)` collects the lines.
- `MedataUITests/CaptureTests`: needs the stub build (`make test` sets `MODEL_STUB`). `MEDATA_ESTIMATE` (`ScriptedEstimates`, Debug only) gives the outcomes: `wait=<s>` holds each estimate, then a `RefusalReason`, `error`, `error=<kind>` or `meal=<four|unknown>` per estimate in order, then the real estimator. Identifiers: `CapturePage`, `CapturePath` (segmented control), `CaptureAwaited`, `CaptureTelemetry`, `CaptureStatus`, `CaptureLevel` (value `on target` / `off target`), `CaptureShutter` (value `ready` / `blocked`), `CaptureTorch` (value `on` / `off`), `CaptureHeldTop`, `CaptureEstimating`, `CaptureStep`, `RefusalChip`, `RefusalHint`, `RefusalRetry`, `RefusalTwoView`, `RefusalCancel`, `MealReviewPage`.
- `MedataTests/CardDetectorTests` runs Vision on the fixed source's image in the simulator: corners within 3 px of the drawn card.
- `CapturePage` is a container element, not a text, so the shell and link UI tests find it with `descendants(matching: .any)`.

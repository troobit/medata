# Estimation: the capture surface

How `specs/estimation/tasks.md` tasks 15–17 (phase `Capture surface`) are built, and what is not obvious from the code. Package sources: `Packages/MedataKit/Sources/Estimation/Capture/` (`ShutterGate`, `CaptureFlow`, `LiveView`, `PhotoDecoder`); app sources: `Medata/Pages/Capture/`, `Medata/App/AppModels.swift` and `DebugCapture.swift`. Tests: `ShutterGateTests`, `CaptureFlowTests` and `LiveViewTests` in the package, `MedataTests/CaptureModelTests` and `MedataUITests/CaptureTests` in the app.

## Shutter gate

- A distance that cannot be measured fails as `tooFar`. The bounds are inclusive: 250 and 500 mm pass, as do exactly 750 ms and exactly ±15°.
- `ShutterCondition.chip`, `CaptureFlow.Status.text` and `CaptureFlow.Step`'s raw values hold the copy of `capture.md`, in the package, so its tests check the wording. The refusal copy (`RefusalCopy`) and the rest of the page's (`CaptureCopy`) are in the app.
- `Level.onTarget` and `PhotoRole.targetTilt` are in `ShutterGate.swift`.

## Capture flow

- `CaptureFlow` holds the path. The path control and `2-view` on a refusal change it there, and `CaptureModel.send` writes `capturePath` only when a `handle` changed it. Writing whenever the two differ would overwrite a path set in Settings while the page is closed.
- A tap carries everything read at it (`CaptureFlow.Tap`): the live gate values, the `CaptureSettings`, a new attempt identifier and the remote model's tag where a request is to follow. The flow sets `awaiting`, `path` and `busy` on the gate itself (`gate(_:)`). The first tap of a capture sets the attempt and the settings for the whole capture; the oblique tap's are not read.
- `remoteTag` on the tap is how the flow knows a request is due (12.1). Nothing sets it until remote estimation is wired; `startRemote` is performed by sending `remoteFinished(nil)`, which shows the on-device result.
- `remoteFinished` takes the draft to review, made by whoever applied or held the answer, or nothing where a refusal stands.
- `estimating(input:phase:)` has no input from the tap until the photo arrives. The step is `Finding food` from the tap.
- Events the design's table does not list: `cameraDenied`, `cameraGranted`, `pathChosen` (only while `live`) and `photoFailed`, which shows the `error` pair. One effect it does not list: `logRefused`, for a refusal the flow decides itself; the estimator logs its own.
- A tap in `taking` is blocked with `wait`, as the design's table says, and logged. A tap in any other state is ignored and not logged; no shutter shows there.
- `leftForeground` drops a held top-down photo and a capture in progress, and leaves a refusal or a review as it is. `closed` resets everything but `denied`.
- `retry` clears the broken-pair mark when it keeps the top-down photo.
- A capture-stage refusal keeps the attempt and its settings, so the retaken oblique photo belongs to the same attempt.

## Live view

- `LiveFood` reads every fourth score in both axes. `FoodDistance.measure` gives the median depth over the food's depth-map pixels (any confidence), else the distance along the ray through the food's centre to the horizontal plane, else the same at the frame's centre. The depth figure is distance along +z; the plane figure is distance to the point.
- `foodSeenAt` is the time of the newest frame when the run that found the food ends, not the time of the frame segmented. A Debug run takes about a third of a second (`Letterbox` is most of it), and timed from the frame the 750 ms ran out between runs on a busy simulator.
- `LiveRuns` and `Throttle` take the frame's time, so the rates are tested without a clock.

## App: sources and the model

- `FrameSource` gives `CameraFrame`s: a `CapturedFrame` with an empty photo, and the pixels beside it. A photo is the newest frame, encoded by `LiveReader.photo`, so the source has no photo call. The design's "stream of `CapturedFrame`s" would encode every frame.
- `CaptureSession` converts on the session's delegate queue. The plane's height comes from a raycast at the frame's centre, ten times a second. `hasDepthSensor` is worked out at each start.
- `displayOrientation` comes from the interface orientation, which the page gives the source when its size changes. The sensor image is upright with the interface in landscape right.
- `CameraPreview` is an `ARSCNView`; it compiles for the simulator.
- `LiveReader` is an actor; decoding, segmenting and encoding are `@concurrent` static functions, so they do not hold the actor. `CaptureModel.run` is `@concurrent` for the same reason: `Estimator.run` would otherwise run on the caller's actor.
- One `CaptureModel` lives for the app's life, made in `MedataApp.init` and owned by `RootTabs`. `RootTabs` calls `closed()` when `showsCapture` turns false, which is when the close begins; the page's `onDisappear` comes after the animation, too late for 1.8.
- The source is made at the first `appeared()`, so nothing touches the camera at launch.
- A late photo or stage is dropped by a count of the photos asked for and by the attempt's identifier.
- `CaptureServices.init` runs the load checks. `try? models.reconstruction()` flattens "no model" and "threw" into one nil, so that check is a `do`/`catch`.
- The load-failure kinds are `food database`, `no models`, `segmenter`, `depth completion` and `reconstruction`, logged once as `capture.unavailable`.
- `RefusalCopy.words` shows a failure's kind with `.` and `_` as spaces, cut to three words.
- The review is a placeholder (`MealReviewPage` identifier) pushed with `navigationDestination(isPresented:)`; going back sends `retake`.

## Simulator, stubs and tests

- A Debug build on the simulator always uses `FixedFrameSource` and asks for no camera access, with or without `MODEL_STUB`. Without it the page shows the `error` pair `no models`.
- `make test` builds the app with `MODEL_STUB`, because the capture UI tests need the stub models. `CaptureTests.launch` skips a test that needs them when the build has none (a run from Xcode's scheme).
- `MEDATA_CAPTURE` (Debug) changes the fixed frame or the estimate; `DebugCapture.swift` lists the options. `DebugCapture.Volume` wraps the standard volume step to refuse, throw or take three seconds longer. `CaptureModelTests` uses it too.
- The fixed frame is 480 × 360 at a focal length of 350, straight down from 350 mm, with a depth map of the stub models' dome. `depth` is the chosen method and the telemetry reads `dist 33 cm`, the median over the dome.
- 2-view cannot go past the top-down photo on the fixed frame: the oblique gate asks for 25°. `tooTilted`, `trackingLost` and `noFood` are covered by `CaptureFlowTests` and the copy test, not by a UI test.
- A `Label`'s symbol is its own accessibility element with the label's identifier; the hint is an `Image` hidden from accessibility beside a `Text`.
- `.glassProminent` under the app's white tint draws a white button with a white label; the label is given the ground's colour.
- The capture page is found by `descendants(matching: .any)["CapturePage"]`; it is a container, not a text.
- HEIC encodes on the simulator and under `swift test`.

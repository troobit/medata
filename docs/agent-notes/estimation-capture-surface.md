# Estimation: the capture surface

The full-screen page that shows the camera, says when the phone is held well enough to take a photo, takes one or two, and shows the estimate being made or why it was refused. The logic is in the package and tested without a camera: `Packages/MedataKit/Sources/Estimation/Capture/` (`ShutterGate`, `CaptureFlow`, `LiveView`, `PhotoDecoder`, `CardBlanking`). The camera and the page are in the app: `Medata/Pages/Capture/`, `Medata/App/AppModels.swift` and `DebugCapture.swift`. Tests: `ShutterGateTests`, `CaptureFlowTests`, `LiveViewTests` and `CardBlankingTests` in the package, `MedataTests/CaptureModelTests`, `MedataTests/TwoViewCaptureTests` and `MedataUITests/CaptureTests` in the app. The rules are [estimation 1](../../specs/estimation/requirements.md#1-capture-surface), [2](../../specs/estimation/requirements.md#2-shutter-and-capture-sequence) and [7](../../specs/estimation/requirements.md#7-refusals-degraded-estimates-and-signals); the copy and layout are in [capture.md](../../specs/platform/visual/pages/capture.md).

How a tap travels: `CaptureModel` hands `CaptureFlow`, a state machine, an event; the flow returns effects (take a photo, estimate, log), which the model performs. The *gate* is the set of conditions the shutter needs. A 1-view capture is one photo from above (*top-down*); 2-view adds a tilted one (*oblique*).

Numbers such as 7.3 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/estimation/decision_log.md).

## Shutter gate

- A distance that cannot be measured fails as `tooFar`. The bounds are inclusive: 250 and 500 mm pass, as do exactly 750 ms and exactly ±15°.
- `ShutterCondition.chip`, `CaptureFlow.Status.text` and `CaptureFlow.Step`'s raw values hold the copy of `capture.md`, in the package, so its tests check the wording. The refusal copy (`RefusalCopy`) and the rest of the page's (`CaptureCopy`) are in the app.
- `Level.onTarget` and `PhotoRole.targetTilt` are in `ShutterGate.swift`.
- The level alone reads `Tilt.deviation`, the tilt from the awaited photo's target in the screen's two axes; the telemetry line, the gate and the estimate read `Tilt.degrees`. The target is taken off after the axes are turned to the screen's: taken off in the image's axes it is wrong in every orientation but `.up`.
- `LevelView.offset` puts the bubble at `−(across, along)`, so it moves toward the raised edge, and holds it at the ring from 15°.

## Capture flow

- `CaptureFlow` holds the path. The path control and `2-view` on a refusal change it there, and `CaptureModel.send` writes `capturePath` only when a `handle` changed it. Writing whenever the two differ would overwrite a path set in Settings while the page is closed.
- A tap carries everything read at it (`CaptureFlow.Tap`): the live gate values, the `CaptureSettings`, a new attempt identifier and the remote model's tag where a request is to follow. The flow sets `awaiting`, `path` and `busy` on the gate itself (`gate(_:)`). The first tap of a capture sets the attempt and the settings for the whole capture; the oblique tap's are not read.
- `remoteTag` on the tap is how the flow knows a request is due (12.1). `CaptureModel` sets it and performs `startRemote` ([estimation-remote.md](estimation-remote.md)).
- `remoteFinished` takes the draft to review, made by `RemoteResult.draft`, or nothing where a refusal or an error stands.
- `estimating(input:phase:)` has no input from the tap until the photo arrives. The step is `Finding food` from the tap.
- Events the design's table does not list: `cameraDenied`, `cameraGranted`, `pathChosen` (only while `live`) and `photoFailed`, which shows the `error` pair. A failed oblique photo holds the top-down photo in that refusal, so `Retry` returns to the oblique while the session that took it runs (7.3). Effects it does not list: `logRefused`, for a refusal the flow decides itself, and `logFailed`, which logs a failed photo as `estimate.failed` at `error`, as the estimator logs its own failures (7.2).
- A tap in `taking` is blocked with `wait`, as the design's table says, and logged. A tap in any other state is ignored and not logged; no shutter shows there.
- `cameraStopped` (the scene is not active) drops a held top-down photo, a photo being taken and an estimate whose photo has not arrived; an estimate that has its photo goes on. `leftForeground` (the phase is `background`) abandons an estimate too. Both leave a refusal or a review as it is. `closed` resets everything but `denied`.
- `retry` clears the broken-pair mark when it keeps the top-down photo.
- A capture-stage refusal keeps the attempt and its settings, so the retaken oblique photo belongs to the same attempt.

## The card and the photo pair

- `photoTaken` carries the card found in the frame. The flow keeps the one that arrives with the top-down photo of a 2-view capture, puts it in the `CaptureInput` and drops it with the capture; a retry that keeps the top-down photo keeps it.
- `CardDetector.detect(in:)` runs Vision's rectangle request and gives `CardFilter.best` the quadrilaterals in pixels from the top-left corner. The longer side `CardFilter` measures is the longest of the four.
- `LiveReader.photo(_:twoView:)` runs the detector on the frame taken, blanks and encodes. It keeps the top-down photo's frame and card for the oblique photo's areas, and forgets them when the source pauses or restarts.
- `CardBlanking.blank(_:_:)` on an image returns the image itself where there is nothing to fill, so a photo with no card is encoded from the camera's own pixels. With a card the image is decoded to sRGB bytes, filled and made an image again.
- A quadrilateral found in the top-down frame is blanked whether or not `CardPose` accepts it. Only one that `CardPose` accepts is projected into the oblique photo.
- The detector runs on the live view only while `CaptureModel.wantsCard`: 2-view, the top-down photo awaited, and the source reporting no depth sensor. `cardSeenAt` is set when a run that found a card ends, as `foodSeenAt` is.
- `CaptureServices.findCard` is the detector; a test wraps it to count its runs.
- Tracking lost is sent to the flow by `CaptureModel.take` when a reading says tracking stopped after it was established. The flow marks the pair broken from the top-down photo's tap until the oblique photo arrives: while the top-down is being made (`taking`), while it is held, and while the oblique is being made (7.1).
- The live segmenter runs only while the flow is `live` (`LiveReader.ingest(wantsFood:)`), so it does not share the segmenter with a photo or an estimate. On returning to `live` (Retry, Cancel, Retake) `foodSeenAt` is older than 750 ms until the next run, so the shutter is disabled for up to a run's length.
- `shutterEnabled` is computed when the page redraws, from `foodSeenAt`, `cardSeenAt` and the clock. Both times are observed for that reason: setting an observed property to an equal value does not redraw, so with the fixed frame source's constant tilt and distance nothing else redraws the page after the segmenter resumes, and the shutter would stay disabled (`CaptureTests` Retry and `MealReviewTests` Retake catch it). The shutter's look can still lag the 750 ms running out; a tap is gated again in the flow, so no capture starts while a condition fails.

## Live view

- `LiveFood` reads every fourth score in both axes. `FoodDistance.measure` gives the median depth over the food's depth-map pixels (any confidence), else the distance along the ray through the food's centre to the horizontal plane, else the same at the frame's centre. The depth figure is distance along +z; the plane figure is distance to the point.
- `foodSeenAt` is the time of the newest frame when the run that found the food ends, not the time of the frame segmented. A Debug run on the stubs takes about half a second (`Letterbox` is half of it, `LiveFood` over 104 classes most of the rest), and timed from the frame the 750 ms would run out between runs on a busy simulator.
- `LiveRuns` and `Throttle` take the frame's time, so the rates are tested without a clock.

## App: sources and the model

- `FrameSource` gives `CameraFrame`s: a `CapturedFrame` with an empty photo, and the pixels beside it. A photo is the newest frame, encoded by `LiveReader.photo`, so the source has no photo call. The design's "stream of `CapturedFrame`s" would encode every frame.
- `CaptureSession` converts on the session's delegate queue. The plane's height comes from a raycast at the frame's centre, ten times a second. `hasDepthSensor` is worked out at each start.
- `displayOrientation` is `ARSession.viewRotationAngle` as the frame arrives, through `Orientation(viewRotationAngle:)`. The session has an angle only once a view that draws it is on screen, which `RealityView` sees to by setting `viewLayer`; until then frames are taken as portrait. The property can be read on the delegate queue.
- The camera starts when the page is presented, the scene is active and access is granted, whichever comes last (`CaptureModel.run`). The model takes the scene as not active until the page says otherwise, because a link can present the page first. `CapturePage` reads the phase with `initial: true` for the same reason.
- `cameraState` is `starting` until the source's `start()` returns. A start that returns after the page closed or the scene left is paused at once; `starts` tells it from a later one that is still under way.
- `CaptureSession.pause()` is synchronous and leaves RealityKit's `stop()` to a task, which the next `start()` awaits, so that a stop cannot end what a later start sets up.
- `LiveReader` is an actor; decoding, segmenting and encoding are `@concurrent` static functions, so they do not hold the actor. `CaptureModel.run` is `@concurrent` for the same reason: `Estimator.run` would otherwise run on the caller's actor.
- One `CaptureModel` lives for the app's life, made in `AppData.init` and owned by `RootTabs`. `RootTabs` calls `closed()` when `showsCapture` turns false, which is when the close begins; the page's `onDisappear` comes after the animation, too late for 1.8.
- The source is made at the first `appeared()`, so nothing touches the camera at launch.
- A late photo or stage is dropped by a count of the photos asked for and by the attempt's identifier.
- `CaptureServices.init` runs the load checks. `try? models.reconstruction()` flattens "no model" and "threw" into one nil, so the shape models' checks are `do`/`catch`. No model is ready; a throw is the `error` pair.
- The load-failure kinds are `food database`, `no models`, `segmenter`, `depth completion` and `reconstruction`, logged once as `capture.unavailable`.
- `CaptureModel.unavailable` has two sources: `CaptureServices.unavailable`, fixed at launch, and `segmenterFailed`, which follows the live segmenter's last run (Q67). Both give the kind `segmenter`. The second is forgotten when the camera stops, and logs `capture.unavailable` each time it comes up. A frame that cannot be read is not a failure of the segmenter.
- The load checks run in `AppData.init` on the main actor and read each model file's description, no weights, so launch loads no model. The same pass keeps each model's licence record in `CaptureServices.modelLicences`, which `RootTabs` gives `SettingsPage` for About.
- `AppModels.provider` is a `static let`: `BundledModels` makes the segmenter once, and the live view and every capture share that one and its weights. The first live run of the app's life loads them, and until it ends no food is seen and the shutter is disabled.
- `CaptureServices.init` makes the app's one `ModelWait` and gives it to every `Estimator` and `StandardVolume`, those for a model host included, so a shape model still running from one capture holds back the next (14.8). A caller that replaces the volume step (`volume:`) is handed the same `ModelWait` and must pass it on.
- The limit is `CaptureServices.modelLimit`: the stored `modelWait`, in seconds, while developer mode is on, and otherwise 30 seconds. It is asked as each run starts. `ModelWait`'s closure is asynchronous because `DeveloperMode` is on the main actor and `UserDefaults` is not `Sendable`, so both are read there. `defaults` is given to `CaptureServices.init` and cannot be replaced afterwards, since the closure keeps it.
- `CaptureModel.keepsScreenOn` is true only in `estimating`, on the phone and by a remote model. `CapturePage` copies it to `UIApplication.isIdleTimerDisabled` and clears that in `onDisappear` too, because a page that has gone may see no further change (2.9).
- `CaptureModel.run` runs `Estimator.run` inside `LeastMemory.during` and logs `estimate.memory id=… bytes=…` once, with 0 where the system gives no figure, as on the simulator. `LeastMemory` is in `Platform`, since the phone runner reads it too: it reads `os_proc_available_memory` at both ends and every 50 ms, and its `bytes` is the least so far, also while the work runs. The function exists only on iOS, so on the Mac there is no figure.
- `CaptureModel.estimate` awaits `observers.attemptStarted` before the model host and the estimator, so with developer mode on the estimate starts once its input is on disk. The task itself sends `attemptCancelled` when it finds it was cancelled, so that comes after `attemptStarted` has returned. The remote request's task does the same.
- `RefusalCopy.words` shows a failure's kind with `.` and `_` as spaces, cut to three words.
- The review is `MealReviewPage`, pushed with `navigationDestination(isPresented:)`; see [estimation-review-detail.md](estimation-review-detail.md).

## The preview

`CameraPreview` is a `RealityView` with the `.spatialTracking` camera and nothing in it. It draws the capture's own `ARSession`, which it is given in its `make` closure (`CaptureSession.attachToRealityView`), before the camera is set.

- The order matters (Q64). The following was read in the compiled RealityKit of iOS 27.2.1, not in Apple's documentation, and has not been seen running:
  - `SpatialTrackingSession.run(_:session:arConfiguration:)` works through one shared manager that each `RealityView` makes anew. With no `RealityView` made it returns everything as unavailable and keeps nothing.
  - Setting `.spatialTracking` starts RealityKit's own default session unless a session was given to that manager first.
  - Making the manager turns the view's `automaticallyConfigureSession` off, so RealityKit does not run a configuration of its own on the app's session.
  - `stop()` does not pause a session the app gave; `CaptureSession.pause()` does that.
- The page shows it only while `cameraState` is `running`, so every start makes a new `RealityView` and attaches again.
- `run(_:session:arConfiguration:)` is missing from the simulator SDK, so `make debug` and `make test` do not compile it. Build for the phone after a change to it: `xcodebuild -quiet -project Medata.xcodeproj -scheme Medata -derivedDataPath .build/DerivedData -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`.
- The compiler gives no warning for SceneKit on iOS, though it is deprecated from iOS 26; the lint rule `deprecated_scenekit` refuses it.

## The controls over the camera

- The layout is fixed by the Layout table of `capture.md`. An iPhone held sideways has the height for every row in 2-view only with 4 pt between them and no vertical margin, which `CapturePage.chrome` uses at a compact vertical size class.
- The top-down thumbnail is an overlay of the level's row, standing on a zero-height frame at its top, so it lies above the level at the leading edge and takes no row of its own. An alignment guide on the thumbnail has no effect there. Sideways it is half as wide, to stay clear of the path control.
- `CaptureTests.testEveryControlIsInsideTheScreenAndClearOfTheOthersInPortraitAndLandscape` checks both orientations in 2-view with a photo held and the status showing, the fullest the page gets.
- The torch's `Toggle` keeps the label `Torch` for VoiceOver and shows only the symbol; tests find it by `CaptureTorch`.

## Simulator, stubs and tests

- A Debug build on the simulator always uses `FixedFrameSource` and asks for no camera access, with or without `MODEL_STUB`. Without it the frames go to the segmenter in `Medata/Resources/`, which is a model of real food and is given a drawn disc; `MEDATA_CAPTURE=no-models` shows the page of a build with no models.
- `make test-ui` builds the app with `MODEL_STUB`, because the capture UI tests need the stub models. `CaptureTests.launch` skips a test that needs them only where the page opens on a refusal, as it does with no model files. A run from Xcode's scheme has the bundled segmenter and no stubs, so it does not skip.
- `MEDATA_CAPTURE` (Debug) changes the fixed frame or the estimate; `DebugCapture.swift` lists the options. `DebugCapture.Volume` wraps the standard volume step to refuse, throw or take three seconds longer. `CaptureModelTests` uses it too.
- The fixed frame is 480 × 360 at a focal length of 350, straight down from 350 mm, with a depth map of the stub models' dome. `depth` is the chosen method and the telemetry reads `dist 33 cm`, the median over the dome.
- The fixed frame looks straight down for both photos, so a 2-view capture on it needs `Oblique tilt unlocked` with developer mode on: a model test sets both in its defaults, and a UI test passes `-developerMode YES -obliqueTiltUnlocked YES` as launch arguments, which `MEDATA_RESET_DEFAULTS` does not remove. `tooTilted` and `noFood` are covered by `CaptureFlowTests` and the copy test, not by a UI test.
- `FixedFrameSource(card:hasDepthSensor:)`: with `card` an ID-1 card is drawn at `FixedFrameSource.card`, clear of the disc and its rings; with no depth sensor the frames carry no depth and the distance comes from the plane. `tracking` and `showsCard` can be changed while it runs. `MEDATA_CAPTURE=card` and `no-depth` set the first two.
- Vision's rectangle request runs on the simulator and finds the drawn card to within 3 pixels a corner.
- After `Record` the shell may present the insulin sheet, so a UI test cannot reopen the capture surface by tapping the tab at once.
- A `Label`'s symbol is its own accessibility element with the label's identifier; the hint is an `Image` hidden from accessibility beside a `Text`.
- `.glassProminent` under the app's white tint draws a white button with a white label; the label is given the ground's colour.
- The capture page is found by `descendants(matching: .any)["CapturePage"]`; it is a container, not a text.
- HEIC encodes on the simulator and under `swift test`.
- A model test calls `sceneActive(true)` before `appeared()`, or the camera never starts. `sceneActive(true)` on a page that has appeared returns before the source has started; wait for `cameraState`.
- `CaptureLogTests` runs one stub 2-view capture with a remote double and checks every line the phone checks read: `shutter.fired` per photo, every stage's `stage.start`/`stage.end` including `remote`, `model.start`/`model.end` inside `volume.prepare`, `estimate.memory`, `estimate.model` per model, `host.refused code=not_local`, and that no line holds a food name, the key or the total.

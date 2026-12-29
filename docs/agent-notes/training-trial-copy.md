# Training: the whole app on the phone

`make test-phone CAPTURE=<bundle>` tests the app itself on a phone, in a second copy of it, with the bundled models. The rules are [training 18.11 and 18.12](../../specs/training/requirements.md#18.11) and the design's [Trial copy](../../specs/training/design.md#trial-copy); how the copy is built is in [platform build](platform-build.md#the-trial-copy).

| Part | Where |
| --- | --- |
| The run | `Config/scripts/test-phone.sh` |
| The stored capture in place of the camera's frames | `DebugCapture.stored`, `CaptureSession.replaceFrames(with:)`, `FixedFrameSource(stored:image:)` |
| The estimates taken with nobody at the phone | `DebugCapture.shootIfAsked` |
| The check of what was recorded | `Config/scripts/phone-estimates.sh` |
| Tests, with no phone | `Config/scripts/tests/test_phone_test.sh` |

## The phone

- iOS asks for the camera the first time, and only a tap on the phone answers it. Until then a run with the camera ends after a minute with `no shutter: … camera access undetermined`. An install over the trial copy is meant to keep the answer, and removing the trial copy loses it. `CAMERA=off` needs no answer.
- `no shutter: app inactive` is a system alert over the app. With `CAMERA=off` the estimates go on under it, as `shootIfAsked` starts the frames itself; with the camera the alert has to be answered.
- XCTest's UI tests are not used: on a phone they raise a passcode prompt, `Timed out while enabling automation mode` follows after a minute, and the prompt stays on the screen after the test runner has ended.
- `devicectl` gives exit code 0 for an app that aborted, so only the printed lines and the entries tell how a run went.
- The trial copy, 2 GB, its log entries and the last capture stay on the phone. The bundles go once pulled.

## The stored capture

- ARKit runs as in the app, and each of its frames is converted before it is replaced, so its memory and work are the app's. The frames count as tracked, as the phone may lie on a table with its camera covered.
- The stored photo is decoded and then encoded again when it is taken, so a total can differ from the one its own bundle has. The replay compares with the bundle the trial copy wrote.
- A capture that is missing or cannot be read leaves the fixed frame of the UI tests, in which the bundled segmenter is not expected to see food: the shutter then stays disabled.
- 1-view only: the oblique photo of a 2-view capture is not used.
- `least_left_mb` with `CAMERA=off` leaves out what the AR session holds.

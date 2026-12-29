# Training: the whole app on the phone

`make test-phone CAPTURE=<bundle>` tests the app itself on a phone, in a second copy of it, with the camera running and the bundled models. The rules are [training 18.11 and 18.12](../../specs/training/requirements.md#18.11) and the design's [Trial copy](../../specs/training/design.md#trial-copy); how the copy is built is in [platform build](platform-build.md#the-trial-copy).

| Part | Where |
| --- | --- |
| The run | `Config/scripts/test-phone.sh` |
| What is done on the phone | `MedataUITests/PhoneTests.swift` |
| The stored capture in place of the camera's frames | `DebugCapture.stored`, `CaptureSession.replaceFrames(with:)` |
| The check of what was recorded | `Config/scripts/phone-estimates.sh` |
| Tests, with no phone | `Config/scripts/tests/test_phone_test.sh` |

## The phone

- UI tests on a phone need **Settings > Developer > Enable UI Automation**, or the passcode typed on the phone when the test runner asks for it. Without either the run ends after 60 seconds with `Timed out while enabling automation mode`, before any test starts, and the pull after it finds nothing.
- Each run removes the trial copy and its data and installs it again, so iOS asks for the camera each time. `PhoneTests` answers `Allow`.
- `-collect-test-diagnostics never` is given because `xcodebuild` otherwise runs `devicectl diagnose` after a failure, which copies personal data off the phone.
- The trial copy, 2 GB, and the capture stay on the phone after a run.

## The stored capture

- ARKit runs as in the app, and each of its frames is converted before it is replaced, so its memory and work are the app's. The frames count as tracked, as the phone may lie on a table with its camera covered.
- The stored photo is decoded and then encoded again when it is taken, so a total can differ a little from the one its own bundle has. The replay compares with the bundle the trial copy wrote.
- A capture that is missing or cannot be read leaves the fixed frame of the UI tests, in which the bundled segmenter is not expected to see food: the shutter then stays disabled and the test fails there.
- 1-view only: the oblique photo of a 2-view capture is not used.

## Trying the test without a phone

`PhoneTests` passes on a simulator with stub models, where there is no stored capture: change `stored` to `stored,slow` in its launch, so that the stubs take long enough to be ended, and run the class with `TEST_RUNNER_MEDATA_PHONE_ESTIMATES=2`, `MODEL_STUB` and the two `MEDATA_` settings. A simulator reports no memory left, so the check of its entries fails on that.

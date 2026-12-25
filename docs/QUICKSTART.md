# Quickstart

This guide starts from a clean macOS checkout and a simulator. It assumes no existing corpus or training
data.

## Prerequisites

- macOS with Xcode 27.3 and the iOS 27.3 simulator runtime (`xcodebuild -downloadPlatform iOS`).
- Swift 6.4.
- Python 3.13.
- [`uv`](https://docs.astral.sh/uv/) for the Python tool environment.
- `swiftlint` and `gitleaks` for `make lint`.

Check the toolchain:

```sh
xcodebuild -version
swift --version
uv --version
```

Install the lint tools:

```sh
brew install swiftlint gitleaks
```

## Clone and open

```sh
git clone https://github.com/troobit/medata.git
cd medata
make debug-stub
open Medata.xcodeproj
```

`make debug-stub` builds the Debug configuration with stub models in place of the bundled ones.

In Xcode:

1. Select the `Medata` scheme.
2. Choose `iPhone 18 Pro` or another iPhone simulator.
3. Press `Command-R`.

The simulator app starts in Home. Developer mode is off until enabled in Settings.

## Build modes

| Command | Result |
| --- | --- |
| `make debug` | Debug simulator build using the bundled models |
| `make debug-stub` | Debug simulator build using capture stubs |
| `make release` | iOS-device Release build; requires bundled resources and provisioning |
| `make dev TAG=<tag> [DEVICE=<name>]` | Signed Debug build of a tag, in its own worktree, installed on the phone and not launched |

A Release build fails if `Config/bundled.json` is absent or lists a model that is missing from
`Medata/Resources/`.

## Run tests

The complete suite is:

```sh
make test
```

It runs the build-script tests, the tests of both Swift packages, the Python tests, and the app's unit and
UI tests on the simulator with stub models. All of it takes about 90 minutes. `make test SIMULATOR='<name>'`
names the simulator; the default is `iPhone 18 Pro`.

Run focused checks during iteration:

```sh
swift test --package-path Packages/MedataKit
swift test --package-path Tools/medata
uv run --project Tools pytest Tools
make lint
```

For a Xcode-only test run, press `Command-U` after selecting the simulator. Command-U runs app and UI
tests; package and build-script tests remain in the Makefile workflow.

## First app configuration

The app does not require an account.

1. Open **Settings**.
2. Configure glucose sources under **Glucose**.
3. Set insulin products and dosing parameters under **Insulin**.
4. Choose the capture path under **Capture**.
5. **Remote estimation** is off until switched on, and needs a key for the chosen provider.
6. **About** shows the build stamp and the licences of what is bundled.

## Developer mode

Developer mode is for collecting and testing captures. It is off by default.

1. Open **Settings > Developer**.
2. Enable **Developer mode**.
3. Optionally enable capture-bundle collection.
4. **Oblique tilt unlocked**, **Depth sensor off** and **Model host** change how a capture is made.
5. The page shows the size of what has been collected, and deletes it.

Turning Developer mode off hides developer tools but does not delete collected data.

## Pull a corpus

Set the phone and corpus if defaults are not suitable:

```sh
xcrun devicectl list devices
export DEVICE="<device>"
export MEDATA_CORPUS="$HOME/repos/medata-corpus"

swift run --package-path Tools/medata medata corpus init
swift run --package-path Tools/medata medata pull --bundles --device "$DEVICE"
```

`corpus init` creates the corpus, outside the repository. With developer mode off on the phone the pull
copies nothing and says so. `DEVICE` is `you` and `MEDATA_CORPUS` is `~/repos/medata-corpus` unless set.
What happens to a capture after the pull is in [MODEL_TRAINING.md](MODEL_TRAINING.md).

## Troubleshooting

### The Release build says a model is missing

Check `Config/bundled.json` and `Medata/Resources/`. Bundle a passing export or use a Debug build.

### Two builds side by side

Every build has the same bundle identifier, so on one simulator a later build replaces the earlier one and
inherits its data. Give each its own simulator:

```sh
xcrun simctl create "Medata platform-opus" "iPhone 18 Pro"
```

### Python refuses a dataset

A tool refuses a dataset that is not verified. `MEDATA_DATA` is `<repository>/data` unless set:

```sh
uv run --project Tools Tools/datasets/datasets.py status
uv run --project Tools Tools/datasets/datasets.py verify <id>
```

### Device access fails

Unlock the iPhone, trust the Mac and confirm the device name shown by `xcrun devicectl list devices`.

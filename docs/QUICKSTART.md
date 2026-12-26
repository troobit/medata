# Quickstart

From a clean Mac to the app running in a simulator, then on a phone. The food database is in the repository. The models are not: they are in the `data/` folder of the Mac they were trained on. Without it a photo can be estimated only with *stub models*, stand-ins that give a fixed answer. What the code is made of is in [CODEBASE.md](CODEBASE.md).

## Prerequisites

- Xcode 27.3, which brings Swift 6.4, and the iOS 27.3 simulator runtime: `xcodebuild -downloadPlatform iOS`.
- SwiftLint, which every build of the app runs: `brew install swiftlint`.
- For `make lint` and the Python tools: `brew install gitleaks uv`. `uv` manages the Python tools' environment (Python 3.13).
- To work on a spec's tasks: [`rune`](https://github.com/arjenschwarz/rune), the command-line tool that reads and checks off `tasks.md`.

```sh
xcodebuild -version
swift --version
```

## Run it

The code is on the `integration` branch; `main` does not carry it.

```sh
git clone -b integration https://github.com/troobit/medata.git
cd medata
make models          # needs data/; without it, skip this
open Medata.xcodeproj
```

`make models` puts the trained models in the app from `data/`, or from the folder `MEDATA_DATA` names ([MODEL_TRAINING.md](MODEL_TRAINING.md#the-seven-steps)).

Choose the `Medata` scheme and an iPhone simulator, such as `iPhone 18 Pro`, and press Command-R. The app opens on Home, empty. No account is needed.

### Try a capture without a phone

The simulator has no camera, so a Debug build shows one drawn picture instead: a disc on a table. The picture is made for the stub models, so build with those and install the result on the simulator that is running:

```sh
make debug-stub
xcrun simctl install booted .build/DerivedData/Build/Products/Debug-iphonesimulator/Medata.app
xcrun simctl launch booted rtob.MeData
```

Tap Capture, then the shutter: the review opens with a carbohydrate figure. Stay in 1-VIEW, as the drawn camera cannot tilt for the second photo. The next Command-R in Xcode puts the bundled model back.

## Run it on a phone

- From Xcode, choose the phone and press Command-R.
- From the command line, `make dev DEVICE=<name>` builds the code that is checked out and installs it without launching it. `xcrun devicectl list devices` gives the name; the default is `you`. For a tag, check it out first: `git checkout <tag>`, then `make dev`.

Signing uses the project's own Apple team. To sign with another, change the team and bundle identifier in `Config/Debug.xcconfig` and `Config/Release.xcconfig`, and the App Group and Keychain group in both `Config/*.entitlements` files, `WidgetShared/GlucoseSnapshot.swift` and `Platform/Credentials.swift` (both under `Packages/MedataKit/Sources/`).

## Builds

| Command | Result |
| --- | --- |
| `make models` | The models `Config/bundled.json` records, copied from `data/` to `Medata/Resources/`. They are not in git. `make debug`, `make release` and `make dev` do it themselves; run it once before a build in Xcode |
| `make debug` | Debug build for the simulator, with the bundled models |
| `make debug-stub` | The same with stub models |
| `make release` | Release build for a phone. Fails if `Config/bundled.json` is absent or lists a model that is not in `Medata/Resources/` |
| `make dev [DEVICE=<name>]` | Signed Debug build, installed on the phone |

## Run the tests

While working, run the part you touched:

```sh
swift test --package-path Packages/MedataKit    # the package: no simulator
swift test --package-path Tools/medata          # the Mac tool
uv run --project Tools pytest Tools             # the Python tools
make lint                                       # SwiftLint, ruff, and a scan for secrets
```

Command-U in Xcode runs the app's unit and UI tests. The UI tests that take a photo need the stub models, so their result there means nothing; `make test-ui` builds with them.

`make test` runs the build scripts' tests, the three test commands above and the app's unit tests on a simulator, in about four minutes. `make test-ui` runs the app's UI tests on four copies of the simulator at once (`WORKERS=<n>` for another number), in about 20 minutes. `SIMULATOR='<name>'` picks another simulator for either.

## Set the app up

All of it is in **Settings**, and all of it is optional.

| Row | What to set |
| --- | --- |
| **Glucose** | Where readings come from: Apple Health, LibreLinkUp or the sensor |
| **Insulin** | Products, carbohydrate ratios and correction, which a suggested dose needs; scheduled doses and reminders |
| **Capture** | One photo or two, and the order of the estimation methods |
| **Remote estimation** | Off until switched on; needs a key for the chosen provider |
| **Developer** | Developer mode, off by default; see below |

## Collect captures for the Mac

Developer mode keeps what each estimate was made from, so the Mac can replay it and score it.

1. On the phone, turn on **Settings > Developer > Developer mode**. **Capture bundles**, on by default, keeps each capture whole. The same page shows the size of what is kept, and deletes it. Turning developer mode off deletes nothing.
2. On the Mac, create the *corpus*, the folder that collects captures, and copy from the phone:

   ```sh
   export DEVICE="<name>"                            # default: you
   export MEDATA_CORPUS="$HOME/repos/medata-corpus"  # this is the default; keep it outside the repository

   swift run --package-path Tools/medata medata corpus init    # once
   swift run --package-path Tools/medata medata pull --bundles
   ```

With developer mode off on the phone, the pull copies nothing and says so. What to do with the captures is in [MODEL_TRAINING.md](MODEL_TRAINING.md#judging-a-model-on-real-meals).

## Troubleshooting

| Problem | What to do |
| --- | --- |
| A build fails with `SwiftLint not installed` | `brew install swiftlint` |
| A Release build says a bundled model is missing | Run `make models` |
| `make models` finds no export | The model's run is not in `data/`, or where `MEDATA_DATA` says. Copy it there, or use `make debug-stub`, which needs no models |
| The phone is not found | Unlock it, trust the Mac, and check its name with `xcrun devicectl list devices` |
| A build replaced another on the simulator | Give each its own simulator: [running-in-xcode.md](running-in-xcode.md#run) |
| A Python tool refuses a dataset | It is not verified. `uv run --project Tools Tools/datasets/datasets.py status` lists the datasets, and `… datasets.py verify <id>` checks one. They are looked for in `data/`, or where `MEDATA_DATA` says |

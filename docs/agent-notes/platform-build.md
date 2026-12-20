# Platform build: project, scripts, lint

How the skeleton from `specs/platform/tasks.md` tasks 1–4 is put together, and what is not obvious from the files.

## Toolchain and machine

- Built with Xcode 27.3 (Swift 6.4.4) on macOS 26.7.1. Package: `swift-tools-version: 6.4`, `.iOS(.v27)`, `.macOS(.v27)`, language mode `.v6` (the newest the manifest API offers). App: `IPHONEOS_DEPLOYMENT_TARGET = 27.0`, `SWIFT_VERSION = 6.0`. 27.0 rather than 27.3 so the app and the package match (`.v27` is 27.0).
- A package built for macOS 27 still runs `swift test` on a macOS 26 host; the test binary records `minos 27.0` and loads anyway.
- The iOS 27.3 simulator runtime did not come with Xcode; it was installed with `xcodebuild -downloadPlatform iOS` (about 9 GB). `make test` uses `iPhone 18 Pro` with `OS=latest`; override with `make test SIMULATOR='<name>'`.
- Release device builds sign automatically with team `6G974YC4Z2`; `make release` passes `-allowProvisioningUpdates`.
- A full `make test` takes about 18 minutes: script and package tests under half a minute, then the app's tests on the simulator (142 tests; the 45 UI tests are nearly all of the time, and three Records UI tests take about a minute each).
- A UI test can stop for good at `Wait for rtob.MeData to idle`. XCTest's in-app library counts UIKit's `animationDidStart:` and `animationDidStop:finished:` callbacks and calls the app idle when the count is zero. On the iOS 27.3 simulator, when a form's list is removed while a UIKit animation block is running (picking a mode from the entry sheet's menu does this), the stop callback for a position and a size animation on one layer of the list's scroll-edge effect (`Replay`, `ReplayMask` or `Pocket` under `UIKit.ScrollEdgeEffectView`) is sometimes never delivered. The count stays at 1, the app is idle and usable, and every later idle wait blocks. Seen in `EntryTests.testTheModeMenuSwitchesToEachOtherMode`, about once in 10 to 20 runs, alone or in the suite.
- `make test` sets no per-test time limit, so that stop lasts until the run is killed. `xcodebuild … -test-timeouts-enabled YES -default-test-execution-time-allowance 180` turns it into one failed test with a spindump; 60 seconds is too short, because some Records UI tests take longer.
- To see where a silent run has stopped: `sample <pid of MedataUITests-Runner> 1` and look for the `(in MedataUITests)` frames. To confirm this cause: in the simulator's log for the app, `Received request to notify when animations are idle` with no `Sending animations idle reply` after it (`xcrun simctl spawn <device> log show --predicate 'process == "Medata" AND subsystem == "com.apple.dt.xctest"'`). `-only-testing:MedataUITests/<Class>/<test>` with `test-without-building`, `-test-iterations <n>` and `-run-tests-until-failure` repeats one test.

## Xcode project

- `Medata.xcodeproj/project.pbxproj` is written by hand with fixed IDs (`A000…0101` targets, `…05xx` build phases, `…08xx` configurations). `Medata/`, `MedataTests/`, `MedataUITests/` and `MedataWidgets/` are file-system-synchronised groups; `Config/` is a plain group so the xcconfigs can be `baseConfigurationReference`s.
- A synchronised group copies every non-Swift file into the bundle, dotfiles included. A `.gitkeep` that keeps an empty folder in git (now only `Shared/Formatters/`) is excluded from the `Medata` target by a `PBXFileSystemSynchronizedBuildFileExceptionSet`; without it the build fails with "Multiple commands produce …/.gitkeep". When a folder gets real files, delete its `.gitkeep` and its entry in that set.
- `Resources/Assets.xcassets` holds `AccentColor` (white, the neutral tint of platform 9.5); the app target's `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME` names it. The `#63FF00` accent is never the global tint (`visual/MASTER.md`).
- Two xcconfigs only (`Config/Debug.xcconfig`, `Config/Release.xcconfig`). The shared settings at the top of each are repeated in the other; change both together. `MEDATA_BUNDLE_ID` there feeds each target's `PRODUCT_BUNDLE_IDENTIFIER`. `COPY_PHASE_STRIP = NO` (Xcode's templates set it; the default YES warns when the signed extension is embedded).
- Info.plists are complete files in `Config/` (`GENERATE_INFOPLIST_FILE = NO`). Entitlements (App Group, Keychain group) are in `Config/Medata.entitlements` and, the same for the widgets, `Config/MedataWidgets.entitlements`; simulator builds carry them in the binary's simulated entitlements, not the signature.
- `MedataTests` imports `Platform` without a package dependency of its own: the module resolves because the app links the `MedataKit` product. The package declares one library product per module so a target can link a module explicitly when it needs to.
- `#if DEBUG` in package code follows the Xcode configuration, so `BuildInfo.configuration` is right in both.
- Shared scheme `Medata` tests `MedataTests` and `MedataUITests`, not parallelised. `xcodebuild -quiet` hides test results: read them with `xcrun xcresulttool get test-results summary --path <latest .build/DerivedData/Logs/Test/*.xcresult>`.

## Build phases (app target, in order)

`Check stub`, `Check models`, `Stamp`, `Lint`, then Sources, and last `Embed Foundation Extensions` (`MedataWidgets.appex`). The widget target has `Stamp` and `Lint` only (`platform-launchers.md`). All run on every build (`alwaysOutOfDate`). Each calls a script in `Config/scripts/` that reads the variables Xcode sets, so the shell tests in `Config/scripts/tests/` call the scripts directly; `make test` runs every `*_test.sh` there.

- **Stamp.** `stamp.sh` writes `#define MEDATA_BUILD_STAMP <sha>[-dirty]-<YYYYMMDD-HHMMSS>` (local time) to `$(DERIVED_FILE_DIR)/Stamp.h`; `INFOPLIST_PREPROCESS` with that prefix header fills `MedataBuildStamp`. Dirty is `git diff --quiet HEAD`: tracked files only. The Info.plist is reprocessed on every build.
- **Info.plist preprocessing runs the C preprocessor.** A `//` in a plist value (a URL) starts a comment, the plist becomes unreadable and the build fails. Any token equal to a macro name is also replaced.
- **Check stub / Check models.** Both do nothing unless `CONFIGURATION` is `Release`. The model check maps `bundled.json` kinds to files: `segmenter` → `Segmenter.mlpackage`, `reconstruction` → `Reconstruction.mlpackage`, `depth-completion` → `DepthCompletion.mlpackage` (training design, Bundling); other kinds are not models. It reads JSON with `/usr/bin/jq`, which macOS ships. `make release` fails until training's `bundle.py` writes `Config/bundled.json`; to try a Release build before then, write `{}` there temporarily.
- **MODEL_STUB.** `make debug-stub` sets `SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) MODEL_STUB` on the xcodebuild command line, which reaches package targets as well as the app.

## Lint

- `.swiftlint.yml` runs only the three custom rules (`only_rules: [custom_rules]`), all errors: `colour_outside_tokens`, `network_outside_clients`, `device_identity_or_location`. SwiftLint's default style rules are off; several default to error level (identifier length, line length) and would fail builds for reasons the design does not give.
- `excluded` in a custom rule is a regular expression searched anywhere in the file's path, so `/Sources/Tokens/` exempts both the real module and its fixture copy. Matches in comments and strings are ignored (`excluded_match_kinds`).
- Colour rule: colour initialisers (`Color(`, `UIColor(` …), `#colorLiteral`, `Color.<system name>`, and implicit members such as `.red`, `.secondary` and `.systemGreen` (not after an identifier, `)` or `]`, so `rgb.red` is not matched). `clear` is not a colour (`.glassEffect(.clear)` is glass). Token use such as `Color.textSecondary` passes.
- Network rule: a regular expression cannot tell a remote URL from a file URL, so `Data(contentsOf:)` is flagged only when its URL is built inline with `URL(string:`.
- Fixtures in `Config/scripts/tests/lint-fixtures/` mirror the linted paths. In a failing fixture each line the rule must flag ends `// expect`; `lint_test.sh` compares those line numbers with the lines SwiftLint reports, and checks that clean fixtures report nothing.
- Xcode's script environment has no Homebrew on `PATH`; `lint.sh` adds `/opt/homebrew/bin`. A missing SwiftLint fails the build.

## Secret scan

- `make lint` runs gitleaks (`brew install gitleaks`) through `Config/scripts/secret-scan.sh`. `gitleaks dir .` reads ignored files too (about 900 MB of build output, with findings in it), so the script copies the tracked files to a temporary directory and scans that. Untracked files are not scanned until they are added.

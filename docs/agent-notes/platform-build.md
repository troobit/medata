# Platform build: project, scripts, lint

Medata is a hand-written Xcode project over one Swift package, `Packages/MedataKit`. This note covers building, testing and linting them and installing a build on a phone: the `Makefile`, `Medata.xcodeproj`, `Config/` and `Config/scripts/`. The rules are [platform, Builds and developer mode](../../specs/platform/requirements.md#4-builds-and-developer-mode) and the design's [Build](../../specs/platform/design.md#build).

Numbers such as 9.5 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/platform/decision_log.md).

## Toolchain and machine

- Built with Xcode 27.3 (Swift 6.4.4). Package: `swift-tools-version: 6.4`, `.iOS("27.3")`, `.macOS(.v27)`, language mode `.v6` (the newest the manifest API offers). App: `IPHONEOS_DEPLOYMENT_TARGET = 27.3`, `SWIFT_VERSION = 6.0`. The manifest API names major releases only (`.v27` is 27.0), so a point release is given as a string.
- Warnings are errors: `SWIFT_TREAT_WARNINGS_AS_ERRORS` in both xcconfigs for the project's targets, and `.treatAllWarnings(as: .error)`, which the loop at the end of `Package.swift` appends to every target's settings, so a target's own (`-O` for `Estimation`) stay. Both apply to our own targets only, so GRDB's warnings are not errors. `Tools/medata` has neither setting, but builds `MedataKit` with the package's. An incremental build says nothing about files it does not compile, so check a change to these settings from an empty `.build`.
- `make debug` exits 0 on some warnings all the same: `actor-isolated instance method can not be referenced from the main actor`, from passing an actor's method as a closure, is printed as a warning under `error: the following command failed with exit code 0 but produced no further output`. Read the log for `warning:`, and pass `{ await actor.method() }`.
- `#expect(try …)` around a call that cannot throw is a warning in the macro's expansion, and so an error. A concrete type whose method does not throw needs no `try`, though the protocol's method throws.
- A package built for macOS 27 still runs `swift test` on a macOS 26 host; the test binary records `minos 27.0` and loads anyway.
- The iOS 27.3 simulator runtime does not come with Xcode: `xcodebuild -downloadPlatform iOS` installs it (about 9 GB). `make test` and `make test-ui` use `iPhone 18 Pro` with `OS=latest`; override with `SIMULATOR='<name>'`.
- Release device builds sign automatically with team `6G974YC4Z2`; `make release` passes `-allowProvisioningUpdates`. They get the team's development profile, `get-task-allow` included, so `devicectl` can install one on a registered phone. With the three models in, the app is about 1.4 GB and takes under two minutes to build.
- `make test-ui` took 21 minutes for 181 UI tests on four copies of the simulator, build included (26 December 2026, an 18-core Mac); on one simulator they take about 77 minutes. xcodebuild gives each copy one test class at a time, so a long class started last lengthens the run.
- Do not run the package tests while simulators start. `SizeTests` and `GlucoseSourcesTests` have time limits of their own and fail on a machine that busy.
- `make test-ui` gives each test 180 seconds and runs a failed test once more; why, and what that costs, is under Test limits below.

## Test limits

`make test-ui` passes `-test-timeouts-enabled YES -default-test-execution-time-allowance 180 -retry-tests-on-failure -test-iterations 2` (`UI_LIMITS` in the Makefile). `make test` has no limit and no retry.

### The failure they are there for

- A UI test can stop for good at `Wait for rtob.MeData to idle`. XCTest's in-app library counts UIKit's `animationDidStart:` and `animationDidStop:finished:` callbacks and calls the app idle when the count is zero. That wait has no time limit of its own.
- On the iOS 27.3 simulator, when a form's list is removed while a UIKit animation block is running (picking a mode from the entry sheet's menu does this), the stop callback for a position and a size animation on one layer of the list's scroll-edge effect (`Replay`, `ReplayMask` or `Pocket` under `UIKit.ScrollEdgeEffectView`) is sometimes never delivered. The count stays at 1, the app is idle and usable, and every later idle wait in that launch blocks.
- Seen in `EntryTests.testTheModeMenuSwitchesToEachOtherMode`, about once in 10 to 20 runs, alone or in the suite. Any test that swaps a list out during an animation can meet it.
- With the limits, that test fails at 180 seconds with a spindump, the app is relaunched and the test runs again. Two stops in a row (about 1 in 100 to 400 by the rate above) fail the run after six minutes.
- 60 seconds is too short an allowance: three Records UI tests take about 70 seconds each. Allowances are whole minutes, so 120 leaves those tests 50 seconds of slack on a loaded machine; 180 was chosen for that.

### Where this departs from good practice

- **A retry hides an intermittent failure.** A test that fails once and passes the second time leaves `make test-ui` at exit 0, whatever the cause: a race in the app passes as easily as the lost callback. The first failure is only in the result bundle. After a green run, `xcrun xcresulttool get test-results tests --path <latest .build/DerivedData/Logs/Test/*.xcresult>` shows any test with more than one repetition; treat a retried test other than an idle-wait stop as a failure to look into.
- **The retry is not limited to the known failure.** It applies to every UI test, because xcodebuild has no per-test retry flag.
- **The allowance is one size for every test.** 180 seconds is set by the three slowest UI tests. A test that slows from 5 seconds to 100 passes unnoticed.
- **A real failure costs twice.** A test that fails for a real reason runs twice before the run fails; a real hang costs six minutes.
- **The cause is not removed.** The limits contain an OS fault, they do not avoid it. Nothing in the app or the tests is changed to stop the list being removed mid-animation.
- **Retries repeat in the same runner process** (`-test-repetition-relaunch-enabled` is left off). Each UI test launches the app itself, so the app is fresh.

### Finding and confirming a stop

- Where a silent run has stopped: `sample <pid of MedataUITests-Runner> 1` and look for the `(in MedataUITests)` frames.
- That it is this cause: in the simulator's log for the app, `Received request to notify when animations are idle` with no `Sending animations idle reply` after it (`xcrun simctl spawn <device> log show --predicate 'process == "Medata" AND subsystem == "com.apple.dt.xctest"'`).
- To repeat one test: `-only-testing:MedataUITests/<Class>/<test>` with `test-without-building`, `-test-iterations <n>` and `-run-tests-until-failure`.

## Xcode project

- `Medata.xcodeproj/project.pbxproj` is written by hand with fixed IDs (`A000…0101` targets, `…05xx` build phases, `…08xx` configurations). `Medata/`, `MedataTests/`, `MedataUITests/` and `MedataWidgets/` are file-system-synchronised groups; `Config/` is a plain group, so the xcconfigs can be `baseConfigurationReference`s.
- A synchronised group copies every non-Swift file into the bundle, dotfiles included, so two `.gitkeep` files in it fail the build with "Multiple commands produce …/.gitkeep". A file is kept out by naming it in the group's `PBXFileSystemSynchronizedBuildFileExceptionSet` (`…0411` for `Medata`).
- `Resources/Assets.xcassets` holds `AccentColor` (white, the neutral tint of platform 9.5); the app target's `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME` names it. The `#63FF00` accent is never the global tint (`visual/MASTER.md`).
- Two xcconfigs only (`Config/Debug.xcconfig`, `Config/Release.xcconfig`). The shared settings at the top of each are repeated in the other; change both together. `MEDATA_BUNDLE_ID` there feeds each target's `PRODUCT_BUNDLE_IDENTIFIER`. `COPY_PHASE_STRIP = NO` (Xcode's templates set it; the default YES warns when the signed extension is embedded).
- Info.plists are complete files in `Config/` (`GENERATE_INFOPLIST_FILE = NO`). Entitlements (App Group, Keychain group) are in `Config/Medata.entitlements` and `Config/MedataWidgets.entitlements`; the app's also has HealthKit and time-sensitive notifications. Simulator builds carry them in the binary's simulated entitlements, not the signature.
- `MedataTests` imports `Platform` without a package dependency of its own: the module resolves because the app links the `MedataKit` product. The package declares one library product per module so a target can link a module explicitly when it needs to.
- `#if DEBUG` in package code follows the Xcode configuration, so `BuildInfo.configuration` is right in both.
- Shared scheme `Medata` tests `MedataTests` and `MedataUITests`, not parallelised; `make test-ui` turns that on from the command line. `xcodebuild -quiet` hides test results: read them with `xcrun xcresulttool get test-results summary --path <latest .build/DerivedData/Logs/Test/*.xcresult>`.

## Build phases (app target, in order)

`Check stub`, `Check models`, `Print bundled` ([training-segmenter-export.md](training-segmenter-export.md)), `Stamp`, `Lint`, then Sources, and last `Embed Foundation Extensions` (`MedataWidgets.appex`). The widget target has `Stamp` and `Lint` only ([platform-launchers.md](platform-launchers.md)). All run on every build (`alwaysOutOfDate`). Each calls a script in `Config/scripts/` (`Print bundled` calls `Config/print-bundled.sh`) that reads the variables Xcode sets, so the shell tests in `Config/scripts/tests/` call the scripts directly; `make test` runs every `*_test.sh` there.

- **Stamp.** `stamp.sh` writes `#define MEDATA_BUILD_STAMP <sha>[-dirty]-<YYYYMMDD-HHMMSS>` (local time) to `$(DERIVED_FILE_DIR)/Stamp.h`; `INFOPLIST_PREPROCESS` with that prefix header fills `MedataBuildStamp`. Dirty is `git diff --quiet HEAD`: tracked files only. The Info.plist is reprocessed on every build.
- **Info.plist preprocessing runs the C preprocessor.** A `//` in a plist value (a URL) starts a comment, the plist becomes unreadable and the build fails. Any token equal to a macro name is also replaced.
- **Check stub / Check models.** Both do nothing unless `CONFIGURATION` is `Release`. The model check maps `bundled.json` kinds to files: `segmenter` → `Segmenter.mlpackage`, `reconstruction` → `Reconstruction.mlpackage`, `depth-completion` → `DepthCompletion.mlpackage` (training design, Bundling); other kinds are not models. It reads JSON with `/usr/bin/jq`, which macOS ships. `Config/bundled.json` is tracked and written by training's `bundle.py`; `make release` fails without it.
- **MODEL_STUB.** `make debug-stub` sets `SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) MODEL_STUB` on the xcodebuild command line, which reaches package targets as well as the app. `make test` and `make test-ui` set it the same way for the app, because the capture UI tests need the stub models ([estimation-capture-surface.md](estimation-capture-surface.md)).

## Lint

- `.swiftlint.yml` runs only the custom rules (`only_rules: [custom_rules]`), all errors: `colour_outside_tokens`, `network_outside_clients`, `device_identity`, `location_outside_place_search`, `deprecated_scenekit`. SwiftLint's default style rules are off; several default to error level (identifier length, line length) and would fail builds for reasons the design does not give.
- `excluded` in a custom rule is a regular expression searched anywhere in the file's path, so `/Sources/Tokens/` exempts both the real module and its fixture copy. Matches in comments and strings are ignored (`excluded_match_kinds`).
- Colour rule: colour initialisers (`Color(`, `UIColor(` …), `#colorLiteral`, `Color.<system name>`, and implicit members such as `.red`, `.secondary` and `.systemGreen` (not after an identifier, `)` or `]`, so `rgb.red` is not matched). `clear` is not a colour (`.glassEffect(.clear)` is glass). Token use such as `Color.textSecondary` passes.
- Network rule: a regular expression cannot tell a remote URL from a file URL, so `Data(contentsOf:)` is flagged only when its URL is built inline with `URL(string:`.
- Location rule: `CoreLocation`, `MapKit` and their types pass in `RemoteEstimation/PlaceSearch/` alone, the one folder where the food lookup reads the position ([lookup 4.2](../../specs/lookup/requirements.md#4.2)). No device identifier passes anywhere.
- Fixtures in `Config/scripts/tests/lint-fixtures/` mirror the linted paths. In a failing fixture each line the rule must flag ends `// expect`; `lint_test.sh` compares those line numbers with the lines SwiftLint reports, and checks that clean fixtures report nothing.
- Xcode's script environment has no Homebrew on `PATH`; `lint.sh` adds `/opt/homebrew/bin`. A missing SwiftLint fails the build.

## Secret scan

- `make lint` runs gitleaks (`brew install gitleaks`) through `Config/scripts/secret-scan.sh`. `gitleaks dir .` reads ignored files too (about 900 MB of build output, with findings in it), so the script copies the tracked files to a temporary directory and scans that. Untracked files are not scanned until they are added, so a new file's test value can pass `make lint` and fail it once committed: run `git add -N <file>` first. The `generic-api-key` rule flags an assignment to a name such as `key` of a quoted value like `sk-test-0123456789`; a test key with spaces (`not a real key`) is not matched.

## One test run per simulator

- Two `xcodebuild test` runs on the same simulator kill each other's UI test runner. Installing the runner terminates the one already running, and each relaunch terminates the other run's runner again. The tests fail with `Test crashed with signal kill`, twice each because of the retry, and no crash report is written.
- Seen when a second `make test` was started on `iPhone 18 Pro` while one was running there: 22 UI tests failed, and the same classes passed when run alone.
- To confirm: `xcrun simctl spawn <udid> log show --predicate 'process == "runningboardd" AND eventMessage CONTAINS "xctrunner" AND eventMessage CONTAINS "Received termination request"'` shows `installcoordinationd` (the other run's install) or `Termination requested by simulator host` (the other run's launch).
- Before `make test` or `make test-ui`, check `ps -Ao pid,command | grep xcodebuild` for a run on the same simulator. A second run needs its own simulator: `SIMULATOR='<name>'`. The copies `make test-ui` makes of its simulator are Xcode's own and do not meet.
- `IDELaunchParametersSnapshot: debugger version lookup failed` and `no debugger version` are printed on every launch in a passing run. They are not errors; `-quiet` shows them because they go to standard error.

## The phone runner

- `Tools/PhoneRunner/PhoneRunner.xcodeproj` is written by hand as Medata's is, with IDs that start with `B`. It has one configuration, Release, on `Config/Release.xcconfig`, one target with the `Stamp` phase, and the package product `PhoneRun`. `make lint` covers its folder; it has no lint phase.
- `PHONE_RUNNER_ENTITLEMENTS` names its entitlements file in `Config/`: `PhoneRunner`, or `PhoneRunner-IncreasedMemory` with `INCREASED_MEMORY=1`. The Info.plist repeats the name as `MedataEntitlements`, by which the runner says which it is. Automatic signing registers the identifier and gives the larger limit with nothing done by hand.
- `phone_runner_test.sh` fails when `Config/Medata.entitlements` and the runner's default differ in the memory key.
- It builds into `.build/DerivedData/PhoneRunner`, apart from Medata's build.

## The trial copy

Why there is one, the steps to put a build in it by hand and what it shares with Medata are in [TRIAL_COPY.md](../TRIAL_COPY.md).

- `make test-phone` builds Medata with `MEDATA_BUNDLE_ID=rtob.MeData.Trial` and `MEDATA_NAME=Medata Trial` into `.build/DerivedData/Trial`. The entitlements and Info.plists are written with these two settings, so every identifier follows them. What it runs and checks is in [training-trial-copy.md](training-trial-copy.md).
- The link scheme is `$(MEDATA_NAME:lower:rfc1034identifier)`: `medata`, or `medata-trial`. With the same scheme iOS could open a `medata://` link in either app.
- Automatic signing registers the trial copy's identifiers and gives it every capability Medata has, HealthKit and the App Group included, with nothing done by hand.
- `Credentials.accessGroup` and `SharedContainer.group` name Medata's own groups in code. The trial copy is not entitled to them, which is what keeps it out of Medata's Keychain items and shared container.

## Installing on the phone

- `make dev` puts the models in place, makes a Debug build of the checkout for the phone and installs it with `xcrun devicectl device install app`. `DEVICE` (default `you`) is the phone's name in `xcrun devicectl list devices`. To install a tag, check it out first (platform Q18).
- It is a Debug build, with `Estimation` optimised. No target installs the Release build; the command, the stages before an install and going back are in [RELEASE.md](../RELEASE.md).
- The app is installed and not launched; launching fails on a locked phone.
- Every tag is the same app (`rtob.MeData`), so an install replaces the one on the phone and keeps its data, except that a build whose schema differs from the stored one erases the database at first launch, a background one included (`eraseDatabaseOnSchemaChange`, see platform design, Storage). GRDB compares the `type`, `name`, `tbl_name` and `sql` of every row of `sqlite_master`, and SQLite keeps `sql` as it was written, so a space or comment inside a `CREATE` statement is a difference. How to see it before installing is in [RELEASE.md](../RELEASE.md#will-it-erase-the-records).
- The phone must be reachable by the Mac (`State` `connected`, or `available (paired)`, in the device list): by cable, or on the same network once paired.

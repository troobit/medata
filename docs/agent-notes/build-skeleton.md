# Build skeleton

How the project, the build checks and the commands fit together. The rules are in `specs/platform/design.md` (Build).

## Layout

- `Medata.xcodeproj` is hand-written (`objectVersion = 77`) with four file-system-synchronised root groups: `Medata/`, `MedataTests/`, `MedataUITests/`, `MedataWidgets/` (see `launchers.md`). A file dropped in one of those folders joins its target with no project edit.
- Object IDs in the project file are `AA…` followed by a section number (`06xx` targets, `08xx` script phases, `0Cxx` configurations). Keep to it when adding by hand.
- Build settings shared by every target are in `Config/Debug.xcconfig` and `Config/Release.xcconfig`, which repeat their common part because there is no third file. Settings that differ by target (bundle identifier, Info.plist, entitlements, test host, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` for the app only) are in the project file.
- `Config/` is an ordinary group, so its Info.plists are not copied as resources.
- An empty folder holds a `.gitkeep` (`Shared/Formatters/` is the only one). A synchronised group copies dotfiles into the app bundle, so each is listed as a membership exception in the project file. Remove the `.gitkeep` and its exception line when a folder gets its first file.
- The app links the package product `MedataKit` only; the widget extension links `Launchers`. `MedataTests` imports package modules (`import Platform`) without linking them: the symbols come from the host app.

## Toolchain

- Xcode 27.3 on macOS 26. iOS deployment target 27.3, Swift language mode 6 (the newest; there is no mode 7), tools version 6.4.
- The package's macOS target is 26.0 so `swift test` runs on the build Mac (platform Q14).
- App tests need the iOS 27.3 simulator runtime (`xcodebuild -downloadPlatform iOS`). The Makefile's `SIMULATOR` defaults to `iPhone 18 Pro`.

## Build phases of the app target, in order

| Phase | Script | Behaviour |
| --- | --- | --- |
| Lint | `Config/scripts/lint.sh` | SwiftLint over `Medata/`, `MedataWidgets/` and `Packages/MedataKit/Sources/`, whichever exist. The folder list is here, not in `.swiftlint.yml`. |
| Check stub models | `check-stub.sh` | Release with `MODEL_STUB` among `SWIFT_ACTIVE_COMPILATION_CONDITIONS` fails. |
| Check bundled models | `check-models.sh` | Release fails without `Config/bundled.json`, or when a listed `segmenter`, `reconstruction` or `depth-completion` has no `.mlpackage` in `Medata/Resources/`. |
| Stamp | `stamp.sh` | Writes `Stamp.h` to `DERIVED_FILE_DIR`; the Info.plist is preprocessed with it as prefix header. |

- Scripts read only the environment variables Xcode sets, so the shell tests in `Config/scripts/tests/` call them directly. `run.sh` runs every `test-*.sh`.
- `make release` fails until training's bundling command writes `Config/bundled.json`. That is the specified behaviour. Because it stops there, device signing with the team has not been exercised yet.
- The preprocessed Info.plists carry no `DOCTYPE` line: the C preprocessor reads the `//` in its URL as a comment.

## MODEL_STUB

`make debug-stub` and `make test` pass `SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) MODEL_STUB` on the xcodebuild command line. `$(inherited)` keeps `DEBUG`, and a command-line setting reaches the package's targets as well as the app's, which an xcconfig setting does not.

## Lint rules

- Custom rules are regular expressions in `.swiftlint.yml`, each with severity `error`. A rule exempts a module with `excluded`, a pattern on the file path; the fixtures under `Config/scripts/tests/lint-fixtures/` mirror the real paths for that reason.
- `network_outside_network_modules` catches `Data(contentsOf:)` only when its argument is written as `URL(string:` in place. A remote URL held in a variable is not caught.
- `colour_outside_tokens` flags any `.red`, `.blue` and so on after `(`, `,`, `:`, `?` or a space, so an enum case with a colour's name outside `Tokens` is flagged too.
- The lint phase's failure of a real build was not run end to end; the fixture test covers the rules and the script's exit code.

## Secret scan

`Config/scripts/scan-secrets.sh` copies the tracked files as they are in the working tree to a temporary folder and runs `gitleaks dir` on it. A new file is scanned only once it is staged.

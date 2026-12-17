# Changelog

## [Unreleased]

### Added

- The `Medata` Xcode project with the app, unit-test and UI-test targets in synchronised folders, Debug and Release xcconfigs, Info.plists and entitlements in `Config/`, and an app that launches to an empty window.
- The `MedataKit` package for iOS 27 and macOS 27 with the `Platform` (GRDB), `Tokens`, `Navigation`, `Launchers`, `WidgetShared` and `MedataKit` modules and their test targets.
- A `Makefile` with `debug`, `debug-stub`, `release`, `test` and `lint`.
- The build stamp `<sha>[-dirty]-<YYYYMMDD-HHMMSS>` in the app's Info.plist and `BuildInfo` in `Platform` (platform 5.1).
- Release build checks: `MODEL_STUB` fails a Release build, and so does a model that `Config/bundled.json` lists but `Resources/` lacks (platform 4.2, 4.3).
- SwiftLint rules, run as a build phase, for colours outside `Tokens`, network use outside `LibreLinkUp` and `RemoteEstimation`, and device identifiers or location; `make lint` also scans the tracked files for secrets with gitleaks (platform 2.3, 2.4, 3.1, 9.2).
- Shell tests for the build scripts and lint fixtures, run by `make test`.
- A root `README.md` with the coloured logo and the app's name.
- Design drafts for records, glucose, dosing, estimation and training.
- The design of estimation's volume step: the shape-model contracts, the resting surface, the six methods as a depth image, a scale and a plane, the card, points placed from two photos, the estimate order, confidence, remote application and model sources (estimation Decision 7, Q42 to Q47).
- The rest of the training design: further datasets, the calibration fit, the benchmark by method and tier, shape-model tooling with the scale threshold, the estimate-order command and the model host (training Q41 to Q46).
- `Estimate order` on the Capture settings screen, which lets the user rearrange the methods (estimation 13.12).
- The step in progress on the estimating screen: `Finding food`, `Measuring`, `Working out` (estimation 2.5).
- Sources E14 to E16 in `docs/references.md`, with what was measured on the `research` captures.
- Task lists for records, glucose, dosing, estimation and training.
- The FreeStyle Libre 3+ as the only sensor, with its link and pairing types defined; trend symbols and the age format.
- Estimation methods `fused` and `stereo`, blends, and an estimate order per capture path decided by a paired test on weighed meals.
- A confidence tier taken from a bound measured on weighed meals.
- Remote answers applied whole or by name, held behind `Use <model tag>` until the order places them.
- Training rules for the pooled calibration fit, the measured bound, replay parity and the report of what estimates missed.
- A ledger of sources for estimation and training in `docs/references.md`.

### Changed

- The first build's segmenter is retrained with the `research` R16 recipe; no checkpoint is carried and `lineage.py adopt` is gone (training Q47).
- Deleting a record removes every snapshot that names it, through one deletion entry point; glucose readings have their own table.
- Settings other specs keep, and the quick-add presets, live in `UserDefaults`; the starting presets are constants in the code.
- The Lock Screen refresh acts once the phone is unlocked.
- Record bounds are 1,000,000 glucose readings and 20,000 other events.
- Model size is reported, not limited; each shape model has 30 s, and no time is set for the whole wait.
- One estimate has no memory figure; it must complete without the system ending the app (estimation 14.4).
- The platform design names the `LibreLinkUp` module, the widget's `LogCarbsIntent`, three bundled models, and foreign keys and secure delete on the database.
- The dose rules carry no allowance, guard or prompt for incomplete records (dosing Q44).
- Estimation and training requirements are approved.
- Fixes from the review of the six designs as a set: one `EventLog` that also announces deletions, child tables keyed by their owner, identities bound as text, a checkpoint after each deletion, runs of `cgm` readings only, the food finder run before the volume step, a build that works with no reconstruction model, and one attempt record shared by estimation and training.
- Dosing's insulin settings and scheduled doses live in `UserDefaults`; its tables hold only what belongs to records.
- Depth Pro as published is the first bundled reconstruction model (estimation Q42).
- In 2-view a part of a food counts where it falls on any food or outside the oblique frame, and `scaled` is sized by distance (estimation 4.5, Q48).
- The six designs are approved as a set.
- The six task lists are approved.


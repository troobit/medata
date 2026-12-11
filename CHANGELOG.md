# Changelog

## [Unreleased]

### Added

- Design drafts for records, glucose, dosing, estimation and training.
- Estimation methods `fused` and `stereo`, blends, and an estimate order per capture path decided by a paired test on weighed meals.
- A confidence tier taken from a bound measured on weighed meals.
- Remote answers applied whole or by name, held behind `Use <model tag>` until the order places them.
- Training rules for the pooled calibration fit, the measured bound, replay parity and the report of what estimates missed.
- A ledger of sources for estimation and training in `docs/references.md`.
- The source documents the specs were written from, under `specs/_source/`.

### Changed

- Deleting a record removes every snapshot that names it, through one deletion entry point; glucose readings have their own table.
- Settings other specs keep, and the quick-add presets, live in `UserDefaults`; the starting presets are constants in the code.
- The Lock Screen refresh acts once the phone is unlocked.
- Record bounds are 1,000,000 glucose readings and 20,000 other events.
- Model size is reported, not limited; each shape model has 10 s.

### Removed

- The `volume-smoke-test` spec.

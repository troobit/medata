# MVP device session — 2026-10-09

This is a one-day handoff for a human using the paired iPhone 16 Pro. It needs
the model already bundled in the app and no training or dataset work. The main
goal is the only remaining end-to-end MVP acceptance: capture one meal, record
its carbohydrate estimate, and inspect the dose estimate from that saved meal.

## Before starting

- Work from the repository root on `research`. Check `git status --short --branch`
  and keep any unexpected local edits intact.
- Connect and unlock the iPhone 16 Pro. Confirm Developer Mode and device
  development services are enabled. The last recorded attempt installed the
  app but SpringBoard refused to launch it while the phone was locked.
- Have a familiar, carbohydrate-containing plate available. A kitchen scale is
  useful for the gram-entry follow-up, but is not needed for the main MVP pass.

## Required MVP pass

1. Run `run_silent make dev` from the repository root. Record the printed
   `DEPLOYED BUILD STAMP`; confirm the app launches. The build uses the bundled
   R16 model (`88d34e27e8bf`). No model export or training command is needed.
2. In Capture, confirm the visible mode is `1-VIEW · LiDAR`. Capture the plate
   and wait for Review. Confirm the estimate is finite and greater than zero,
   then Record it.
3. Open the saved meal from Records and open its dose estimate. Confirm the
   dose view names the saved meal and shows the carbohydrate basis from that
   record. Note the displayed values and any mismatch; do not mark the task
   complete from a build alone.
4. Pull `sudo make logs LOG_LAST=30m` and record the launch stamp, model source
   on the meal, capture outcome, and prediction time. Use task 14 in
   `specs/estimation/model-production/tasks.md` as the acceptance ledger.

If launch fails, record the exact device error and stop at that blocker. If
capture or dose fails, save the field note and build stamp so the next fix has
reproducible evidence.

## If the main pass succeeds

Use remaining device time on these open checks, in order:

1. **Records intake editor** — task 21 in
   `specs/data/manual-carb-intake/tasks.md`. Open both a manual and quick-add
   entry. Check the prefilled amount, time and macros; save one edit and confirm
   Records and Graph update once; cancel another and confirm it changes nothing.
   In Select mode, a tap must select the row. Check swipe and bulk deletion.
2. **Exact gram entry** — task 9 in `specs/serving-adjust/tasks-ios-app.md`.
   Open Edit grams on a food row, enter a known weight, confirm the carbohydrate
   total updates, and check 1 g nudges while the editor is open. After Done,
   confirm ordinary serving steps return. Try a long serving label and larger
   text. A portion edit is not weighed benchmark truth.
3. **Blood glucose graph** — task 25 in
   `specs/data/fingerprick-glucose/tasks.md`. Inspect Day, Week and Month with
   zero, one and multiple existing blood readings. Check that the dashed blood
   path is chronological, ends at measured readings, and stays separate from
   sensor points, including when timestamps coincide. Do not add invented
   glucose readings to create a test case.

Update each owning task with what was observed. Complete a task only after its
device criteria pass; otherwise leave it open and record the failure. For a
capture issue, `make field-pull` can bring the bundle and outcome into the
corpus. The durable MVP sequence and current status live in
[`../mvp-delivery.md`](../mvp-delivery.md).

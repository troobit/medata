# Prerequisites for Model Production

These are the human/data-gated stages that need a dataset, compute, Xcode, a physical iPhone, or weighed meals. The code-actionable work lives in `tasks.md`. Stage numbers refer to the design §2.1 process table. Decision 15 and revised Req 6.3 set the current single-developer MVP path; the original staged gate below records how the model was produced.

> **Operational runbook:** [`docs/mvp-unblock-runbook.md`](../../../docs/mvp-unblock-runbook.md) turns this checklist into ordered, time-boxed steps with go/no-go gates. Use it to actually run the work; use this file as the authoritative stage-by-stage checklist behind it.

## Current MVP path

The trained R16 model (`coreml_88d34e27e8bf`) is bundled. A Release build was installed on the paired iPhone 16 Pro on 2026-10-06; launch was denied because the phone was locked. The next observation is one Single capture → finite carb estimate → Record → dose estimate from that meal. `tasks.md` task 14 tracks it. Prediction time is captured by the app. ANE reporting and model accuracy work follow the live pass.

## Original production sequence (historical)

The sequence below was written before the trained model existed. It is retained as production history; Decision 15 replaces its MVP acceptance gate.

**Ordered path to the MVP gate (each step gates the next):**

1. **Stage 0 — Acquire FoodSeg103** (download). → unblocks the automated remap + split (Stages 1–2, already scripted).
2. **Stage 3 — GPU training run** → `build/checkpoint.pt`. Validation records mean and per-class IoU into lineage.
3. **Export (automated, gated)** — run `export.py` on macOS; the task 6/7 gates (equivalence, parity, channel order, ≤ 10 MB budget, metadata stamp) run automatically and bundle `segmenter.mlpackage`. No new human judgement, but needs a Mac + the checkpoint.
4. **Stage 7 — On-device verification** on the iPhone 13 Pro Max (ANE residency + a real capture). **This is the MVP gate (Req 6.3).** *(Superseded 2026-07-25: the verify device is now the iPhone 16 Pro on iOS 26.5 — the hardware floor moved per segmenter-foundation Decisions 22/26.)*

**Off the critical path (deferred past the MVP gate):** β_c gravimetric calibration (Stages 9–10). The MVP ships every class at β = 1.0 / `uncalibrated_unity`; calibration only tightens accuracy later and is not required to ship.

The detailed runbook for each stage (commands, flags, acceptance bars) is in [`docs/ml-training.md`](../../../docs/ml-training.md); this file is the human-gated checklist that runbook feeds into.

## Dataset (Stage 0)

- [x] **Acquire FoodSeg103** (Apache 2.0, https://xiongweiwu.github.io/foodseg103.html). Needed: the raw dataset on disk for the automated remap (`build_class_mapping.py`) and fixed-seed split (`prepare_dataset.py`). Record the source version / archive SHA so it can be written into `build/lineage.json` (`foodseg103_source`). Satisfies **Req 2.4**; feeds Req 1.3 lineage. *Done 2026-07-04:* on disk at `data/foodseg103/` in the release layout, all 7,118 pairs verified. Source of record is the HF parquet mirror (canonical zip host was down; mirror preferred by user decision) — provenance + SHA-256 release identifier in `data/foodseg103/SOURCE.md`, which is what `foodseg103_source` should carry. EXIF gotcha on 4 train images noted in `docs/agent-notes/dataset-strategy.md` §5.

## Training (Stage 3)

- [x] **Palette class-list lock — blocks the training run.** Before starting the GPU job, confirm the palette is locked at the final v1: `ClassPalette.v1Standard` redefined in place with the eight coarse liquid classes (water, coffee, tea, milk, fruit_juice, soup, beer, wine), giving 24 solid + 8 liquid + 3 special = 35 channels — the enumerated ordered list in `MedataCore/Sources/Segmentation/ClassPalette.swift` / `tools/food_db/generate.py` FOOD_DATA — and that the FoodSeg103 remap (`class_mapping_foodseg103.json`) targets it. The trained checkpoint's output-channel count must match the shipped palette; training on the pre-liquid layout forces a full retrain. Recorded per `specs/estimation/nutrition5k-calibration/` Req 9.4 (Decisions 22–23 of that spec). *Verified 2026-07-04:* all three legs agree at v1/35 — `ClassPalette.v1Standard`, `generate.py` `verify_palette_lock` passes, and `class_mapping_foodseg103.json` regenerated from the real `data/foodseg103/category_id.txt` (diff vs the committed artifact: one cosmetic source-name capitalisation, "French beans"; routing identical). `pytest tools/segmenter/tests` 44 passed / 1 torch-skipped; `make test` XCTest 364 (3 skipped, 0 failures) + swift-testing 114 passed.
- [x] **Run the GPU transfer-learning job** (`tools/segmenter/train.py`): DeepLabV3 + MobileNetV3-Large @ 513×513 → `build/checkpoint.pt`. Needs: the remapped dataset and a CUDA GPU. Satisfies **Req 3.1**; produces the per-class report (Req 3.3). *Done 2026-07-06:* two full runs completed on local MPS (not CUDA). Shipped checkpoint is `tools/segmenter/build/checkpoint_letterbox.pt` (model_version `24e0b022241a`) from the letterbox training recipe — closes the Decision 9 train↔runtime square-resize skew — 60 epochs with augmentation incl. the new independent vertical flip (commit 0e5f46a). Held-out validation (stage 4, `run_validation.py`): mean food-class IoU 0.4054 (previous model 0.4259); staples white_rice 0.6022 / chips_fries 0.5671 / pasta 0.5538 / potato_boiled 0.4648 / bread_white 0.4315, with brown_rice / bread_wholemeal / potato_mashed absent from the held-out split.

## On-Device Verification (Stage 7 — the MVP path)

- [ ] **Verify Apple Neural Engine residency** for the exported `segmenter.mlpackage` in Xcode's Core ML performance report. Needs: a Mac + Xcode and the bundled artefact. This is a post-MVP performance measurement under revised Req 6.1; device prediction time is already recorded per capture.
- [ ] **Run a device capture** with the bundled Core ML segmenter on the v1 hardware floor (**iPhone 13 Pro Max**). Assert: `estimate.end success=true` (DEBUG-only signpost, `Pipeline.swift:468-473`), `segmenterSource = coreml_<…>` (not the dev-stub tag), a finite carbohydrate value **> 0**, and a non-degenerate food mask whose coverage is plausible for the captured plate (a deployment-distribution sanity check, distinct from the FoodSeg103 mIoU bar). Satisfies **Req 6.2**. This is also where the UI honesty surface (task 10) is verified by build + on-device per the testing-minimal posture. *Status 2026-07-06:* model `24e0b022241a` exported and bundled (`segmenter.mlpackage` carries `medata.modelVersion=24e0b022241a`), deployed to the iPhone 16 Pro (`you`) via `make deploy-release`, build stamp `0e5f46a-20260706-120508`; install OK, launch/capture verification still pending (device locked) — not ticked.

## β_c Calibration Execution (Stages 9–10 — deferred past the MVP gate)

- [ ] **Acquire ≥ 30 gravimetric meals per class** — calibrated kitchen scale, per-item weighing, matched capture per meal. This is the **single largest project risk**: until it exists every class ships with β = 1.0 / `uncalibrated_unity` and the v1 accuracy bar cannot be measured. Satisfies **Req 8.2**.
- [ ] **Run calibrate + bake** once the meals exist: `make_fixtures.py` (SHA-256-stamped, checkpoint-pinned) → `HarnessCLI calibrate` → `build/beta.json` → `tools/food_db/generate.py` bake into `cofid_db.sqlite`. The harness code and the palette↔DB bake lock (tasks 11–12) are already in place; only the data and the run are missing. On calibration a class flips `uncalibrated_unity` → `calibrated`, the honesty surface stops flagging it, and the v1 accuracy bar (MAPE < 20%, MAE ≤ 25 g) becomes measurable for that class. Satisfies **Req 8.3** (and exercises the Req 8.4 lock). See `docs/ml-training.md` §§8–9; commands are not duplicated here.

## Notes

- The single-developer MVP acceptance (**revised Req 6.3**) is a real single-view plate photo → carb estimate → recorded meal → dose estimate on the iPhone 16 Pro. Structural export checks and bundled lineage remain the model-build contract. ANE reporting, β_c calibration, numeric-accuracy bars, and two-view capture are follow-up work.
- Dataset-prep stages 1–2 (class mapping, fixed-seed splits) are automated and already scripted — they are not listed here, but they cannot run until Stage 0 provides the dataset.

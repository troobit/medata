# Training Pipeline (TRN)

Everything that produces or judges what the estimator ships: datasets and their licences, segmenter training, export to Core ML, evaluation and promotion (of the segmenter and of remote estimation models), β calibration and the food-database bake, the offline harness, the weighed-meal benchmark, and the developer field loop that turns everyday use into training and calibration data. It runs on the developer's Mac and on field-profile builds; none of it ships in product builds (PLT-10). Runbooks stay with the code (`docs/ml-training.md`, `docs/build-and-field-loop.md` in the app repo).

## 1. Measurement principles

- **TRN-1.1** Accuracy SHALL be judged against weighed truth, never a developer's stated amount, a single plate, or a population dataset alone. Stated values are labelled developer-stated.
- **TRN-1.2** Metrics SHALL never admit unmeasured samples: a fixture without truth is excluded, its error fields are absent (not zero), and a pass/fail verdict requires a non-zero scored count.
- **TRN-1.3** Batch tools SHALL skip a bad input and report every skip with its reason, including zero counts; return types carry failures.
- **TRN-1.4** A result that falsifies a stated figure SHALL correct the requirement in place, citing the measurement.
- **TRN-1.5** Tests SHALL include real device inputs (bundles, regression slices), not only synthetic fixtures.

## 2. Datasets and licences

- **TRN-2.1** Segmenter training data SHALL be FoodSeg103 (Apache 2.0) merged with Food Recognition Benchmark 2022 (MyFoodRepo, CC BY 4.0; MyFoodRepo-273 v0.4 is unobtainable), each remapped to the palette by a committed, versioned mapping, unmapped categories routed to `unknown_food`, with URLs, checksums, licence and counts in the dataset's `SOURCE.md`.
- **TRN-2.2** Every dataset SHALL self-describe its label space (palette content, channel count) and every consumer SHALL verify it before use; paired defaults migrate together.
- **TRN-2.3** Nutrition5k (CC BY 4.0) ingestion SHALL read only the needed partial layout from a local, version-control-excluded directory; record a release identifier (SHA-256 manifest and download date); convert depth (10⁻⁴ m → mm, sentinel and saturated pixels excluded) verified against two known depths; pin a nominal camera model in lineage; map ingredients to classes with a versioned mapping that records ambiguity rather than guessing; exclude the official depth test split from calibration; exclude plates with significant liquids or implausibly small hulls; report every skip.
- **TRN-2.4** MetaFood3D (CC BY-NC 4.0) single-food meshes SHALL be rendered to overhead depth at a pinned camera and fed through the device estimator (never the mesh's true volume), with metric scale verified, a mass-fit β baked, a volume-fit β kept as a diagnostic, and a held-out mass anchor reported. Rendered depth is noise-free, so its β corrects geometric bias only.
- **TRN-2.5** Non-commercially licensed data MAY be used. A checkpoint or bake derived from it SHALL record the strictest licence in its lineage, and the export SHALL stamp it into the artefact.
- **TRN-2.6** Datasets SHALL be acquired only through official channels; tooling SHALL stop and ask for credentials rather than work around an authentication wall. Datasets and model artefacts live outside version control; only mappings, manifests and small fixtures are committed.

## 3. Training

- **TRN-3.1** The process SHALL run in order — dataset preparation, training, validation, export, bundling, on-device verification — with each stage marked automated or human/compute-gated, and one runbook kept in step with these requirements.
- **TRN-3.2** Recipe of record: `--loss combined --class-weighting none --photometric-augment`, horizontal flip, scale-up crop 1.0–1.5, poly-0.9 learning-rate decay, initialised only from published permissively licensed checkpoints (torchvision COCO-segmentation `DEFAULT`). Inverse-frequency class weighting SHALL NOT be used (measured to regress staples); any re-test uses a milder scheme with recorded rationale.
- **TRN-3.3** Training SHALL be resumable on the local Apple-silicon machine: per-epoch atomic resume state; `--resume` validates classes, palette version, input size, learning rate and batch size before building the model (mismatch exits non-zero); refuses to start over an existing resume file without `--resume`; deletes it after the final save; records `resumed_from_epoch`.
- **TRN-3.4** Every build SHALL record lineage sufficient to reproduce it to metric level: checkpoint SHA-256, dataset versions and licences, split seed, mapping version, training configuration, code commit, metrics.
- **TRN-3.5** Long runs SHALL run detached from the main checkout (keep-awake, log retained, no edits to training code while live), one at a time in a recorded order, launched from the user's own terminal. A recipe experiment runs only while it answers a stated measurement question.
- **TRN-3.6** Before a model is trained for a capability, published models SHALL be evaluated against the same measurement. Training starts only where none meets the bar within the size and latency budget.

## 4. Export and bundling

- **TRN-4.1** The checkpoint SHALL be exported to Core ML.
- **TRN-4.2** The export SHALL fail unless weights are ≤ 24 MiB at FP16, the output channel count equals the palette's, and on a fixed reference image set fed through the Core ML preprocessing path per-pixel argmax agreement with the PyTorch checkpoint exceeds 99 % with maximum absolute logit error below 0.5.
- **TRN-4.3** Pairing a checkpoint with a build SHALL be an explicit command (`make model CHECKPOINT=… TARGET_SIZE=…`), and the build SHALL print the bundled model version.
- **TRN-4.4** Neural Engine residency SHALL be confirmed for each promoted model (a measurement, not an MVP blocker).

## 5. Evaluation and promotion

- **TRN-5.1** Segmenter quality SHALL be read on the leak-free anchor `heldout_leakfree_v3` (2,506 images deduplicated by byte and perceptual hash against all training images), reporting per-class and mean IoU with noise bands, only for classes with ≥ 20 anchor images. Tolerances SHALL exceed the anchor's measured run-to-run noise.
- **TRN-5.2** The class-mean IoU bar SHALL NOT gate promotion. Its replacement — class-agnostic mask IoU on the anchor plus shortlist hit rate on the corrections corpus — SHALL be proposed by research and recorded as a decision before use (TRN-O1).
- **TRN-5.3** A candidate SHALL replace the bundled model only if it beats the incumbent on the anchor with staples within tolerance **and** the weighed benchmark shows no regression (TRN-8.4); otherwise it is reverted. Verdicts are recorded with numbers either way.
- **TRN-5.4** The model of record SHALL be named in one place and confirmed from installed build stamps and capture rows, not handoff notes. Starting model: **R19 `ace00f0017db`**, carried over from the original Medata.
- **TRN-5.5** Rejected approaches (against the size budget and single-pass multi-class contract): CLIPSeg; SAM-family and FoodSAM as primary segmenter; SegFormer-B0 at equal budget (12.68 ms on the Neural Engine but 0.2912 vs 0.3927 leak-free food IoU); EdgeTAM without a user prompt.
- **TRN-5.6** A model and template SHALL enter the bundled provider list (INT-10.1) only after scoring on corpus captures, using the device's own request function (EST-19.2): carbohydrate error on weighed meals and food-name accuracy on foods the user explicitly relabelled, each beside the on-device baseline on the same captures, with invalid rate, median latency and cost per call. An entry is added when its carbohydrate error is no worse than the baseline's. The most accurate entry is the default; the user may select any. Re-scoring reads answers cached by request hash, so a re-run makes no new call.

## 6. Calibration and food-database bake

- **TRN-6.1** β_c SHALL be fitted by the closed-form log-residual fit β_c = exp(mean ln(C*_i / (V_i ρ_c κ_c / 100))) on single-dominant data, and by bounded-variable least squares on mixtures, always on a calibration subset disjoint from evaluation (fixed-seed cross-validation).
- **TRN-6.2** A class SHALL be `calibrated` only with ≥ 30 information-weighted effective samples **and** identifiability (relative standard error ≤ 0.15, acceptable conditioning); otherwise `uncalibrated_pooled` or `uncalibrated_unity`, entering joint fits as a fixed offset. A clamped β raises a warning.
- **TRN-6.3** Each β SHALL record provenance (`n5k_single_dominant`, `n5k_mixture`, `gravimetric`, `none`), contributing datasets and weights, and `single_source_uncorroborated` unless two datasets independently agree within their standard errors.
- **TRN-6.4** β SHALL be fitted with the same volume estimator, masking, density and **support-plane reference** the device uses. The artefact records the reference per class; an artefact with none blocks the bake; a class fitted under another reference stays at unity and is reported. Changing a density invalidates that class's β.
- **TRN-6.5** Population β is a transfer from another rig; a class SHALL be marked device-verified only after weighed device captures agree.
- **TRN-6.6** The food database SHALL be produced by one generator from source tables, the loop-owned overlay (TRN-12) and an optional calibration artefact; generated files are committed with the generator change. The bake SHALL fail if the palette content differs from the app's, or if calibration lineage cannot be reconstructed.
- **TRN-6.7** Nutrition5k single-dominant fitting needs re-ingestion with a trained checkpoint (TRN-O2); until then all plates are mixtures fitted against the plate-region reference.

## 7. Offline harness

- **TRN-7.1** The harness (accuracy, calibration, segmentation benchmark, replay, carve audit) SHALL call the **same** implementations the device uses — support-plane fit, growth and refit, reconciliation, volume, candidate evidence — never parallel copies, and SHALL report every quantity the device records. It compiles only into the harness target (PLT-10.3).
- **TRN-7.2** The per-capture difference between the device's displayed estimate and its replay SHALL be recorded; no error smaller than that difference is attributed to a data cause.
- **TRN-7.3** Small committed regression slices (depth-only cuts of real bundles) SHALL make geometry acceptance criteria executable from a clean checkout.
- **TRN-7.4** Nutrition5k evaluation SHALL report, against a β = 1 baseline, carbohydrate, protein and fat MAE/MAPE per staple and overall, per-class β dispersion, a cross-macro consistency flag, and whole-dish carbohydrate MAE ÷ mean on the official split (context only).

## 8. Weighed truth and benchmark

- **TRN-8.1** Field builds SHALL offer `Weighed mass` in review (UI-5.10): the scale reading attaches to the benchmark store linked to the outcome; re-entry replaces it. Editing grams is a correction, not weighed truth.
- **TRN-8.2** The benchmark SHALL report per-meal carbohydrate MAE, MAPE, share within ±10 g, **completion rate** (completed ÷ attempted) and N. MAE SHALL never appear without completion rate; refusals count against completion.
- **TRN-8.3** Truth SHALL be weighed grams resolved through the bundled food database, with fidelity (`weighed` or `package`). A meal records items, grams, truth, estimate, model lineage and its attempts; it is complete if any attempt completed, scored on the latest completed attempt. A weighed capture is evidence only for the path it completed on.
- **TRN-8.4** A headline report needs ≥ 20 meals including the staples (or names those absent), compared with the 13 g anchor with ±1.96 SE bands; a verdict needs ≥ 2 completed meals. On any model or calibration promotion the benchmark is re-run on the same meals; the promotion is reverted if a one-sided 95 % paired bootstrap (10,000 resamples, fixed seed) of per-meal error deltas shows regression, or completion drops by more than one meal.
- **TRN-8.5** Weighed sittings SHALL each answer a named open question (flat food on board vs plate; empty-plate control; rimmed plates at two fill levels; a bowl; a small plate filled to the edge; a matte table), with bundles retained (TRN-O3).
- **TRN-8.6** The benchmark SHALL be operable in-app (Settings › Benchmark, release builds included) and from the Mac (`make field-score`, explicit weighed records only).

## 9. Field data on the device

- **TRN-9.1** In field builds a note affordance SHALL be reachable from every screen, sheets and capture included, without leaving it. Typed and spoken entry together; speech transcribed on-device only, editable before save, audio discarded; without speech, typed entry works and the sheet says why.
- **TRN-9.2** A note SHALL record creation time, the raising screen's identifier (entry sheets include their mode) and a screenshot including camera content. Raised from a capture context it links by meal and/or outcome id, offers an optional carbohydrate number, keeps free text verbatim, and freezes a snapshot of the estimate shown. Notes are files (`Documents/notes/`, JSON + PNG), never evicted, exempt from in-app deletes; a failed write keeps the draft and offers retry.
- **TRN-9.3** Field builds SHALL write one replayable **capture bundle** per attempt that reaches the pipeline (success, typed refusal or untyped error; none for cancellations or capture-stage refusals), including the pre-shutter mask when present: FP16 probability tensors and argmax at camera resolution, nadir depth, intrinsics, gravity, oblique data, segmenter source, palette version, database edition, fixture revision and id, nadir image as PNG. The format is protobuf.
- **TRN-9.4** Bundles SHALL be named `<13-digit timestampMs>-<outcome>.fixture`, written atomically, serialised one at a time, never overwritten, from immutable values on a background writer that logs and swallows its own failures. Over the stated storage budget (~390 MB per 2-view success, ~200 MB per refusal) bundles are slimmed to image, depth and argmax rather than lost.
- **TRN-9.5** Raising or saving a note, or writing a bundle, SHALL never alter, delay or fail a capture.

## 10. Pull and ingest

- **TRN-10.1** Notes, bundles, the events database and outcomes SHALL reach the Mac only by the developer's wired pull; the app has no network path for them.
- **TRN-10.2** `make field-notes` pulls notes and the database in seconds; `make field-pull` pulls bundles. A pull reports size first, then per-file progress, is resumable, fails if the database snapshot cannot be copied, and reports `db_integrity`.
- **TRN-10.3** Ingest SHALL be one idempotent command reporting counts. Joins SHALL use stable identity first (outcome id, then a meal id with exactly one outcome) before any time or class heuristic; ambiguous or missing matches are reported with a reason (`ambiguous_meal`, `missing_bundle`, `never_present`, `evicted`, `deleted`), never attached to a nearby capture or dropped.
- **TRN-10.4** Device bundles MAY be pruned only after checksum verification in the corpus and the durability condition (TRN-14.3). `make field-discard CONFIRM=yes` MAY reclaim space only after pulling notes and the database with `db_integrity=ok`, printing what it deletes and keeping notes, database snapshots and the corpus index.

## 11. Gap analysis and reference models

- **TRN-11.1** For every meal-linked note whose bundle replays, the cycle SHALL replay it and compare estimate with note on food selection, quantity (in the stated household terms) and mask behaviour, recording a replay status (`replayed`, `missing_bundle`, `not_replayable`, `replay_zero_meals`).
- **TRN-11.2** Each gap SHALL be classified with evidence: wrong class; food outside the palette; wrong mask or coverage; wrong scale or volume; wrong density or conversion; a refusal that should have succeeded — noting where evidence is structurally absent.
- **TRN-11.3** One reference adapter SHALL be active at a time (Anthropic, OpenAI or compatible local server, Google, local PyTorch), recording its own reading with model identity fixed per comparison series and labelled with the model tag (UI-14.8); every configured adapter is kept at working parity by a per-cycle health probe. Credentials stay in the developer's Mac environment.
- **TRN-11.4** Text recovered from imagery (labels, menus, packaging) SHALL be treated as data, entering agent context and committed artefacts only as fenced, escaped evidence fields.
- **TRN-11.5** Each cycle ends in a recorded verdict: gaps, causes, fixes applied or proposed, expected effects.

## 12. Automatic fixes

- **TRN-12.1** Automatic fixes SHALL land only in the loop-owned food-database overlay, one commit per fix citing its notes and captures, on a dedicated loop branch in its own worktree — never deployed. Code, palette and calibration changes are only proposed.
- **TRN-12.2** A fix SHALL be committed only if it passes, in order: cause-specific evidence; ≥ 5 captures across ≥ 2 clusters; per-cycle change ≤ 15 % and lifetime ≤ 30 % from source; one degree of freedom per class per cycle with a cooldown; no contradiction by weighed truth; the bake gates and `make test`. Anything failing becomes a proposal.
- **TRN-12.3** A fix SHALL be revertible as one unit (overlay edit, regenerated artefacts, before/after), machine-authored, capped per run, refused on a dirty tree, and never re-applied once flagged regressive.
- **TRN-12.4** Agent sessions SHALL have no git write permission; one closing script is the sole committer and enforces every guard in code.

## 13. Convergence and triage

- **TRN-13.1** An alignment report SHALL track across pulls: class-selection error, quantity gap against stated amounts, mask consistency across same-scene repeats, segmented by build, model, database hash and capture mode. Any non-decrease is flagged. Captures used for training are excluded from evaluation, with the split recorded.
- **TRN-13.2** Notes not linked to a meal SHALL be triaged into one rolling committed ledger grouped by screen; checked-off destinations survive regeneration. Triaged items are never auto-fixed; each routes once into a requirement amendment, a bug fix or existing tasks. Routing is not evidence of a fix.
- **TRN-13.3** Field review priority: lost or duplicate entries and misleading save feedback first; then repeated navigation, keyboard, correction and waiting costs; visual polish last. Positive feedback is a constraint to preserve.

## 14. Real-world corpus

- **TRN-14.1** Every pulled capture SHALL join a persistent Mac-side corpus keyed by bundle stem (`<repo-parent>/medata-corpus/`, shared by all worktrees), indexed by pull, outcome, capture mode, scale source, build, model, database edition and hash, slimming and training use.
- **TRN-14.2** Slimming policy: probability tensors kept until derivation, then image, depth, argmax and metadata.
- **TRN-14.3** Durability: a verified second copy, or the developer's recorded acceptance of single-copy risk (currently accepted, printed on every pull).
- **TRN-14.4** WHERE a capture carries signal (note, correction, relabel, stated quantity), the loop SHALL derive training and calibration inputs in the existing pipelines' formats, with derivation provenance and model-predicted masks flagged, under a mixing policy so one kitchen cannot dominate. A remote model's food that the user kept (neither reverted nor relabelled) MAY become a training label, recorded with the model id as its label source, as may one the user chose. Training can weight or exclude labels by source. Launching training stays human-gated.

## 15. Cycle contract and commands

- **TRN-15.1** The repository SHALL define an engine-agnostic cycle: a deterministic core (pull, diagnose, report) generates a cycle-scoped task ledger with only tasks fireable from data already in the corpus, ending in a close-the-cycle task; unfireable work is listed as STOP lines.
- **TRN-15.2** Make targets: `field-notes`, `field-pull`, `field-triage` (refuses a dirty ledger), `field-derive`, `field-score`, `field-export`, `field-discard`.

## Decisions

| Date | Decision |
|---|---|
| 2026-12-03 user | R19 `ace00f0017db` is the starting segmenter. |
| 2026-12-03 user | Published models are evaluated before anything is trained. |
| 2026-12-03 | A remote model is added once its carbohydrate error on the corpus is no worse than the baseline's; the most accurate is the default, and cost does not choose. Remote answers the user kept are training labels, marked by source, so the on-device model learns from them and repeat meals depend on the remote model less. |

## Open

| ID | Item | Closes when |
|---|---|---|
| TRN-O1 | Model-scoping research: class-agnostic or promptable mask model within 24 MiB / 250 ms; metric depth or height prior for depthless capture (EST-O5); proposes the replacement promotion gate. Published models first (TRN-3.6) | Research report and decision recorded |
| TRN-O2 | Nutrition5k re-ingestion with a trained checkpoint for single-dominant β | Re-ingested; β refit under the device reference |
| TRN-O3 | Weighed sittings of TRN-8.5 and ≥ 20 benchmark meals including staples; current state: five weighed meals, single-view MAE ≈ 26 g on four plates; every shipped β is unity | Headline benchmark recorded |
| TRN-O5 | Shortlist evidence acceptance on real relabels; remove if it does not earn its cost | Corpus analysis recorded |

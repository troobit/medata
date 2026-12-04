# Specs Overview

> How specs are written, tracked, and turned into code: [PROCESS.md](PROCESS.md).
> Cross-cutting architectural decisions are distilled in the meta decision log: [DECISIONS.md](DECISIONS.md). Per-spec decision logs below remain authoritative for detail.

> **Domain** ([PROCESS.md §3](PROCESS.md#3-directory-structure-spec-boundaries-and-naming)) — every spec lives at `specs/<domain>/<capability>/`; the domain is one of `platform · capture · estimation · data · ui · development`.
> **Mode** ([PROCESS.md §5](PROCESS.md#5-choosing-the-mode-full-spec-smolspec-or-iterative)) — `full` / `smol` / `iterative`; a `·iterative` suffix marks a target-driven concern inside an otherwise deterministic spec.

| Name | Domain | Created | Status | Mode | Summary |
|------|--------|---------|--------|------|---------|
| [Research](#research) | estimation | 2026-05-06 | Done | full ·iterative | Low-compute on-device system estimating carbohydrate content from one or two iPhone photos. |
| [Pipeline Real Device Correctness](#pipeline-real-device-correctness) | estimation | 2026-06-13 | Done | full | Replace Phase-1 stop-gaps with a pre-shutter food-region mask, real foodRegionCoveragePercent, and Vision-backed CardDetector to unblock the iPhone 13 Pro Max fruit-plate MVP capture. |
| [Minimum Viable Volume Estimator](#minimum-viable-volume-estimator) | estimation | 2026-06-23 | Superseded | smol | Retired before tasks/code (decision_log Decision 5): its premise that the dev-stub yields uncarveable masks proved false; the real two-view defect lives in `bugfixes/two-view-carve-no-volume`. |
| [LiDAR First Scale Fallback](#lidar-first-scale-fallback) | estimation | 2026-06-23 | Done | smol | Make a card-pose-solve failure non-fatal when LiDAR depth is present so the pipeline falls back to LiDAR-only scale instead of aborting. |
| [Model Production](#model-production) | estimation | 2026-06-29 | Done | full | Train → Core ML export → bundle the on-device segmenter. All 13 code tasks done; two real models shipped (latest `24e0b022241a`, letterbox recipe, 2026-07-06) — on-device capture verify and β_c calibration remain gated, see [prerequisites.md](estimation/model-production/prerequisites.md). |
| [Nutrition5k Calibration](#nutrition5k-calibration) | estimation | 2026-07-02 | Done | full | Bridge the Nutrition5k RGB-D dataset into the harness to fit per-class β bulk-correction factors, bake them into the food DB with lineage, report carb/protein/fat accuracy against a β=1.0 baseline, and add standalone-liquid classes to the in-place-redefined palette. All 45 tasks done (39 implementation + closeout consolidation); the post-checkpoint single-dominant re-fit stays gated on model-production Bucket C. |
| [Resumable Segmenter Training](#resumable-segmenter-training) | estimation | 2026-07-02 | Done | smol | Give `train.py` crash-safe per-epoch checkpointing and a `--resume` flag for interruptible local-Mac (MPS) training runs. |
| [Cross-dataset Calibration](#cross-dataset-calibration) | estimation | 2026-07-04 | Done | full | Broaden per-class β calibration beyond Nutrition5k by rendering overhead depth from MetaFood3D single-food meshes and feeding them as single-class mixture rows to the existing harness, so carb staples gain samples N5k's mixed plates cannot. All 23 tasks done (Decisions 15–17: palette content retarget, MF3D-only reference stamping, canonical run_summary contract + strictest-licence lineage; Decision 18: NC data free for research βs, commercial ship needs an NC-free re-bake or commercial licence); awaiting only the request-gated dataset snapshot before a real corpus run. |
| [Estimation Quality](#estimation-quality) | estimation | 2026-07-09 | In Progress | prd | Kill the mask speckle and stabilise carb readings: imbalance-aware `--loss`/`--photometric-augment` training flags (torch-free tested), deterministic connected-component speckle cleanup (default-on), plane-fit consensus polish + fail-closed food-coverage gate, and the segmenter-improvement research doc. 4 contexts landed; the on-device speckle verify closed 2026-08-13 (speckle gone, accepted on the promoted model + cleanup); training follow-ups remain open in the current task ledger. Field review 2026-10-08 identifies the installed R19 model; current-model mask acceptance and the remaining training gates stay open. |
| [Segmenter Foundation](#segmenter-foundation) | estimation | 2026-07-10 | Done | full | Re-derive the segmenter bars (gate 0.60 → mean IoU ≥ 0.48, staple floors 0.50 → 0.45), upgrade the training recipe (stronger init + co-occurrence loss, stratified heldout re-cut) as the primary lever, and gate a SegFormer-B0 backbone swap on a Core ML conversion spike measured on the hardware floor. The training chain executed with a NEGATIVE verdict (Decision 24): the co-occurrence recipe regressed the leak-free same-set mean 0.3776 → 0.3253 with four staple regressions, so `24e0b022241a` stays bundled; V2 init was separately rejected mid-run (Decision 23) and the floor re-based to the iPhone 16 Pro (Decision 22). Combined-loss fallback run verdict recorded (Decision 25: weighting is the culprit). The SegFormer-B0 spike is a FULL PASS (Decision 28, 2026-08-13): 12.68 ms median on the 16 Pro, all 315 dispatchable ops ANE-resident, zero fallback. ALL 23 tasks done: the conditional retrain (task 22) executed 2026-08-13 and returned a NEGATIVE verdict (Decision 30) — SegFormer-B0 read 0.2912 mean food-class IoU against the incumbent `ab812dc3aa9d`'s 0.3927 on the leak-free anchor (staples 0.2987 vs 0.3870) where adoption needed ≥ +0.02 on both, so `deeplab_mnv3` stays and Requirement 3 closes. The rejection is bounded to an equal step budget: the candidate was still improving at epoch 12 while the incumbent had plateaued. |
| [SNAQ Parity](#snaq-parity) | estimation | 2026-07-17 | Done | full | Make estimation quality measurable against SNAQ's real-world figure (per-meal carb MAE ≤ ~13 g, completion rate always reported): an in-app weighed-meal benchmark with a paired-bootstrap promotion gate, a persistent on-device outcome/diagnostics store so "no volume" refusals carry causal measurements (pre/post-β volumes, skip counters, plane/scale/tilt), and the ranked model levers — segmenter tail profiling, a 4-candidate conversion bake-off via a shared `archs.py` registry, Recipe1M+-derived co-occurrence statistics, inverse-frequency weighting removed (Decision 25 enforced in code). Bounded cycle: complete on evidence-backed verdicts, not on hitting the target; seeds the MyFoodRepo-273 bridge if unmet. All 24 tasks done — diagnostics foundation, the persistent outcome store, the `Benchmark` target (SNAQ-anchored `BenchmarkReport.compute` + seeded paired-bootstrap `promotionVerdict`), the `EstimationLogView`/`BenchmarkView` Settings surfaces, and all Python levers; the cycle's exit condition (Req 8: benchmark campaign, tail profile, bake-off and retrain verdicts) is human-gated per prerequisites.md. |
| [MyFoodRepo Bridge](#myfoodrepo-bridge) | estimation | 2026-07-25 | In Progress | prd | Palette v2 (cereal at 24, 36 channels) plus the dataset bridge that fixed the zero-image staples — MD-30 substituted the obtainable Food Recognition 2022 release for the unreachable v0.4, and the merged-corpus retrain beat the leak-free anchor (0.3927 vs 0.3776; cereal 0.48 on val) and shipped as model `ab812dc3aa9d` (Decision 27). 20/22 tasks done. The deploy and its lineage proof landed 2026-08-16 (nine capture rows carrying coreml_ab812dc3aa9d); remaining are the two human STOPs — the capture pass, run once but not yet confirmable, and the Xcode ANE residency check. |
| [Support Plane Reference](#support-plane-reference) | estimation | 2026-07-27 | In Progress | full | Redefine the LiDAR support plane as the surface the food rests on rather than the largest gravity-aligned plane in the frame: the current fit lands on the table, 26.1 mm too low, and per-pixel integration turns that into a 2–3.6× volume over-read confirmed by two weighed captures. Bounded annulus sampling on the native depth grid, CC-RANSAC scoring, and a contact-ring admissibility filter, with rejection falling back to today's edge-band fit unchanged. 25/27 tasks done — geometry and selection (`SupportRegion`), wiring and persistence, harness parity, and regression fixtures are in: the offline replay derives its plane from the same code the device runs, the accuracy report carries the fallback rate segmented by reference, the calibration artefact records the reference each β was fitted under with a fail-closed bake guard, and committed 290 KB depth slices made Reqs 6.2/7.1/7.2 executable from a clean checkout — which falsified three of the figures they stated (Decision 28). The N5k rebase then ran and falsified its own premise: pre-checkpoint ingestion stamps every plate `mixture`, so the promoted fitter gets no N5k coverage at all until model-production Bucket C lands. Only the corpus constant measurements and the on-device weighed verify remain. |
| [Alternative Class Candidates](#alternative-class-candidates) | estimation | 2026-08-07 | In Progress | full | Retain the per-detected-food alternative classes the segmenter computes and discards, so a relabel shortlist can offer a food the user has never chosen. Owed by meal-review Decision 18, which deferred it and shipped recency ordering. Recency is kept as a live component of the ordering rather than superseded (Decision 6). Requirements and design both approved 2026-08-10 (design-critic + peer review applied; Decisions 7–12: three-layer shortlist, JSON-sized encoding, shared-function replay parity, pre-implementation statistic probe, 64-sample floor, stated Req 8 confound). Probe gate discharged 2026-08-11 (Decision 13): mean-over-region ships — true class in the top five on 78.2% of the segmenter's wrong regions vs 68.6% for second-argmax share, and the early-exit condition was not met. Boundary bleed is real and ships unmitigated (rank 1 touches the food 69.7% vs 9.1% chance; erosion measured and rejected), tracked in `docs/agent-notes/candidate-evidence.md`, a required Req 8 adjacency partition, and a conditional mitigation task. The evidence pass landed 2026-08-11 — `CandidateEvidence.compute`, its post-processing call site and the Req 2.2 non-interference test that pins σ_seg, the argmax bytes, `perClassMeanProb` and the refusal outcome as unchanged by it. The persistence contract landed 2026-08-12 — meal-record fields 16/17 as parallel arrays plus the produced marker, carried through the pipeline assembly and both member-wise copy sites, with the worst case measured at 920 B of added JSON against the 1 KB budget. The combined ordering landed 2026-08-12 — `ShortlistOrdering.combined` (recency, then evidence fills, then the shipped top-up) consumed by `MealReviewModel.buildShortlist`, so evidence displaces only the blind top-up and an empty fills layer reproduces the shipped list byte for byte. Replay parity landed 2026-08-12 — one synthetic bundle-shaped fixture through the shared `compute` against a golden committed beside it, with a 0.2005 channel that reads 200 per mille as FP16 and 201 as FP32 so the decode contract fails loudly if the ranking ever moves to the intermediate buffer; the harness gains no candidate-evidence code of its own. The Req 8 corpus analysis landed 2026-08-12 — `tools/shortlist_hit_rate.py` reads device pulls or the Corrections JSONL and emits the hit rate per arm, the first-vs-repeat split, the recency-depth strata, the as-treated cut and the required boundary-bleed partition, each with its cell count. It runs and answers nothing yet: the corpus carries 8 correction rows and zero relabels, so every cell is empty and the bleed verdict is `insufficient`. The conditional mitigation task closed 2026-08-12 (Decision 14): unfireable by any agent session, its condition folds into the acceptance-verdict gate — a `hurting` bleed verdict there reopens the repair as the step before removal. 20 tasks: 17 done, 3 STOP acceptance gates no autonomous run may attempt. |
| [ML Feedback Loop](#ml-feedback-loop) | estimation | 2026-08-26 | In Progress | full | Developer-phase feedback loop toward its own redundancy: a debug-note affordance on every screen of field-profile builds (spoken or typed on-device, screenshot + frozen estimate snapshot, meal-linked through the existing join keys), a wired batch pull into a single-copy corpus beside the repo clone, and an engine-agnostic Mac-side cycle that diagnoses estimation-vs-stated gaps, auto-commits overlay data fixes on a loop branch under six ordered guards (weighed `benchmark_meals` veto included), triages app-wide feedback into development items, and derives training material from every field capture. The estimation-path invariant is untouched and the machinery compiles out of product builds (`FIELD_LOOP`). 79 tasks across the main, field-review and Saturday-intake ledgers; four device STOPs and outstanding investigations gate closure. Saturday preparation accounts for six additional notes and repairs meal-only identity joins. Field review 2026-10-08 tracks all 31 pulled notes and supplied logs with per-note evidence and outstanding verification. |
| [Two-View Trust](#two-view-trust) | estimation | 2026-09-25 | In Progress | full | Verify two-view camera transforms, reconcile single-object class fragments and keep ID-1-card scale verifiable before trusting carved volumes. The October field amendment repairs replay growth diagnostics and separates support-plane evidence from hull bias; weighed plate controls and device gates remain open. |
| [Rawframe Rgb Conversion](#rawframe-rgb-conversion) | capture | 2026-05-24 | Done | full | Convert ARKit YCbCr frames to BGRA8 at the capture boundary so downstream consumers read correct bytes. |
| [Capture Bundle Recorder](#capture-bundle-recorder) | capture | 2026-07-18 | Done | smol | Record a harness-replayable `PbMealFixture` bundle per estimation attempt to `Documents/captures/` (Files-app visible), so any field capture replays offline through the existing Mac harness with no harness changes. Always on incl. Release; no UI. All 5 tasks done; the on-device field-day pass closed 2026-08-11 (bundles for all 15 session attempts, stem↔outcome-row join, same-day pull + replay), and the emptyFoodMask refusal recording landed the same day (`pre_shutter_mask` fields 27-29, written on every bundle). |
| [Event Log Schema](#event-log-schema) | data | 2026-06-13 | Done | full | Uplift persistence to a long-form event log with fixed timestamp/event_type/value columns and JSON metadata. |
| [Libre Ingestion](#libre-ingestion) | data | 2026-07-04 | Done | full | Extract glucose readings on-device from user-picked LibreLink screenshots into `bsl` events; Swift port of imgdatacollector gated by its 9-image accuracy corpus. |
| [Insulin Dosing](#insulin-dosing) | data | 2026-08-14 | In Progress | full | An on-device guess at the bolus dose for a meal just estimated, from a time-banded carbohydrate ratio stored in exactly one canonical direction — `g/U`, grams of carbohydrate covered by one unit — with the reciprocal rendered read-only beside it and never stored. Seeds overnight 10.0, breakfast 5.0, lunch 10.0, dinner 10.0 g/U, reproducing the developer's rule of 2 U per 10 g in the morning falling to 1 U per 10 g later. Fat and protein are recorded on every suggestion and change no number. Narrowly reverses [Regression Suggestion Integration](#regression-suggestion-integration)'s dose-suggestion non-goal (Decision 1): suggestion arithmetic and insulin-on-board move on-device, parameter fitting stays in `~/repos/medreg`. 23 of 33 tasks done: the pure `Dosing` target (ratio, bands, insulin-on-board, suggester), the `dose_suggestions` ledger at schema 8, and — Decision 16, 2026-08-25 — the App layer as a merged synthesis: attempt 3's `LogSheet`/`EntryChrome` consolidation is the base, attempt 2's `DoseReadoutLine` reach is ported on top, the ledger write is live, and Req 6.10 extends the readout to the history surfaces as the recorded row's values. The on-device STOP and the evidence-gated phases remain. |
| [Activity Events](#activity-events) | data | 2026-08-14 | In Progress | full | `EventType.activity` as a first-class manual event so exercise becomes a recorded covariate long before HealthKit workouts are wired up: a stable machine kind key (swim, waterpolo, cycle, run, walk, gym, other) each carrying a fixed aerobic/anaerobic/mixed character, optional duration recorded as absent rather than zero, and `manual`/`healthkit` provenance so a later source needs no migration. Records the covariate and adjusts no dose (Decision 5). 8 of 9 tasks done: the store foundation, then the entry sheet, the deep link, the Graph band and the records row — each UI surface built as two tagged attempts for a device comparison. Only the on-device entry pass (task 8) is open. |
| [Dose Schedule](#dose-schedule) | data | 2026-08-14 | In Progress | full | A recurring-dose schedule — nominal 15 U at 07:30 and 19:30 — whose reminder persists until the dose is logged and whose logging costs one tap. Reverses insulin-dosing Req 12.7's no-prompt clause in part while its adherence clause survives (Decision 1): outstanding state is tracked because the reminder cannot work without it, but there is no streak, compliance figure, or scoring. 21 of 28 tasks done — the ledger, the scheduler and both UI attempts, switchable in Settings. Notifications are dated one-shots on a rolling horizon, not a repeating trigger (Decision 4), because a repeating trigger cannot be cancelled for one day only. Open: five on-device STOPs, the measurement that sets I and K, and the amendment behind them. |
| [iPhone Experience](#iphone-experience) | ui | 2026-05-22 | Done | full ·iterative | v1 iPhone experience: three-tab shell, live AR preview, result view, meal history, and settings. Visual design (Req 20) is iterative against [`design-system/`](../design-system/MASTER.md). |
| [Shutter Blocked Feedback](#shutter-blocked-feedback) | ui | 2026-05-31 | Done | smol | Surface haptic, indicator badge, and OSLog diagnostics when the disabled Photo-tab shutter is tapped. All 5 tasks done; the success-path device verify closed 2026-08-11 on the iPhone 16 Pro. |
| [Bubble-only Cleanup](#bubble-only-cleanup) | ui | 2026-06-24 | Done | smol | Remove the unused .gauge/.dial tilt-guide designs and selector, leaving the device-confirmed .bubble guide as the sole design. |
| [Loading Symbol Animation](#loading-symbol-animation) | ui | 2026-07-04 | Done | smol | Reusable SwiftUI loader that draws the Medata mark stroke-by-stroke (bowl→bar→dot). All 6 tasks done — verified on device 2026-08-11; the `.estimating` call-site adoption had already landed via design-handoff-00. |
| [Design Handoff 00](#design-handoff-00) | ui | 2026-07-04 | Done | full | Adopt the first external design handoff, amended in use: Graph (carbs vs glucose, renamed from Trends) is the launch root (Decision 20 — since superseded by home-router Decision 7, HomeView); Capture/Data/Settings present as full-screen covers; redesigned screens, Meal overview, minimal wording, no disclaimer copy (dev-phase rule), versioned handoff archive. All 27 tasks done + Decisions 19–21; device-verify checklist in prerequisites.md. |
| [Home Router](#home-router) | ui | 2026-07-07 | In Progress | full | Home page becomes the launch root (no tab bar): six routed full-screen covers with Capture primary, unified Records timeline (meals + insulin + glucose, delete for manual entries only — since superseded by Records Deletion), Graph demoted to visualisation-only. All 11 tasks done; the on-device visual verify and the latest-glucose header STOP both closed 2026-08-13. |
| [Records Deletion](#records-deletion) | ui | 2026-07-26 | Done | smol | The Records list becomes the primary deletion surface: swipe-delete on every row type (glucose included, superseding home-router Req 3.5), edit-mode multi-select with Select All, a confirmed date-range purge, and one-tap Delete All Records. All 5 tasks done; device verify 2026-08-11 (which caught and fixed the literal inflect-markup dialog copy). |
| [Mass Readout](#mass-readout) | ui | 2026-07-26 | In Progress | smol | Display-only mass readout: estimated grams beside carbs wherever scale-truth validation happens. Smolspec reconciled to the post-meal-review architecture (Decision 1): ResultView hero and Records rows shipped with meal-review; the at-capture MealReviewView line implemented 2026-08-10. Remaining: the human-gated device look check. |
| [Glucose Lock Screen Widget](#glucose-lock-screen-widget) | ui | 2026-07-27 | In Progress | full | WidgetKit accessory widget (circular/rectangular/inline + StandBy) showing the most-recent `bsl` reading + a derived trend arrow, fed by an app-written App Group snapshot; status is a non-colour channel that survives the Lock Screen's monochrome rendering, with a dim>15/hide>30 staleness ladder and a `medata://graph` tap target. 24 of 27 tasks done — the device pass (14) closed 2026-08-13 and Decision 16 (accepted) answered the widget going stale while the app is suspended: the extension fetches LibreLinkUp itself under a shared 5-minute vendor budget (cgm-connect Decision 13). Tasks 16.1–16.8 landed and the second device pass (16.7) closed on three hours of tethered logs, settling three things — Decision 17 (the shared gate counts requests sent, so a failing call backs off), Decision 18 (the booked wake is advisory: WidgetKit reloads on its own ~20-minute staleness timer against a 15-minute `staleAge`, so a routine stale window is accepted rather than hidden by raising the threshold), Decision 19 (prime republished an hour-old database reading over the widget's newer one, so the publish needs an ordering guard on `readingDate`). StandBy colour closed in the same pass. Task 16 then closed on 16.9 (the ordering guard now lives in `GlucoseSnapshotStore.write`, so both writers and any future one obey it — Req 1.8) and 16.10 (the measured ~20-minute cadence and its accepted stale window stated as Req 6.5); neither has had a device pass. Remaining: the trend-derivation tightening (15) and the 16.11 device STOP. |
| [Meal Review](#meal-review) | ui | 2026-08-06 | In Progress | full | Collapse the read-only segmentation review and the result screen into one post-capture surface: detected foods outlined on the photo, relabel and reject per food, serving/gram amounts, and one tap to record. The deliverable is the corpus — one correction record per detected food per capture, predicted values beside corrected ones, never discarded on age, count, or any sweep. The original 22 tasks are done — contracts and shared β re-derivation, the exempt correction store (self-healing upsert), MealReviewView with contour outlines/relabel/reject/scale, the capture-stack rewire (SegmentationReviewView deleted, ResultView collapsed to the history read path), the supersessions owed design-handoff-00 and serving-adjust, and the integration gate (build, 572 XCTest + 395 swift-testing green, spell). Task 23 added and closed 2026-09-04: Req 10.1 had shipped as row metrics only, so the surface still read as a different product from Intake — the hand-drawn rule, the all-caps `PLATE` label and the accessory line's filled-orange plate are gone, and the rejected row rejoined the row rhythm. All layout and chrome; the palettes had already converged under the forced dark theme, so no token moved. The device sheet in prerequisites.md stays open as human-gated verification, outside the task ledger. Current ledger: 23/24 tasks complete; historical outline visibility and reference-card identity now have an explicit device gate. |
| [Build Provenance](#build-provenance) | ui | 2026-08-14 | In Progress | smol | Make the existing build stamp honest rather than add a versioning scheme: `git rev-parse --short HEAD` names the commit, not the tree that was compiled, so a build from a modified working tree claims a clean sha. `BUILD_STAMP` becomes dirty-aware in the Makefile and both deploy scripts, and the standing git-tag convention for UI attempts (`tilt-guide-attempt-N`) is documented rather than replaced. 3 of 5 tasks done; the stub self-report check is in progress and the build/spell/on-device stamp gate remains. |
| [Unified Dark Theme](#unified-dark-theme) | ui | 2026-08-25 | In Progress | full ·iterative | One dark presentation for the whole app via a single `UIUserInterfaceStyle = Dark` plist key, exploiting the grouped tokens resolving to pure black in dark so the OLED capture family and the adaptive grouped family converge without any view changing tokens — the Records → overview → result chain stops flipping palette mid-push. MASTER.md's OLED row goes app-wide, the grouped block is re-headed as structure, the colour block comes level with `Colors.swift`, and `RecordsView` gains the page doc it never had. 4 of 5 tasks done; only the on-device look against the acceptance band remains. |
| [Shared Meal Components](#shared-meal-components) | ui | 2026-08-25 | Done | full | The multi-surface features (dose readout, mass line, save-as-quick-add) are the requirement that clears home-router Decision 13's DRY bar: the per-food serving editor (~160 duplicated lines twice), the carb/macro form, the carb-total pair, the corrected marker, the timeline row grammar and the `en_IE` formatters extract into three shared `App/` files, behaviour-preserving through callback seams. Decision 3 records the honest boundary — the shared unit is the content, not the container — and Decision 2 keeps the Graph decoders and corrections-observation loops deliberately duplicated. `MealHistoryModel` dead code is removed. All 8 tasks done — the test gate closed 2026-08-25 and the on-device look closed 2026-09-04, reached through the new DEBUG `Settings -> Review demo meal` path, which is the only non-capture way onto `MealReviewView`. |
| [Regression Suggestion Integration](#regression-suggestion-integration) | data · ui | 2026-07-05 | Done | prd | Insulin dosing as a first-class event stream conforming to medreg's insulin-event convention: dose-entry sheet from the Graph toolbar, Graph dose markers/stats, `medata://` deep links, and lock-/home-screen launcher widgets (`MeDataWidgets`). All 20 tasks across 3 contexts done. |
| [CGM Connect](#cgm-connect) | data | 2026-07-10 | In Progress | full | Live glucose ingestion behind a source abstraction (HealthKit primary, LibreLinkUp follower complement) writing `bsl` events with cross-source 5-minute-grid dedup, firewalled from estimation by a package-graph test. Poll baseline redefined to a uniform 5 minutes (Decision 13; Decision 12's adaptive scheme dormant as the rollback). 17/19 tasks done; the on-device verify (task 14) and the uniform-poll STOP (task 16, redefined) are human-gated. |
| [CGM Direct](#cgm-direct) | data | 2026-08-17 | In Progress | full | Direct-from-device sibling of CGM Connect: a second BLE central rides the worn Libre 3+'s Abbott session and turns each ~1-minute connection/notify event into a reliable background wake for the existing rate-gated LibreLinkUp fetch — bounded ~6-minute worst-case staleness in place of an unbounded OS wake deferral, no glucose value of its own and no new ban exposure (Phase A). Phase B (on-device AES decrypt, zero network) stays research-gated on the living feasibility note. 9 of 16 tasks; stream 2 carries the standing re-verification sweep and the user-controlled uploader routes (region-switch LibreLink, Juggluco bridge). |
| [Fingerprick Glucose](#fingerprick-glucose) | data | 2026-08-21 | In Progress | full | Blood readings join the `bsl` stream as the reference measurement: Contour meter samples classified from their Apple Health writer plus a four-interaction hand-entry surface (BSL control on the home Dose row, deep link, launcher widget), held as the reported current value for a tunable 15-minute window without displacing a single sensor row. Each blood reading stamps the sensor's concurrent value and delta, and the trend derives from one provenance at a time. 24/25 tasks complete; the field amendment connects chronological blood readings with an independent dashed line, with device inspection open. |
| [Manual Carb Intake](#manual-carb-intake) | data · ui | 2026-07-08 | In Progress | full | Manual carb/macro logging without the camera: carb-entry sheet (keypad, 1–999 g, optional macros behind a disclosure), one-tap quick-add presets (`quick_presets` table, seeded defaults), inline edit/delete of manual entries, `EventType.intake` folded into the Graph carb series and Records timeline. 19/21 tasks done; amended 2026-08-16 with Req 8 — a preset can also be born from a successful capture, so a repeat meal is photographed once and replayed with a tap. Req 8 landed 2026-08-25: schema v10 `source_meal_id` (the one version-gated ALTER), `quickPresetDraft` in MealRouting, and the "Save as quick-add" menu items on both result surfaces. Req 8.2 amended 2026-09-04 (Decision 13): creating a capture-born preset now prompts for the name alone instead of opening the full preset sheet, because of that sheet's four controls only the name had a job — the carbohydrate value is frozen by Decision 8 and the macros are required to be absent by Decision 9. `QuickPresetEditSheet` is unretired and still serves Intake's create and edit. The on-device checklists remain. Field review 2026-10-08 opens the existing detail/editor from Records intake rows while preserving selection and deletion. |
| [Snaqui](#snaqui) | ui · data | 2026-07-13 | In Progress | prd | SNAQ-inspired uplift: portion-adjustment control on the result screen (N-of-M fractions + multiples, persisted as append-only `PbUserCorrection`), Graph carb bars honour corrected totals, full-screen pages lose their redundant navigation titles, metric-chip row wraps instead of truncating. The global portion stepper is since superseded by Serving Adjust's per-food rows. 7/8 tasks done; on-device looks-right pass (task 8) human-gated. |
| [Serving Adjust](#serving-adjust) | data · ui | 2026-07-17 | In Progress | prd | Move the portion control onto the per-ingredient rows counting in household servings (spoons, potatoes) with grams secondary: a data-driven solid-food servings table in the DB generator (mirroring `liquid_servings`) and a reshaped result screen with per-row steppers + one-tap plate-fraction, persisted through the existing append-only `PbUserCorrection`. 13/14 tasks done. Field review 2026-10-08 adds explicit Edit grams, whole-gram nudges while editing, and gram-preserving correction notes; device inspection remains open. |
| [Clean Build Baseline](#clean-build-baseline) | platform | 2026-06-03 | Done | smol | Zero-warning baseline: eliminate the five compiler/validator warnings (iPhone-only `TARGETED_DEVICE_FAMILY`, nonisolated reader, `UIScreen.main` deprecation) with the smallest viable changes. Relocated 2026-07-26 from `specs/bugfixes/` — warning cleanup, not a defect. All 4 tasks done. |
| [Developer Command Surface](#developer-command-surface) | development | 2026-09-29 | In Progress | smol | Name the two axes every app build actually chooses — `CONFIG=Debug|Release|ProductRelease` and `SEGMENTER=model|stub` — behind `make app`/`make deploy` plus four named combinations, collapse the three deploy scripts into one that owns the build stamp, generate `make help` from the targets, and add `make model` (pair a checkpoint to a build) and `make field-discard` (reclaim the corpus's space on both sides, replacing `device-reset`). 5/6 tasks done; the on-device stamp match is outstanding. |

---

## Research

Low-compute on-device system estimating carbohydrate content from one or two iPhone photos. (Folder: `estimation/pipeline/`; formerly the flat `research/` spec.)

- [decision_log.md](estimation/pipeline/decision_log.md)
- [design.md](estimation/pipeline/design.md)
- [prerequisites.md](estimation/pipeline/prerequisites.md)
- [requirements.md](estimation/pipeline/requirements.md)
- [tasks.md](estimation/pipeline/tasks.md)

## Pipeline Real Device Correctness

Replace Phase-1 stop-gaps with a pre-shutter food-region mask, real foodRegionCoveragePercent, and Vision-backed CardDetector to unblock the iPhone 13 Pro Max fruit-plate MVP capture.

- [decision_log.md](estimation/pipeline-real-device-correctness/decision_log.md)
- [design.md](estimation/pipeline-real-device-correctness/design.md)
- [prerequisites.md](estimation/pipeline-real-device-correctness/prerequisites.md)
- [requirements.md](estimation/pipeline-real-device-correctness/requirements.md)
- [tasks.md](estimation/pipeline-real-device-correctness/tasks.md)

## Minimum Viable Volume Estimator

**Superseded / abandoned (no code landed).** Proposed decoupling the dev-stub volume path from the per-class segmenter so two-view capture completes with a rough, low-confidence carb number instead of refusing `noFoodVolumeRecovered`. Retired before tasks were written (decision_log Decision 5) — the dev-stub already paints a carveable food-class silhouette, so the framing solved a non-problem; the real two-view defect is tracked in `bugfixes/two-view-carve-no-volume`.

- [decision_log.md](estimation/mv-volume-estimator/decision_log.md)
- [smolspec.md](estimation/mv-volume-estimator/smolspec.md)

## LiDAR First Scale Fallback

Make a card-pose-solve failure non-fatal when LiDAR depth is present so the pipeline falls back to LiDAR-only scale instead of aborting.

- [decision_log.md](estimation/lidar-first-scale-fallback/decision_log.md)
- [smolspec.md](estimation/lidar-first-scale-fallback/smolspec.md)
- [tasks.md](estimation/lidar-first-scale-fallback/tasks.md)

## Model Production

Train → Core ML export → bundle the on-device segmenter. All 13 implementable tasks are done — Bundle.module loader, build lineage manifest, modelVersion derivation, export.py equivalence/parity/channel/budget/metadata gates, validation mIoU reporting, and the palette↔DB edition bake lock. Two real models have shipped: `0295ea61edd9` (2026-07-05, heldout mean food-class IoU 0.4259) and the letterbox retrain `24e0b022241a` (2026-07-06, 0.4054, closing the train↔runtime square-resize skew). Still gated as prerequisites: on-device capture verify (the MVP gate, Req 6.3) and β_c gravimetric calibration (deferred past the MVP).

- [decision_log.md](estimation/model-production/decision_log.md)
- [design.md](estimation/model-production/design.md)
- [prerequisites.md](estimation/model-production/prerequisites.md)
- [requirements.md](estimation/model-production/requirements.md)
- [tasks.md](estimation/model-production/tasks.md)

## Nutrition5k Calibration

Bridge Google Nutrition5k overhead RGB-D + per-ingredient gravimetric labels into the existing `.fixture`/`HarnessCLI calibrate` pipeline to fit per-class β bulk-correction factors (single-dominant + mixture BVLS paths), bake them into the food DB with lineage/provenance, report carb/protein/fat accuracy against a β=1.0 baseline, and add coarse standalone-liquid classes to the in-place-redefined palette. All 45 tasks done — the 39 implementation tasks including the pre-checkpoint end-to-end run (committed artifacts under [artifacts/](estimation/nutrition5k-calibration/artifacts/)) plus the closeout consolidation phase (tasks 40–45: worktree merges into `research`, index regeneration, branch cleanup, push; Decision 29). The post-checkpoint single-dominant re-fit + supersession re-run stays a documented manual step gated on model-production Bucket C.

- [decision_log.md](estimation/nutrition5k-calibration/decision_log.md)
- [design.md](estimation/nutrition5k-calibration/design.md)
- [prerequisites.md](estimation/nutrition5k-calibration/prerequisites.md)
- [requirements.md](estimation/nutrition5k-calibration/requirements.md)
- [tasks.md](estimation/nutrition5k-calibration/tasks.md)

## Resumable Segmenter Training

Give `train.py` crash-safe per-epoch checkpointing and a `--resume` flag for interruptible local-Mac (MPS) training runs; the shipped checkpoint format and export.py contract stay unchanged.

- [decision_log.md](estimation/resumable-segmenter-training/decision_log.md)
- [smolspec.md](estimation/resumable-segmenter-training/smolspec.md)
- [tasks.md](estimation/resumable-segmenter-training/tasks.md)

## Cross-dataset Calibration

Broaden per-class β calibration beyond Nutrition5k by rendering overhead depth from MetaFood3D single-food meshes and feeding them as single-class mixture rows to the existing harness, so carb staples gain samples N5k's mixed plates cannot.

- [decision_log.md](estimation/cross-dataset-calibration/decision_log.md)
- [design.md](estimation/cross-dataset-calibration/design.md)
- [requirements.md](estimation/cross-dataset-calibration/requirements.md)
- [tasks.md](estimation/cross-dataset-calibration/tasks.md)

## Estimation Quality

PRD-lane work (engage): kill the visible mask speckle ("linear stripes of spots") and stabilise run-to-run carb readings. Landed across four contexts — the segmenter-improvement research doc attributing the 0.40-mIoU plateau to unweighted cross-entropy over the 35-class imbalance ([docs/agent-notes/segmenter-improvement-research.md](../docs/agent-notes/segmenter-improvement-research.md)); opt-in `--loss {weighted_ce,focal,dice,combined}` + `--photometric-augment` training flags with torch-free tests; deterministic connected-component speckle regularisation default-on in `PostProcessing.swift`; plane-fit consensus polish and a fail-closed food-coverage gate. The on-device speckle/stability verify closed 2026-08-13 — speckle confirmed gone, accepted on the promoted model + PostProcessing cleanup without waiting on the retrain; training follow-ups remain open in the current task ledger — the recommended run command is in [docs/ml-training.md](../docs/ml-training.md) §4.

Field review 2026-10-08: the newest capture notes identify `coreml_ace00f0017db` (R19) on the phone. Task 6 in [tasks-mask-post-processing-cleanup.md](estimation/estimation-quality/tasks-mask-post-processing-cleanup.md) keeps current-model checks for historical class errors, omitted food and plate leaks open; historical speckle acceptance cannot close them. The combined ledger is 29/32 complete, including the remaining training follow-ups.

- [prd.md](estimation/estimation-quality/prd.md)
- [tasks-estimation-runtime-consistency.md](estimation/estimation-quality/tasks-estimation-runtime-consistency.md)
- [tasks-mask-post-processing-cleanup.md](estimation/estimation-quality/tasks-mask-post-processing-cleanup.md)
- [tasks-segmentation-approach-research.md](estimation/estimation-quality/tasks-segmentation-approach-research.md)
- [tasks-segmenter-training-pipeline.md](estimation/estimation-quality/tasks-segmenter-training-pipeline.md)

## Segmenter Foundation

Decides the model foundation for the on-device segmenter, driven by the Track A deep-research findings ([docs/agent-notes/model-foundation-research.md](../docs/agent-notes/model-foundation-research.md)): the published FoodSeg103 compact-model frontier sets what is achievable (Decision 18). The training-recipe upgrade on the existing DeepLabV3+MobileNetV3-Large is the primary lever (Decision 17 init survey + FoodSeg103-internal co-occurrence loss, Decision 15), measured against a stratified heldout re-cut (Req 2.6); a SegFormer-B0 backbone swap is explored only if a Core ML conversion spike passes size/latency/parity, latency measured directly on the hardware floor — re-based to the iPhone 16 Pro (Decisions 16/22); text-conditioning, SAM-family, and FoodSAM recorded as evaluated-and-rejected. 22 tasks: 19 done — stratified heldout carve (`prepare_dataset.py`, `co_stats` restricted to food channels, Decision 20), co-occurrence loss wiring, checkpoint survey, adapter probe and SegFormer spike code, and the executed re-cut + baseline re-measure (task 17, Decision 21: frozen seed 20260715; the full-heldout re-measure is train-contaminated so uplift anchors to a leak-free 182-image table; three staples have zero FoodSeg103 images, so their floors stay unprovable on this dataset). The adapter probe FAILED, settling Decision 19 on torchvision `IMAGENET1K_V2` via the new `train.py --init-checkpoint` — then that init was itself rejected on a 20-epoch trajectory comparison (Decision 23). Tasks 18–19 executed 2026-07-16 with a NEGATIVE verdict (Decision 24): the co-occurrence recipe lifted dead tail classes but regressed the leak-free same-set mean 0.3776 → 0.3253 with four staple regressions beyond tolerance, so nothing was exported and `24e0b022241a` stays bundled; the combined-loss attribution run settled it on the inverse-frequency weighting (Decision 25). The SegFormer-B0 spike closed as a FULL PASS 2026-08-13 (Decision 28): prediction median 12.68 ms per 513×513 on the iPhone 16 Pro with complete ANE residency — all 315 dispatchable ops on the Neural Engine, zero CPU/GPU dispatch (report committed at `artifacts/spike_segformer-you.mlperf/`). 22 of 23 tasks done — task 23 (2026-08-13) registered `segformer_b0` in the shared arch registry (`archs.py`: published ADE-checkpoint init, plain-tensor H/4 normaliser, graft helper shared with the spike) so the retrain is a plain `--arch segformer_b0` training command; and the conditional SegFormer-B0 retrain (22) then executed 2026-08-13, closing the spec with a NEGATIVE verdict (Decision 30): 12 epochs at exact Decision 27 recipe parity produced checkpoint `89f305fa30dc`, which read 0.2912 mean food-class IoU against `ab812dc3aa9d`'s 0.3927 on the binding leak-free anchor and 0.2987 against 0.3870 on the staple mean, where Req 3.3 required ≥ +0.02 on BOTH — merged val agreed as context (0.3716 vs 0.4420). `deeplab_mnv3` stays, no export-gate work passes to model-production, and Requirement 3 closes with all 23 tasks done. The rejection is explicitly bounded to an equal step budget: the candidate was still climbing at epoch 12 (+0.0116, monotonic) while the incumbent had plateaued at 11, so a longer-schedule rematch is unanswered rather than closed and would need two gated runs to stay attributable. Latency was never the constraint — the spike passed with ~20× headroom. The 2026-07-15 improvement survey ([docs/agent-notes/estimation-improvement-avenues.md](../docs/agent-notes/estimation-improvement-avenues.md)) seeds the next cycle.

- [decision_log.md](estimation/segmenter-foundation/decision_log.md)
- [design.md](estimation/segmenter-foundation/design.md)
- [prerequisites.md](estimation/segmenter-foundation/prerequisites.md)
- [requirements.md](estimation/segmenter-foundation/requirements.md)
- [tasks.md](estimation/segmenter-foundation/tasks.md)

## SNAQ Parity

Makes carb-estimation quality measurable against SNAQ's published real-world accuracy and every estimation attempt diagnosable: an in-app weighed-meal benchmark (ground truth from the bundled food DB, ≥ 20 meals including staple-floor foods, MAE never reported without completion rate, paired-bootstrap promotion gate), a persistent bounded outcome store capturing per-stage measurements on success and refusal alike, and the ranked improvement levers from the 2026-07-15 survey — upsample-tail profiling, an EfficientViT/SeaFormer/PP-MobileSeg conversion bake-off with the winner trained via a shared architecture registry, Recipe1M+-derived co-occurrence statistics, and code-level removal of the Decision 25 inverse-frequency weighting. Bounded cycle (Decision 5): done on recorded verdicts; the MyFoodRepo-273 dataset bridge is the named successor if the ≤ 13 g target is unmet. All 24 tasks done: the diagnostics foundation (non-throwing `VolumeOutcome` estimators, `EstimationAttemptRecord`/`PipelineDiagnostics`, pipeline stage-measurement wiring), the persistent `estimation_outcomes` store with split eviction bounds and write-behind persistence from `CaptureFlowModel`, the `benchmark_meals` store and `Benchmark` target (SNAQ-anchored report maths + seeded paired-bootstrap promotion gate, Decision 15), the `EstimationLogView`/`BenchmarkView` Settings surfaces, and every Python lever (`archs.py` registry, `--class-weighting`, `build_external_co_stats.py`, `spike_convert.py`). The cycle's Req 8 exit condition — the ≥ 20-meal benchmark campaign, tail-profile budget derivation, bake-off conversion verdicts, and any retrain — is human-gated (prerequisites.md); each ends in a recorded verdict.

- [decision_log.md](estimation/snaq-parity/decision_log.md)
- [design.md](estimation/snaq-parity/design.md)
- [prerequisites.md](estimation/snaq-parity/prerequisites.md)
- [requirements.md](estimation/snaq-parity/requirements.md)
- [tasks.md](estimation/snaq-parity/tasks.md)

## MyFoodRepo Bridge

PRD-lane spec: the contingent big move named by SNAQ Parity — bridge a MyFoodRepo-derived dataset into the training corpus (the only verified fix for the three zero-image staples, segmenter-foundation Decision 21) and land the missing cereal class flagged as a required MVP fix. Four contexts: the cereal palette class (solid index 24, 36 channels, cereal CoFID row baked into both DBs under the bake lock, MD-29 — the "palette v2" label this shipped under was expunged by pipeline Decision 50); the dataset bridge; training and export; and specs/docs. The original MyFoodRepo-273 v0.4 pin proved unobtainable (AIcrowd's storage backend down, no mirror anywhere) — **MD-30** substituted the Food Recognition Benchmark 2022 release (same MyFoodRepo source, CC BY 4.0, 39,962 train images, 498 categories, Kaggle mirror), whose ontology covers all four target classes. The bridge then ran end-to-end: curated 498→36 mapping + coverage audit (cereal 592 / bread_wholemeal 2,547 / potato_mashed 150 / brown_rice 131 train images), COCO polygon rasterisation (40,962 masks), merged corpus (45,515/1,711/854, leak-free anchor preserved byte-identically), and a 12-epoch incumbent-recipe retrain that **beat the 0.3776 leak-free anchor at 0.3927** (0.4212 family-collapsed; cereal 0.4831 / bread_wholemeal 0.4787 / potato_mashed 0.3719 on merged val; brown_rice honestly unlearned). Promoted as Decision 27: `PipelineFactory` flipped to the 36-channel palette, bundled model swapped to `ab812dc3aa9d` through the export gates, release build installed on the iPhone 16 Pro. 20/22 tasks done. The Release deploy launched and its lineage was proven on 2026-08-16 by nine capture rows reading coreml_ab812dc3aa9d; the launch log itself never could prove it, because that line carries a compile-time stub-or-coreml branch and no model id. Remaining are the two human STOPs: the capture pass, run once on toast and a cereal bowl but not confirmable (the bowl was milk and yogurt over submerged Weetbix, so cereal was never visible), and the Xcode ANE residency check.

- [prd.md](estimation/myfoodrepo-bridge/prd.md)
- [tasks-dataset-bridge.md](estimation/myfoodrepo-bridge/tasks-dataset-bridge.md)
- [tasks-palette-and-food-db.md](estimation/myfoodrepo-bridge/tasks-palette-and-food-db.md)
- [tasks-specs-and-docs.md](estimation/myfoodrepo-bridge/tasks-specs-and-docs.md)
- [tasks-training-and-export.md](estimation/myfoodrepo-bridge/tasks-training-and-export.md)

## Support Plane Reference

The LiDAR support plane is fitted to the table rather than to the surface the food rests on — measured 26.1 mm too low — and because volume is integrated per-pixel above that plane, the offset is added to every food pixel and produces a 2–3.6× over-read that is proportionally largest on the flattest food (2 slices of bread weighed at 80 g read as 285.94 g; 208 g of rice read as 440 g). The current code faithfully implements the current specification, so this feature amends what the specification asks for: pipeline Req 4.2, pipeline design §6.2, the pipeline glossary and `DECISIONS.md` MD-9. Three things change — which samples compete (a millimetre-denominated annulus of 2 × `ringOuterMm` around the food mask, enumerated on the native 256×192 depth grid rather than the replicated colour grid), how a candidate is scored (largest 8-connected inlier component, amortised so the labelling cost cannot reproduce the earlier 32 GB allocation failure), and which candidate wins (a contact-ring admissibility filter over every candidate, scored on inner-band support with an angular sector guard as the straddle detector). Rejection routes to today's edge-band fit unchanged, so no capture that works today can fail. 25/27 tasks done: the geometry and selection phase — `MedataCore/Sources/SupportPlane/SupportRegion.swift` and 44 synthetic-scene tests — plus wiring and persistence: the fitter attempts the restricted fit first and falls back lazily to a byte-identical edge-band plane, the reference and ring measure are persisted on both paths, and the fallback carries a multiplicative σ_plane penalty. Harness parity then removed the divergence at its source: `FixtureRunner` no longer branches on the `estimator_path` stamp and calls `LiDARSupportPlaneFitter.fitFromDepth` — the device's own code — with the food mask derived from the segmenter's argmax, so Req 5.1 parity is structural rather than a convention (the flood fill survives, scoped to the mixture path, whose fixtures carry no segmentation output at all — Decision 17). The accuracy report gained the Req 4.4 fallback rate, segmented by reference and absent rather than zero when nothing was depth-derived, and the calibration artefact gained a per-class `support_plane_reference` with a fail-closed bake guard: an artefact recording none cannot bake, and a β fitted under another reference is left at unity and reported (Decisions 25–26). The regression-fixture phase then made three acceptance criteria executable off-device: `tools/fixture_slice.py` cuts a 290 KB depth-only slice from each 195 MB bundle (199 MB of which is the probability tensor the fit never reads), and measuring against the committed slices falsified three of the figures the spec stated — the pre-feature ring measure is +4.2 mm not +18…+26, the corrected volume 306.8 cm³ not 235.96, and Req 7.2's ~200 cm³ is unreachable by any plane because the mask covers ~298 cm² where the bread is ~200 (Decision 28). The two pre-feature volumes reproduce within 5 %, which is what says the slices are faithful. `PlateTopSupportPlaneTests` is un-skipped against the promoted path, the three prior plane-fit bugfixes are re-asserted on it, and Req 1.6's voxel-carve exposure measured to **zero** change in excluded voxels — the grid is anchored on the plane and translates with it, so it does not compound with the accepted overhang (Decision 27). The document amendments then landed as edits rather than cross-references, per Req 1.4: the π_sup glossary entry, pipeline Req 4.2 and design §6.2 now name the surface the food rests on and demote the edge-band scan to the fallback, `DECISIONS.md` MD-9 has its "table-plane prior" justification withdrawn in place and is superseded in part by the new MD-31, and the β_c transfer contract (`nutrition5k-calibration` Req 5.1) became two-part — masking **and** support-plane reference — closing the contradiction its own Req 3.6 already carried. The N5k rebase then ran (2026-08-05) and falsified the premise it was written on. Its cost had been booked as a segmenter pass over ~3,500 dishes; that cost belongs to `--checkpoint` ingestion, and this corpus is pre-checkpoint, so the whole regeneration took about four minutes. More consequentially, pre-checkpoint ingestion stamps every plate `mixture` — `run_summary.json` records `single_dominant: 0` — and mixture keeps the plate-region flood fill permanently (Decision 17), so `FixtureRunner.fitSupportPlane`, the branch task 16 promoted, is reached zero times on N5k. The promoted path gains corpus coverage only once model-production Bucket C lands and ingestion re-runs with `--checkpoint`, which also removes the cheap fallback-rate denominator Req 4.5 was expected to draw on. What the rebase does buy is the `support_plane_reference` stamp the Req 5.3 fail-closed guard demands: without it the bake aborts, so until it ran the corpus contributed no β at all. The numbers moved — 181 → 179 qualifying plates, broccoli β 0.516 → 0.495 — for a reason that is not the support plane: the stacking guard divides mapped mass by densities from the bundled DB, which was rebaked as food DB v2 in between. Every β stays `uncalibrated_unity`, because broccoli is the only calibrated class and Req 5.4 declines to apply a β fitted under `plateRegion`. Remaining: the corpus measurements Req 3.7 requires before the sector constants may be fixed, and the human-gated on-device weighed verify.

- [decision_log.md](estimation/support-plane-reference/decision_log.md)
- [design.md](estimation/support-plane-reference/design.md)
- [prerequisites.md](estimation/support-plane-reference/prerequisites.md)
- [requirements-notes.md](estimation/support-plane-reference/requirements-notes.md)
- [requirements.md](estimation/support-plane-reference/requirements.md)
- [tasks.md](estimation/support-plane-reference/tasks.md)

## Alternative Class Candidates

The segmenter computes a full class distribution for every pixel and the pipeline discards everything but the argmax, so the relabel shortlist meal-review ships can only be ordered by what the user chose before (recency). This spec retains per-detected-food alternative-class evidence on the meal record so the shortlist can offer a food the user has never chosen, with recency kept as a live component of the ordering rather than superseded — a record without candidate evidence yields exactly the shortlist meal-review would have produced, so no correction path can regress. Owed by meal-review Decision 18; measured against the recency prior alone via the corpus's `shortlist_source` partition, with the first-correction split as the measurement that matters most. Requirements and design approved 2026-08-10; the Decision 11 probe ran 2026-08-11 and closed the gate (Decision 13, `tools/candidate_probe.py`). Mean-over-region ships on evidence: the true class is in the top five on 78.2% of the segmenter's wrong regions against 68.6% for second-argmax share, and rank 1 agrees with the corpus prior only 15.7% of the time, so the early-exit condition was not met. The field bundles could not decide it — all five are single-food plates — so the verdict rests on a 200-plate validation leg, recorded as such. Boundary bleed is real and ships unmitigated (rank 1 touches the food 69.7% against a 9.1% chance floor; interior-only sampling measured and rejected), carried as a required adjacency partition of the Req 8 analysis, a conditional mitigation task, and the `docs/agent-notes/candidate-evidence.md` module note, rather than a footnote in a decision log. The conditional mitigation task closed 2026-08-12 without firing (Decision 14): the corpus holds zero relabels so its condition cannot be evaluated in a build session, and left pending it loops an autonomous runner — the condition now lives inside the acceptance-verdict gate, whose analysis reopens the repair if bleed measures as hurting. Three acceptance gates stay in a phase marked not agent-executable — Decision 5 gates closure on real use of the surface, so the verdict against recency cannot be reached in a build session and the ledger says so rather than implying otherwise. The analysis those gates read from now exists (`tools/shortlist_hit_rate.py`) and demonstrates the point rather than asserting it: run against every device pull it reports 8 correction rows, zero relabels and every cell empty, so the shape is fixed and the arithmetic exercised while the numbers wait on corrections nobody can manufacture.

- [decision_log.md](estimation/alternative-class-candidates/decision_log.md)
- [design.md](estimation/alternative-class-candidates/design.md)
- [requirements.md](estimation/alternative-class-candidates/requirements.md)
- [tasks.md](estimation/alternative-class-candidates/tasks.md)

## ML Feedback Loop

Developer-phase feedback loop toward its own redundancy: a debug-note affordance on every screen of field-profile builds (spoken or typed on-device, screenshot + frozen estimate snapshot, meal-linked through the existing join keys), a wired batch pull into a single-copy corpus beside the repo clone (`<repo-parent>/medata-corpus/`), and an engine-agnostic Mac-side cycle — deterministic pull/diagnose/report core, an agent phase over a generated fireable-only cycle task file, and `field_close.py` as the sole committer — that diagnoses estimation-vs-stated gaps, auto-commits overlay data fixes on a loop branch under six ordered guards (cause-specific evidence, evidence floors, per-cycle and lifetime bounds, one degree of freedom per class, a weighed `benchmark_meals` veto, and the build gates), triages app-wide feedback into development items, and derives training material from every field capture following the merged-corpus precedent. Reference readings come from one active provider-agnostic adapter with four maintained at verified parity for seamless handover (Decision 16). The estimation-path invariant is untouched — relaxing it is a recorded deferred decision (Decision 13) — and the machinery compiles out of product builds (`FIELD_LOOP`, Req 9). 79 tasks across the main, field-review and Saturday-intake ledgers; four device STOPs and outstanding investigations gate closure.

Field review 2026-10-08: [field-review-20261008.md](estimation/ml-feedback-loop/field-review-20261008.md) records the pull/log evidence and capability-level findings; [tasks-field-review.md](estimation/ml-feedback-loop/tasks-field-review.md) tracks all 31 notes through verified fixes, existing behaviour, positive feedback or explicit outstanding work. Missing historical bundles and device-only judgements remain stated limits.

Saturday preparation 2026-10-10: [field-intake-20261010.md](estimation/ml-feedback-loop/field-intake-20261010.md)
reviews six additional notes, the recording paths and upcoming intake priorities.
The meal-ID join repair restores 13 existing note links; four Graph requests
remain in pending triage. [tasks-field-intake.md](estimation/ml-feedback-loop/tasks-field-intake.md)
separates completed preparation from incoming notes and product follow-ups.

- [decision_log.md](estimation/ml-feedback-loop/decision_log.md)
- [design.md](estimation/ml-feedback-loop/design.md)
- [field-intake-20261010.md](estimation/ml-feedback-loop/field-intake-20261010.md)
- [field-review-20261008.md](estimation/ml-feedback-loop/field-review-20261008.md)
- [prerequisites.md](estimation/ml-feedback-loop/prerequisites.md)
- [requirements.md](estimation/ml-feedback-loop/requirements.md)
- [tasks-field-intake.md](estimation/ml-feedback-loop/tasks-field-intake.md)
- [tasks-field-review.md](estimation/ml-feedback-loop/tasks-field-review.md)
- [tasks.md](estimation/ml-feedback-loop/tasks.md)
- [triage.md](estimation/ml-feedback-loop/triage.md)

## Two-View Trust

Verify two-view camera transforms, reconcile single-object class fragments and keep ID-1-card scale verifiable before trusting carved volumes. The October field amendment repairs replay growth diagnostics and separates support-plane evidence from hull bias; weighed plate controls and device gates remain open.

- [decision_log.md](estimation/two-view-trust/decision_log.md)
- [design.md](estimation/two-view-trust/design.md)
- [requirements.md](estimation/two-view-trust/requirements.md)
- [tasks.md](estimation/two-view-trust/tasks.md)

## Rawframe Rgb Conversion

Convert ARKit YCbCr frames to BGRA8 at the capture boundary so downstream consumers read correct bytes.

- [decision_log.md](capture/rawframe-rgb-conversion/decision_log.md)
- [design.md](capture/rawframe-rgb-conversion/design.md)
- [requirements.md](capture/rawframe-rgb-conversion/requirements.md)
- [tasks.md](capture/rawframe-rgb-conversion/tasks.md)

## Capture Bundle Recorder

Record a harness-replayable `PbMealFixture` bundle per estimation attempt to `Documents/captures/` (Files-app visible, deletable), so any field capture — success, typed refusal, or non-typed error — replays offline through the existing Mac harness (`FixtureLoader.load` + `FixtureRunner.run`) with no harness changes. Developer-phase tooling: always on including Release (the research branch is pre-release), write-behind and failure-swallowing so recording never alters the estimation result, no in-app UI. All 5 tasks done — the on-device field-day pass closed 2026-08-11 (bundles for every attempt including refusals, stems joining outcome rows exactly, same-day pull + replay, stage timings unchanged), and the emptyFoodMask refusal recording landed the same day: `PbMealFixture` gains `pre_shutter_mask` plus its width and height (fields 27-29), written by `CaptureBundleRecorder.makeFixture` whenever a pre-shutter mask is present, so a refusal decided by the live preview segmenter is now replayable rather than unrecorded. Old bundles simply lack the field, so no loader change was needed.

- [decision_log.md](capture/capture-bundle-recorder/decision_log.md)
- [smolspec.md](capture/capture-bundle-recorder/smolspec.md)
- [tasks.md](capture/capture-bundle-recorder/tasks.md)

## Event Log Schema

Uplift persistence to a long-form event log with fixed timestamp/event_type/value columns and JSON metadata.

- [decision_log.md](data/event-log-schema/decision_log.md)
- [design.md](data/event-log-schema/design.md)
- [requirements.md](data/event-log-schema/requirements.md)
- [tasks.md](data/event-log-schema/tasks.md)

## Libre Ingestion

Extract glucose readings on-device from user-picked FreeStyle LibreLink screenshots (8-hour home view, 24-hour daily report) into `"bsl"` event rows (mmol/L): photo-picker import in Settings, Vision-OCR extraction ported verbatim from the imgdatacollector reference, keep-first merge with content-hash dedup, and the reference's 9-image ground-truth corpus committed as the `make test` accuracy gate (100% within ±0.3 mmol/L). The importer that feeds Design Handoff 00's Trends glucose series.

- [decision_log.md](data/libre-ingestion/decision_log.md)
- [design.md](data/libre-ingestion/design.md)
- [requirements.md](data/libre-ingestion/requirements.md)
- [tasks.md](data/libre-ingestion/tasks.md)

## Insulin Dosing

Gives the app a guess at a bolus dose for the meal it has just estimated, computed on-device from a time-banded carbohydrate ratio the developer configures, and records that guess with the inputs that produced it so later ratios and later fat rules can be judged against evidence. The ratio is stored in exactly one canonical direction — `g/U`, grams of carbohydrate covered by one unit of insulin — used in storage, computation, every recorded row and every label; the reciprocal (`5.0 g/U` shown as `= 2.0 U per 10 g`) is derived read-only for display and stored nowhere, so it can never be silently inverted against medreg. Seeded defaults are overnight `10.0`, breakfast `5.0`, lunch `10.0`, dinner `10.0 g/U`, which reproduce the developer's stated rule of 2 U per 10 g in the morning falling to 1 U per 10 g later — a 60 g breakfast at 5.0 g/U suggests 12 U — and they are defaults, not constants, each editable in Settings within a closed `1.0…60.0 g/U` interval. The fat half is deliberately not solved: fat and protein are recorded on every suggestion from the first release and change no number, because a variable uplift folded into the carb term would make every recorded dose `carbs / ratio + unknown` and neither part could be attributed afterwards. Requirement 12 adds the standing basal schedule (nominal 15 U at 07:30 and 19:30) paired with preceding activity but adjusted by nothing. This narrowly reverses the dose-suggestion non-goal recorded in [Regression Suggestion Integration](#regression-suggestion-integration) (Decision 1, annotated in place on that PRD): suggestion arithmetic and insulin-on-board move on-device, parameter **fitting** does not, and `~/repos/medreg` remains the only place parameters are estimated from history. No correction term, no on-device fitting, no confidence display, no automatic recording — a human always taps Save. 14 of 31 tasks in eight phases done — the whole pure calculator (phase 1) and the `dose_suggestions` ledger, plus the two closing housekeeping tasks; phases 6 and 7 are ledgered but unstartable until the evidence each task names exists. The App layer (tasks 9 to 14) was built three times in parallel and none of it is merged: the variants are preserved as `insulin-dosing-ui-attempt-1/2/3`, replayed onto current `research` as `…-on-research-2`, and the pick is a device look, not a code review — task 8 (Decision 15), which blocks everything after it. [design-direction.md](data/insulin-dosing/design-direction.md) owns how the surface looks and reads; [design.md](data/insulin-dosing/design.md) owns the module boundary, the ledger schema and the seam.

- [decision_log.md](data/insulin-dosing/decision_log.md)
- [design-direction.md](data/insulin-dosing/design-direction.md)
- [design.md](data/insulin-dosing/design.md)
- [requirements.md](data/insulin-dosing/requirements.md)
- [tasks.md](data/insulin-dosing/tasks.md)

## Activity Events

Manual activity logging as a first-class event type, so exercise becomes a recorded covariate for insulin dosing long before HealthKit workout data or heart-rate telemetry is wired up. The app records meals, glucose, doses and manual intake in one `events` table and nothing about physical activity, yet the developer's own rule depends on it: the nominal 19:30 basal goes down on active days, more cardiovascular work meaning a larger reduction, with a tail reaching the following morning. `EventType.activity` joins the existing constants under the same timestamp and metadata-JSON conventions, carrying a stable machine kind key — `swim`, `waterpolo`, `cycle`, `run`, `walk`, `gym`, `other` — never the display label, each kind carrying a recorded cardiovascular character of `aerobic`, `anaerobic` or `mixed`. Duration is optional and recorded as absent rather than zero, and every event carries a `manual`/`healthkit` provenance seeded `manual`, so a later HealthKit source is distinguishable without a migration (Decision 4). This spec records the covariate and applies no insulin adjustment of any kind (Decision 5) — the relationship has to be measurable before it can be fitted. Simplicity of capture outranks richness of capture throughout, on the same constraint the dose-entry PRD recorded: if logging is not fast the developer will not do it and the data is worthless. 4 of 9 tasks done: `EventType.activity`, the value types, the store surface (save, delete, the lookback query) and the MedataCore encoding/boundary tests. Remaining: the sheet, the deep link, the graph and records surfaces, and one on-device entry pass.

- [decision_log.md](data/activity-events/decision_log.md)
- [design.md](data/activity-events/design.md)
- [requirements.md](data/activity-events/requirements.md)
- [tasks.md](data/activity-events/tasks.md)

## Dose Schedule

A recurring-dose schedule whose reminder persists until the dose is logged, and whose logging path is short enough that recording a dose costs one tap. The developer takes a standing basal twice a day — nominal 15 U at 07:30 and 19:30 — which [Insulin Dosing](#insulin-dosing) Requirement 12 makes configurable, but nothing prompts for it and nothing records whether it happened. The governing problem is friction rather than motivation: a dose logged through the existing sheet costs unlock, app, Graph, sheet, stepper, kind and save, which is enough work that a twice-daily record will not survive contact with real life, and an intermittent record is worse than none because it biases every fit toward the days logging felt easy. Every quantity is known before the phone is picked up, so the only unknown is whether the dose happened and when, and the input asks for that alone: the one-tap notification action omits `.foreground`, so iOS launches the app in the background, writes an ordinary insulin event, and never shows a screen; a second action opens the pre-seeded sheet for the days activity genuinely changes the amount. The repeat mechanism stays free of background execution — the due notification plus K follow-ups are scheduled up front and the remainder cancelled on discharge — so nothing competes with the CGM `BGAppRefreshTask` budget. This reverses insulin-dosing Req 12.7 in part, and only in part: the no-prompt clause goes, the adherence clause survives (Decision 1) — outstanding state is tracked because the reminder cannot work without it, but there is no streak, no compliance figure, no scoring, no reason asked for a skip, and no computed amount. 21 of 28 tasks done; the six device STOPs and the amendment behind them remain.

- [decision_log.md](data/dose-schedule/decision_log.md)
- [design.md](data/dose-schedule/design.md)
- [requirements.md](data/dose-schedule/requirements.md)
- [tasks.md](data/dose-schedule/tasks.md)

## iPhone Experience

v1 iPhone experience: three-tab shell, live AR preview, result view, meal history, and settings. (Folder: `ui/iphone-experience/`; formerly the flat `ui/` spec.)

- [decision_log.md](ui/iphone-experience/decision_log.md)
- [design.md](ui/iphone-experience/design.md)
- [prerequisites.md](ui/iphone-experience/prerequisites.md)
- [requirements.md](ui/iphone-experience/requirements.md)
- [tasks.md](ui/iphone-experience/tasks.md)

## Shutter Blocked Feedback

Surface haptic, indicator badge, and OSLog diagnostics when the disabled Photo-tab shutter is tapped.

- [decision_log.md](ui/shutter-blocked-feedback/decision_log.md)
- [smolspec.md](ui/shutter-blocked-feedback/smolspec.md)
- [tasks.md](ui/shutter-blocked-feedback/tasks.md)

## Bubble-only Cleanup

Remove the unused .gauge/.dial tilt-guide designs and selector, leaving the device-confirmed .bubble guide as the sole design.

- [decision_log.md](ui/bubble-only-cleanup/decision_log.md)
- [smolspec.md](ui/bubble-only-cleanup/smolspec.md)
- [tasks.md](ui/bubble-only-cleanup/tasks.md)

## Loading Symbol Animation

Reusable SwiftUI loader that draws the Medata mark stroke-by-stroke (bowl→bar→dot) with loop/once modes and a Reduce-Motion static fallback. All 6 tasks done — user verified the loader on device 2026-08-11; the call-site adoption (ldsym06) was found already landed via Design Handoff 00's estimating state plus seven further call sites.

- [decision_log.md](ui/loading-symbol-animation/decision_log.md)
- [smolspec.md](ui/loading-symbol-animation/smolspec.md)
- [tasks.md](ui/loading-symbol-animation/tasks.md)

## Design Handoff 00

Adopt the first external design handoff (archived wireframes + scaffold), amended in use (Decisions 19–21): the three-tab bar is gone — **Graph** (carbs charted against `bsl` glucose events; renamed from Trends everywhere in UI) is the launch root (Decision 20 — since superseded by home-router Decision 7, which makes HomeView the launch root), with Capture, Data, and Settings presenting as full-screen covers and the AR session running only while Capture is frontmost. Redesigned capture/result/data screens, Meal overview, mask-artefact persistence, a verbatim minimal-wording copy inventory (no reassurance/disclaimer copy — developer-phase rule, Req 14.5), and a numbered, versioned handoff archive under `design-system/wireframes/` with a 12-row deviations manifest. Supersedes parts of iPhone Experience per its §16 table. All 27 tasks done; on-device verification in prerequisites.md.

- [copy-inventory.md](ui/design-handoff-00/copy-inventory.md)
- [decision_log.md](ui/design-handoff-00/decision_log.md)
- [design.md](ui/design-handoff-00/design.md)
- [prerequisites.md](ui/design-handoff-00/prerequisites.md)
- [requirements.md](ui/design-handoff-00/requirements.md)
- [tasks.md](ui/design-handoff-00/tasks.md)

## Home Router

Home page becomes the launch root: no tab bar, six routed full-screen covers (Capture primary, plus Intake, Records, Graph, Settings, insulin), the deep-link handoff relocated to `AppRoot`, and `TrendsView` demoted to visualisation-only per the design's removal audit. Adds the unified Records timeline (meals + insulin + glucose most-recent-first; delete for manual entries only, glucose read-only — Req 3.5/Decision 5 since superseded by Records Deletion, which makes glucose deletable) and the `RecordRow.intake(IntakeRecord)` seam consumed by manual-carb-intake (Decisions 12–14). All 11 tasks done; the on-device visual verify (task 9) and the latest-glucose header STOP (task 11) both closed 2026-08-13 under the developer's device verdict.

- [decision_log.md](ui/home-router/decision_log.md)
- [design.md](ui/home-router/design.md)
- [requirements.md](ui/home-router/requirements.md)
- [tasks.md](ui/home-router/tasks.md)

## Records Deletion

The Records list becomes the primary deletion surface: swipe-delete on every row type — glucose rows lose their read-only rule (superseding home-router Req 3.5/Decision 5 via a bsl-gated `deleteBslEvent(id:)`) — plus edit-mode multi-select with Select All and a confirmed bulk delete, a From/To date-range purge with live in-range count, and a one-tap Delete All Records action. Store side: chunked single-transaction `deleteRecords(mealIDs:eventIDs:)` with one `eventsDidChange` notification per purge. Sourced from the 2026-07-26 Records-surface UX review (UI-IMPROVEMENTS.md, relocated here from `specs/general/`). All 5 tasks done; the 2026-08-11 device verify caught the delete-confirmation copy rendering its inflect markup literally, fixed same day with explicit pluralization.

- [UI-IMPROVEMENTS.md](ui/records-deletion/UI-IMPROVEMENTS.md)
- [decision_log.md](ui/records-deletion/decision_log.md)
- [smolspec.md](ui/records-deletion/smolspec.md)
- [tasks.md](ui/records-deletion/tasks.md)

## Mass Readout

Display-only mass readout: the estimated plate mass in grams shown beside the carb figure on the Result hero and Records rows, so field captures can be sanity-checked against scale truth. 3/4 tasks done — the ResultView hero and Records rows shipped with meal-review, the at-capture MealReviewView line landed 2026-08-10; the human-gated device look check (task 4) remains.

- [decision_log.md](ui/mass-readout/decision_log.md)
- [smolspec.md](ui/mass-readout/smolspec.md)
- [tasks.md](ui/mass-readout/tasks.md)

## Glucose Lock Screen Widget

A WidgetKit accessory widget added as a new data-driven kind inside the existing `MeDataWidgets` extension, surfacing the current/most-recent blood-glucose reading and a trend arrow on the Lock Screen and StandBy with a glance and no interaction beyond a tap to the Graph. The app publishes a versioned, atomically-written App Group snapshot (mmol/L value, timestamp, derived trend, target-band status) on `eventsDidChange` and reloads only the glucose kind; the widget renders from that snapshot and, since Decision 16, refetches it (no GRDB in the extension). Trend is a pure `GlucoseTrendMath` function (least-squares slope over the last 30 min, guarded by a ≥10-min span), status is a non-colour glyph/token that survives the Lock Screen's monochrome vibrant rendering (colour only as a StandBy-day enhancement), and staleness is a pure render-point function (full ≤15 min → dimmed >15–30 → "last reading · Xh ago" >30, distinct from never-recorded) kept Foundation-only, with the WidgetKit `TimelineEntry`/reload-policy adaptation confined to the extension (Decision 12). Reuses the `bsl` stream from cgm-connect/libre-ingestion; no estimation-path code. 24 of 27 tasks done across the shared contract + pure logic, app integration, and widget-extension streams. The device pass (task 14) closed 2026-08-13 — renders and App Group round-trip fine — but surfaced the widget going stale whenever the app is suspended; Decision 16 (accepted) answers it: the extension fetches LibreLinkUp itself in `getTimeline` under the shared 5-minute vendor budget (cgm-connect Decision 13), auth app-owned, database still the source of record — implementation ledgered as tasks 16.1–16.8, all landed (LibreLinkUpKit extracted, derivation shared, uniform 5-minute baseline, shared rate gate, shared-state migration, extension-side fetch, and the Decision 17 wake backoff in which the shared gate records requests *sent* rather than successful fetches, so a failing vendor call costs one request per interval instead of as many as WidgetKit will run). The second device pass (16.7) closed 2026-08-13 on three hours of tethered logs and settled two open questions. Scheduling: the booked `.after(date)` is advisory, not a schedule — 14 of 18 reloads in the window fired as `reason: stale` and none from the booked date, so WidgetKit's own staleness timer drives the cadence at roughly 20 minutes against a 15-minute `staleAge`. Decision 18 accepts the resulting stale window rather than closing it, because `staleAge` is a truth threshold and also the reload trigger: raising it would postpone the refresh by the same interval it bought while relabelling stale data as fresh. The same logs caught prime republishing an hour-old database reading over the newer one the widget had fetched while the app was suspended, self-corrected 274 ms later by the next tick — Decision 19 makes the publish monotonic in `readingDate` — landed as task 16.9 with the ordering guard inside `GlucoseSnapshotStore.write` rather than the publisher, so the extension's own writes and any future third writer are covered too (Req 1.8), while a never-recorded snapshot still clears the tile; 16.10 states the measured cadence and its accepted stale window as Req 6.5. Neither has been device-verified. StandBy colour closed in the same pass: high renders orange, in-range is `.primary` by design (an absent token *is* the in-range state), and low is accepted on construction, sharing the verified branch's `renderingMode` guard and differing only in the colour literal. The trend-derivation tightening against observed CGM cadence (task 15) also remains, now more valuable with a true 5-minute feed.

- [decision_log.md](ui/glucose-lock-widget/decision_log.md)
- [design.md](ui/glucose-lock-widget/design.md)
- [prerequisites.md](ui/glucose-lock-widget/prerequisites.md)
- [requirements.md](ui/glucose-lock-widget/requirements.md)
- [tasks.md](ui/glucose-lock-widget/tasks.md)

## Meal Review

After a capture the estimate is split across two screens, and split exactly wrong: the segmentation review shows the photo with its detected foods but permits no editing, while the result screen permits amount editing but never shows the detected areas. This spec collapses both into one surface — detected foods outlined (not filled) on the photo with numbered badges as a non-colour identity channel, relabel and reject per food, serving/gram amounts and a whole-meal scale, and a single tap to record with no confirmation step. The deliverable is the corpus rather than the interface: one correction record per detected food per capture, the predicted side immutable beside a corrected side updated in place, each self-contained enough to read as a training example without the app, without the food database at the edition that produced it, and without the mask. Those records are the one store in the app exempt from every sweep, including the Debug reset — a discarded record is a regression that can no longer be run. Detected foods are keyed by class, not by blob, because the segmenter is semantic and produces no per-instance identity (Decision 10). The relabel shortlist ships recency-ordered; the candidate matrix that would order it by the model's own evidence is deferred to [Alternative Class Candidates](#alternative-class-candidates) (Decision 18), with `shortlist_source` on every record keeping the two orderings distinguishable in the corpus. All 22 tasks implemented (Decisions 19–20 recorded in flight; post-review hardening added a self-healing corpus upsert and a one-transaction whole-meal scale). The integration gate closed 2026-08-12: the SwiftPM core and the iOS app both build, the suite is green on both frameworks (572 XCTest, 3 skipped; 395 swift-testing in 48 suites), spell is clean, and the corpus's two durability guarantees are pinned in code and test — every mutation persists as it is made rather than at record(), and `deleteMeal`, `deleteRecords`, `deleteAllData` and the artefact sweep each exempt `correction_records`. The device sheet in prerequisites.md remains open as human-gated verification, outside the task ledger.

Field review 2026-10-08: 23/24 ledger tasks are complete. Task 24 explicitly keeps historical outline visibility, row/outline identity and the neutral reference-card marker open for a new device capture; missing historical bundles and code inspection cannot close that visual gate.

- [decision_log.md](ui/meal-review/decision_log.md)
- [design.md](ui/meal-review/design.md)
- [prerequisites.md](ui/meal-review/prerequisites.md)
- [requirements.md](ui/meal-review/requirements.md)
- [tasks.md](ui/meal-review/tasks.md)

## Build Provenance

The ask was to add commit tags or hashes for UI version changes; surveying what exists, most of it is already met and the rest fights a standing convention. A commit hash is already stamped into every Make-built binary (`BUILD_STAMP`, injected as `MEDATA_BUILD_STAMP`, substituted into the `MedataBuildStamp` Info.plist key, logged at launch as `event=launch buildStamp=… segmenterSource=…`, and written onto every correction record); git tags for UI attempts are already the practice (`tilt-guide-attempt-1`, `tilt-guide-attempt-2`); numbered design handoffs already version the design source. So the spec narrows to the one real gap, and it is a correctness gap rather than a versioning gap: the stamp is not dirty-aware. `git rev-parse --short HEAD` names the commit, not the tree that was compiled, so a build made from a modified working tree — the normal state during UI iteration — claims the clean HEAD sha, and two builds from different trees at the same commit are distinguished only by a wall-clock suffix. 3 of 5 tasks done: the Makefile stamp is dirty-aware and both deploy scripts mirror the same default, and the stamp format plus the UI-attempt tag convention are documented. Remaining: the stub self-report check (in progress) and the build/spell/on-device stamp gate.

- [decision_log.md](ui/build-provenance/decision_log.md)
- [smolspec.md](ui/build-provenance/smolspec.md)
- [tasks.md](ui/build-provenance/tasks.md)

## Unified Dark Theme

One dark presentation for the whole app, delivered as a single `UIUserInterfaceStyle = Dark` key in `MeData/Info.plist`. The mechanism exploits a property the token set already has: under dark resolution `.systemGroupedBackground` (`surfacePrimary`) is `#000000` — identical to `captureBackground` — and `.secondarySystemGroupedBackground` is `#1C1C1E`, so the OLED capture family and the adaptive grouped family converge rather than needing to be merged, and the grouped family survives as structure (base vs elevated card) rather than a light/dark split. No view changes tokens; the adaptive definitions stay so a future light theme is a one-line revert. The written design system reconciles in the same pass: MASTER.md's "Dark Mode (OLED)" row goes app-wide with its original scope preserved in the annotation, the colour block comes level with `App/Colors.swift`, the meal-overview and data page docs carry in-place amendment notes, and `design-system/pages/records.md` is authored for the surface that never had a page doc. 4 of 5 tasks done; the closing gate is the on-device look against the acceptance band (every route dark, no palette flip, capture flow byte-identical).

- [decision_log.md](ui/unified-dark-theme/decision_log.md)
- [design.md](ui/unified-dark-theme/design.md)
- [requirements.md](ui/unified-dark-theme/requirements.md)
- [tasks.md](ui/unified-dark-theme/tasks.md)

## Shared Meal Components

The extraction the repo twice declined for its own sake, now demanded by a requirement: the dose readout (insulin-dosing Req 6.1/6.10), the mass line (mass-readout) and save-as-quick-add (manual-carb-intake Req 8.1) each land on three-plus surfaces, which is exactly the "forced coordination" home-router Decision 13's bar asks for. Three shared `App/` files — `ServingRows.swift` (PlateFraction, amount button, gram editor, step buttons and arithmetic, converged on 44 pt targets), `MealReadouts.swift` (`CarbAmountText`, one `CorrectedMarker` for its four sites, `RecordedSuggestion.line`, the relocated `MealPhotoLoader`) and `SharedFormatting.swift` (cached `en_IE` formatters, `prettify`, the `TimelineRow` grammar behind the five Records rows and the Intake entry row) — plus `CarbAmountField`/`MacroDisclosure` shared between the entry sheet and the preset editor. Behaviour-preserving through callback seams that keep each surface's persistence in place; accessibility identifiers byte-identical. Decision 2 keeps the Graph decoders and the corrections-observation loops deliberately duplicated; Decision 3 records that the shared unit is the content, not the container. `MealHistoryModel` is removed, its live types rehomed. All 8 tasks done. The device look was blocked until 2026-09-04 by a structural gap rather than an estimation one — `MealReviewView` is constructed in exactly one place, the capture stack's `.result` route, so a build whose estimation refuses or drifts could not reach it at all. A DEBUG-only `Settings -> Review demo meal` saves the fixed demo record and pushes the review surface on it; with `artefacts: []` it renders the photo-less fallback of Req 1.6, and the callbacks pop Settings rather than driving `CaptureFlowModel`, so the post-capture wiring still needs a real capture.

- [decision_log.md](ui/shared-meal-components/decision_log.md)
- [design.md](ui/shared-meal-components/design.md)
- [requirements.md](ui/shared-meal-components/requirements.md)
- [tasks.md](ui/shared-meal-components/tasks.md)

## Regression Suggestion Integration

Insulin dosing joins meals and glucose as a first-class event stream, conforming byte-for-byte to medreg's `"insulin"` event convention so exported archives load in medreg unchanged. Dose-entry sheet from a syringe control on the Graph toolbar (two-tap default-bolus happy path, hold-to-repeat stepper, bolus/basal toggle, per-kind insulin-type Settings defaults), Graph dose markers/chip/stat card, `medata://insulin/add` and `medata://capture` deep links, and the `MeDataWidgets` extension with lock-/home-screen launcher widgets. PRD-lane spec (top-level folder, no domain directory); all 20 tasks across 3 contexts done.

- [prd.md](regression-suggestion-integration/prd.md)
- [tasks-app-ui.md](regression-suggestion-integration/tasks-app-ui.md)
- [tasks-core-events.md](regression-suggestion-integration/tasks-core-events.md)
- [tasks-lock-screen-widget.md](regression-suggestion-integration/tasks-lock-screen-widget.md)

## CGM Connect

Live glucose ingestion behind a source abstraction: connect once, readings flow into the event log as `bsl` events (mmol/L). Apple HealthKit is the primary on-device source (90-day backfill, background delivery with durable-ack anchor handling); a LibreLinkUp follower connection complements it for devices not yet writing to Health (on-device auth, Keychain credentials, uniform 5-minute poll — Decision 13, superseding Decision 12's adaptive scheme, which stays dormant in code as the rollback if the vendor rate-limits — plus BGAppRefreshTask). All sources snap to the shared 5-minute grid so keep-first dedup extends across screenshot import and live sources; the `GlucoseIngestion` module is excluded from every estimation target's dependency closure by an executable package-graph firewall test. 17/19 tasks done — the on-device verify (task 14) and the uniform-poll STOP (task 16, redefined for Decision 13) await the human loop.

- [decision_log.md](data/cgm-connect/decision_log.md)
- [design.md](data/cgm-connect/design.md)
- [prerequisites.md](data/cgm-connect/prerequisites.md)
- [requirements.md](data/cgm-connect/requirements.md)
- [tasks.md](data/cgm-connect/tasks.md)
- [userinput.md](data/cgm-connect/userinput.md)

## CGM Direct

Direct-from-device sibling of [CGM Connect](#cgm-connect). Phase A connects a second CoreBluetooth central to the worn Libre 3+ alongside Abbott's app — never pairing, never decrypting — and uses each ~1-minute notify event as a background wake that triggers the existing rate-gated LibreLinkUp fetch after a 1 s let-Abbott-upload delay. The honest gain is a bounded ~6-minute worst-case staleness (gate interval + one beat) replacing the deferred-BGAppRefreshTask failure of 2026-08-05, within the one shared vendor budget. Pairing is confirm-once/retrieve-thereafter (background wildcard scanning does not exist on iOS; a sensor swap is a foreground re-pair, Decision 8); OS-driven background relaunches skip the gate-ignoring validation fetch (Decision 7); a regional App Store restriction on Abbott's LibreLink is routed around with documented user-controlled steps — region-switch to the sensor's country, or the Juggluco bridge — never accepted as a block (Req 10, Decision 11, `docs/libre-app-region-setup.md`). Phase B — on-device AES-128-CCM decrypt under a distinct `libre3-ble` source id — remains gated on `docs/agent-notes/libre3-direct-ble.md`, which carries a dated re-check log (Req 8).

- [decision_log.md](data/cgm-direct/decision_log.md)
- [design.md](data/cgm-direct/design.md)
- [prerequisites.md](data/cgm-direct/prerequisites.md)
- [requirements.md](data/cgm-direct/requirements.md)
- [tasks.md](data/cgm-direct/tasks.md)

## Fingerprick Glucose

Blood glucose measurements as first-class `bsl` events carrying blood provenance, arriving through Apple Health from a Contour Next meter (per-writer classification in Settings, no hard-coded bundle id) or a hand-entry surface reachable in at most four interactions from the new BSL control on the home Dose row, a `medata://glucose/add` deep link, and a fourth launcher widget. A blood reading is the reference measurement: stored off the 5-minute grid at its exact instant, stamped with the sensor's concurrent value and signed delta (the raw material for later sensor-error analysis), and reported as the current value on every surface for a tunable hold window (default 15 minutes) without modifying, hiding, or deleting any sensor row. The trend derives from one provenance at a time — sensor first, blood alone when no sensor series qualifies — and the latest-reading display on home becomes a route to Graph, superseding home-router Req 4.8. Extends the snapshot store's monotonic guard with a hold-aware merge policy and a deletion-authorised rollback. 24/25 tasks complete; the meter route needs the Contour Diabetes app syncing to Apple Health (prerequisites.md).

Field review 2026-10-08 (Decision 13): two or more blood readings are connected chronologically by a separate dashed, linear line in Day, Week and Month. Sensor readings remain on their own trace and every blood marker retains its true instant. The 24/25 completed tasks leave the mixed-series device inspection open.

- [decision_log.md](data/fingerprick-glucose/decision_log.md)
- [design.md](data/fingerprick-glucose/design.md)
- [prerequisites.md](data/fingerprick-glucose/prerequisites.md)
- [requirements.md](data/fingerprick-glucose/requirements.md)
- [tasks.md](data/fingerprick-glucose/tasks.md)

## Manual Carb Intake

A direct manual carb-logging path alongside the photo pipeline: a carb-entry sheet modelled on the insulin-dose flow (numeric keypad, whole grams 1–999, back-dateable timestamp, optional protein/fat/fibre behind a disclosure — absent, never zero, when left empty) and one-tap quick-add presets (flat user-editable collection in the new `quick_presets` table, schema v5, seeded once with "A pint"/"Bagel"/"Chips"). Entries are `EventType.intake` events mirroring the insulin convention, distinguishable from photo meals, folded into the same Graph carb series and Records timeline, and editable/deletable inline from the Intake surface's recent-entries list. A manual entry can be saved as a new preset in one step. Tasks 1–11 done — the on-device verification checklist (design.md, Testing Strategy) awaits the human loop.

Amended 2026-08-16 (Req 8, Decisions 7–12): a quick-add preset gains a second origin — a successful capture. "Save as quick-add" sits in the overflow menu of both result surfaces (post-capture review and the result reached from Records) and pre-fills the existing preset sheet with the meal's *displayed, correction-adjusted* carbohydrate total and a name derived from its detected foods. The per-class decomposition is dropped, not stored: replay is the ordinary one-tap quick-add writing an `intake` event, never a reconstructed meal. `quick_presets` gains a nullable `source_meal_id` (schema v9, the store's first additive `ALTER TABLE`) as a point-in-time stamp that is written and never dereferenced, mirroring the entry-side `preset_id`. Freezing a β = 1 over-read is accepted deliberately, mitigated by the value being editable before it is saved (Decision 11). Tasks 12–18 complete; the task 19 device checklist remains open.

Field review 2026-10-08 (Decision 14): Records manual and quick-add carb rows open the existing pre-filled detail/editor outside Select mode. Saving preserves the original event and refreshes Records and Graph through the existing change stream; selection, swipe deletion and bulk deletion retain their paths. The ledger is 19/21 complete, with the preset and Records device checklists open.

- [decision_log.md](data/manual-carb-intake/decision_log.md)
- [design.md](data/manual-carb-intake/design.md)
- [requirements.md](data/manual-carb-intake/requirements.md)
- [tasks.md](data/manual-carb-intake/tasks.md)

## Snaqui

SNAQ-inspired UI uplift, PRD-lane spec (top-level folder, no domain directory). The user states how much of the estimated plate they actually ate — a portion control on both result-screen presentations expressing N-of-M fractions and above-one multiples, persisted through the existing append-only `PbUserCorrection` mechanism so the original estimate is never overwritten and re-adjustment history is preserved. Closes the downstream gap where `TrendsModel` read raw `totalCarbsG`: Graph carb bars, Records rows, and Meal overview all show one corrected "eaten" number. Page chrome declutter: the seven full-screen pages drop their navigation titles (modal sheets keep theirs), and the Graph metric-chip row wraps onto a second line instead of truncating, with active chips coloured per series as the chart legend. The global "Ate N of M" portion stepper is since superseded by Serving Adjust's per-food serving rows (noted in the PRD); the correction persistence and corrected Graph totals remain in force. 7/8 tasks done; the on-device looks-right pass (task 8: portion ergonomics, portrait truncation, reclaimed band) is human-gated.

- [prd.md](snaqui/prd.md)
- [tasks-ios-app.md](snaqui/tasks-ios-app.md)

## Serving Adjust

PRD-lane spec (top-level folder, no domain directory). Reshape the snaqui portion control: move the less/more controls off the global "Ate 1 of 1" card and onto the per-ingredient rows, counting in each food's household serving unit ("spoons of peas", "number of potatoes") with grams as the secondary precise path, the hero carb total updating live and a one-tap plate-fraction control for the leftovers case. Serving units + gram weights are bundled data with per-row source citations (BDA Food Fact Sheet; Crawley, *Food Portion Sizes*) in a new solid-food servings table mirroring the existing `liquid_servings` precedent — tuneable without code. Two contexts: the food-database generator and the `App/` result surface; the estimation pipeline, segmenter, and volume/mass/β maths are untouched, and adjustments persist through the existing append-only `PbUserCorrection`. 13/14 tasks done. Items 2 and 4 of the PRD's §iOS app — the global portion stepper and the confirm pill — are superseded by [Meal Review](#meal-review), recorded in its new decision log.

Field review 2026-10-08 (Decision 2): the amount explicitly offers **Edit grams** beside its mass; entering 76 g replaces the portion directly and active-editor nudges move by 1 g. New correction notes save gram tokens so an exact input survives reopening; old serving and portion notes remain readable. Weighed benchmark truth stays separate. The ledger is 13/14 complete, with the device check open.

- [decision_log.md](serving-adjust/decision_log.md)
- [design.md](serving-adjust/design.md)
- [prd.md](serving-adjust/prd.md)
- [tasks-food-database-servings.md](serving-adjust/tasks-food-database-servings.md)
- [tasks-ios-app.md](serving-adjust/tasks-ios-app.md)

## Clean Build Baseline

Zero-warning baseline (top-level folder): eliminate the five compiler/validator warnings on the research branch — iPhone-only `TARGETED_DEVICE_FAMILY` (a product decision recorded in DECISIONS.md MD-23), a nonisolated reader, and the `UIScreen.main` deprecation — with the smallest viable changes. Relocated 2026-07-26 from `specs/bugfixes/` by the spec janitor: warning cleanup with product decisions, not a defect with a root cause. All 4 tasks done.

- [decision_log.md](clean-build-baseline/decision_log.md)
- [smolspec.md](clean-build-baseline/smolspec.md)
- [tasks.md](clean-build-baseline/tasks.md)

## Developer Command Surface

The developer command surface had seven device targets covering a 3x2 matrix of Xcode configuration against segmenter source, with neither axis in any name, and a hand-maintained 52-line `help` that had drifted from the targets below it. This names both axes — `CONFIG=Debug|Release|ProductRelease`, `SEGMENTER=model|stub` — behind `make app` (no device) and `make deploy` (install and launch), with `make debug`/`dev`/`dev-stub`/`product` as the four combinations anyone types. `tools/deploy_release.sh`, `deploy_release_stub.sh` and `deploy_product.sh` collapse into `tools/deploy.sh`, which becomes the single author of the build stamp. New: `make model CHECKPOINT=` pairs a checkpoint to a build, and `make field-discard CONFIRM=yes` reclaims the corpus's space on both sides in seconds, replacing `device-reset`'s hours-long full pull. Declined: tagging automation in the deploy targets, per the repo invariant that git tags carry no tooling (Decision 4). Reference: [docs/build-and-field-loop.md](../docs/build-and-field-loop.md). 5/6 tasks done — the on-device stamp match is outstanding.

- [decision_log.md](development/developer-command-surface/decision_log.md)
- [smolspec.md](development/developer-command-surface/smolspec.md)
- [tasks.md](development/developer-command-surface/tasks.md)

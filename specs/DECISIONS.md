# Decision Log: Medata (Meta)

This is the repository-level **meta decision log**. It distils the load-bearing,
cross-cutting decisions that define Medata from the per-spec decision logs under
`specs/*/decision_log.md`, and organises them by architectural theme rather than
by feature.

It is a synthesis, not a replacement: each meta-decision (MD) cites the source
per-spec decisions that establish or refine it. When a meta-decision and a source
decision disagree, **the per-spec decision log is authoritative** — this file is
maintained as a rolling summary and may lag the detail. For the full Context /
Alternatives / Consequences of any item, follow its **Sources** line.

For the spec index see [OVERVIEW.md](OVERVIEW.md). For the
per-decision format see `rules/references/decision-log-format.md`.

**Source citation key:** `research D9` = Decision 9 in `specs/estimation/pipeline/decision_log.md`;
`ui D15` = Decision 15 in `specs/ui/iphone-experience/decision_log.md`; `event-log D3` =
`specs/data/event-log-schema/decision_log.md`; `pipeline-rdc D4` =
`specs/estimation/pipeline-real-device-correctness/decision_log.md`; `lidar-fallback D1` =
`specs/estimation/lidar-first-scale-fallback/decision_log.md`; `rawframe D5` =
`specs/capture/rawframe-rgb-conversion/decision_log.md`; `shutter D4` =
`specs/ui/shutter-blocked-feedback/decision_log.md`; `mv-volume D5` =
`specs/estimation/mv-volume-estimator/decision_log.md`; `bubble D1` =
`specs/ui/bubble-only-cleanup/decision_log.md`; `bugfix/<name> D1` =
`specs/bugfixes/<name>/decision_log.md`.

---

## Summary

| ID | Section | Title | Status |
|----|---------|-------|--------|
| [MD-1](#md-1-geometric-voxel-carving--density-lookup-pipeline-over-llm-inference) | Pipeline Architecture | Geometric voxel-carving + density-lookup pipeline over LLM inference | accepted |
| [MD-2](#md-2-two-capture-paths-single-view-height-field-integration-and-two-view-sfs) | Pipeline Architecture | Two capture paths: single-view height-field integration and two-view SfS | accepted |
| [MD-3](#md-3-visual-hull-is-an-upper-bound-corrected-by-closure-lidar-and-per-class-c) | Pipeline Architecture | Visual hull is an upper bound, corrected by closure + LiDAR + per-class β_c | accepted |
| [MD-4](#md-4-one-small-on-device-segmenter-is-the-only-learned-component) | Pipeline Architecture | One small on-device segmenter is the only learned component | accepted |
| [MD-5](#md-5-pre-shutter-segmentation-and-card-detection) | Pipeline Architecture | Pre-shutter segmentation and card detection | accepted |
| [MD-6](#md-6-protocol-seams-at-every-injectable-boundary) | Pipeline Architecture | Protocol seams at every injectable boundary | accepted |
| [MD-7](#md-7-metric-scale-from-lidar-andor-id-1-card-via-pnp-card-optional) | Scale & Geometry | Metric scale from LiDAR and/or ID-1 card via PnP; card optional | accepted |
| [MD-8](#md-8-degrade-confidence-instead-of-refusing-keep-only-undefined-cases-hard) | Scale & Geometry | Degrade confidence instead of refusing; keep only undefined cases hard | accepted |
| [MD-9](#md-9-on-device-plane-fit-robustness) | Scale & Geometry | On-device plane-fit robustness | amended |
| [MD-31](#md-31-the-support-plane-is-the-surface-the-food-rests-on-not-the-table) | Scale & Geometry | The support plane is the surface the food rests on, not the table | accepted |
| [MD-10](#md-10-multi-food-semantic-segmentation-liquids-excluded) | Segmentation & Classes | Multi-food semantic segmentation; liquids excluded | accepted |
| [MD-11](#md-11-deterministic-per-class-voxel-ownership) | Segmentation & Classes | Deterministic per-class voxel ownership | accepted |
| [MD-12](#md-12-segmenter-and-c-quality-bars) | Segmentation & Classes | Segmenter and β_c quality bars | accepted |
| [MD-13](#md-13-single-bundled-sqlite-food-database-cofid--afcd) | Persistence & Data | Single bundled SQLite food database (CoFID + AFCD) | accepted |
| [MD-14](#md-14-long-form-event-log-is-the-single-meal-store) | Persistence & Data | Long-form event log is the single meal store | accepted |
| [MD-15](#md-15-photo-storage-via-photokit-bounded-artefact-retention) | Persistence & Data | Photo storage via PhotoKit; bounded artefact retention | accepted |
| [MD-16](#md-16-confidence-is-the-geometric-mean-of-sub-confidences) | Persistence & Data | Confidence is the geometric mean of sub-confidences | accepted |
| [MD-17](#md-17-bgra8-pixel-conversion-at-the-capture-boundary) | Persistence & Data | BGRA8 pixel conversion at the capture boundary | accepted |
| [MD-18](#md-18-three-tab-shell-with-persistent-meal-history) | UI / UX | Three-tab shell with persistent meal history | accepted |
| [MD-19](#md-19-tilt-tolerant-capture-always-armed-shutter-four-tier-confidence) | UI / UX | Tilt-tolerant capture, always-armed shutter, four-tier confidence | accepted |
| [MD-20](#md-20-clean-capture-aesthetic-driven-by-design-tokens) | UI / UX | Clean capture aesthetic driven by design tokens | accepted |
| [MD-21](#md-21-console-grade-diagnostic-logging-for-the-capture-trail) | UI / UX | Console-grade diagnostic logging for the capture trail | accepted |
| [MD-22](#md-22-ios-first-android-ready-architecture) | Platform & Hardware | iOS-first, Android-ready architecture | accepted |
| [MD-23](#md-23-hardware-floor-iphone-13-pro-max--ios-265-iphone-only) | Platform & Hardware | Hardware floor: iPhone 13 Pro Max / iOS 26.5, iPhone-only | accepted |
| [MD-24](#md-24-clinical-layer-descoped-carb-estimation-is-the-risk-focus) | Process & Method | Clinical layer descoped; carb estimation is the risk focus | accepted |
| [MD-25](#md-25-accuracy-bar-mape--20-mae-a-reference-not-a-gate) | Process & Method | Accuracy bar: MAPE < 20%, MAE a reference not a gate | amended |
| [MD-26](#md-26-phased-delivery-behind-a-dev-stub-segmenter) | Process & Method | Phased delivery behind a dev-stub segmenter | accepted |
| [MD-27](#md-27-evaluation-harness-gated-behind-a-compile-flag) | Process & Method | Evaluation harness gated behind a compile flag | accepted |
| [MD-28](#md-28-measure-latency-in-release-before-treating-it-as-a-defect) | Process & Method | Measure latency in Release before treating it as a defect | accepted |
| [MD-32](#md-32-accessibility-is-never-a-blocking-gate) | Process & Method | Accessibility is never a blocking gate | accepted |
| [MD-29](#md-29-palette-v2--cereal-solid-class-on-a-cofid-porridge-basis) | Segmentation & Classes | Palette v2 — cereal solid class on a CoFID porridge basis | accepted |
| [MD-30](#md-30-bridge-dataset-substituted--food-recognition-benchmark-2022-replaces-myfoodrepo-273-v04) | Segmentation & Classes | Bridge dataset substituted — Food Recognition Benchmark 2022 replaces MyFoodRepo-273 v0.4 | accepted |

---

# Pipeline Architecture

## MD-1: Geometric voxel-carving + density-lookup pipeline over LLM inference

**Status**: accepted
**Sources**: research D1, research D3; mv-volume D5

### Context

The objective is a *specific* system (carbohydrate estimation for type-1 diabetes),
low cost/compute, and outputs grounded in the academic literature rather than direct
AI inference. The alternative this decision weighs against is a provider-agnostic
multimodal-LLM path that predicts macros directly from a photo.

### Decision

The carb-estimation core is a classical computer-vision + geometry pipeline:
segment the food, reconstruct its volume, look up density, and compute carbohydrate
mass. The LLM path is discarded as the core approach; a cloud second-opinion is at
most a deferred, opt-in extension.

### Rationale

Per-photo cost is bounded by a single small segmentation pass plus a bounded
geometric sweep — orders of magnitude cheaper than a multimodal LLM call, and
fully on-device. Every output traces back to a measured volume, a density, and a
per-100 g coefficient, which a hallucinated LLM number cannot.

### Consequences

- **Positive:** Bounded on-device cost; clinically auditable provenance.
- **Negative:** Requires a reference scale and curated density tables; two-view
  geometry adds capture friction versus a single photo.

---

## MD-2: Two capture paths: single-view height-field integration and two-view SfS

**Status**: accepted
**Sources**: research D7, research D10, research D13, research D35

### Context

With a LiDAR device, a single nadir view plus a metric depth surface can produce
volume directly. Without depth, the portable algorithm is two-view
Shape-from-Silhouette voxel carving.

### Decision

The pipeline supports two explicit, separately-specified capture paths, persisted
per meal as `capturePath`:

- `single_view_lidar` — **height-field integration** between the support plane and
  the LiDAR top surface (not a degenerate voxel carve).
- `two_view_sfs` — voxel carving with support-plane closure; this is the
  **Android-canonical** algorithm.

The path is **user-selected** via a persistent `Single` / `Double` toggle, not
auto-derived. Each path carries its own latency budget.

### Rationale

The two algorithms have different error models and costs, so conflating them hides
real differences. Making the path explicit and user-chosen keeps behaviour
predictable and keeps the two-view algorithm portable to Android unchanged.

### Consequences

- **Positive:** Each path has a clean contract, budget, and confidence model.
- **Negative:** Two algorithms to maintain; re-derivation must dispatch on
  `capturePath`.

---

## MD-3: Visual hull is an upper bound, corrected by closure + LiDAR + per-class β_c

**Status**: accepted
**Sources**: research D9, research D20, research D30

### Context

Pure Shape-from-Silhouette yields the visual hull (Laurentini 1994), a strict
superset of the true food shape. Concavities, packing fraction, and internal voids
are never carved — the single largest source of systematic over-estimation.

### Decision

Acknowledge the hull bound explicitly and correct it with three combined
mechanisms: (1) **support-plane closure** bounding the carve from below;
(2) **LiDAR top-surface intersection** where available; and (3) a per-class
**bulk-correction factor β_c ∈ (0, 1]** in the bundled database, calibrated by
minimising log-residuals (MAPE-aligned) against a gravimetric test set, with
≥ 30 meals/class required to calibrate or else β_c = 1.0.

### Rationale

This matches what the single-digit-MAE literature does in practice. Putting the
correction in β_c (rather than in the densities) keeps the published CoFID/AFCD
densities attributable, and a database-level factor lets calibration improve
without code changes.

### Consequences

- **Positive:** Pipeline matches the reality of silhouette reconstruction; density
  provenance preserved.
- **Negative:** β_c is coupled to the specific segmenter checkpoint — retraining
  invalidates calibration; uncalibrated classes ship with the hull's upward bias.

---

## MD-4: One small on-device segmenter is the only learned component

**Status**: accepted
**Sources**: research D3, research D25, research D26, research D27, research D28

### Context

Voxel carving needs per-view food masks. Classical segmentation does not generalise
across cuisines; cloud calls break the cost/offline objectives.

### Decision

A single small semantic segmenter is the only learned component; everything else
(card detection, carving, density lookup, carb maths) is deterministic. The model
is **DeepLabV3 + MobileNetV3-Large** at 513² input, FP16, ≤ 10 MB, trained once in
PyTorch and exported to **both Core ML and TFLite** from one checkpoint. Volume
kernels run as **Metal compute** shaders. Weights and the food database are
**bundled in the binary** — no CDN.

### Rationale

A small segmenter is the minimal learned piece that lets the rest be deterministic
geometry. Single-checkpoint dual export keeps iOS and Android on the same weights.
Bundling keeps the app fully offline.

### Consequences

- **Positive:** One artefact needs training data; fully offline; portable weights.
- **Negative:** Class palette must be curated; out-of-palette foods degrade.

---

## MD-5: Pre-shutter segmentation and card detection

**Status**: accepted
**Sources**: pipeline-rdc D3, pipeline-rdc D4, pipeline-rdc D5, pipeline-rdc D10, pipeline-rdc D11, pipeline-rdc D13, pipeline-rdc D14

### Context

On real-device captures the food mask and `foodRegionCoveragePercent` must exist at
shutter-tap time, not be computed after. Phase-1 stop-gaps produced empty/stale
masks and false refusals.

### Decision

Run segmentation continuously **before** the shutter (≥ 2 Hz / ≤ 500 ms latency,
staleness ceiling 750 ms) at native 1920×1440, with latest-wins publication and
cancellable in-flight inference. Run the **Vision card detector on every nadir
capture**. The mask is **frozen at the nadir-capture instant** (snapshot-then-pause
via `awaitPaused()`) and travels with the captured frame; coverage is computed in
confidence-buffer space (256×192).

### Rationale

A live producer with a frozen-at-capture snapshot gives a fresh, deterministic mask
at the exact capture instant, eliminating the staleness and empty-mask failures seen
on device.

### Consequences

- **Positive:** Real coverage and masks available at shutter time; deterministic.
- **Negative:** A continuous inference producer adds steady-state compute and
  lifecycle (pause/resume, cancellation) to manage.

---

## MD-6: Protocol seams at every injectable boundary

**Status**: accepted
**Sources**: ui D13, pipeline-rdc D9, rawframe D3

### Context

Unit tests and phased delivery need to swap concrete pipeline pieces without
spinning up the real (heavy) implementations.

### Decision

Introduce narrow protocol seams in `MedataCore` at each injectable boundary:
`PipelineEstimator` (whole-pipeline mock for UI state tests), `SupportPlaneFitter`
(injectable plane-fit), and the `PixelBufferAdapter` conversion boundary. Each is
the smallest contract that decouples a consumer from a heavy concrete type.

### Rationale

API-shaped abstractions belong in the core module, not in `App/`. Small seams let
the UI spec ship independently of the segmenter, and let production conformers be
swapped for stubs deterministically.

### Consequences

- **Positive:** UI/state testable without real weights; phased delivery unblocked.
- **Negative:** A few public protocols exist primarily for testability.

---

# Scale & Geometry

## MD-7: Metric scale from LiDAR and/or ID-1 card via PnP; card optional

**Status**: accepted
**Sources**: research D6, research D16, research D18, research D29; lidar-fallback D1, lidar-fallback D2

### Context

An ID-1 card (85.60 × 53.98 mm) and LiDAR depth each independently give a metric
scale. Edge-ratio scaling is geometrically wrong on oblique views.

### Decision

Recover the card's 6-DOF pose by **Perspective-n-Point**, lifting scale to the food
plane — never by edge ratio. The card is **optional**: with a card, cross-check
against LiDAR; with LiDAR only, proceed and flag low confidence; with neither,
refuse. A card-solve failure (`cardTooOblique` / `degenerateCardPose`) **falls back
to LiDAR scale** when depth is present, and only fails closed when LiDAR is absent
(generic card errors always fail closed). Geometry uses a 1/cos³θ off-axis pixel-area
correction and a voxel grid sized for a 270 mm plate at 3 mm edge.

### Rationale

PnP is the standard, portable solution and is geometrically correct from any
reasonable angle. Treating the card as a quality boost rather than a hard gate keeps
the app usable while staying honest about uncertainty.

### Consequences

- **Positive:** Correct scale off-axis; card-pose failure is non-fatal with LiDAR.
- **Negative:** Two scale-source code paths to maintain.

---

## MD-8: Degrade confidence instead of refusing; keep only undefined cases hard

**Status**: accepted
**Sources**: research D43, research D44, research D46, research D47; bugfix/closeout-trail-mvp-cleanup D1

### Context

A t1dm user with unsteady hands could not get past hard angular and coverage gates.
Most off-axis captures are still useful if reported honestly.

### Decision

Replace hard gates with **soft acceptance + confidence degradation**: drop the ±5°
nadir tilt gate (σ_tilt = cos(Δθ), a fourth σ_geom factor), raise the LiDAR
plane-fit refusal from 8 mm to 20 mm, and relax single-view LiDAR coverage refusal
from 50% to 30%. **Mathematically-undefined cases stay hard refusals** (no food
pixels, singular covariance, zero depth in food). The oblique stage keeps a wider
hard cap (later tightened to ≈ ±15° around 25° to stay inside the SfS envelope).

### Rationale

The hard gates encoded "wrong" states that mostly just cost confidence. Surfacing
the cost via σ rather than blocking capture removes the principal usability blocker
while keeping genuinely meaningless captures out.

### Consequences

- **Positive:** Always-capturable; honest confidence reporting.
- **Negative:** More low-confidence meals; users rely on the pill to interpret them.

---

## MD-9: On-device plane-fit robustness

**Status**: amended — the edge-band half is **superseded by [MD-31](#md-31-the-support-plane-is-the-surface-the-food-rests-on-not-the-table)**; the scatter-matrix half stands
**Sources**: bugfix/lidar-plane-fit-oom-on-device-1920x1440 D1; bugfix/lidar-plane-fit-degenerate-on-clean-capture D1, D2; pipeline-rdc D7; support-plane-reference D1–D28

### Context

At 1920×1440 the LiDAR plane fit hit a 32 GB allocation (full SVD over all
inliers) and produced degenerate fits on clean captures where the rough mask gave
no usable spatial prior.

### Decision

Replace the O(n²) 3×n SVD with a **3×3 scatter-matrix SVD** (the O(n) accumulation
that removed the 32 GB allocation), and scan **four edge bands** around the food bbox
when collecting candidate points (superseding the all-ones / single-below-band
approximations). A DEBUG candidate-point counter (`debugLastCandidatePointCount`) is
emitted for diagnostics, but there is **no enforced candidate ceiling** — the
scatter-matrix form already bounds memory regardless of n.

**Amendment (2026-08-05).** The four-edge-band scan is **no longer the fit**. It is the
**fallback**, reached only where the restricted fit of MD-31 declines. The scatter-matrix
SVD, the absent candidate ceiling and the diagnostics counter are untouched and apply to
both paths.

### Rationale

The scatter-matrix form is mathematically equivalent at bounded memory independent of
resolution.

Edge-band sampling was justified here as giving "the table-plane prior that food
segmentation alone cannot". **That justification is withdrawn**: the table plane is the
wrong prior. Volume is integrated per-pixel above π_sup, so fitting the table adds the
height of any raised support to every food pixel — measured at 26.1 mm, a 2–3.6× volume
over-read. The prior that was missing was never spatial coverage; it was the food mask,
which MD-31 makes an input to selecting the reference.

### Consequences

- **Positive:** Plane fit is memory-bounded and robust on real captures.
- **Positive:** The fallback keeps that robustness on the path MD-31 declines, so the
  restricted fit cannot make a capture that succeeds today fail.
- **Negative:** Candidate sampling is a heuristic that future captures may stress.
- **Negative:** Every attempt recorded before MD-31 carries the edge-band basis, and no
  field distinguishes it on those rows — which is why MD-31 adds one going forward
  rather than backfilling.

---

## MD-31: The support plane is the surface the food rests on, not the table

**Status**: accepted
**Sources**: support-plane-reference D1–D28 (`specs/estimation/support-plane-reference/decision_log.md`)

### Context

MD-9 fitted π_sup to four edge bands around the food bounding box, and pipeline Req 4.2
specified exactly that. Both were faithfully implemented. Both were wrong about *which
surface* π_sup names: the bands land on the table around the plate, not on the plate top
the food rests on.

Volume is integrated per-pixel above π_sup, so the plate's height is added to every food
pixel. Two independent weighed captures fix the magnitude: 2 slices of bread at 80 g read
as 285.94 g (3.57×, implying a 10.1 mm slice), and 208 g of rice read as 440 g (2.1×). The
offset is roughly constant in height, so the relative over-read is proportionally largest
on the flattest food — the case the tool is most often pointed at.

### Decision

**π_sup is the surface the food rests on.** Where LiDAR depth is available, fit it by
CC-RANSAC over native-depth-grid samples in a millimetre-denominated annulus around the
food mask, admit a candidate only where a **contact ring** just outside the food boundary
supports it in aggregate, across radial bands and across **angular sectors**, and score
the admissible set on inner-band support fraction. Where nothing is admissible, fall back
to MD-9's edge-band fit unchanged, record which reference produced the plane, and penalise
σ_plane multiplicatively on the fallback. Device and offline harness call one
implementation. β_c applies only where the calibration artefact records a matching
reference; an artefact recording none is refused.

### Rationale

The definitional change is the load-bearing part: the code matched the spec, so fixing
only the code would leave the two disagreeing. The operational parts follow from what can
go wrong once the fit is restricted. Native-grid enumeration exists because colour-grid
candidates replicate each depth measurement ~56× and inflate every count derived from
them. Largest-connected-component scoring exists because a plane straddling a step
otherwise beats either surface alone. The **sector** guard exists because an aggregate
support fraction cannot tell a ring lying wholly on the plate from one that has crossed
onto the table: a ring 65 % on the table scores 0.65, has a flat radial profile and a ring
median of ≈ 0, and passes every other guard while reproducing the exact defect — recording
the diagnostic that is otherwise read as proof of correctness. Fail-closed β transfer
exists because every artefact predating this work was fitted on the old basis.

### Alternatives Considered

- **Flood-fill the plate region from a frame-centre seed and least-squares fit it** (the
  offline harness's existing `fitPlateRegionPlane`): rejected for the device path — it
  assumes the rig centres the plate under the camera, which does not hold for handheld
  capture where the user centres the *food*. It survives, scoped to the N5k **mixture**
  corpus, which is a fixed overhead rig where the assumption does hold and where fixtures
  carry no segmentation output from which any food mask could be derived.
- **Keep the edge-band fit and subtract a per-capture plate-height offset**: rejected —
  the offset is exactly the unknown, it varies with vessel, and it would record a
  corrected number against an uncorrected geometric basis.
- **A plane-residual bar as the straddle detector** (the first draft): rejected — under
  RANSAC the residual is computed over inliers already inside the ±5 mm band, so it is
  bounded by construction and can never fire. Inner-band MAD, its replacement, was found
  to share the defect and was deleted with it.
- **Re-estimate stored meals against the corrected plane**: rejected — stored meals are
  left exactly as recorded; the diagnostic field is absent rather than defaulted on
  pre-feature rows, which is what keeps the two eras distinguishable.

### Consequences

**Positive:**
- Removes a 2–3.6× systematic over-read on the primary capture path.
- The reference, ring measure, band medians and supporting-sector count are persisted per
  attempt, so this class of defect is visible from a pulled database without an offline
  investigation.
- Device and offline replay derive the plane from one implementation, so a β fitted
  offline is valid on device by construction rather than by convention.

**Negative:**
- Rejection routes to the old over-read. The fallback rate is therefore itself a defect
  measure, and must be reported or the argument for this architecture is unfalsifiable.
- The N5k single-dominant corpus is rebased onto the new reference while mixture fixtures
  stay on the old one, so the corpus spans two references permanently, not in transition.
- A ring lying wholly on a wide plate rim still under-reads by the rim height and records
  a clean diagnostic. Bounded by weighed truth, not by the record.
- Food narrower than ~8 mm at 350 mm range falls back rather than being measured.

### Impact

`MedataCore/Sources/SupportPlane/SupportRegion.swift` (new), `LiDARSupportPlaneFitter`,
`EstimationAttemptRecord`, `CalibrationArtifact`, `HarnessCore/FixtureRunner`, the accuracy
report, pipeline Req 4.2 / design §6.2 / the π_sup glossary entry, `nutrition5k-calibration`
Reqs 3.6 and 5.1, and MD-9 above.

---

# Segmentation & Classes

## MD-10: Multi-food semantic segmentation; liquids excluded

**Status**: accepted
**Sources**: research D8, research D12

### Context

Real meals are multi-component. Liquids and semi-liquids break silhouette, depth,
and the constant-density assumption.

### Decision

Support **multi-food** meals where each food is a distinct semantic class (composite
dishes handled as a single composite class). **Liquids/semi-liquids are out of scope
for v1**: an `unsupported_liquid` class catches them, those pixels are excluded from
volume, and the meal is flagged.

### Rationale

Per-class segmentation matches the literature and avoids instance-segmentation cost.
Excluding a known-broken category is more honest than emitting wrong numbers for it.

### Consequences

- **Positive:** Realistic meal coverage; explicit message instead of bad estimate.
- **Negative:** Palette curation cost; smoothies/soups unestimated in v1.

---

## MD-11: Deterministic per-class voxel ownership

**Status**: accepted
**Sources**: research D11

### Context

Overlapping silhouettes can assign one voxel to two classes, double-counting carbs.

### Decision

Path-specific ownership: single-view assigns each nadir pixel to one class by
**argmax**; two-view assigns each voxel to `argmax_c q₁(v)_c · q₂(v)_c`, discarding
voxels below a probability-product threshold τ_v (default 0.04) and persisting the
discarded fraction. No voxel/pixel contributes mass to more than one class.

### Rationale

Argmax does not lift cleanly to 3D; the probability-product is the natural
conditional-independence extension, used deterministically as an ownership rule
rather than as a probabilistic claim.

### Consequences

- **Positive:** Deterministic, testable, uses segmenter probabilities directly.
- **Negative:** A marginally-less-probable class gets zero mass at a pixel.

---

## MD-12: Segmenter and β_c quality bars

**Status**: accepted
**Sources**: research D14, research D20, research D30

### Context

Without component-level bars, segmenter regressions could be masked by β_c, and the
end-to-end accuracy bar would have no decomposition.

### Decision

The segmenter must meet **mean IoU ≥ 0.60** across food classes on a held-out set,
evaluated separately from the carb-error bar. β_c is calibrated by a closed-form
**log-residual** fit on a disjoint subset, requiring ≥ 30 meals/class (else
β_c = 1.0, flagged uncalibrated).

*(Gate re-derived to 0.48 / floors 0.45 by segmenter-foundation Decisions 5/14 — per-spec decision log wins.)*

### Rationale

A separate segmenter bar localises regressions; the log-residual fit aligns β_c with
the MAPE objective; the sample-size floor keeps shipped β_c statistically defensible.

### Consequences

- **Positive:** Accuracy decomposes into segmenter + density components.
- **Negative:** A held-out segmenter test set must be maintained.

---

## MD-29: Palette v2 — cereal solid class on a CoFID porridge basis

**Date**: 2026-07-25
**Status**: accepted (amended by pipeline Decision 50, 2026-08-10: the cereal class stands; the "v2" versioning this entry minted does not. It violated nutrition5k-calibration Decision 23 — pre-release palette changes redefine the single declaration in place. `v1Standard`/`v2Standard` and the v1→v2 migration surface are expunged; the palette is `ClassPalette.standard`, stamped "v0" until the first main release.)
**Sources**: myfoodrepo-bridge PRD (Palette and food DB, reqs 1–4); segmenter-foundation D21; bugfix/segmenter-output-stride-ignored report §Known gaps

### Context

The palette had no cereal class: breakfast cereals (porridge, muesli, granola,
cornflakes) fell through to `unknown_food`, a gap recorded by the
segmenter-output-stride-ignored investigation and visible in the Nutrition5k
mapping where `oatmeal`/`granola`/`cereal`/`muesli` are all unmapped. The
MyFoodRepo-273 bridge adds training supervision for cereals, so the palette and
the food DB must grow a channel for them first — without disturbing the channel
indices that the carb-priority staples, the validation floors, and the dataset
tooling already depend on.

### Decision

Palette **v2** appends a single `cereal` solid class at index 24: 25 solids,
liquids at 25–32, sentinels at 33/34/35, 36 channels, `version: "v2"`.
`v1Standard` is retained in `ClassPalette.swift` solely as the
`PaletteMigrator` v1 → v2 source; the bake lock anchors on `v2Standard` and
rejects the v1 label. The DB row is porridge-based from **CoFID 2021**:

- Composition and energy: food code **11-1108** "Porridge, made with whole
  milk" — carbohydrate 13.3 g/100 g (monosaccharide equivalents), protein
  4.9, fat 4.7, AOAC fibre 0.9, energy 472 kJ/100 g.
- Density: **1.03 g/cm³, EST_SOLID** — a contiguous semi-fluid mass near milk
  density; CoFID carries no density and FAO/INFOODS v2.0 has no comparable
  cooked-porridge entry, so no CoFID density code exists to cite.
- β = 1.0, `uncalibrated_unity` (β_c calibration stays deferred past the MVP).

`cereal` does **not** join the carb-priority staple set (the per-class ≥ 0.45
validation floor) now; that call is deferred until the MyFoodRepo-273 coverage
audit and the first merged-corpus training run show what supervision the class
actually gets.

### Rationale

Appending after the existing 24 solids keeps every v1 index stable — the first
8 staple channels keep their positions, so `validation.py` and
`prepare_dataset.py` stay index-stable and persisted v1 masks keep their
meaning up to the shifted liquids/sentinels, which the v1 → v2 migration
handles. The as-served porridge basis matches the table's cooked/as-served
mass contract: the visual hull sees a milk-swollen bowl, and dry-flake values
against that volume would over-count carbs several-fold. Porridge is also the
best single carbs-per-volume compromise across the family (≈ 0.14 g/cm³,
between a dry-flake bowl and a milk-heavy muesli bowl). Keeping cereal out of
the staple floor avoids gating promotion on a class whose supervision is
unknown — a floor there would either spuriously block an otherwise-good model
or invite faking coverage.

### Alternatives Considered

- **Dry-flake representative** (CoFID 11-742 cornflakes, 90.9 g carbs/100 g,
  or 11-780 muesli Swiss style, 72.6 g/100 g): rejected — dry-basis
  composition applied to the hull volume of a bowl served with milk
  over-counts carbs roughly five-fold; it violates the FOOD_DATA as-served
  basis rule.
- **Per-cereal palette channels** (separate porridge/muesli/granola/cornflakes
  classes): rejected — the PRD scopes palette growth to one class; finer
  distinctions belong as DB sub-class rows (Decision 24 precedent), and
  per-fine-class training coverage is unverified.
- **Redefine v1 in place** (Decision 23 precedent, no version bump): rejected
  — cereal shifts the liquid and sentinel indices, silently changing the
  meaning of persisted v1 masks; a version bump with a migrator path keeps old
  meals honest.
- **Cereal into the carb-priority staple set immediately**: rejected — the
  coverage audit has not run; the floor would gate promotion on an unknown.

### Consequences

**Positive:**
- Breakfast cereals stop disappearing into `unknown_food` once the retrained
  36-channel model is promoted and deployed.
- Staple channel indices and existing tooling stay stable; v1 meals migrate
  through the existing `PaletteMigrator` edition path.
- The bake lock now provably rejects the retained v1 declaration, so a stale
  bake cannot ship.

**Negative:**
- One coarse row cannot fit the whole family: carbs per unit volume vary ~3×
  between porridge and a dry-cereal bowl, so dry-served cereals will be
  misestimated until sub-class handling exists.
- Until the retrained model ships, the palette/DB run ahead of the bundled
  35-channel segmenter, which cannot emit the cereal channel.
- The 50 g as-served spoon serving is an unverified figure (recorded honestly
  as such in `solid_servings`).

---

## MD-30: Bridge dataset substituted — Food Recognition Benchmark 2022 replaces MyFoodRepo-273 v0.4

**Date**: 2026-07-26
**Status**: accepted
**Sources**: myfoodrepo-bridge PRD (Dataset bridge, amended); user decision 2026-07-26

### Context

The myfoodrepo-bridge PRD pinned the MyFoodRepo-273 release (v0.4: 24,119
images, 39,325 COCO polygons, 273 categories) as the training-corpus bridge.
Acquisition failed hard: AIcrowd's file backend (`datasets.aicrowd.com`)
returns HTTP 500 on every v0.4 archive — confirmed in-browser by the user and
via `aicrowd-cli` with accepted terms — and an exhaustive mirror sweep
(Wasabi bucket enumeration, Kaggle, HuggingFace, Academic Torrents, Wayback,
Dataset Ninja, Superb AI, GitHub code search, the benchmark paper's data
statement) found no copy of v0.4 anywhere. The successor release from the same
MyFoodRepo source (Food Recognition Benchmark 2022, CC BY 4.0, 498 finer
categories, ~40k training images) is obtainable today via a public Kaggle
mirror, and its ontology covers every class this bridge exists to fix:
cereal (`porridge-…`, `muesli`, `crunch-muesli`, `birchermuesli-…`,
`flakes-oat`), `rice-whole-grain`, `bread-wholemeal`(+ toast/whole-wheat
variants), and `mashed-potatoes-prepared-with-full-fat-milk-with-butter`.

### Decision

Substitute the Food Recognition Benchmark 2022 release for MyFoodRepo-273
v0.4 as the bridge dataset. The landing zone becomes `data/foodrec2022/`, the
mapping artefact becomes `class_mapping_foodrec2022.json`, and the coverage
audit runs over the 2022 ontology (choosing release 2.0 vs 2.1 on audit
evidence, recorded in `SOURCE.md`). The v0.4 retry watch continues as a
zero-cost background loop; if v0.4 ever resurfaces it may be considered as an
additional source, not a replacement.

### Rationale

The bridge's purpose is supervision for four absent classes, not the 273
ontology itself. The 2022 release provides that supervision with finer source
categories (which map onto the 36-channel palette more cleanly, not less), more
images, the same licence, and — decisively — an actually reachable download.
Waiting pinned to v0.4 leaves the MVP's only verified staple fix blocked on a
third party's broken storage with no ETA.

### Alternatives Considered

- **Wait for v0.4 (retry + AIcrowd support escalation)**: rejected as the
  primary path — no ETA, single point of failure, and the outage already
  survived 12+ hours of monitored retries; kept as a free background watch.
- **Substitute the Superb AI 8,367-image subset**: rejected — a fraction of
  the data, unclear release provenance, and no confirmed polygon annotations
  for the target classes.
- **HuggingFace `food_recognition_2022_processed`**: rejected — inspection
  shows bbox + category only (no segmentation polygons); unusable for a
  semantic segmenter.

### Consequences

**Positive:**
- The bridge unblocks immediately (Kaggle mirror, 5.27 GB, free account).
- All four target classes have named source categories with training images.
- Finer categories give the curated mapping cleaner routing decisions.

**Negative:**
- The 273-specific route audit in `dataset-strategy.md` §6 must be redone for
  the 2022 ontology (498 or 323 categories — larger curation table).
- The published per-release counts (24,119/39,325) quoted in the PRD and
  earlier notes no longer describe the corpus actually bridged; `SOURCE.md`
  becomes the authoritative count record.
- Kaggle requires an authenticated download (user-supplied API key) — one more
  human step before acquisition.

---

# Persistence & Data

## MD-13: Single bundled SQLite food database (CoFID + AFCD)

**Status**: accepted
**Sources**: research D19, research D24, research D27, research D39

### Context

The first draft offered "SQLite or FlatBuffers" and an IFCDB overlay — two schemas
and an extra toggle.

### Decision

The bundled food database is a **single SQLite file**, documented and used verbatim
on iOS and Android. Macros are sourced from **CoFID + AFCD** queried with a
CoFID-wins `COALESCE`; the **IFCDB overlay is removed** (both databases always
present). Palette migrations preserve original class assignments via explicit maps.

### Rationale

SQLite has first-class support on both platforms and standard tooling; FlatBuffers'
read-speed edge is irrelevant for a small, read-once table. Two always-present
databases remove a configuration branch.

### Consequences

- **Positive:** One format, one schema, two-platform interoperability.
- **Negative:** Marginally slower startup than a pre-parsed format (immaterial).

---

## MD-14: Long-form event log is the single meal store

**Status**: accepted
**Sources**: event-log D1–D10

### Context

Persistence needed a forward-compatible shape that the future clinical track can
consume, without lakehouse complexity at MVP.

### Decision

A **long-form event log** is the sole meal store: one event per meal, the primary
scalar (total carbohydrate) in `value`, and the per-class / per-macro breakdown plus
the verbatim record in JSON `metadata`. Units are **metric only** (glucose in
mmol/L). Event type is a Swift constant (`EventType.meal`), not a SQL `CHECK`. No
migration/backfill (no production data exists). `PersistenceStore` exposes
`events(in:type:)` / `corrections(for:)` and an `eventsDidChange` stream.

### Rationale

A fixed timestamp/type/value schema with a JSON metadata sidecar is the smallest
shape that supports future event types and the clinical track without schema churn.

### Consequences

- **Positive:** Forward-compatible; single store; metric-only avoids i18n surface.
- **Negative:** Multi-dimensional reads parse JSON rather than query columns.

---

## MD-15: Photo storage via PhotoKit; bounded artefact retention

**Status**: accepted
**Sources**: research D37, research D15

### Context

The user wants photos to stay on-device and under their control; indefinite
retention served the clinical track, not the user story.

### Decision

The captured RGB nadir frame is saved to the **Photos library** (`MealRecord`
stores the `PHAsset.localIdentifier`); the app container keeps only algorithm-private
artefacts. Default artefact retention is **30 days** (configurable to 90/365/
indefinite for opt-in clinical participation); macro values stay in the database
indefinitely. Deleting a meal never deletes the user's `PHAsset`.

### Rationale

PhotoKit gives the user ownership and a familiar surface; a 30-day artefact window
honours the privacy expectation while keeping small, non-sensitive macros forever.

### Consequences

- **Positive:** User owns the imagery; default aligns with the user story.
- **Negative:** Re-deriving an old meal with a new β_c needs frames that may be gone.

---

## MD-16: Confidence is the geometric mean of sub-confidences

**Status**: accepted
**Sources**: research D17, research D21, research D45

### Context

The combination function was originally ambiguous ("product or another function"),
making the 0.6 threshold untestable; a single zero sub-confidence collapsed the
whole value.

### Decision

Per-meal confidence is the **geometric mean** of three sub-confidences (scale,
segmenter, geometric completeness), each floored at **ε = 0.01** before combining,
so σ_meal ∈ [ε, 1] and never zero. True failure modes are handled by refusal, not by
a zero-confidence estimate.

### Rationale

The geometric mean stays in a readable range, is symmetric, and is monotone with the
product so the threshold survives. The ε floor preserves information from non-zero
factors while still penalising a bad one; 0.01 lets genuinely degraded estimates show
as ~1% rather than hitting an artificial floor.

### Consequences

- **Positive:** Single testable function; honest low-but-nonzero confidence.
- **Negative:** ε is a tuned constant; revising it needs a new decision.

---

## MD-17: BGRA8 pixel conversion at the capture boundary

**Status**: accepted
**Sources**: rawframe D1, D2, D5, D6, D7, D8

### Context

ARKit delivers YCbCr frames; downstream Vision/CGImage consumers expect interleaved
RGB, so the wrong bytes were being read.

### Decision

Convert ARKit YCbCr → **BGRA8** at the capture boundary, **at shutter time only**
(the live `frames` stream stays raw), via **vImage** behind a `PixelBufferAdapter`
seam. Conversion failures are a nested `ConversionError`, and the pipeline catch-all
maps untyped errors to a new `EstimationFailure.internalError(String)` rather than
mislabelling them `noScaleAvailable`.

### Rationale

Converting once at capture keeps the live stream cheap; vImage is hardware-accelerated
and standard; a dedicated error case stops misdiagnosis of unrelated failures.

### Consequences

- **Positive:** Correct bytes downstream; honest error reporting; testable seam.
- **Negative:** No hard per-frame wall-clock target (correctness-gated instead).
- **Negative (latent, rawframe D8):** the adapter accepts both full- and video-range
  YCbCr but decodes both with the full-range matrix, so a video-range source would be
  colour-shifted (correct length/order, so no error fires). Dormant — ARKit emits
  full-range by default — but bites a non-ARKit caller (e.g. the macOS HarnessCLI);
  fix is to select the matrix on the four-CC or honour Req 1.5 and refuse `420v`.

---

# UI / UX

## MD-18: Three-tab shell with persistent meal history

**Status**: accepted
**Sources**: ui D2, ui D15; event-log D7

### Context

v1.0 was a single-screen capture flow with no way to confirm meals were persisting
or to clean up placeholder runs.

### Decision

The app is a three-tab `TabView` shell — **Photo** (capture, default), **Meals**
(persistent history list with thumbnail, carbs, confidence, and a dev-stub
"Placeholder" chip), **Settings** — each in its own `NavigationStack`. Capture state
survives a tab switch during `.estimating`; the engine is released within 200 ms when
leaving Photo otherwise. (v1.0 had deferred history; it was added in v1.1.)

### Rationale

The standard iOS tab pattern is the conventional answer for three top-level surfaces;
it inherits pop-to-root, per-tab state, and the system Liquid Glass tab bar for free,
and gives the developer in-app confirmation that meals persist.

### Consequences

- **Positive:** Standard navigation; in-app verification of persistence.
- **Negative:** v1.0 capture-only framing no longer holds; small new persistence
  surface (`allMeals`, `deleteMeal`, `eventsDidChange`).

---

## MD-19: Tilt-tolerant capture, always-armed shutter, four-tier confidence

**Status**: accepted
**Sources**: ui D1, ui D5, ui D17, ui D18, ui D19, ui D20, ui D21; research D43

### Context

With soft acceptance (MD-8) low-confidence estimates became routine, so the old
three-tier pill and 0.6 retake prompt would fire on most captures, and the
tilt-driven shutter gate no longer had meaning.

### Decision

Capture is a **manual shutter** that is **always armed when capture is otherwise
possible** (tracking normal, distance OK, no estimate in flight; only the oblique
stage keeps a hard angular cap). The result view uses a **four-tier confidence pill**
(High ≥ 0.75 / Moderate ≥ 0.50 / Low ≥ 0.20 / Very Low < 0.20), and the **retake
prompt fires only at Very Low**. The live tilt indicator is a **continuous Δθ +
σ_tilt% readout**, not a binary green/white state. Refusals appear inline as a
swipe-dismissible sheet; leaving the Photo tab clears `.refused`.

### Rationale

Always-arming removes the usability blocker; four tiers convey the gradient that soft
acceptance produces and restore signal value to the retake prompt; a continuous
readout teaches the confidence trade-off at the moment of capture.

### Consequences

- **Positive:** Steady-hands-not-required capture; honest, low-fatigue feedback.
- **Negative:** Several shared UI components and their tests change with the tiers.
- **Negative (contract gap, ui D21):** the very-low surface's per-stage Δθ readout is
  hardcoded to 0° because the persisted `PbConfidenceResult` lacks
  `deltaThetaNadirDeg`/`deltaThetaObliqueDeg`; the continuous live readout is real, but
  the result-view value is inert until the estimation side adds those fields.

---

## MD-20: Clean capture aesthetic driven by design tokens

**Status**: accepted
**Sources**: ui D16, ui D4; bubble D1, bubble D2

### Context

After the tab shell, visual design across tabs was implicit; the v1.0 chrome competed
with the AR preview.

### Decision

Adopt a clean capture aesthetic (OLED-black capture/result backgrounds, flat
touch-first chrome, exaggerated-minimal carb total) with **all visual tokens in
`design-system/MASTER.md`** plus per-screen overrides; views consume tokens verbatim,
no parallel inline values. The app targets the system-default **Liquid Glass** material
on iOS 26.5 (superseding the earlier "iOS 17 surface, no Liquid Glass" stance). Unused
tilt-guide designs (`.gauge`/`.dial`) were removed, leaving the device-confirmed
`.bubble` guide as the sole design.

### Rationale

Tokenising is the standard way to keep every screen feeling like one product and lets
shared elements (placeholder chip, confidence pill) stay identical without copy-paste
coordination.

### Consequences

- **Positive:** Centralised visual language; new screens inherit tokens for free.
- **Negative:** Superseded v1.0 components need their tests rewritten.

---

## MD-21: Console-grade diagnostic logging for the capture trail

**Status**: accepted
**Sources**: shutter D1, D2, D3, D4, D5, D6

### Context

"The shutter doesn't work" was ambiguous between a gated shutter, a hung pipeline, and
a silent refusal, with no on-device signal to distinguish them.

### Decision

Emit a symmetric OSLog trail under one `Logger(subsystem: "ie.medata.app",
category: "Shutter")` covering blocked taps and the full success path
(`fired` → `capture.start/end` → `estimate.start/end`), so a single Console.app
predicate captures every tap's lifecycle. Only `.disabled` taps trigger feedback
(haptic via `.sensoryFeedback`, indicator reveal) — `.capturing` taps are dropped.
Badge visibility moved onto `LiveIndicatorModel`.

### Rationale

Stage-boundary logs make field diagnosis possible without Instruments and distinguish
"gated" / "hung" / "refused" / "succeeded"; the iOS 17+ `.sensoryFeedback` API keeps
`CaptureFlowModel` UIKit-free and testable.

### Consequences

- **Positive:** Field-diagnosable capture trail; idiomatic haptics.
- **Negative:** A handful of unconditional `.info` log sites in the model.

---

# Platform & Hardware

## MD-22: iOS-first, Android-ready architecture

**Status**: accepted
**Sources**: research D2, research D28, research D31

### Context

Both iOS and Android are eventual targets, but building both natively in parallel
doubles cost; building iOS with no portability plan forces a full Kotlin re-derivation.

### Decision

Ship **iOS first**, but architect for Android: algorithms specified as
platform-neutral maths; cross-module **type contracts via `.proto` schemas** (Swift
types wrap protobuf; records persisted as protobuf-JSON); the segmenter exported to
both Core ML and TFLite from one checkpoint (MD-4). The two-view SfS path stays the
portable canonical algorithm (MD-2).

### Rationale

The maths is platform-neutral; only sensor APIs and inference runtimes differ.
Encoding the boundary explicitly makes a future Android port a mechanical translation
of the shell, not the algorithms.

### Consequences

- **Positive:** Single iOS codebase now; algorithms documented once.
- **Negative:** Specs must avoid iOS-only abstractions; some Swift/Kotlin duplication.

---

## MD-23: Hardware floor — iPhone 13 Pro Max / iOS 26.5, iPhone-only

**Status**: accepted
**Sources**: research D7 (superseded), research D40; clean-build-baseline D1, D3 (relocated 2026-07-26 from specs/bugfixes/ to specs/clean-build-baseline/ — warning cleanup, not a defect)

### Context

LiDAR collapses the metric-scale problem and often removes the second view. The floor
started at iPhone 12 Pro+ / iOS 17 and was narrowed for a measurable MVP target.

### Decision

The v1 calibration/performance floor is **iPhone 13 Pro Max, iOS 26.5**, and the app
is **iPhone-only** (`TARGETED_DEVICE_FAMILY = 1`). The non-LiDAR confidence path still
exists at runtime, but targets are measured only on the floor device. Latency is a
single soft target (**end-to-end < 30 s**, both modes), per-stage P95 budgets removed.

### Rationale

A single, current floor device makes targets measurable and removes a class of device
matrix variance; dropping iPad removes validator warnings and unneeded icon assets.

### Consequences

- **Positive:** Measurable targets; smaller validation matrix.
- **Negative:** Smaller addressable audience; Android cannot rely on LiDAR.

---

# Process & Method

## MD-24: Clinical layer descoped; carb estimation is the risk focus

**Status**: accepted
**Sources**: research D4

### Context

GitHub issues describe a clinical layer (atomic event log + AWAP cycle, active-carb
decay, CGM/OAuth2 sync) over the carb core. It is valuable but orthogonal to the
photography → volume → carbs pipeline.

### Decision

Defer the clinical layer to a separate `specs/clinical` track. The research spec
includes only the **data hooks** (immutable meal records, structured corrections) the
clinical track will consume; it does not implement the cycle, decay model, or CGM
sync.

### Rationale

The carb pipeline is where the technical risk concentrates; bundling clinical features
would dilute focus and blow up the test surface. The tracks share data structures
only, not runtime concerns.

### Consequences

- **Positive:** Research stays focused on measurable contracts.
- **Negative:** Two specs to maintain; some early data shapes must anticipate clinical
  needs.

---

## MD-25: Accuracy bar — MAPE < 20%, MAE a reference not a gate

**Status**: amended
**Sources**: research D5 (amended), research D23, research D40

### Context

GoCARB reached ≈ 6 g MAE; a greenfield v1 needs an honest but testable bar.

### Decision

The v1 accuracy bar is **MAPE < 20%** on a labelled internal test set, as a **point
estimate** (the reported confidence interval is transparency, not a moving gate). The
MAE reference was **relaxed from ≤ 10 g to ≤ 25 g** and is now **informational**, not a
CI gate.

### Rationale

This is achievable for a greenfield voxel pipeline and within the clinically useful
range; tightening later is a measurement question, not a redesign. Gating on a point
estimate keeps the acceptance line stable.

### Consequences

- **Positive:** Clear, stable go/no-go bar comparable to the literature.
- **Negative:** A labelled (and gravimetric, for β_c) test set must be assembled.

---

## MD-26: Phased delivery behind a dev-stub segmenter

**Status**: accepted
**Sources**: research D42; pipeline-rdc D8; mv-volume D5

### Context

The real Core ML segmenter does not exist yet, but the device pipeline, UI, and
persistence can be built and verified ahead of it.

### Decision

Deliver in phases — **device pipeline → UI/UX → data veracity** — with Phase 1 running
a `StubInferenceEngine` behind a `DEV_STUB_SEGMENTER` compile flag (a deterministic
centred-ellipse food region). `Pipeline.makeForDevice` swaps the implementation, the
result view shows a placeholder banner, and `segmenterSource` is persisted for audit
so dev-stub provenance follows each meal. The fallback retires automatically when the
real model lands.

### Rationale

Keying everything off the stamped `segmenterSource` means the degraded path cannot
ship to App Store builds and disappears without a later removal step; it unblocks
parallel UI/persistence work.

### Consequences

- **Positive:** Self-retiring; parallel workstreams; App-Store builds never degraded.
- **Negative:** The stub path needs explicit device verification before it is trusted.

---

## MD-27: Evaluation harness gated behind a compile flag

**Status**: accepted
**Sources**: research D34 (superseded), research D41

### Context

The §21 test harness / β_c calibration / mIoU bench were first removed from the v1
tree to cut surface area, then needed back without bloating the shipping app.

### Decision

Restore the harness and gate every harness source file behind `#if HARNESS_ENABLED`,
defined **only** in the `HarnessCLI` target. The iOS app target contains **zero**
harness code at link time. (This supersedes the earlier outright-removal decision.)

### Rationale

A compile-flagged harness keeps evaluation code available for development while
guaranteeing it never reaches the shipped binary.

### Consequences

- **Positive:** Harness available; app binary stays clean.
- **Negative:** A compile flag and a separate target to maintain.

---

## MD-28: Measure latency in Release before treating it as a defect

**Status**: accepted
**Sources**: pipeline-rdc D16; mv-volume D4, D5

### Context

On-device dev-stub Debug builds showed 27–50 s stage latencies and AR-frame
starvation, which looked like a code defect — and a smolspec was nearly built on a
misdiagnosis of where a refusal originated.

### Decision

Treat Debug `-Onone` latency as suspect: **measure in Release before scheduling a
fix**. The Release build showed an ~827 ms full estimate with no starvation, so no
code fix was scheduled. Relatedly, verify a failure's actual stage on-device before
building a fix — the `mv-volume-estimator` smolspec was abandoned (premise invalidated)
when a static read showed the dev-stub masks were carveable and the real failure was
geometric, redirected to a `/fix-bug` investigation.

### Rationale

Acting on Debug-build timings or an inferred failure location wastes effort on
non-defects and builds throwaway crutches that hide the real bug.

### Consequences

- **Positive:** Avoids fixing non-defects; keeps the record honest.
- **Negative:** Requires Release measurement and on-device captures before diagnosis.

---

## MD-29: Volume and the swap-and-record loop outrank segmenter class accuracy

**Status**: accepted
**Sources**: developer direction 2026-09-27; two-view-trust D8, D9; estimation-quality tasks 11–15 (R6–R9 readings); alternative-class-candidates; unknown-food-nameable

### Context

Through September the estimation work concentrated on the segmenter's class accuracy: five
training runs (R3–R9) moved the leak-free anchor mean between 0.40 and 0.43,
and the R7/R9 repeats showed single-class scores swinging by up to 0.45 between identical
runs. Meanwhile the two-view carve reads two to three times the single-view volume, the corpus
holds three weighed plates, and the review screen already lets the user pick the food from a
ranked list when the model is wrong.

### Decision

A wrong class is not a blocker; a wrong volume is. Priority order for estimation work is now:
(1) volume correctness on the two-view and LiDAR paths, (2) the review screen's swap-a-food and
record loop, made fast enough that a wrong class costs the user one or two taps, (3) the
segmenter, re-scoped from "predict the right class" to "produce clean, coherent food masks
with a good ranked shortlist", where mask quality is measured class-agnostically. Training
runs on the current recipe continue only while they answer a measurement question; the serial
queue stops after R10 (which completes the run-to-run noise measurement), and the next
model effort is research first: whether a newer on-device model (no network) gives better masks,
or a metric-depth height prior for the non-LiDAR volume path, inside the budget (≤ 24 MiB FP16,
ANE-resident, ≤ 250 ms per view). Volume may be the more tangible target for a newer model.

### Rationale

Effectiveness. The class error is recoverable by the user at the cost of a tap; the volume
error is not recoverable at all, and it is the number the carb reading is built on. The
recipe experiments have plateaued inside their own noise, so machine time spent on R11–R14
buys attribution, not accuracy. A model whose masks are right regardless of class serves the
new loop directly: the region and its volume stay correct while the user fixes the label.

### Alternatives Considered

- **Keep running the recipe queue to completion (R11–R14)**: answers photometric attribution,
  dice share, schedule length and rare-class sampling. Rejected as the priority use of the
  machine: each is a ≤ 0.03 lever on a metric that no longer gates the product; the entries
  stay in the queue and can be resumed if a specific question becomes load-bearing.
- **Treat class accuracy as the gate and defer the swap UX**: the original PRD position.
  Rejected because the user is a better classifier than the model will be for a long time,
  and the swap already exists; making it fast is cheaper than any training run.
- **Replace the segmenter with a large promptable model now**: rejected until the spike shows
  it fits the on-device budget and the ANE (SegFormer-B0 failed on accuracy, not budget;
  transformer attention has historically fallen off the ANE).

### Consequences

**Positive:**
- Work goes to the number that cannot be fixed by the user.
- The segmenter's acceptance measure becomes one the product needs: mask IoU regardless of
  class, plus shortlist hit rate.
- The review loop gets a measurable target: taps from review to a recorded meal with the
  right food.

**Negative:**
- The 0.48 class-mean bar (segmenter-foundation D5) stops being the gate without a replacement
  bar yet; the spike must propose one.
- R11–R14 remain unanswered; the queue is stopped, not deleted.
- Weighed truth is still the bottleneck for every volume verdict and needs a sitting with a
  kitchen scale before the plane-refit change can be judged on device.

---

---

## MD-30: `development` is a domain; the product is not the only thing specified

**Status**: accepted
**Sources**: developer direction 2026-09-29; developer-command-surface D1, Q1

### Context

`PROCESS.md` section 3 fixed five domains — `platform`, `capture`, `estimation`, `data`, `ui`
— and declared the set closed, so adding one is a logged decision. Every one of the five owns
a layer of the shipped product. Work on the tooling the product is built *with* had no home:
the developer command surface is build and deploy targets, the field loop's Mac-side
scripts, the food-DB and segmenter generators, the spec tooling itself. None of that is app
shell, OS binding, sensor input, estimation maths, persistence or a user surface.

Two symptoms. `specs/platform/developer-command-surface/` was filed under `platform` because
it was the closest of the five, which put build tooling in the same domain as the app shell
and the Android port. And `tools/spec_portfolio/collect.py` carried its own domain set —
`{estimation, ui, data, bugfixes}` — that had never matched `PROCESS.md`, so `capture` and
`platform` specs reported as `other` alongside the four pre-convention top-level folders.

### Decision

Add `development` to the closed domain set: the tooling the project is built with rather than
the product itself — build and deploy targets, CI/CD, generators, harnesses, the spec tooling.
`developer-command-surface` moves to `specs/development/`. `collect.py` and `render.py` both
take the full `PROCESS.md` set plus `bugfixes`, so `other` now means only a spec that predates
the domain convention.

### Rationale

A domain exists to name an owner and an acceptance bar (`PROCESS.md` section 2: the seam along
which the team later splits). Developer tooling has both, and neither is shared with any of the
five: its acceptance bar is "does the loop run and can someone else run it", owned by whoever
maintains the build, and the Android port will reuse the product domains unchanged while needing
its own tooling. Filing it under `platform` conflated two things that will diverge.

`other` was the specific failure. A fallback bucket is useful when it means "not yet filed" —
it is actively misleading when a convention-correct spec lands in it, because then the bucket
is indistinguishable from a bug in the classifier, which is exactly what it was hiding.

### Alternatives Considered

- **Leave it under `platform` and widen that domain's description to include build tooling**:
  no process change, no move. Rejected because `platform` already owns the OS and runtime
  bindings for two operating systems; adding the tooling gives one domain two unrelated
  acceptance bars, which section 3 defines as two specs, not one domain.
- **Name it `tooling` or `infra`**: both narrower than the work. `tooling` reads as scripts and
  excludes process artifacts like the spec tooling and the task ledger; `infra` suggests hosted
  services, of which this project has none.
- **Keep `other` and stop treating it as a defect**: rejected — it is the classifier's fallback,
  so a spec resting there is unfalsifiable evidence of either a mis-filing or a bug.
- **Fix only `collect.py` and leave the domain set at five**: the minimum change, and it would
  have moved this spec from `other` to `platform`. Rejected as fixing the symptom: the reason
  the spec had no good home is that no domain owned developer tooling.

### Consequences

**Positive:**
- Build, CI/CD, generator and spec-tooling work has a domain, so it can be specified rather
  than landing as untracked repo maintenance.
- `capture` and `platform` specs are classified correctly in the portfolio for the first time.
- `other` becomes diagnostic: it now contains only the four pre-convention top-level folders.

**Negative:**
- The domain set is no longer purely product layers, so "which domain owns the primary
  outcome" needs one extra judgement: is this the product, or what builds it.
- Boundary cases exist. `clean-build-baseline` is compiler warnings in app source reached
  through build settings, and could be argued into either `platform` or `development`; it is
  left where it is (a top-level legacy folder, recorded as `platform` in `OVERVIEW.md`) rather
  than moved on this decision's authority.
- Two files still carry their own copy of the domain set. They are commented as needing to
  agree, which is weaker than deriving one from the other.

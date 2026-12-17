# Estimation (EST)

The on-device estimate: from captured frames, depth and a segmentation mask to per-food volume, mass and macronutrients with an honest confidence. On device, the segmenter is the only learned component; everything else is deterministic geometry and lookup. When the user switches it on, a remote vision model may estimate the meal from the photo and these measurements (EST-19). How the segmenter and β are produced is `training-pipeline.md`; the capture screen is UI-3; the review is UI-4 and UI-5.

**Chain:** photo(s) → mask → scale → support plane π_sup → volume V_c (bounded below by π_sup, above by depth or a height cap, scaled by β_c) → mass m_c = V_c · ρ_c → carbohydrate C = Σ m_c · κ_c / 100.

**Symbols:** σ confidence; β_c per-class bulk-correction factor in (0, 1]; ρ_c served-portion bulk density (g/cm³, includes air between pieces); κ_c carbohydrate as monosaccharide equivalents (g/100 g); Δθ deviation of a view from its target angle.

**Standing assumptions** (known error sources, stated rather than hidden): the visual hull is an upper bound on volume; density is constant per class; food rests on a level support; depth cannot resolve food narrower than ≈ 8 mm at 350 mm (≈ 6 mm at 300, ≈ 10 mm at 500) or thinner than ≈ 2–4 mm; single-view undercounts food hidden behind taller food.

- **EST-0.1** Every algorithm here SHALL be specified as maths, with one implementation that the app and the offline harness both call (TRN-7.1).

## 1. Capture paths

- **EST-1.1** Two capture paths SHALL exist: **1-view** (`single_view_lidar`: one nadir photo, target 0°, plus depth; height-field volume) and **2-view** (`two_view_sfs`: nadir then oblique at 25°; silhouette carving). The path is persisted per meal.
- **EST-1.2** A device without a depth sensor SHALL use 2-view with an ID-1 card for scale. A fresh install defaults to 1-view where depth exists, else 2-view.
- **EST-1.3** Photos picked from the library (UI-3.12) SHALL go through the same pipeline, segmented at shutter time with no pre-shutter mask, and recorded with photo source `library`. A single photo has no depth or second view, so it has no on-device volume: it goes to remote estimation without volumes (EST-19.7), and with remote estimation off it refuses as `photoOnly`.
- **EST-1.4** Two picked photos SHALL be a 2-view capture without depth, with the card standing in for AR tracking. The card is detected in each photo (EST-2.7). Each photo's pose comes from its card by PnP (EST-8.2), using intrinsics from the photo's focal-length metadata. Gravity is the card's normal, since the food rests on a level support. The photo closer to overhead is the nadir, and the oblique's tilt is measured from its card pose. A photo without the card or focal-length metadata refuses for missing scale. The path needs the depthless support plane (EST-9.9), so until EST-O3 lands it refuses and goes to remote estimation (EST-19.7).

## 2. Capture inputs

- **EST-2.1** One AR session SHALL exist, owned by the capture engine, running only while the capture surface is presented; binding a session SHALL start its world-tracking configuration (tests assert the post-condition). It SHALL be released within 200 ms of the surface closing or backgrounding, and re-acquired after an interruption without restarting the app.
- **EST-2.2** The camera SHALL run at the highest resolution that keeps a ≥ 30 fps preview, recording resolution, intrinsics K and any distortion coefficients with each captured frame in a calibration record independent of the capture framework, which the harness reads.
- **EST-2.3** The captured frame SHALL be converted to contiguous BGRA8 at shutter time only, hardware-accelerated with at most one intermediate buffer, matching a hand-computed reference within ±2 per byte. An unrecognised pixel format SHALL fail naming its four-character code; video-range input SHALL be decoded with the video-range matrix or refused.
- **EST-2.4** **Pre-shutter mask.** WHILE the capture flow is ready, initialising, tracking-lost or armed, the segmenter SHALL run on live frames at ≥ 2 Hz at native resolution, publishing the latest completed food-region mask, and SHALL halt while capturing, estimating or showing a result. The producer SHALL hold one frame subscription for its lifetime and pause by dropping frames, never by cancelling an inference whose result it must publish.
- **EST-2.5** A pre-shutter mask older than 750 ms at the shutter instant SHALL count as unavailable. The mask SHALL be frozen at the nadir capture (after draining in-flight work) and travel with the nadir frame through the 2-view sequence, with its age. Pre-shutter and shutter-time inference use separate engine instances and SHALL NOT starve the live preview.
- **EST-2.6** The working distance SHALL be measured camera-to-food over the mask's region, not frame centre. Food-region depth coverage SHALL be computed over the mask in depth-buffer space and recorded (0 without a mask).
- **EST-2.7** An ID-1 rectangle detector SHALL run on every nadir frame reaching the pipeline, returning up to eight ranked quadrilaterals (corners TL→TR→BR→BL, frame pixels), pre-warmed on entering ready and completing within 250 ms warm. The oblique frame locates the card by projecting the nadir card through the inter-view transform.
- **EST-2.8** 2-view frames SHALL share one world frame: every attempt records both camera transforms, timestamps, tracking state and session run count; frames carry a session generation, and frames from different generations SHALL NOT be paired. Tracking lost between views discards the oblique; lost during the nadir restarts the sequence.
- **EST-2.9** Gravity SHALL be world-up expressed in the camera frame, derived per frame from the pose, pinned by tests at non-identity poses.
- **EST-2.10** The pipeline SHALL support cooperative cancellation: a cancelled estimate persists no meal.

## 3. Segmenter runtime

- **EST-3.1** The segmenter SHALL be one on-device semantic-segmentation network giving, per pixel, a class and a probability vector over the palette channels in one pass. Architecture of record: DeepLabV3 + MobileNetV3-Large, letterboxed input whose size is a recorded build parameter.
- **EST-3.2** The bundled model SHALL be ≤ 24 MiB at FP16 (checked at export and load) and complete one view in ≤ 250 ms on the reference device, on the Neural Engine.
- **EST-3.3** Preprocessing (colour space, ImageNet normalisation, letterbox, channel order) SHALL be specified once and identical in training, export validation and both runtimes.
- **EST-3.4** The model SHALL be bundled (no download). A release build without it SHALL fail to construct the real pipeline (`segmenterModelMissing`), never fall back silently.
- **EST-3.5** Every estimate SHALL stamp `segmenterSource = <runtime>_<modelVersion>` (`modelVersion` = first 12 hex digits of the checkpoint SHA-256 from the model metadata; e.g. `coreml_ace00f0017db`), or `dev_stub`.
- **EST-3.6** Output tensors SHALL be read through their declared shape and strides; a mismatch fails with `modelInferenceFailed`. Tests present non-contiguous buffers.
- **EST-3.7** Debug builds SHALL use a deterministic stub behind the same contract (centred ellipse covering 30 ± 2 % of the frame, ≥ 0.99 probability, < 50 ms), selected at compile time.
- **EST-3.8** Release builds SHALL record sub-stage timings (preprocess, predict, upsample/argmax) in every outcome record.

## 4. Palette

- **EST-4.1** Pre-release there SHALL be exactly one palette, stamped `"v0"`, with one source of truth for its content (the ordered class list). A change redefines it in place and regenerates every palette-locked artefact (food database, mappings, test assertions, tool constants) in the same change.
- **EST-4.2** Content: 25 solid classes (indices 0–24, `cereal` at 24), 8 coarse liquids (`water`, `coffee`, `tea`, `milk`, `fruit_juice`, `soup`, `beer`, `wine`; 25–32), sentinels `background`, `unknown_food`, `unsupported_liquid` (33–35) — 36 channels. Composite dishes are one class each. Every food class has a density and composition (EST-13).
- **EST-4.3** Every consumer SHALL resolve classes from the palette and the record's palette version; the database bake lock SHALL compare content, not only the label.
- **EST-4.4** After the first release, a palette that splits, merges or renames classes SHALL preserve existing meals' class assignments; re-derivation needs an explicit class mapping and tells the user.

## 5. Mask post-processing

- **EST-5.1** Post-processing SHALL undo the letterbox, resize to camera resolution and take the argmax; parallelised passes SHALL give identical results, and reductions feeding σ_seg stay serial.
- **EST-5.2** A deterministic connected-component cleanup SHALL reassign speckle below a named minimum region to its dominant neighbour (on by default; a pass-through setting reproduces the raw map).
- **EST-5.3** **Slivers:** a food-like class (named, liquid or unknown) under 5 % of the frame's food-like area is a sliver; each component is relabelled to the class dominating its border. The only food-like class is never a sliver.
- **EST-5.4** **Single object:** WHEN a view's food-like pixels form one object (largest component ≥ 90 % after small dilation), the whole object SHALL take one class — the named class with most pixels, else `unknown_food`. On 2-view, the nadir's named class beats the oblique's, named beats `unknown_food`, and a user-named class beats both. Sentinels are never treated as named classes.
- **EST-5.5** The regularised map is **the persisted mask**: volume, review outlines, candidate evidence and the stored artefact SHALL use exactly that map.
- **EST-5.6** An accepted card's quadrilateral SHALL be cleared to background in the nadir map (and its projection in the oblique) before volume, with the pixel count recorded.

## 6. Unknown food

- **EST-6.1** A capture SHALL NOT be refused because its food is `unknown_food`; `noFoodPixels` is only for frames with no food-like pixels.
- **EST-6.2** Unknown pixels SHALL count as food for the support-plane fit and be integrated as their own class on both paths, giving one `Unknown food` row per meal with its volume, 0 g carbohydrate and `uncalibrated_unity`, nameable in review and history (UI-5.6).

## 7. Candidate evidence

- **EST-7.1** For each detected food (at most five), the system SHALL retain up to five alternative classes ranked by **mean probability of each eligible channel over the food's sampled pixels** — eligible: food channels of the same phase (solid or liquid), excluding the food's own class, background and sentinels — including classes that won no pixel. Sampling is a fixed stride-4 grid anchored at (0, 0), with a 64-sample floor.
- **EST-7.2** Evidence SHALL come from one pure function used on device and in replay, change no figure, add ≤ 50 ms median, need no extra inference, and be skipped (never failing the estimate) when out of budget.
- **EST-7.3** Evidence SHALL be persisted as class names with per-mille magnitudes (≤ 1 KB) plus a produced marker, so absent and empty differ. Its consumer is the review shortlist (UI-5.3).

## 8. Scale

- **EST-8.1** Metric scale SHALL come from depth and/or an ID-1 card (85.60 × 53.98 mm); the card is optional when depth exists.
- **EST-8.2** Card scale SHALL come from its 6-DOF pose by Perspective-n-Point on the four corners and intrinsics, never an edge ratio, lifted from the card plane to the food plane by the food's mean height.
- **EST-8.3** A candidate SHALL be accepted as the card only if it reprojects as an ID-1 card within 20 px and, with depth, its scale is within 15 % of depth scale (closest wins; without depth, lowest residual wins).
- **EST-8.4** Output `s_meal` and σ_s: both signals → depth scale, σ_s = 0.85 + 0.15·a with a = 1 − min(1, |s_depth − s_card| / s_card); depth only → σ_s = 0.85, flag `noCardConfidence`; card only → σ_s = 0.85, flag `noLidarConfidence`; neither → refuse. A card disagreeing with depth by > 15 % is dropped and does not raise σ_s.
- **EST-8.5** `scaleSource` (`lidar`, `card`, `card+lidar`) SHALL say `card` only when a card set scale; its residual and distance are persisted.
- **EST-8.6** WHEN card pose fails as `cardTooOblique` or `degenerateCardPose` and depth exists, the estimate SHALL continue on depth scale; without depth it refuses with that failure.

## 9. Support plane

π_sup is **the surface the food rests on** — plate top, board or tray, or the table only where food sits directly on it. Fitting the surrounding table instead adds the support's height to every food pixel (measured 26.1 mm; a 2–3.6× over-read, worst on flat food).

- **EST-9.1** WHERE depth exists, π_sup SHALL be fitted by sequential RANSAC over samples on the native depth grid, drawn from a millimetre-denominated annulus around the mask containing no food pixel, scoring each plane by its largest 8-connected inlier component.
- **EST-9.2** A candidate SHALL be admitted only where a contact ring just outside the food supports it: inner band median signed height ≈ 0; support in aggregate **and** across angular sectors; an outward rise between bands beyond a step marks a vessel edge. Reject a plane below the edge-band plane, above the food's upper envelope, or with too small a support region. All bars in millimetres.
- **EST-9.3** Each admissibility constant SHALL be set from measurement against the capture corpus and committed regression slices, with its derivation recorded; unmeasured constants are marked owed (EST-O2).
- **EST-9.4** WHEN no candidate is admitted, the fit SHALL fall back to the edge-band fit (RANSAC over non-food samples in four bands around the food's bounding box) and penalise σ_plane; the restricted fit SHALL NOT add refusals.
- **EST-9.5** Each attempt SHALL persist the reference used (`foodSupport` / `edgeBand`), ring and band medians, supporting-sector count, food coverage and plane-to-food range. A ring median near zero is not by itself proof of a correct fit; a high fallback rate over the corpus is a defect.
- **EST-9.6** Refinement SHALL use the 3 × 3 scatter-matrix SVD (O(n), memory-bounded at any resolution) with stability ratio ≥ 1e-6; no candidate-count ceiling.
- **EST-9.7** Depth samples SHALL pass confidence 0.40 on the normalised scale (medium or high, so matte tables work); thresholds on discrete sensor levels are stated in levels. Candidate planes lie within 15° of gravity. Gravity-locking the hypothesis normal stays off (a developer switch for measurement only).
- **EST-9.8** The restricted fit is accurate only while its inner band lies outside the depth map's smoothing footprint (≈ 360 mm range on the reference device); a `foodSupport` fit beyond that range SHALL be marked suspect in diagnostics (EST-O4).
- **EST-9.9** Without depth, π_sup SHALL be recovered by initialising scale at the card plane, back-projecting the food's lower silhouette edges across both views and iterating the lift until it moves < 1 mm or 5 iterations, recording convergence. Until that input exists the path SHALL refuse rather than invent a plane (EST-O3).
- **EST-9.10** π_sup bounds volume from below: nothing below it contributes.

## 10. Region growth (single-view)

- **EST-10.1** The food region SHALL grow on the depth grid from food-like seeds through 4-neighbour steps with |Δz| ≤ 3 mm, depth confidence ≥ 0.66 and height ≥ 5 mm above the support (π_sup, raised by the ring median on an `edgeBand` fit); discard growth over 35 % of the frame; refit π_sup with the grown mask, adopting the refit only when it is `foodSupport` and still adds pixels; prune added cells below the floor or below the seeds' median height − 10 mm. Volume and review outline use the grown region; the capture bundle keeps the ungrown map.
- **EST-10.2** Growth SHALL be skipped when the segmenter's own footprint on the first plane exceeds 200 cm² (footprint per pixel α² cos³θ / (f_x f_y |n̂·r̂|)); footprint, gate and decision are recorded.
- **EST-10.3** A per-view user tap to seed the region SHALL NOT be built (one seed did not cut the measured leak).

## 11. Single-view volume

- **EST-11.1** V_c = β_c · Σ over the class's nadir pixels of (z_top − z_sup) · a(p), with a(p) = z² / (f_x f_y cos³θ_p), cos θ_p = f / √(f² + (u − c_x)² + (v − c_y)²), f = (f_x + f_y)/2.
- **EST-11.2** Each pixel belongs to one class by argmax; `background` and `unsupported_liquid` contribute nothing; depth below the confidence threshold is excluded.
- **EST-11.3** WHEN a class boundary shares a depth discontinuity > 10 mm with another class within 5 px, σ_occl SHALL drop to 0.80 and the user is prompted toward 2-view.
- **EST-11.4** Food overhanging the support region is measured against the same plane (accepted under-measure).

## 12. Two-view carving

- **EST-12.1** The inter-view transform SHALL be in millimetres in the camera frame of the pixel model (u right, v down, −Z forward), from one tested conversion function. It SHALL be verified with card corners projected nadir → oblique within 10 px (5.8 px was measured), and any change to it SHALL re-run that verification.
- **EST-12.2** The voxel grid SHALL be gravity-aligned at the nadir food centroid, spanning the union of silhouettes on π_sup + 30 mm (≤ 360 × 360 mm), 3 mm voxels, vertically to min(measured height + 5 mm, class height cap), or the cap where no height is measured.
- **EST-12.3** A voxel is kept only if it projects to food in both views; classes match by label. Ownership is argmax_c q1_c · q2_c; voxels below τ_v = 0.04 are discarded and their share recorded as `ambiguousVoxelFraction`. No voxel counts twice.
- **EST-12.4** A class in one view only SHALL NOT be extruded from the oblique alone; extrusion from the nadir alone is flagged degraded; `unknown_food` never uses the oblique-only fallback.
- **EST-12.5** The 2-view branch SHALL refit π_sup from the grown region through the same refit function as single-view and the harness; 2-view growth is never gated by EST-10.2.
- **EST-12.6** The height cap SHALL come from bundled per-class priors (class P90 max height + 5 mm; global P90 71.8 mm + 5 mm for classes with < 4 reference meshes, `unknown_food` included), taking the loosest cap among classes present.
- **EST-12.7** No 2-view correction factor SHALL be introduced (residual 1.10–1.37× over the same-frame height field is within the evidence's spread).
- **EST-12.8** An estimate made without some of its data SHALL be recorded and flagged **degraded** on the record, in review and in its dose's working, naming what was missing: `depth` for a 2-view estimate without depth, which has no measured height bound until EST-O5; `measurements` for a remote estimate made without volumes (EST-19.7). Its carbohydrate and dose are shown like any other (PRD-7.6, DATA-12.11).

## 13. Food database and macronutrients

- **EST-13.1** The food database SHALL be one SQLite file per source, bundled: CoFID (UK, OGL v3) and AFCD (Australia, CC BY 4.0), CoFID winning where both have a value. No user overlay. It is generated by one tool (TRN-6.6); each meal records the edition used.
- **EST-13.2** Per food class the database SHALL hold ρ, energy (kJ/100 g), κ, protein, fat and fibre (AOAC) per 100 g, β with calibration status and provenance, and per-row sources.
- **EST-13.3** Density SHALL be **served-portion bulk density**, labelled `FAO_DENS`, `EST_BULK` (granular or pieced foods) or `EST_SOLID` (contiguous solids). Composition is as served (e.g. `cereal` = CoFID 11-1108 porridge with whole milk); "by difference" carbohydrate SHOULD be converted to monosaccharide equivalents.
- **EST-13.4** m_c = V_c · ρ_c (V_c already β-corrected); C_c = m_c · κ_c / 100; protein, fat, fibre and energy alike; totals are sums. One shared function computes this, with a re-derive entry point from stored pre-β volume for relabels (UI-5.3). Values are persisted at full precision; carbohydrate displays to the nearest gram.
- **EST-13.5** Protein and fat SHALL be computed and persisted for every estimate (DATA-15.2) but are not displayed as figures yet.
- **EST-13.6** Serving units SHALL be UK/Irish household measures in `solid_servings` / `liquid_servings` (unit names, grams per unit, step, cited source; unverified weights marked). A non-liquid class either has a row or is deliberately absent (grams fallback); a row for a class outside the palette fails the generator.
- **EST-13.7** A β SHALL be applied only where its artefact's density and support-plane reference match the device's (TRN-6.4); otherwise the class is unity. A class's status drives the calibration banner: full when any class in a result is uncalibrated; softened ("population-calibrated — not yet verified on this device") when all are calibrated but not device-verified; suppressed only when all are device-verified; suppressed on stub meals.

## 14. Liquids

- **EST-14.1** The eight coarse liquid classes SHALL have composition and density with per-row source; finer kinds (e.g. lager vs stout) are best-effort sub-class rows falling back to the coarse class.
- **EST-14.2** A liquid SHALL resolve by one precedence: recognised standard vessel → canonical volume (pint 568 mL, can 330/440 mL) × carbohydrate density; else usable surface depth → volume from surface to π_sup; else excluded and flagged — never an unbacked number.
- **EST-14.3** Both liquid paths over-read and SHALL raise the liquid over-estimate flag. Liquids carry no β. Pourable accompaniments on solid food (sauce, gravy) belong to the solid's composite class.

## 15. Confidence

- **EST-15.1** σ_meal SHALL be the geometric mean of max(ε, σ_s), max(ε, σ_seg), max(ε, σ_geom), ε = 0.01. σ_seg is the mean winning probability over food pixels (excluding sentinels).
- **EST-15.2** σ_geom = σ_view · σ_plane · σ_occl · σ_tilt: σ_view 1.00 clean 2-view, 0.90 single-view with ≥ 80 % depth coverage, 0.75 2-view with a class in one view, 0.60 single-view at 50–80 %, 0.30 at 30–50 %; σ_plane = exp(−r / 5 mm) × 0.9 if card iteration did not converge × the fallback penalty on `edgeBand`; σ_occl per EST-11.3 (1.00 on 2-view); σ_tilt = max(ε, cos Δθ) of the worse view.
- **EST-15.3** On the card-only path σ_plane SHALL use a bounded residual before that path is enabled.
- **EST-15.4** All sub-confidences and per-stage Δθ SHALL be persisted. Confidence is per meal only. Tiers: High ≥ 0.75, Moderate ≥ 0.50, Low ≥ 0.20, Very Low < 0.20; presentation is UI-14.

## 16. Refusals

- **EST-16.1** The pipeline SHALL refuse only where the maths is undefined or input absent, each as a typed failure: `noFoodPixels` (no food-like pixels or no usable pre-shutter mask); `noScaleAvailable`; `lidarFitDegenerate` (degenerate plane, singular covariance, no depth in the food region); `lidarFitResidualTooHigh` (> 20 mm); `lidarCoverageTooLow` (< 30 %); `obliqueTiltOutOfRange` (beyond ±30° of 25°, a backstop behind the ±15° arming gate); tracking lost between views; card failures without depth; `noFoodVolumeRecovered`; `photoOnly` (one library photo with remote estimation off, EST-1.3); a corrupt store; and `internalError` for anything untyped.
- **EST-16.2** Degraded-but-defined cases (tilt, coverage 30–100 %, residual 8–20 mm, occlusion, card disagreement) SHALL lower confidence, not refuse.
- **EST-16.3** Every non-typed error SHALL surface as `internalError` carrying the underlying type name and description, never as a typed failure it is not.

## 17. Outcome records

- **EST-17.1** Every estimation attempt, success or refusal, SHALL persist an outcome record on-device in all builds, written behind the estimate with failures logged and swallowed, with no network.
- **EST-17.2** It SHALL contain: timestamp, meal id, outcome, typed failure or error description, capture path, photo source, build stamp, segmenter source, stage and sub-stage timings, coverage and mask age, scale source and card fallback, support-plane record, growth and reconciliation records, per-class pre- and post-β volumes with β, discarded voxel/ray counts, pre-shutter error counts, oblique tilt, height-cap status, remote estimation outcome, latency and cost (EST-19.9), and on success the per-class decomposition. No imagery.
- **EST-17.3** Storage SHALL be bounded with oldest-first eviction in the insert transaction, except outcomes referenced by a field note, benchmark meal or correction record, which are protected.
- **EST-17.4** Outcomes SHALL be browsable and exportable on-device in release builds.

## 18. Budgets

- **EST-18.1** Preview ≥ 30 fps on the reference device whether or not an estimate runs; shutter tap to busy state < 100 ms.
- **EST-18.2** Shutter to review < 30 s on the reference device (soft target), judged only on release builds with the real model.
- **EST-18.3** Peak memory added by one estimation ≤ 300 MB in product builds. Field-build bundle recording is exempt but SHALL NOT terminate the app; if it would, the bundle is slimmed or skipped (TRN-9.4).

## 19. Remote estimation (optional)

The baseline answers every question on device. With remote estimation switched on, one request per capture sends a vision model the photo the baseline measured, with its numbered outlines and measured volumes, and asks for the model's own per-food estimate. The measurements let a fast, inexpensive model answer well; the model supplies what the device can only approximate — what each food is and how much carbohydrate it holds. Its answer applies automatically, tagged with the model's name, and the user corrects anything clearly wrong.

- **EST-19.1** WHERE remote estimation is on (UI-12.5), WHEN an on-device estimate succeeds, the system SHALL send one request to the selected provider entry (INT-10.1).
- **EST-19.2** The request SHALL carry: the nadir frame the segmenter processed, scaled and encoded to fixed settings, with the persisted mask's outlines drawn and numbered as on the review; each numbered food's pre-β volume in cm³; the capture path and the image scale at the support plane; and the palette's food names. It SHALL NOT state the on-device class, mass or carbohydrate, so the model's reading is independent. Nothing else from the capture is sent (PLT-2.4).
- **EST-19.3** The answer SHALL follow the template's schema: for each numbered food, a name, the closest palette food or `none`, grams and carbohydrate grams; for each food the outlines missed, the same fields plus an outline polygon in image coordinates.
- **EST-19.4** WHEN a valid answer arrives within the timeout, the system SHALL apply it as one correction authored by the model (DATA-3.1): each food takes the model's name, grams and carbohydrate, and each food the model added becomes an added row with its outline. Amount changes on a model-set food scale its grams and carbohydrate in proportion. Reverting a food restores its on-device values (UI-5.4).
- **EST-19.5** A remote answer SHALL NOT change the persisted mask, scale, support plane, measured volume, confidence σ or the degraded flag (EST-12.8). The on-device values stay on the record (PRD-7.1).
- **EST-19.6** The review SHALL wait for the answer for at most the provider entry's timeout after the on-device estimate completes. On timeout, failure, rate limit or an answer that fails the schema it SHALL show the baseline with no error. An answer arriving later is recorded and not applied.
- **EST-19.7** WHEN the on-device estimate refuses for missing geometry (scale, support plane, depth coverage or volume, the depthless path of EST-9.9 included) and the frame has food pixels, the system SHALL send the request without volumes. A valid answer SHALL become the meal's estimate, flagged degraded (EST-12.8); otherwise the refusal stands (UI-3.9).
- **EST-19.8** Answers MAY differ between calls; that is accepted. A capture is sent at most once, and reading a recorded answer never makes a new call.
- **EST-19.9** Each capture's remote estimation record SHALL hold provider, exact model id, model tag, template version, request hash, request time, latency, token usage and cost where the provider reports them, outcome (`answered`, `timeout`, `late`, `invalid`, `rate_limited`, `refused`, `network_error`) and the answer. It is stored on the meal record (DATA-2.3) and the outcome record (EST-17.2), never with imagery.
- **EST-19.10** Remote-estimation code SHALL live outside the estimation modules (PLT-7.1); the offline path builds and tests without it.

## 20. Changing geometry

- **EST-20.1** A geometry or calibration change motivated by field notes SHALL first be verified with the same weighed portion on a flat board and on the plate, an empty-plate control at matching distances, and both capture paths, with bundles retained.
- **EST-20.2** A failure SHALL be located on the device (stage counters, persisted outcome, matched build stamp) before a fix is built; never a third blind fix. Placeholder inputs must satisfy the consumer's semantic contract (an all-ones mask is not a mask).

## Decisions

| Date | Decision |
|---|---|
| 2026-12-04 user | Capture keeps Medata's measuring camera and also takes past photos from the library. One photo goes to the remote model; two photos with a card are a 2-view capture without depth. An estimate made without full data is labelled with what was missing; it is not scored or measured first. |
| 2026-12-03 user | With remote estimation on, a vision model estimates the meal from the photo and the baseline's outlines and volumes. Its names, grams and carbohydrate apply automatically as a correction it authored, tagged, and the user corrects or reverts what is clearly wrong. Answers that vary between calls are accepted. |
| 2026-12-03 user | iPhones without LiDAR stay supported. Their support plane and height bound build on published two-view + reference-card reconstruction (GoCarb) before anything new is invented. |
| 2026-12-03 | The request hides the on-device class, mass and carbohydrate so the model's reading is independent. A remote answer never changes measured geometry or σ. The model may add foods the outlines missed, with an outline; it does not redraw the device's outlines. With remote estimation on, a refusal for missing geometry becomes a degraded remote estimate rather than a dead end. Remote estimation runs after the on-device estimate; the review waits at most the provider's timeout, and late answers are recorded only. |

## Open

| ID | Item | Closes when |
|---|---|---|
| EST-O2 | Support-plane constants owed: ring support minimum and sector count (placeholders refused `foodSupport` on 3 of 5 weighed plates), fallback-rate defect threshold, confidence level, stability ratio (re-pose or drop) | A capture sitting spanning plate sizes and a matte table; each constant derived |
| EST-O3 | Card-only support plane for iPhones without LiDAR; refuses until built, so those phones need remote estimation for photo estimates (EST-19.7). Start from published two-view + card reconstruction: GoCarb (Dehais et al., IEEE Trans. Multimedia 19(5), 2017; arXiv 1701.03330), < 10 % volume error on 77 dishes | Built and replayed on depthless bundles |
| EST-O4 | Range envelope and guidance band (a slice at 409 mm read 3× under with a clean fit) | Band set from corpus evidence |
| EST-O5 | Height bound for depthless 2-view. Start from GoCarb's dense two-view reconstruction with the card (as EST-O3), then published depth models (TRN-3.6). Until it exists, depthless estimates are labelled degraded | Research report; decision recorded |
| EST-O6 | Footprint-scaled height cap for flat foods (bread, broccoli, carrot, tomato, pork) | Measured on weighed 2-view captures |
| EST-O11 | Whether `plate` becomes a palette class | Decided from leak evidence |
| EST-O12 | Boundary bleed in candidate evidence (rank-1 touches the food 69.7 % vs 9.1 % chance) | Acceptance analysis on real relabels |
| EST-O13 | End-to-end liquid carbohydrate unvalidated | Known-volume liquid captures scored |
| EST-O16 | Tap-to-refine with a promptable mask model (~20 MB second model), published models first (TRN-3.6) | Value measured on corpus first |
| EST-O17 | Device checks: small food grows and a full plate is gated (EST-10.2); 2-view with depth pairs equal pose generations and carves within ~1.5× single-view; food outside the palette arms the shutter and gives an outlined `Unknown food` row; candidate evidence ≤ 50 ms median; Neural Engine residency of the model of record | Seen on the reference device |

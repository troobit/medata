# Volume Smoke Test

## Overview

Medata measures a food's volume from phone depth and photos, and the estimation spec offers two ways of doing it: one top-down photo (1-view) or a top-down and an oblique photo (2-view). A third way, a short video sweep around the plate, has been proposed. This smoke test measures all three against ground truth on the Mac, so that whether 2-view ([estimation 4.5](../estimation/requirements.md#4.5), [4.6](../estimation/requirements.md#4.6)) is kept, or a sweep added, is decided on evidence. 1-view ([estimation 4.4](../estimation/requirements.md#4.4)) is the app's default whatever the verdict, and nothing in the app waits for this experiment except the build of 2-view. It is a one-off experiment: its code is not part of the app and ships nothing.

## Requirements

Three methods are compared. Each takes the same inputs for a scene: colour frames, a depth map per frame, a food outline per frame, and each frame's camera position and lens parameters.

- **Single shot** (the 1-view measurement, [estimation 4.4](../estimation/requirements.md#4.4))**:** the volume between the food's upper surface, as depth gives it in one top-down frame, and the resting surface.
- **Two view** (the 2-view measurement, [estimation 4.5](../estimation/requirements.md#4.5))**:** the space above the resting surface that lies inside the food's outline in both a top-down frame and a frame tilted 25° from it, capped at the height depth measures.
- **Sweep:** the depth of every frame in an arc of at least 90° around the food, fused into one surface, with the volume taken between that surface and the resting surface.

The resting surface is the plane the food sits on (plate, board or tray), fitted from the depth around the food, by one shared routine for all three methods.

- The smoke test MUST measure volume by all three methods on the same scenes, with the same outlines and the same resting surface.
- **Stage A (rendered)** MUST run on scanned food meshes from MetaFood3D, at least 100 objects spread over at least 20 categories. Frames, exact outlines, depth and camera positions are rendered from each mesh standing on a flat plane; truth is the mesh's own volume.
- Stage A MUST run twice: once with depth as rendered, and once with depth reduced to 256 × 192 pixels with Gaussian noise of 5 mm standard deviation, to stand in for the phone's depth sensor.
- **Stage B (phone)** MUST run on at least 10 plates captured on the iPhone 16 Pro at home, each food weighed on a kitchen scale before capture. Each plate is recorded once as a colour-and-depth sweep with camera positions; the single-shot and two-view frames are taken from that same recording.
- Stage B truth MUST be the weighed grams, compared with each method's volume multiplied by one density per food, the same density for every method.
- The report MUST give, for each method in each stage: the number of scenes, the mean absolute percentage error, the mean signed percentage error, the same two figures per food category, and the median time to compute one scene.
- The report MUST list every scene a method could not measure, with the reason, and MUST NOT count it as zero error.
- The report MUST state a verdict by this rule: two view or sweep is `worth adopting` only if its mean absolute percentage error on Stage B is at least 5 percentage points below single shot's; otherwise the verdict is `single shot is enough`. With fewer than 10 Stage B plates measured by all three methods the verdict is `not measured`.
- Running the smoke test again on the same inputs MUST give the same figures.
- The report MUST give, for Stage B, how far the fitted resting surface is from the plate, because earlier weighed captures showed that fit to be the largest source of volume error.
- The report MUST also give Stage B carbohydrate error in grams and the share of plates within ± 10 g, so the figures line up with the published SNAQ and GoCarb results.
- The report MUST list beside its own figures the five weighed captures already measured on the `research` branch, marked as earlier results and left out of the verdict.

## Implementation Approach

- **Code:** a new folder `Tools/volume_smoke/`, under the Mac-side tooling folder the [platform design](../platform/design.md) names, holding one Python command-line program and its tests. Nothing under `specs/` or the app is changed. The `refresh` branch holds no code; what already exists on the `research` branch is reused, as listed below, and found through [docs/agent-notes/research-branch-evidence.md](../../docs/agent-notes/research-branch-evidence.md).
- **Reused from `research`:** `tools/metafood3d/render.py` (depth rendered from a mesh by ray-casting), `tools/metafood3d/derive_metadata.py` and the unit-sanity gate in `tools/metafood3d/ingest.py` are copied across with their tests and extended to render from several camera positions. The three volume methods are written new and small: the estimators on `research` carry behaviour the specs do not have (reference card, grown food regions, height caps), and `docs/agent-notes/two-view-geometry-audit.md` on `research` records the defects a two-photo method must avoid.
- **Stage A data:** `data/_MetaFood3D_new_3D_Mesh.tar.gz` (meshes) and `data/metafood3d/metadata.csv` (object, category, weight). The RGB-D videos in `data/_MetaFood3D_new_RGBD_videos.tar.gz` are not used: they carry no camera positions and their depth is stored as JPEG images.
- **Stage B capture:** an existing iPhone app that records colour, depth, camera positions and lens parameters to files a Mac can read. No Medata app code is written for capture.
- **Stage B outlines:** an existing promptable segmentation model run on the Mac, one prompt per food, with the same outlines given to all three methods. Outline quality is not what is being tested.
- **Stage B densities:** taken from CoFID or AFCD for each food captured and recorded in the report.
- **Output:** `docs/research/volume-smoke-test.md` with the figures, the verdict and the list of unmeasured scenes, plus the per-scene figures as a CSV file beside it.
- **Dependencies:** Python 3 with a mesh library and a rendering library chosen at build time; MetaFood3D is licensed CC BY-NC 4.0, which permits this use because nothing derived from it ships.
- **Out of scope:** any change to the app or to the estimation requirements (those follow from the verdict as a separate edit); segmentation accuracy; calibration factors; carbohydrate figures; running on the phone; speeding any method up.

## Risks and Assumptions

- Risk: rendered depth is cleaner than the phone's, so Stage A flatters every method. | Mitigation: the degraded run, and the verdict rests on Stage B only.
- Risk: weight-based truth mixes density error into Stage B. | Mitigation: one density per food for all three methods, so the comparison between methods stays fair; absolute figures are reported as mass error, not volume error.
- Risk: the five earlier weighed captures were all bread, so they say nothing about other foods. | Mitigation: the ten plates MUST cover at least five different foods, at least two of them piled or granular (rice, pasta, chips).
- Risk: ten plates give a wide error bar. | Mitigation: the report states the count beside every figure; the 5-point margin keeps a small difference from deciding the outcome.
- Assumption: MetaFood3D meshes are in millimetres, as the earlier ingestion found; the reused unit-sanity gate stops the run if a mesh is not.
- Prerequisite: a recorder app whose export holds metric depth, camera positions and lens parameters per frame. The Stage B tasks start by confirming this on one recording.
- Prerequisite: the developer weighs and records the ten plates. This is the only step that needs a person; Stage A and all code proceed without it.

## Escalation Note

This change was scoped as a smolspec. If implementation reveals ambiguity only the user can resolve, an irreversible boundary (public API, persisted schema, auth path), or a contested architectural choice, stop and escalate to the full spec workflow rather than deciding it inline.

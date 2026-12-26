# Evidence on the `archive/research` tag

The `archive/research` tag holds an earlier app, its Mac tooling and its notes. This file lists what was measured there and where to read it, so that it is not measured or researched again. It copies no content: read a source with `git show archive/research:<path>`.

The earlier code is evidence, not a base to build on: it carries behaviour the specs do not have (grown food regions, per-class height caps, a card used beside depth), and its volume came from depth or an outline carve, not from a learned reconstruction.

## Volume measurement

| Finding | Source |
| --- | --- |
| Five weighed bread captures (2026-09-29 to 10-03). 1-view mass error −13 %, +105 %, +0.8 %, +18.4 %; the one 2-view capture +12.1 %. The +105 % was the resting-surface fit and food-region growth, not the volume method. Labelling error was larger than volume error on four of five. | `docs/agent-notes/field-truth-sessions.md` |
| Until 2026-09-25 no 2-view figure came from the carve: every one was a fallback (one outline extruded 30 mm). The inter-view transform was stored wrongly (rotation never transposed). Read before specifying or building any two-photo method. | `docs/agent-notes/two-view-geometry-audit.md` |
| Without depth the two-photo carve over-reads 2 to 3 times, because no allowed tilt closes the hull. | `docs/research/on-device-models-2026-09.md` (Job B) |
| Resting-surface fitting: three implementations were built and compared; the selected one and its failure cases are documented. The fit was the largest single source of weighed error. | `docs/agent-notes/support-plane-fit.md`, `support-plane-variants.md` |
| Depth cannot resolve food narrower than about 8 mm at 350 mm or thinner than 2 to 4 mm. | `git show 16ca481:specs/_source/estimation.md`, standing assumptions |

## Accuracy target

| Finding | Source |
| --- | --- |
| "Comparable to SNAQ" was pinned to per-meal carbohydrate error of about 13 g (44 %), SNAQ's shipping-app figure; 5.5 g (14.8 %) is its lab figure. Report grams, per cent and the share within ± 10 g. GoCarb: 12 to 15 g. People with type 1 diabetes unaided: 15 to 21 g. | `docs/agent-notes/snaq-benchmark.md` |
| SNAQ's capture flow mapped against Medata's. | `docs/agent-notes/snaq-flow-and-gap-analysis.md` |

## Datasets

| Finding | Source |
| --- | --- |
| A unit-sanity gate exists for MetaFood3D meshes, whose `.obj` files are in metres. Depth is rendered from meshes by a CPU ray-caster; mesh volume is written as truth. 80 objects in 11 food classes map to Medata's food list; rice and bread are ambiguous; pasta, lentils and cereal are absent. The Blender renders and RGB-D videos were evaluated and rejected. | `docs/agent-notes/metafood3d-ingestion.md`, `tools/metafood3d/` |
| Nutrition5k ingestion and the calibration fit built on it. | `docs/agent-notes/nutrition5k-ingestion.md`, `n5k-calibration-harness.md` |
| Which datasets are usable, their licences and gaps. | `docs/agent-notes/dataset-strategy.md`, `docs/references.md` |

## Segmenter

| Finding | Source |
| --- | --- |
| Held-out mean food-class overlap was about 0.38 to 0.42; three staples have no FoodSeg103 images. Newer mobile architectures dominate the one used; none was measured on the phone. | `docs/agent-notes/estimation-improvement-avenues.md`, `segmenter-improvement-research.md` |
| Promptable on-device models that fit the 24 MiB budget; EdgeTAM is the strongest candidate. | `docs/research/on-device-models-2026-09.md` (Job A) |

## Other

| Finding | Source |
| --- | --- |
| Device build, install and pull commands (`devicectl`). | `docs/agent-notes/device-build-and-test.md` |
| LibreLinkUp API contract as observed 2026-07-10. | `docs/agent-notes/librelinkup-api.md` |
| Libre 3 direct Bluetooth feasibility. It says on-device decryption is blocked; it is not (user, 2026-12-04). | `docs/agent-notes/libre3-direct-ble.md`, `docs/research/libre-rea.md`, `specs/data/cgm-direct/` |
| Fat and delayed glucose rise: evidence survey. | `docs/agent-notes/fat-spike-evidence.md` |

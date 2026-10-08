---
references:
    - specs/estimation/estimation-quality/prd.md
---
# MVP estimation quality — Mask post-processing cleanup

## Cleanup

- [x] 1. Add a deterministic spatial-regularisation pass over the argmax label map in MedataCore/Sources/Segmentation/PostProcessing.swift (connected-component / morphological majority filter with a minimum-region threshold) that reassigns sub-threshold speckle pixels to their dominant neighbour class; identical input -> identical output

- [x] 2. Ensure the cleanup runs on the label map only and preserves the sigma_seg / top-probability computation contract described in PostProcessing.swift, or make any change to that contract explicit and covered by a test

- [x] 3. Make the minimum-region threshold a named constant/parameter; a no-op/passthrough configuration reproduces pre-change behaviour exactly

- [x] 4. Add a unit test that constructs a synthetic speckled label map and asserts the cleanup removes sub-threshold isolated regions while preserving a large contiguous food region within a stated area tolerance

- [x] 5. Gate: make build, make test (report BOTH XCTest and swift-testing totals), make spell — all green; no new UI test target

- [ ] 6. Device validation of current-model food masks on historical class errors and plate leaks <!-- id:9zg8ekj -->
  - Retain current-build nadir and oblique bundles, raw labels and outcomes for notes 224815D2 (chips called banana and phantom egg) and 97342C8A (potato salad omitted beside sausages).
  - Reproduce roll-edge speckle and plate-as-food from 8DFEEE07, D44CF32C/59015029 and 13676BDC/B54B5D56.
  - Include 04CD398B: the 104 g roll carried unknown_food plus phantom coffee at 59.5 g and required review correction.
  - Require correct food coverage and absence of phantom regions before treating cleanup or model changes as fixes.
  - Historical fixtures were discarded except the 104 g roll copy under corpus reports; they cannot establish a current-model pass.
  - Read checkpoint identity from each actual fixture rather than inferring deployment from a training task state.
  - Owner: field-device

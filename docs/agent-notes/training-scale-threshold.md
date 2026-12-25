# Training: `medata scale-threshold`

A reconstruction model works out a shape from one photo and can also claim a size for it; its *reliability*, 0 to 1, says how far to trust that size. `medata scale-threshold` finds the lowest reliability at which the claim is good enough for the app to use it, by comparing volumes at the model's own scale with volumes at the depth sensor's. Source: `Tools/medata/Sources/MedataTools/ScaleThreshold/`; tests: `ScaleThresholdTests`. The rule is [training 16.6](../../specs/training/requirements.md#16-shape-models-and-the-estimate-order).

## The model

- `--model` is looked for as `<name>/export/Reconstruction.mlpackage`, then as the same under `$MEDATA_DATA`, then among the index's `reconstruction_version` of source `host`. A host's version there is its name, a space and its version, as `HostAnswer` writes it.
- A host names published weights by their identifier. Once those weights are exported, the identifier alone means the export; the name with its version still means the host's.
- An exported model runs on each capture whose bundle has a segmentation, and the masks are the phone's. A capture made with the same version uses the recorded output, as `replay` does.
- A run is named by its folder. The threshold is found before the export that carries it: export, `scale-threshold`, then export again with `--scale-threshold <report>`. The model's version does not change, so captures made with either are of one model.

## The rule

- The Clopper-Pearson bound itself is not worked out. It is 0.10 or less exactly where the binomial probability of `k` or fewer out of `n`, at a share of 0.10, is 0.10 or less, which is a sum of `k + 1` terms.
- A capture is *out* when its volume at the model's own scale is more than 20 % from the volume at the sensor's (`Sample.isOut`). With 0, 1, 2, 3, 4 and 5 captures out it takes 22, 38, 52, 65, 78 and 91 captures to pass.
- The volumes are those before the calibration factor (`measured` in the log entry), summed over the foods.
- The threshold a model file already carries is not used: `own` is worked out whatever the reliability, and only its choice depends on it.
- `share` is of the captures measured, not of the corpus.

## Tests

- The photos of `TestCapture` are small: a pixel covers more than a 2 mm cell, so the number of cells filled is the same at any scale and a volume there goes with the scale, not with its cube.
- `TestModelFile.reconstruction` writes a Core ML model that gives the same dome for any photo. Core ML refuses a model with an image input that no layer reads, so its first layer multiplies the photo by 0.

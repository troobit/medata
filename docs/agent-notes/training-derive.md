# Training: derive, dataset samples and the notes report

`medata derive` turns the corpus into training material: labelled photos for the segmenter, pairs of photo and measured shape for the shape models, and samples of volume against weighed grams for calibration. `medata dataset-samples` makes the calibration samples from a public dataset, and `medata notes report` prints the kept spoken requests and the notes that belong to no capture. Sources: `Tools/medata/Sources/MedataTools/Derive/`, `Tools/datasets/samples.py`. The rules and the files' forms are in the design's [`medata` tool](../../specs/training/design.md#the-medata-tool) and [Mac: tooling files](../../specs/training/design.md#mac-tooling-files).

`Q` numbers are rows of the training [decision log](../../specs/training/decision_log.md).

## `derive`

- It reads the index's JSON columns and the bundles, and runs no model. `NamedFoods` replays the corrections in order to find what each region is called and by whom; everything else follows from it.
- The photo is written as a PNG of what `PhotoDecoder` gives (Q75). Pillow opens no HEIC, and the bundle's file is turned by its EXIF while its mask, depth and lens are not.
- A region's number is its row in the estimate. After a refusal there is no such row, and the numbers are those of the answer in the `.remote` correction.
- `Keep` counts as the user naming the food. A food the user removed gives no label; one restored does.
- Volumes are those before any factor, so a new calibration does not change the samples.
- A sample comes from the log entry and the weighed record alone, so a capture with no bundle still gives one, and is tallied `missing bundle` for its label.
- `DeriveTests.theTrainingToolsReadWhatIsWritten` runs `segmenter/prepare.py` and `shape/prepare.py` on the output, through `uv`. Change the form there and in the tools together.
- `segmenter/prepare.py` leaves out a source by class, so of two regions of one class with different sources, leaving out one leaves out both.

## `dataset-samples`

- `DishReader` starts `python -m datasets.samples <id>` and reads one dish at a time from its standard output, so a whole dataset is never held. The command given to it can be any that writes that form; the tests give it a file.
- It uses the models of `Medata/Resources`, as `parity` does, and is refused where there is no segmenter.
- The lens and the size are the depth image's, and every distance has the highest confidence.
- MetaFood3D's workbook and its folders spell objects differently in case. Ignoring case, 635 of 637 are found; `carrot_8` and `new_edamame_4` are misspelt in the workbook. `lasagna1` has no weight there. All three are `no weight`.
- `Datasets` cannot describe a workbook inside a folder dataset, so the weights are read from `metafood3d_nutrition`.
- The estimator drops one point for each pixel of the mask onto cells of 2 mm, so a test's mask needs pixels under 2 mm at the surface before a volume can be worked out by hand. One of 160 pixels across a 160-pixel photo at 350 mm gives 47 % of the volume.

## `notes report`

- It begins with `# Spoken requests` ([voice-kept-requests.md](voice-kept-requests.md)), then `# Notes about no capture`.
- Only notes about no capture are in the second section. A note about a capture is read with `corpus show`.

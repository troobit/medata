# Training: exporting the segmenter and bundling models

`Tools/segmenter/export.py` converts a trained segmenter to a Core ML package, the form the iPhone runs, and checks that the two agree. `Tools/bundle.py` puts a package, the food database or the estimate order in the app and records it in `Config/bundled.json`; `Config/print-bundled.sh` prints that record in each build. The rules are [training 4](../../specs/training/requirements.md#4-export-and-bundling); what the app reads of the package is in the [estimation design](../../specs/estimation/design.md#segmenter). The commands are in [MODEL_TRAINING.md](../MODEL_TRAINING.md#the-food-model-segmenter).

`Q` numbers are rows of the training [decision log](../../specs/training/decision_log.md).

## Export

- An export takes about 15 seconds at 641 with 16 images. Exit 1 when a check fails; the report and the package are both there then.
- PyTorch 2.16 has no `torch.jit.trace`. The path is `torch.export.export(...)`, then `.run_decompositions({})`, which coremltools asks for because it takes only the `ATEN` dialect, then `ct.convert`.
- **16-bit input.** For an exported program coremltools takes the input's type from the program, so a 32-bit example gives a 32-bit input whatever the deployment target. The program is exported with a 16-bit example and the network widens it (`image.float()`), which the 16-bit pass removes. `inputs=` also changes the type, but its documentation says it is not supported for an exported program. The output follows `compute_precision`.
- **32 bits between.** `convert(…, in_16_bits=False)` gives 32-bit weights, 44.1 MB for the 11.0 million parameters of DeepLabV3 MobileNetV3-Large, with the input and output still 16-bit. In 16 bits (22.1 MB) the largest difference was 0.91 with the model of 12 passes and 0.45 with that of 4, so a model that passes early in training can fail later (Q77). What the shape models are in is in [training-shape-export.md](training-shape-export.md#bits).
- The input is named `image` and the output `upsample_bilinear2d_1`; the app takes the only one of each, whatever its name.
- iOS 26 is the newest deployment target coremltools 9.0 has.
- The class count comes from the checkpoint's `channels`, so a network of another count is exported and then fails its check with every figure reported.
- `read_lineage` refuses a checkpoint that is not the one its lineage names, before anything is written. The export is then made in `<run>/export-unpassed/` (`new_export`) and takes the place of `<run>/export/` only when it passes (`write_report`), so one that fails or breaks off leaves the last good package, which `make models` needs. The shape models' export uses the same two functions.
- `letterbox` gives bit for bit what the app's `Letterbox` gives from the same pixels (checked on PNGs). From a JPEG the two differ by up to 0.18 after normalisation, because Pillow and Core Graphics decode it differently. `segmenter/prepared.py`'s loader is not the same thing: it averages when it makes a photo smaller.
- **An untrained head cannot pass.** Its scores are nearly tied: 97.8 % of pixels agreed with a largest score difference of 0.004, and every pixel that differed had its two highest scores within 0.0035 of each other. After 120 steps on the head alone: 99.55 % and 0.18.
- coremltools leaves `executorch_debug_handle_mapping.json` in the package. Xcode does not carry it into `Segmenter.mlmodelc`.

To run a package through the app's own code on the Mac, `BundledModels(segmenter:…)`, `Letterbox`, `PhotoDecoder` and `CoreMLSegmenter` are all public in `Estimation`; `MLModel.compileModel(at:)` compiles the `.mlpackage` first.

## Bundling

- `bundle.py` copies a package or a food database as it is. It rewrites one only to add the `licence not recorded` record; the weights, and so their checksum, stay the same.
- A food database's `licence` is a list of records; `strictest` in `bundled.json` is taken over all of them.
- The food database already in `Medata/Resources` can be named as the file, which records it in `bundled.json`.

## The build's printed lines

- `bundle.py order <file>` and what the build prints of an order are in [training-order.md](training-order.md#bundling).
- Model packages are git-ignored. `bundle.py models` puts those `Config/bundled.json` records in a checkout from `$MEDATA_DATA/<run>/export/`, and removes others: a checkout that moves between tags would otherwise carry the last tag's.
- It compares a package's files with the export's by size and time, which the copy keeps, and by content where those differ. The large weights are hashed only when copied.
- coremltools' `load_spec` writes a package's `Manifest.json` again when given the package. `bundle.py` gives it the network's file inside, so the export in the data folder is only read.
- Exporting to the same run again replaces the only copy an older tag's build can use. With other weights that tag's build is refused; with the same weights and another stamp it takes the new stamp. Export a new model to a new run.
- `Config/scripts/models.sh` finds the main checkout's `data/` from any worktree. The other Python tools look in their own checkout's `data/`, so in a worktree they need `MEDATA_DATA`.
- `Config/print-bundled.sh` is the `Print bundled` build phase, after `Check models`. With no `Config/bundled.json`, or an empty one, it prints nothing.
- Every `make` build passes `-quiet`, which hides a phase's output unless the phase printed a warning. So the `bundled …` lines show in the terminal only when a file does not match; otherwise they are in Xcode's build log and in the output of `xcodebuild` without `-quiet`. A `note:` prefix does not change that.

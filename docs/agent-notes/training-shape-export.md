# Training: exporting the shape models

`Tools/shape/export.py` and `Tools/shape/networks.py`. The rules are in `specs/training/design.md` (Shape models, Q60); what the app reads of the packages is in `specs/estimation/design.md` (Shape models) and `CoreMLShapeModels.swift`. What is shared with the segmenter's export is in `Tools/segmenter/export.py` and [training-segmenter-export.md](training-segmenter-export.md).

## Running it

```
MEDATA_DATA=/Users/r/repos/medata/data uv run --project Tools Tools/shape/export.py --kind completion \
  --published prompt_depth_anything_small --reference-set nutrition5k_metafood3d_completion_reference
uv run --project Tools Tools/bundle.py depth-completion $MEDATA_DATA/prompt_depth_anything_small
```

- `reconstruction`, `depth_pro` and `nutrition5k_metafood3d_reconstruction_reference` are the same for Depth Pro.
- The package, `export.json` and the depth images that were compared are in `<run>/export/`, which is emptied first. A published model's run folder is `$MEDATA_DATA/<weights id>/`.
- `medata shape-volumes` measures the food in the depth images, so a reference set of another food list version is refused.
- `--input-size` for Depth Pro takes a width in steps of 512.
- `--run` for a reconstruction model needs the trained reliability head, which comes with its trainer.

## The networks

- The classes are Hugging Face `transformers`', which the `-hf` weights are for. `from_pretrained` fills a missing tensor with random numbers and only reports it, so `load` refuses one.
- Normalisation, Depth Pro's stretch to a square, its focal length and its reliability are in the wrapper, so inside the package.
- Core ML has no bicubic upsampling and no `deg2rad`. The patch positions are resampled once, before the export, and the degrees are multiplied out.
- Core ML's Python `predict` takes no read-only array, which is what `read_tensors` gives.
- coremltools' documentation says `inputs` and `outputs` are not supported for an exported program. They work in 9.0, and its own tests use them: they give the image input and the names.

## 16 bits on the CPU

Prompt Depth Anything scales its prompt by the least and greatest value over the map. In 16 bits, on the CPU, Core ML (macOS 26.7.1) gets one or the other wrong inside the whole network, and the depth is then NaN at every pixel, or up to 11 % short. Of six reference images four were NaN. The same operations in a small package of their own are right, and so is the whole package on the Neural Engine, so neither a small test nor a run on the Neural Engine shows it. `convert` keeps `reduce_min` and `reduce_max` in 32 bits, which gives a depth at every pixel of all six. How attention is written makes no difference.

The CPU is still less exact in 16 bits: at 1008 × 756 its mean difference from the checkpoint is 0.1 to 1.3 mm, against 0.1 to 0.45 mm on the Neural Engine, and one volume of the six is 3.0 % off, against 1.1 % at worst. The export's check runs with every compute unit allowed, as the app does.

## Missing readings in the prompt

The app and the pairs give 0 where the sensor has no distance, and Prompt Depth Anything takes 0 as the nearest distance there is. The published network then bends the surface near the gaps: of three Nutrition5k dishes with 46 to 60 % of the prompt missing, two measured at 186 and 249 cm³ come out at 2,056 and 2,132 cm³. With the gaps filled from the readings around them they come out at 171 and 203 cm³. Three MetaFood3D renders with nothing missing are within 4 % of the measured volume either way.

The export's check does not show this: it compares the package with the network it was made from, and both do it.

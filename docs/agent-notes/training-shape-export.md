# Training: exporting the shape models

`Tools/shape/export.py` and `Tools/shape/networks.py`. The rules are in `specs/training/design.md` (Shape models, Q61, Q62 and Q82); what the app reads of the packages is in `specs/estimation/design.md` (Shape models) and `CoreMLShapeModels.swift`. What is shared with the segmenter's export is in `Tools/segmenter/export.py` and [training-segmenter-export.md](training-segmenter-export.md).

## Running it

```
MEDATA_DATA=/Users/r/repos/medata/data uv run --project Tools Tools/shape/export.py --kind completion \
  --published prompt_depth_anything_small --reference-set nutrition5k_metafood3d_completion_reference
uv run --project Tools Tools/bundle.py depth-completion $MEDATA_DATA/prompt_depth_anything_small
MEDATA_DATA=/Users/r/repos/medata/data uv run --project Tools Tools/shape/export.py --kind reconstruction \
  --published depth_pro --reference-set nutrition5k_metafood3d_reconstruction_reference
uv run --project Tools Tools/bundle.py reconstruction $MEDATA_DATA/depth_pro
```

- The reference sets are 16 held-out pairs of `prepared/nutrition5k_metafood3d_<kind>_foods101`, the sets of the current food list.
- `--run <run dir>` in place of `--published` exports a trained model, at the size its lineage holds.
- The package, `export.json` and the depth images that were compared are in `<run>/export/`, which is emptied first. A published model's run folder is `$MEDATA_DATA/<weights id>/`.
- `medata shape-volumes` measures the food in the depth images, so a reference set of another food list version is refused.
- `--input-size` for Depth Pro takes a width in steps of 512.

## The networks

- The classes are Hugging Face `transformers`', which the `-hf` weights are for. `from_pretrained` fills a missing tensor with random numbers and only reports it, so `load` refuses one.
- Normalisation, Depth Pro's stretch to a square, its focal length and its reliability are in the wrapper, so inside the package.
- Core ML has no bicubic upsampling and no `deg2rad`. The patch positions are resampled once, before the export, and the degrees are multiplied out.
- Core ML's Python `predict` takes no read-only array, which is what `read_tensors` gives.
- coremltools' documentation says `inputs` and `outputs` are not supported for an exported program. They work in 9.0, and its own tests use them: they give the image input and the names.

## What was exported

| | Prompt Depth Anything Small | Depth Pro |
| --- | --- | --- |
| Version | `b8dcec4ab96b` | `9c6811e31654` |
| Input | 1008 × 756 | 1536 × 1152 |
| Weights | 104 MB, 32 bits | 1.9 GB, 16 bits |
| Reference images that agree | 16 of 16, to 0.001 cm³ | 16 of 16, to 0.9 % |
| Volume against the target's, mean absolute and signed | 6.2 %, −2.9 % | 4,631 %, +4,631 % |
| The export, on an M5 Pro | 31 s, 5 GB | 8 minutes, 27 GB |

- Depth Pro's own scale is far out, and its checkpoint's with it, so the export passes. On four reference pairs its distances are 1.6 to 9 times the measured ones, and its focal length 0.9 to 3.8 times the lens's: least wrong on Nutrition5k's photos, most on MetaFood3D's renders, which show nothing but the food. The stamp is 2, so `own` is never chosen, and `scaled` takes its shape at the sensor's scale.
- Most of Depth Pro's eight minutes is the checkpoint on the Mac's CPU, 18 s an image.
- The built app holds the compiled packages at the same sizes: 1.8 GB, 100 MB and the segmenter's 42 MB.
- The two packages in `Medata/Resources/` are not in git: GitHub takes no file over 100 MB. `bundle.py` puts them there from `$MEDATA_DATA/<weights id>/export/`.

## Bits

- **The completion package is in 32 bits throughout (Q82).** In 16 bits `depth` is in steps of 0.24 mm at 350 mm, and a flat surface there is 0.1 mm farther at every pixel. A render's surface is flat to the last digit, so a thin food on it came out 3 % larger than the checkpoint's. Arithmetic in 32 bits with a 16-bit output does the same.
- coremltools gives a 16-bit output unless the output's type is named, whatever the precision of the arithmetic.
- In 16 bits on the CPU, Core ML (macOS 26.7.1) also gets the least or the greatest value of the prompt wrong inside the whole network, and the depth is then NaN at every pixel, or up to 11 % short. `convert` keeps `reduce_min` and `reduce_max` in 32 bits whatever the rest is in.
- The reconstruction package is in 16 bits, which the Neural Engine needs.

## Depth Pro's patches

The publisher cuts the image into patches with `unfold`. coremltools converts that to a convolution with one weight for each pixel of a patch, squared: 780 GB for patches 384 wide, and the conversion is killed. `networks.split_to_patches` cuts them out one by one, and is put in the library's place when `shape.networks` is imported. The tests' small network has patches of 16, which convert either way.

## The prompt

- `networks.filled` is in the network's form, so the package, the checkpoint in the export's check, training and evaluation all have it. The app and the pairs give 0 where the sensor has no distance.
- The figures behind it, and what a gap over the food still costs, are in training Q61. The app uses the model only with a reading of the highest confidence on 30 % of the food (estimation 4.11).
- **The Neural Engine has no NaN.** 0 ÷ 0 comes out of its layers as 0, where the CPU gives NaN, and a NaN written at the end comes out infinite. A prompt with no reading would so give 0 at every pixel, which the app takes for a distance. The form writes infinity itself, which is the same on both.
- **A `where` whose condition has no dimensions** stops the package from loading with the Neural Engine allowed (error -14); on the CPU alone it loads. Keep the dimensions: `amax((1, 2), keepdim=True)`, which a batch needs too.
- One operation the Neural Engine's compiler refuses can send a whole small package to the CPU, with no more than `ANECCompile() FAILED` printed; the mean over the image did. Check with `MLComputePlan` where a test package runs before trusting what it shows. The tests' tiny network does not run on the Neural Engine; `Scaling` does.
- coremltools 9.0 has no `&` for an exported program, and no `where` with a plain number: `torch.logical_and`, and a tensor of zeros.
- The Neural Engine can run 497 of the package's 506 operations and takes 99.8 % of the cost, by the compute plan.
- ARKit's `sceneDepth` is 256 × 192 in metres, in the camera's own orientation, as the photo is, and that is what `CoreMLDepthCompletion` sends and what the network was trained on. Only the shape of the whole map matters to the network, which scales it by its least and greatest value. A map of another size would not fit the package's fixed `prompt`.

## Loading and running

Measured on an M5 Pro with macOS 26.7.1, from a compiled copy at a new path. The app loads a shape model at each estimate, inside the 30 seconds it allows the model, so the first load and the first prediction are what an estimate pays.

| Package | Units | First load | Later load | First prediction | Later ones | Memory |
| --- | --- | --- | --- | --- | --- | --- |
| Completion, 32 bits | CPU | 0.2 s | 0.0 s | 0.7 s | 0.6 s | 0.9 GB |
| Completion, 32 bits | all | 1.2 s | 0.1 s | 2.9 s | 0.3 s | 1.0 GB |
| Depth Pro | all | 13 s | 0.4 s | 6.7 s | 5.7 to 7.3 s | 7.8 GB |
| Depth Pro | CPU | 1.8 s | 0.0 s | 5.9 s | 5.8 s | 4.3 GB |
| Depth Pro | CPU and graphics processor | 12 s | 0.3 s | 11 s | 5.3 s | 7.8 GB |

- The completion model runs on the CPU alone in the app (`CoreMLDepthCompletion.configuration`), in `medata` (`ModelRole.units`) and in the export's check (`export.UNITS`). `medata parity` names each model's units.
- A 16-bit completion package took 59 s at its first load with the Neural Engine allowed, and 0.1 s afterwards. Core ML keeps that work by the model's path and configuration ([WWDC 2023, 10049](https://developer.apple.com/videos/play/wwdc2023/10049/)), so a copy elsewhere, a new build, a system update or a full disk pays it again.
- `MLModel.compileModel` makes the `.mlmodelc` that Xcode already puts in the build; the work for a device is left to the load.
- Depth Pro's time and memory on the phone are not known from these. The reference device has less memory than the 4.3 GB the Mac's CPU takes. `--input-size` in steps of 512 is what the task gives against that, and estimation's device checks 9 and 15 decide. At 1024 × 768 the published weights still show a food's shape, and at 512 × 384 they do not ([training-shape-trainer.md](training-shape-trainer.md)).
- `medata parity --corpus <an empty corpus>` loads the three bundled packages through the app's wrappers and their load checks: 15 s on the Mac.

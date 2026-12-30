# Training: exporting the shape models

`Tools/shape/export.py` converts a shape model to a Core ML package, the form the iPhone runs, and checks that both give the same food volumes; `Tools/shape/networks.py` holds the networks in the form the app needs. The *reconstruction* model, Depth Pro 2 L, works out a food's shape from the photo alone. The *depth-completion* model, Prompt Depth Anything Small, refines the phone's depth reading with the photo. Depth Pro is a second reconstruction model, the one that can be trained, and not in the app (estimation Q72).

**The packages of Depth Pro 2 L and Prompt Depth Anything are in the app and neither is in git.** They are the published models, exported as they are to `$MEDATA_DATA/<weights id>/export/`, and `make models` puts them in a build ([training-segmenter-export.md](training-segmenter-export.md)). On the phone both have run in the [phone runner](training-phone-runner.md), and depth completion in the app, with the camera off; with it on, neither has been measured. A build without one takes that model from a model host, where one is set ([training-host.md](training-host.md)).

The rules are the design's [Shape models](../../specs/training/design.md#shape-models); what the app reads of the packages is in the [estimation design](../../specs/estimation/design.md#shape-models) and `CoreMLShapeModels.swift`. What is shared with the segmenter's export is in [training-segmenter-export.md](training-segmenter-export.md).

Numbers such as 16.2 are criteria of the [training requirements](../../specs/training/requirements.md), and `Q` numbers rows of the [decision log](../../specs/training/decision_log.md).

## Running it

```sh
uv run --project Tools Tools/shape/export.py --kind completion \
  --published prompt_depth_anything_small --reference-set nutrition5k_metafood3d_completion_reference
uv run --project Tools Tools/shape/export.py --kind reconstruction \
  --published depth_pro_2_l --reference-set nutrition5k_metafood3d_reconstruction_reference
```

- The reference sets are 16 held-out pairs of `prepared/nutrition5k_metafood3d_<kind>_foods101`, the sets of the current food list.
- `--run <run dir>` in place of `--published` exports a trained model, at the size its lineage holds.
- The package and `export.json` are made in `<run>/export-unpassed/`, which is emptied first and takes the place of `<run>/export/` only when the check passes. A failed export leaves its package and report there, and the last good package where it was: `make models` needs it for every build. A published model's run folder is `$MEDATA_DATA/<weights id>/`.
- `medata shape-volumes` measures the food in the depth images, so a reference set of another food list version is refused.
- `--input-size` for Depth Pro takes a width in steps of 512, and for Depth Pro 2 sides in steps of 32.
- With `--published depth_pro` the second command fails its check and leaves the package in `depth_pro/export/` (below).

## The networks

- The classes are Hugging Face `transformers`', which the `-hf` weights are for. `from_pretrained` fills a missing tensor with random numbers and only reports it, so `load` refuses one.
- Depth Pro 2's class is its publisher's, `depth_pro_2`, a dependency pinned by commit. `load` tells its weights by `backbone_preset` in their `config.json`. It takes the photo unstretched, and `Reconstruction2` makes the distance as `focal ÷ width ÷ output`.
- Normalisation, Depth Pro's stretch to a square, its focal length and its reliability are in the wrapper, so inside the package.
- Core ML has no bicubic upsampling and no `deg2rad`. The patch positions are resampled once, before the export, and the degrees are multiplied out.
- Core ML's Python `predict` takes no read-only array, which is what `read_tensors` gives.
- coremltools' documentation says `inputs` and `outputs` are not supported for an exported program. They work in 9.0, and its own tests use them: they give the image input and the names.

## What was exported

| | Prompt Depth Anything Small | Depth Pro, not in the app | Depth Pro 2 L |
| --- | --- | --- | --- |
| Version | `b8dcec4ab96b` | `9c6811e31654` | `d799d8a91f2e` |
| Input | 1008 × 756 | 1536 × 1152 | 1024 × 768 |
| Weights | 104 MB, 32 bits | 1.9 GB, 16 bits | 1.34 GB, 32 bits |
| Reference images that agree, on the CPU, which the app uses | 16 of 16, to 0.001 cm³ | **2 of 16**; median difference 16.2 %, largest 44.2 % | 16 of 16; median 0.001 %, largest 0.007 % |
| The same on every unit | | 16 of 16, to 0.9 % | Not run |
| Volume against the target's, mean absolute and signed | 6.2 %, −2.9 % | 4,631 %, +4,631 % | 1,530 %, +1,524 % |
| The export, on an M5 Pro | 31 s, 5 GB | 8 minutes, 27 GB | 4 to 5 minutes, 10 GB |

- Depth Pro's own scale is far out, and its checkpoint's with it, which the check does not fail. On four reference pairs its distances are 1.6 to 9 times the measured ones, and its focal length 0.9 to 3.8 times the lens's: least wrong on Nutrition5k's photos, most on MetaFood3D's renders, which show nothing but the food. Depth Pro 2 L's volumes at its own scale are far out too (the table). Both are stamped 2, so the method `own`, which uses the model's own scale, is never chosen; `scaled` takes the model's shape at the sensor's scale.
- Most of Depth Pro's eight minutes is the checkpoint on the Mac's CPU, 18 s an image.
- An app built with them grows by their size: compiling a package does not make it smaller.

## Bits

- **The completion package is in 32 bits throughout (Q82).** In 16 bits `depth` is in steps of 0.24 mm at 350 mm, and a flat surface there is 0.1 mm farther at every pixel. A render's surface is flat to the last digit, so a thin food on it came out 3 % larger than the checkpoint's. Arithmetic in 32 bits with a 16-bit output does the same.
- coremltools gives a 16-bit output unless the output's type is named, whatever the precision of the arithmetic.
- In 16 bits on the CPU, Core ML (macOS 26.7.1) also gets the least or the greatest value of the prompt wrong inside the whole network, and the depth is then NaN at every pixel, or up to 11 % short. `convert` keeps `reduce_min` and `reduce_max` in 32 bits whatever the rest is in.
- **The Depth Pro package does not pass 16.3 on the CPU.** It is in 16 bits, and was exported with its check on every unit; its `export.json` says `passed` for those. On the CPU of an M5 Pro its distances are 1 to 25 % from the checkpoint's in the median pixel of an image, and the volumes, at the model's own scale, as in the table above. An export of it now fails and leaves that package in place.
- Most of that comes from the 72 `gelu` operations: with them alone in 32 bits, on five of the images, 25 % became 1.9 % and the package grew by nothing. A `gelu` by itself is right in 16 bits on the CPU, so it is wrong only inside the network. No set of operations that passes has been found.
- **Depth Pro 2 is in 32 bits throughout (Q91).** In 16 its residual stream and attention pass 65,504, and the depth is wrong everywhere. Its publisher's exporter divides the stream by 16 against that. With that, `gelu` and the last division in 32 bits, no reference image passes; with all but the convolutions and the linear layers in 32, 7 of 16; a 16-bit conversion made by someone else, 0 of 16.
- **A trained Depth Pro is in 32 bits (Q93)**, twice the size, about 3.8 GB. The tests export only a tiny one: at full size neither its check nor its memory on the phone is proven.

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

Measured on an M5 Pro with macOS 26.7.1, from a compiled copy at a new path. The app loads a shape model it carries at each estimate, inside the 30 seconds it allows the model, so the first load and the first prediction are what an estimate pays.

| Package | Units | First load | Later load | First prediction | Later ones | Memory |
| --- | --- | --- | --- | --- | --- | --- |
| Completion, 32 bits | CPU | 0.2 s | 0.0 s | 0.7 s | 0.6 s | 0.9 GB |
| Completion, 32 bits | all | 1.2 s | 0.1 s | 2.9 s | 0.3 s | 1.0 GB |
| Depth Pro | all | 13 s | 0.4 s | 6.7 s | 5.7 to 7.3 s | 7.8 GB |
| Depth Pro | CPU | 1.8 s | 0.0 s | 5.9 s | 5.8 s | 4.3 GB |
| Depth Pro | CPU and graphics processor | 12 s | 0.3 s | 11 s | 5.3 s | 7.8 GB |

On the reference device, iOS 27.3.1, in the phone runner with the camera off, where iOS lets an app hold 3.53 GB:

| Package | Units | Load | A photo | Memory |
| --- | --- | --- | --- | --- |
| Completion, 32 bits | CPU | 0.15 s | 1.1 to 1.2 s | 0.53 GB |
| Depth Pro | CPU | 5 to 7 s | 11 to 16 s | 1.65 GB |
| Depth Pro | all | 135 s | Ended by iOS in the first | 3.46 GB |
| Depth Pro 2 L, 32 bits | CPU | 2.5 s | 8.1 to 10.8 s | 1.18 GB |
| Depth Pro 2 L, 32 bits | graphics processor | 5.6 s | Crashed in the first | 1.83 GB |
| Depth Pro 2 L, someone else's 16-bit conversion | CPU | 1.4 to 1.9 s | 2.1 to 2.6 s | 0.64 GB |

The 32-bit package of Depth Pro 2 L did 26 of 26 photos on the CPU, over five captures; a later load takes 3 to 5 ms. On the M5 Pro's CPU, with other work running, it takes 6 s a photo and 1.4 GB where that conversion takes 3 s and 0.9 GB. That conversion is also what the 17.3 % of Q91 was measured with.

- Both models run on the CPU alone in the app (each wrapper's `configuration`), in `medata` (`ModelRole.units`) and in the export's check (`export.UNITS`). `medata parity` names each model's units.
- A 16-bit completion package took 59 s at its first load with the Neural Engine allowed, and 0.1 s afterwards. Core ML keeps that work by the model's path and configuration ([WWDC 2023, 10049](https://developer.apple.com/videos/play/wwdc2023/10049/)), so a copy elsewhere, a new build, a system update or a full disk pays it again.
- `MLModel.compileModel` makes the `.mlmodelc` that Xcode already puts in the build; the work for a device is left to the load.
- **In the app itself**, on the CPU with the camera off, Depth Pro took 11.3 to 18.6 s and depth completion 1.6 to 2.0 s, and at least 1.54 GB was left of what iOS lets the app hold.
- At the true scale, on 140 dishes of Nutrition5k on the Mac's CPU, the median volume error is 17.4 % for Depth Pro 2 L in 32 bits, 20.4 % for its 16-bit conversion and 30.7 % for Depth Pro (estimation Q72).
- With Depth Pro 2 L in the app, 18 estimates with the camera off took 8 to 16 s and left at least 2.03 GB. Four with the camera on, of one plate, took 16 to 22 s (reconstruction 12.8 to 19.3 s, completion 2.4 to 2.5 s) and left at least 1.11 GB. Of three in a row the first is the slowest. `--input-size` in steps of 512 makes Depth Pro smaller. At 1024 × 768 the published weights still show a food's shape, and at 512 × 384 they do not ([training-shape-trainer.md](training-shape-trainer.md)).
- `medata parity --corpus <an empty corpus>` loads the packages in `Medata/Resources/` through the app's wrappers and their load checks. With the segmenter and both shape models there it takes 15 s on the Mac.

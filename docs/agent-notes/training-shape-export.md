# Training: exporting the shape models

`Tools/shape/export.py` and `Tools/shape/networks.py`. The rules are in `specs/training/design.md` (Shape models, Q61 and Q62); what the app reads of the packages is in `specs/estimation/design.md` (Shape models) and `CoreMLShapeModels.swift`. What is shared with the segmenter's export is in `Tools/segmenter/export.py` and [training-segmenter-export.md](training-segmenter-export.md).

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

## The prompt

- `networks.filled` is in the network's form, so the package, the checkpoint in the export's check, training and evaluation all have it. The app and the pairs give 0 where the sensor has no distance.
- The figures behind it, and what a gap over the food still costs, are in training Q61. The app uses the model only with a reading of the highest confidence on 30 % of the food (estimation 4.11).
- **The Neural Engine has no NaN.** 0 ÷ 0 comes out of its layers as 0, where the CPU gives NaN, and a NaN written at the end comes out infinite. A prompt with no reading would so give 0 at every pixel, which the app takes for a distance. The form writes infinity itself, which is the same on both.
- **A `where` whose condition has no dimensions** stops the package from loading with the Neural Engine allowed (error -14); on the CPU alone it loads. Keep the dimensions: `amax((1, 2), keepdim=True)`, which a batch needs too.
- One operation the Neural Engine's compiler refuses can send a whole small package to the CPU, with no more than `ANECCompile() FAILED` printed; the mean over the image did. Check with `MLComputePlan` where a test package runs before trusting what it shows. The tests' tiny network does not run on the Neural Engine; `Scaling` does.
- coremltools 9.0 has no `&` for an exported program, and no `where` with a plain number: `torch.logical_and`, and a tensor of zeros.
- The Neural Engine can run 497 of the package's 506 operations and takes 99.8 % of the cost, by the compute plan.
- ARKit's `sceneDepth` is 256 × 192 in metres, in the camera's own orientation, as the photo is, and that is what `CoreMLDepthCompletion` sends and what the network was trained on. Only the shape of the whole map matters to the network, which scales it by its least and greatest value. A map of another size would not fit the package's fixed `prompt`.

## Exactness

At 1008 × 756 on six pairs, the mean difference from the checkpoint is 0.10 to 0.34 mm on the Neural Engine and 0.10 to 0.24 mm on the CPU. The volumes are within 0.5 % and 1.1 %. The export's check runs with every compute unit allowed, as the app does.

## Loading

Measured on an M5 Pro with macOS 26.7.1, in a program that loads the compiled model, at low priority while another job had the GPU:

| Input | Units | First load | Load in a later process | Prediction |
| --- | --- | --- | --- | --- |
| 1008 × 756 | CPU and Neural Engine | 59 s | 0.1 s | 1.0 s |
| 1008 × 756 | the same, `specializationStrategy = .fastPrediction` | 445 s | not measured | 0.5 s |
| 1008 × 756 | CPU | 0.2 s | not measured | 0.7 to 0.8 s |
| 784 × 588 | CPU and Neural Engine | 57 s | 0.6 s | 0.2 s |
| 504 × 378 | CPU and Neural Engine | 12 s | 0.1 s | 0.04 s |

- The first load is Core ML's compilation for the Neural Engine. The result is kept on disk by the model's path and configuration ([WWDC 2023, 10049](https://developer.apple.com/videos/play/wwdc2023/10049/)): a copy of the same compiled model elsewhere took 59 s again. A system update or a full disk drops it.
- `MLModel.compileModel` takes 0.08 s and makes the `.mlmodelc` that Xcode already puts in the build; the compilation for the device is left to the load. Core ML has no call to do that part ahead of time except a load.
- `coreai-build` compiles for a device ahead of time, but for Core AI's `.aimodel` files, not for Core ML's.
- The app loads a shape model at each estimate, inside the 30 seconds it allows the model.

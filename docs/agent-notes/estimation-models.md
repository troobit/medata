# Estimation: the bundled Core ML models

How `specs/estimation/tasks.md` tasks 29–30 are built, and what is not obvious from the code. Sources: `Packages/MedataKit/Sources/Estimation/Pipeline/` (`CoreMLFile`, `BundledModels`, `MemoryWatch`), `Segmentation/CoreMLSegmenter.swift`, `Volume/CoreMLShapeModels.swift`; the app's side is `Medata/App/AppModels.swift`. No trained model file is in the repo: everything here is proven only against small models the tests make.

## Loading

- `BundledModels.load(from:)` reads `Segmenter`, `Reconstruction` and `DepthCompletion.mlmodelc` from the app bundle. An absent reconstruction is no failure; any other problem is a `ModelLoadError` with the role and a reason (`missing`, `unreadable`, `version`, `threshold`, `input`, `output`, `food_list`). `AppModels.load` logs it as `model.refused`, and its `kind` is the text in the `error` pair.
- The checks read the description through `MLModelAsset`, which loads no weights, so launch stays fast. The call is asynchronous and `CoreMLFile` waits for it on a semaphore, because the app's services are made synchronously at launch.
- The description must state shapes. An export with flexible or unstated output shapes is refused as `output`.
- `medata.*` metadata gives the version, the food-list version, the threshold and the licence record. A licence that is absent or does not decode becomes a record with the note `licence not recorded`, which About shows.
- The segmenter loads at the first photo and is kept. Each shape model loads for its run and is released with it, so the two are never in memory together (14.4).
- Compute units are one static `configuration` per wrapper (`.all`). That is the one place to change for the determinism risk in the design.

## Inputs and outputs

- Segmenter: its only input `[1, 3, S, S]` and only output `[1, 36, S, S]`, whatever their names; `research`'s export uses `input` and `logits`.
- Shape models: `image` must be a Core ML image input, not a multi-array. The photo sits at the top left with black elsewhere, and only the photo's part of the output is kept, with the lens scaled to match.
- Depth completion's `prompt` is not letterboxed: it covers the whole input. An `image` input whose aspect is not the photo's puts the two out of line, and the wrapper cannot correct that. The prompt is in metres with 0 where the sensor gave no reading, and its size must be the depth map's.
- `focal` is given only where the model declares it: the lens `fx` in pixels of the input image.
- `reliability` is clamped to 0–1, and a value that is not finite counts as 0. The threshold is any finite value of 0 or more: training stamps 2 to mean that `own` is never chosen.
- `MLMultiArray` outputs are read through their strides. The neural engine pads rows, so reading the buffer as contiguous gives sheared images on the phone and correct ones on the Mac.

## Tests

- `Support/TinyModel.swift` writes a Core ML specification by hand (protobuf bytes), and Core ML compiles and runs it, so the wrappers are tested with real predictions and no model file in the repo.
- `MedataTests/CaptureLogTests` checks an attempt's whole log trail.

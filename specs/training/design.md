# Training — Design

## Overview

Training has two halves that share one set of types. On the phone, the `Training` module records what developer mode collects (notes, capture bundles, estimation-log entries, weighed records, spoken requests), shows the Estimation log and the Benchmark, and publishes what a wired pull may copy. On the Mac, two tool sets under `Tools/` do the rest: Python for everything that needs the training framework or numerical fitting (datasets, training, evaluation and export of the segmenter and the shape models, calibration, the model host, bundling), and one Swift command-line tool, `medata`, for everything that touches a capture (pull, corpus, replay, benchmark, comparison, remote scoring, parity, runs on the phone, derive, dataset samples, the scale threshold, the estimate order, the notes report, the food-database build). `medata` links `MedataKit`, so the estimator, the bundle format, the log entry and the benchmark arithmetic exist once and run on both sides.

Requirement numbers refer to [requirements.md](requirements.md). This design fits inside the [platform design](../platform/design.md): its module table, developer mode, storage locations, page inventory and conventions are used as given.

## Architecture

### Layout

```text
Packages/MedataKit/Sources/Training/     phone and Mac; no UIKit, no network
  Attempt/        AttemptRecorder, the collectors' entry point; KeptInputs
  Notes/          Note, NoteStore
  Bundles/        CaptureBundle (reader and writer), BundleStore
  Log/            EstimationLogEntry, EstimationLogStore
  Weighed/        WeighedRecord, WeighedStore
  Spoken/         SpokenRequestRecord, SpokenRequestStore (voice design)
  Benchmark/      BenchmarkKey, BenchmarkFigures, benchmark(), BenchmarkModel, CalibrationSplit, Verdict, SkipTally
  Outbox/         PullManifest, Outbox, Inbox
  CollectedKind.swift   the kinds and what their stores share
  Schema.swift    the module's tables
Packages/MedataKit/Sources/PhoneRun/     one model run on one capture; the runner and the Mac's tool link it
Medata/Pages/
  Note/                     note sheet, dictation, screenshot, the overlay window
  WeighedMass/              weighed-mass sheet
  Settings/EstimationLog/   list and entry detail
  Settings/Benchmark/
  Settings/Developer/       the training rows of the Developer slot
Tools/
  pyproject.toml            one Python environment (uv), ruff and pytest settings
  datasets/                 dataset and weights descriptions, mappings, licence order, datasets.py
  segmenter/                prepare, train, evaluate, export, lineage (from `research`)
  shape/                    prepare, train, evaluate, export for the reconstruction and depth-completion models
  calibration/              fit.py
  host/                     serve.py, the model host
  food_db/sources/          the food database's source tables
  bundle.py                 the bundling command
  food_list.json            the estimator's food list, written by `medata food-list`
  medata/                   Swift package: library MedataTools, executable `medata`
  PhoneRunner/              the phone runner: PhoneRunner.xcodeproj and a shell over `PhoneRun`
Config/
  bundled.json              what the build bundles; written by bundle.py
  print-bundled.sh          build phase that prints it (4.7)
```

Datasets, prepared sets and training runs are outside version control under `$MEDATA_DATA` (default `data/` at the repository root, ignored). The corpus is outside the repository at `$MEDATA_CORPUS` (default `~/repos/medata-corpus`) (15.3).

### Flow

```text
capture flow ──CaptureInput──▶ kept input (removed once the bundle is written; one still there at a launch becomes the bundle)
capture flow ──AttemptRecord──▶ AttemptRecorder ──▶ estimation_log row, bundle file
review / detail ──▶ weighed_record row        note window ──▶ note files
                         │
        Outbox.publish (launch, bundle written, background, switch) ──▶ outbox/manifest.json + database snapshot
                         │  cable, devicectl
                    medata pull ──▶ corpus (captures/, notes/, index.sqlite)
                         │
   replay · benchmark · compare · remote-score · derive · notes report
                         │
   derive ──labels──▶ Tools/segmenter (prepare → train → evaluate → export) ──▶ bundle.py ──▶ Medata/Resources
```

### Language split

| Work | Language | Reason |
| --- | --- | --- |
| Anything that runs the estimator or reads a bundle, the corpus or the phone's database | Swift, in `medata` | It links `Estimation` and `Training`, so replay runs the phone's code (8.1) and figures are computed by the phone's function (8.4) |
| Dataset preparation, training, evaluation, export, bundling | Python | PyTorch and coremltools |
| What both read | JSON files | Dataset descriptions, mappings, the licence order, the food list, lineage, calibration and the food database |

### Pages

The platform inventory holds `Note/`, `Settings/EstimationLog` and `Settings/Benchmark`. This design adds one row to it:

| Path under `Pages/` | Page | Kind | Spec |
| --- | --- | --- | --- |
| `WeighedMass/` | Weighed mass | sheet from review and detail, developer mode | training |

The entry detail of the Estimation log is pushed from the list and sits inside `Settings/EstimationLog/`.

### Carried from `research`

The first build's segmenter is trained with the tooling carried from `research`, by the recipe of `archive/research:tools/segmenter/queue/90-r16_size641_seed1.sh` with the defaults of `queue/lib.sh` (combined loss, no class weighting, photometric augmentation, input side 641, seed 1, 12 epochs); it has an output channel for each class of the food list, 104 (decisions Q34, Q47). No checkpoint is carried. On the Mac the run takes about ten hours. `git show archive/research:<path>` is the source of the tooling; the destination is under `Tools/`.

| Source on `research` | Destination | Differences from the source |
| --- | --- | --- |
| `tools/segmenter/train.py`, `archs.py`, `loss_config.py` | `Tools/segmenter/` | Reads a prepared set through its description (2.1, 2.2). Writes into a run directory, not a shared path. The resume check covers the class list by name and the mapping versions (3.4). The loss ignores label 255. Runs the evaluation at the end (3.1). The co-occurrence loss, its statistics and the SegFormer architecture are left out (decision Q54) |
| `tools/segmenter/lineage.py` | `Tools/segmenter/lineage.py` | One lineage file per run, in the run directory. Records every dataset and the starting weights with licence and attribution, and the licence record (2.5, 3.1). |
| `tools/segmenter/export.py` | `Tools/segmenter/export.py` | Core ML only. No option skips the checks. A fixed reference set in place of one image (4.4). Writes the report (4.5). Stamps the food-list version and licence record (4.1). The input side comes from the lineage |
| `tools/segmenter/run_validation.py`, `validation.py`, `mask_quality.py` | `Tools/segmenter/evaluate.py` and helpers | One command for candidate and incumbent (5.4). The leak check (5.2). Per-class figures only for classes with 20 or more images (5.1). No staple gate, no release override |
| `tools/segmenter/prepare_dataset.py`, `merge_corpus_foodrec2022.py`, `rasterise_myfoodrepo.py` | `Tools/segmenter/prepare.py` | One command over a list of sources. Checks descriptions and class lists (2.1, 2.2). Writes image hashes and a prepared-set description. Accepts derived corpus labels as a source and leaves out labels by source (15.10) |
| `class_mapping_foodseg103.json`, `class_mapping_foodrec2022.json`, `tools/metafood3d/mapping_metafood3d_to_palette.json`, the mapping builders | `Tools/datasets/<id>/mapping.json` | Each gains a `version`, the checksum of the source class list and the food-list version (2.3) |
| `tools/segmenter/tests/` for the files above | `Tools/segmenter/tests/` | Tests of carried behaviour stay; tests of removed options go |
| `tools/nutrition5k/ingest.py`, `mapping.py`, `build_mapping.py`, `mapping_n5k_to_palette.json` | `Tools/datasets/nutrition5k.py`, `Tools/datasets/nutrition5k/mapping.json` | Reads dishes into the estimator's input through `medata dataset-samples`; writes no fixture file. The depth-band and unit checks stay |
| `tools/metafood3d/render.py`, `ingest.py`, `mapping.py`, `derive_metadata.py` | `Tools/datasets/metafood3d.py` | The ray-caster and the unit check stay; the height priors are left out |
| `tools/field_loop/field_pull.py` (the `devicectl` transport) | `Tools/medata`, in Swift | The same commands and the partial-then-rename copy; everything else is this design |

Not carried: `spike_*.py`, `spike_masks/`, `queue/`, `run_queue.sh`, `adapter_probe.py`, `build_anchor.py`, `build_external_co_stats.py`, `ingredient_mapping_recipe1m.json`, `make_fixtures.py`, the TFLite export, `HarnessCLI`/`HarnessCore`, the rest of `tools/field_loop/`, and `tools/food_db/generate.py`. No app code is carried.

## Components and Interfaces

### Interface required from the estimation pipeline

`Training` depends on `Estimation` and reads only its outputs ([platform 4.9](../platform/requirements.md#4.9)). It needs the following; names are this design's and the estimation design fixes the final ones.

| Need | Used for |
| --- | --- |
| `AttemptRecord`: the attempt's `id` and time; `input`, a `Codable` value holding everything the estimator received, with each binary part (photos, depth, depth confidence) as a named blob whose bytes are kept verbatim, and the camera parameters, poses, tilts, capture path, card corners and any setting that changes an estimate; `modelOutputs`, one per model run, each with its role, the photo it ran on, its source and version, its tensors (name, shape, scalar type, bytes) and its scalar values; `context`, holding the food database's bytes and edition, the estimate order, the food-list version and the build stamp; `result`, one of an estimate ([estimation 8.2](../estimation/requirements.md#8.2)), a refusal with its reason, or an error with its description; and the duration of each stage | 11.2, 12.2 |
| One attempt record for every run of the estimator, and none for a capture refused before it runs | 11.1, 12.1 |
| A meal recorded from an attempt takes the attempt's `id` as its own identity | 11.3, 15.7 |
| `Estimator(models:foodDatabase:order:).run(_ input:) async -> AttemptRecord`, compiled for macOS, whose result depends only on `input`, the model outputs, the food database and the order ([estimation 4.9](../estimation/requirements.md#4.9)) | 8.1, 8.2 |
| `ModelProvider`, the protocol the estimator asks for each model output, with an implementation that loads a model file from a URL on macOS | 8.1, 6.1 |
| `FoodDatabase` as a `Codable` value with its edition, its licence record and its calibration factors, and a way to make a copy with other factors | 7.9, 6.1, 13.4 |
| `FoodList`: version, the ordered channel names (25 solids, 8 liquids, background, unknown food, unsupported liquid) | 4.3, 7.11 |
| Each bundled model's version, food-list version and licence record, read from its metadata keys (below) | 4.1, 2.6 |
| A database request giving, per meal: identity, time, capture path, the on-device carbohydrate total as estimated, and each model's source | 14.1 |
| Read access to a meal's corrections (which food was changed to which, and the author) and its kept remote answer | 15.10 |
| `Estimate.total(by:)`, the carbohydrate total one method's recorded volumes give; for each method worked out, whether it could be chosen; the classes the food finder merged away, from a replay; `HeightGrid` callable on a depth image, a plane and a mask; `RestingSurface.find`, its `plane(through:)` and `StandardVolume.scaledFactor` callable on depth images; `MealDraft.apply(answer:way:by:)`; `AttemptObserver`, to which `AttemptRecorder` conforms; a `ProviderClient` made with its key | 14.1, 14.3, 8.12, 16.3, 16.4, 8.6 |
| From the capture flow, after the result is on screen: one call `AttemptRecorder.record(_:remote:)`, where `remote` gives the model tag and identifier, outcome, latency, cost where reported, and whether the answer supplied the estimate | 11.5, 12.3 |
| From the capture flow, through `AttemptObserver` ([estimation design](../estimation/design.md)): the attempt's input and context before anything runs, each stage as it starts, and a cancellation; and in the `AttemptRecord` the least memory the app had left | 11.8–11.12, 12.8 |
| Meal review, meal detail and, on a refusal, the capture page apply `.noteScreen(_:context:)` with the attempt identity or refusal reason and the estimate as displayed, and their menus present `WeighedMass/` | 10.8, 13.1 |
| The request builder and provider clients of `RemoteEstimation` take the key as an argument and build the request from an attempt record | 8.6, 8.9 |

Replay is exact because the bundle holds each model's output: with the models a bundle names, the estimator is given the recorded outputs and runs no model. Only the arithmetic after the models runs again, on the same code.

### Measurement rules

| Rule | Mechanism |
| --- | --- |
| 1.1 | `benchmark()` takes its truth only as `WeighedRecord`. No report type has a field for a stated amount, a correction or a dataset label as truth. |
| 1.2 | An error is `Double?`. A sample without truth produces no `ScoredMeal`; it is counted in the skip tally and never enters a sum. |
| 1.3 | Every figure type carries `n`. `Verdict.of(candidate:incumbent:n:)` is the only place a verdict is made and returns `notMeasured` below two samples. |
| 1.4 | `SkipTally<Reason>` in `Training/Benchmark`, with `Reason` a closed `CaseIterable` enum per command, prints every case with its count, zero included. `Tools/datasets/skips.py` is the same for Python. A command catches a per-input failure, tallies it and continues. |
| 1.5 | `EstimationLogEntry.modelsBundled` and the index's source columns. Every scoring, derive and comparison query filters on them; `stub` is excluded everywhere, and the phone's Benchmark takes `bundled` only. |

### Datasets and licence records

`Tools/datasets/datasets.py` is the one reader of descriptions; every Python tool calls `require(id, classes=…)` before reading a dataset, and `medata` reads the same files.

| Command | Behaviour | Criteria |
| --- | --- | --- |
| `datasets.py status` | Lists every description as `verified`, `absent`, `not verified` or `checksum mismatch`. An absent dataset is reported and stops nothing. | 2.8 |
| `datasets.py verify <id>` | Hashes each file the description lists and writes `$MEDATA_DATA/<id>/verified.json` with each file's checksum, size and modification time. Exits non-zero on a mismatch. | 2.1 |
| `require(id, classes)` | Refuses when there is no description, when `verified.json` is missing or its checksums differ from the description's, or when a file's size or modification time differs from `verified.json`. Refuses when the description's class list differs from `classes`. | 2.1, 2.2 |

- **Descriptions.** `Tools/datasets/<id>/dataset.json` with `classes.txt` beside it ([Data Models](#dataset-description)). Starting weights are described the same way under `Tools/datasets/weights/<id>.json`.
- **Described datasets.** `foodseg103`, `foodrec2022`, `nutrition5k`, `metafood3d`, `metafood3d_textures` (its meshes' colour images), `vlm_food_benchmark`, `cofid`, `afcd`, `usda_fdc`, `openfoodfacts`, `usda_hg72`, and what the food database's densities and servings are from: `fao_infoods_density`, `metafood3d_nutrition`, `usda_fndds`, `dehais_2017`, `research_branch`, `bda_portion_sizes`, `iuna_portion_sizes`, `food_portion_sizes`. A dataset whose files cannot be downloaded keeps its description and reads as `absent`.
- **Mappings (2.3).** `Tools/datasets/<id>/mapping.json` maps each source class to a food-list name. A source class absent from the map goes to `unknown food`. A tool refuses a mapping whose source-class checksum differs from the dataset's or whose food-list version differs from `Tools/food_list.json`.
- **Food list.** `medata food-list --out Tools/food_list.json` writes the version and channel order from `Estimation`. A package test fails when the committed file differs.
- **Licence order (2.4).** `Tools/datasets/licence_order.json` is a list of ranks, each a list of names: `[["Public domain", "CC0 1.0"], ["Apache 2.0"], ["OGL v3"], ["CC BY 4.0"], ["CC BY-NC 4.0"]]`. A name not in it ranks above all of them and is recorded as written. Starting weights with no description are used and recorded with the licence `not recorded`, which also ranks above all.
- **Licence record (2.5).** `licence.py record(sources)` builds the record from the descriptions; `strictest` is every licence name at the highest rank present. Lineage, the calibration file and the food database each hold one. The food-database command merges the calibration's record into its own (2.6).
- **Carried into the build (2.6).** Core ML user metadata keys `medata.modelVersion`, `medata.foodListVersion` and `medata.licenceRecord` (the record as JSON). The food database holds the record as its `licence` member. `LicenceRecord` is the `Codable` type About reads ([platform 8.4](../platform/requirements.md#8.4)).
- **No refusal on licence.** No tool exits on a licence value. A missing record is handled by the bundling command (2.7).

### Segmenter tooling

All run with `uv run --project Tools`. A run directory is `$MEDATA_DATA/runs/<name>/`.

| Command | Arguments | Output | Criteria |
| --- | --- | --- | --- |
| `segmenter/prepare.py` | `--sources <id>… [--corpus-labels <dir>] [--exclude-label-source <source>…] --split-seed N --out <prepared dir>` | Remapped masks in `train/`, `val/`, `heldout/`; `images.jsonl`; `prepared.json` | 2.1–2.3, 5.2, 15.10 |
| `segmenter/train.py` | `--data <prepared dir> --evaluation-set <id> --run <dir> [--resume] --arch --target-size --epochs --batch-size --lr --loss --class-weighting --photometric-augment --seed --weights <id>` | `checkpoint.pt`, `lineage.json`, `train.log`; `resume.pt` while unfinished | 3.1–3.6 |
| `segmenter/evaluate.py` | `--candidate <run dir> [--incumbent <run dir>] --set <id> [--out <file>]` | A table and `evaluation.json` | 5.1–5.4 |
| `segmenter/export.py` | `--run <dir> --reference-set <id>` | `<run>/export/Segmenter.mlpackage` and `<run>/export/export.json` | 4.1–4.5 |
| `bundle.py` | `segmenter <run dir>`, `reconstruction <run dir>`, `depth-completion <run dir>`, `food-database <file>` or `order <file>` | Files in `Medata/Resources/`, `Config/bundled.json` | 2.7, 4.6 |
| `bundle.py models` | `[--repository <checkout>]` | The recorded models in the checkout's `Medata/Resources/` | 4.8 |

**Training (section 3).**

- **Lineage (3.1).** `train.py` writes `lineage.json` when the checkpoint is saved, then runs the evaluation of section 5 on `--evaluation-set` and writes its figures into the same file. If the leak check fails, the lineage records that and the command exits non-zero with the checkpoint kept.
- **Version (3.2).** `lineage.model_version(sha)`: the first 12 hexadecimal digits of the checkpoint file's SHA-256.
- **Resume (3.3–3.5).** After every completed epoch `resume.pt` is written to a temporary name and renamed. It holds the model and optimiser state, the state of the random numbers, the epoch, the class names, the mapping versions, the prepared set's identifier and image checksum, and every training setting. `--resume` compares these with the arguments before building the model, but for `--device` and `--workers`, and exits naming the first difference. Without `--resume`, an existing `resume.pt` makes the command exit. The lineage records `resumed_from_epoch`. `resume.pt` is deleted after the final save. With a saved checkpoint that has not been evaluated, `--resume` runs the evaluation alone.
- **Progress.** `train.log` gets a line a minute with the step, the loss, the images per second and the expected finish, and one for each completed epoch. A loss that is not finite stops the run, which leaves `resume.pt` at the last completed epoch.
- **Repeatability (3.6).** `--seed` and `--split-seed` are lineage inputs. Two runs with equal lineage inputs are compared with `evaluate.py --candidate A --incumbent B`; every difference is marked against the evaluation set's tolerance.
- **First model.** The first build's segmenter is one run of `train.py` with the recipe named under Carried from `research`. Its version comes from its checkpoint like any other run's.

**Evaluation (section 5).**

- **Figures (5.1).** Food-versus-background overlap, treating every food-list channel and `unknown food` as food; the mean overlap over the food-list classes present in the set; the overlap of each class with 20 or more held-out images. Each figure carries its image count. A class with no held-out image is listed as absent.
- **Leak check (5.2).** `prepare.py` records for every image its SHA-256 and a 64-bit difference hash in `images.jsonl`. Before scoring, `evaluate.py` compares each held-out image with the training images of the prepared set the model's lineage names. An equal SHA-256, or a difference hash within a Hamming distance of 5, fails the evaluation naming both images. `prepare.py` leaves such an image out of `heldout/` by the same rule and counts it, so a set it made passes (decision Q50).
- **Corpus captures (5.3).** Derived labels reach `train/` only from captures the index marks `training`, and `heldout/` only from captures it marks `evaluation`. `medata` leaves `training` captures out of the benchmark, the comparison and remote scoring, tallied as `used for training`.
- **Two models (5.4).** With `--incumbent`, each row holds both figures, the difference and `within tolerance` where the absolute difference is below the set's tolerance for that figure. A figure whose tolerance the set does not state is reported unmarked with `tolerance not stated`. Nothing is gated (decision Q10).

**Export (section 4).**

| Check | Mechanism | Criterion |
| --- | --- | --- |
| Model file | Core ML `mlpackage` with 32-bit weights and arithmetic and a 16-bit input and output ([Q77](decision_log.md)), converted through `torch.export` at the lineage's input side and stamped with the three metadata keys | 4.1, 4.4 |
| Size | The bytes of the package's weight file, reported; no size fails an export | 4.2 |
| Classes | The model's output channels against `Tools/food_list.json`; fails on any difference in count | 4.3 |
| Agreement | Every image of the reference set is preprocessed once and run through the checkpoint and the exported model. Passes when more than 99 % of all pixels take the same class and the largest absolute difference in class score before normalisation is below 0.5 | 4.4 |
| Report | `export.json`, written last, pass or fail, with the checksum of the weight file it describes. An export is made in `<run>/export-unpassed/` and takes the place of `<run>/export/` only when it passes, so one that fails keeps its report there and leaves the last package that passed; the shape models' export does the same. A checkpoint that is not the one its lineage names, or a reference set whose images are not those it was described with, is refused before anything is converted | 4.5 |

The reference set is `Tools/datasets/evaluation/<id>.json` with `"role": "reference"`: 16 held-out images named by checksum.

**Bundling (2.7, 4.6 to 4.8).**

- `bundle.py segmenter <run>` refuses unless `export.json` says `passed` and its weight checksum equals the model's. It copies the model to `Medata/Resources/Segmenter.mlpackage`; the shape models go to `Reconstruction.mlpackage` and `DepthCompletion.mlpackage` the same way.
- `bundle.py food-database <file>` copies it to `Medata/Resources/FoodDatabase.json`.
- Where the model's metadata or the database has no licence record, it prints `<kind> <version>: licence not recorded`, writes the record `{"sources": [], "strictest": [], "note": "licence not recorded"}` into the copy, and bundles it.
- It writes the kind, version or edition, weight checksum and strictest licence to `Config/bundled.json`, and for a model `run`, its run directory relative to `$MEDATA_DATA`. A run directory outside `$MEDATA_DATA` is refused.
- Model packages are git-ignored (`Medata/Resources/*.mlpackage`); the food database and the order are in git ([Q84](decision_log.md)). `bundle.py models` puts each model `bundled.json` records in `Medata/Resources/` from `<run>/export/`, leaves one that is already the same, and removes a package that is not recorded. It refuses an export whose report names other weights than the record.
- `make models` runs it through `Config/scripts/models.sh`, which takes `$MEDATA_DATA`, or else the `data/` of the main checkout, so a worktree finds it too. `make debug`, `make release` and `make dev` run it first. The stub builds (`make debug-stub`, `make test`, `make test-ui`) need no model and do not. A build started in Xcode runs none of this and warns, by `print-bundled.sh`, when `Resources/` is not as recorded.
- `Config/print-bundled.sh` runs as a build phase of the app target and prints one line per entry (`bundled segmenter 3f9c2a71d0be`). It prints a warning when a file in `Resources/` does not match the checksum in `bundled.json`, and names `make models` for a model.

### `Training` module on the phone

```swift
public struct AttemptRecorder: Sendable {
    public func record(_ attempt: AttemptRecord, remote: RemoteSummary?)   // returns at once
    public func recover(_ kept: [UUID]) async                              // at launch (11.10, 11.12)
}

public struct KeptInputs: Sendable {
    public func keep(_ input: CaptureInput, context: AttemptContext) throws
    public func mark(_ name: String, attempt: UUID) throws      // the stage that starts, or `ended`
    public func remove(_ attempt: UUID)
    public func attempts() -> [UUID]
    public func take(_ attempt: UUID) throws -> AttemptRecord   // moves it out of `inputs/`, so it is tried once
}

public protocol CollectedKindStore: DeveloperCollector {
    var kind: CollectedKind { get }             // notes, bundles, logEntries, weighedRecords, spokenRequests (9.1)
    func summary() -> (count: Int, bytes: Int64)   // 9.3
}

public struct NoteStore: CollectedKindStore   { public func save(_ note: Note, screenshot: Data?) throws }
public actor  BundleStore: CollectedKindStore { public func write(_ attempt: AttemptRecord) throws }
public struct EstimationLogStore: CollectedKindStore { /* insert, setBundle, observe list, fetch entry */ }
public struct WeighedStore: CollectedKindStore {
    public func save(_ record: WeighedRecord, in db: Database) throws   // insert or replace (13.5)
    public func record(meal: UUID) throws -> WeighedRecord?
}

public struct BenchmarkKey: Hashable, Codable, Sendable {
    public let path: CapturePath
    public let method: String                   // every figure is for one capture path and one method (14.2)
}
public func benchmark(meals: [ScoredMeal], attempts: [AttemptOutcome]) -> [BenchmarkFigures]
```

The four stores are registered with `DeveloperMode` at launch, so the platform's size, delete-all and delete-for-meal calls reach them (9.4, 9.5). The log entries come before the bundles, so a bundle still being written while everything is deleted finds its log row gone and is not kept.

**Recording an attempt (11.1, 11.5, 12.1).** The capture flow calls `record` after the review or the refusal overlay is on screen. `record` starts a detached utility-priority task and returns. The task:

1. Reads `DeveloperMode.isOn`; when off it removes the kept input and ends ([platform 4.6](../platform/requirements.md#4.6)).
2. Decides the bundle state: `off` when `Capture bundles` is off (9.2); `skipped` when `volumeAvailableCapacityForImportantUsage` is below 1,000,000,000 bytes (11.6); otherwise `pending`.
3. Inserts the estimation-log row with that state, or updates it where `recordMeal` has already made it; where an event with the attempt's identity exists, `meal` is set in the same write.
4. Marks the kept input `ended`, now that the row is there. Where the state is `off` or `skipped`, removes it.
5. For `pending`, asks `BundleStore` to write the bundle, which sets the row to `written` in the database write that puts the file in place. A throw sets it to `failed` and leaves the kept input. Otherwise the kept input is removed.
6. Where a bundle was written, calls `Outbox.publish()` (15.12), in the same background task. For a bundle made at launch the launch's own publish does it.

Every failure is caught, logged with `Log(category: "training")` and goes no further (9.6, product rule 14). A row still `pending` at launch is set to `failed`.

**Kept input (11.8–11.12).** Until the bundle is written, an attempt's photos and depth would be in memory alone, and iOS can end the app for the memory a model takes. The input is therefore on disk first.

| Rule | Mechanism |
| --- | --- |
| Stored before any model (11.8) | The capture flow awaits `AttemptObservers.attemptStarted` before it asks a model host or calls `Estimator.run`. With developer mode and `Capture bundles` on and 1 GB free, `KeptInputs.keep` writes `developer/inputs/<attempt id>.medatabundle`: the bundle the attempt would have if it ended there, made by `CaptureBundle.write` with no `outputs/` entry and a result of the error `interrupted`. The estimate starts when the file is there. |
| Never seen partly written (11.11) | Written to `developer/tmp/` and renamed into `inputs/`. `tmp/` is emptied at launch, and `CaptureBundle` refuses a file that is not what its manifest lists; one refused is removed and logged. |
| How far it had got (11.10) | `developer/inputs/<attempt id>.stage` holds one name, replaced in one step: each stage's as it starts, before it runs, as in the log trail of the [estimation design](../estimation/design.md), `remote` for the remote request included; then `ended`, once the attempt has its log row. It is written only where the input was kept. |
| Removed (11.9) | By steps 4 and 5 above, or on `attemptCancelled`, which the capture flow sends from the cancelled task, after `keep` has returned. `BundleStore.delete(meal:)` removes it with a meal's bundle (9.5), and `deleteAll` empties `inputs/` (9.4). |
| Found at launch (11.10, 11.12) | `AppData.init` lists `inputs/` after `BundleStore.cleanUp`, which makes each `pending` row `failed`, and before a capture can add to it. `recover` then goes through the list off the main actor, by the table below, and the launch's publish comes after. |
| Tried once | `take` first moves the input to `developer/tmp/`, which the next launch empties, so a recovery that ends the app is not begun again. |
| Never in the way (11.11) | A throw from any of these is logged as `input.failed` and dropped. `KeptInputs` is not part of the `BundleStore` actor, so an estimate never waits for an earlier bundle to be written. |

| Log row | Mark | At launch |
| --- | --- | --- |
| none | a stage, or no mark | The attempt was interrupted. The input is read as an `AttemptRecord` with the outcome `failed(kind:)`, whose kind is `interrupted.` and the stage, or `interrupted` alone with no mark, and steps 2 to 6 record it as any other attempt, 11.6 included. The build stamp, food database and order are those it was kept with |
| none | `ended` | Its row was deleted, with its meal or by `Delete collected data`: the input is removed |
| `failed` | any | `BundleStore` writes the bundle, which sets the row to `written`; where step 2 gives `off` or `skipped` the row is set to that and the input removed. Nothing else in the row changes. The bundle has no model output, and its own result is the error `interrupted`, as the phone's masks are gone: the row has the real one |
| any other state | any | The input is removed |

With developer mode off every input found is removed and nothing is written.

A kept input is not counted on the Developer screen, as none outlasts the next launch. The log has `input.kept` with the attempt's id, `bytes` and `ms`, `attempt.interrupted` with its id and the kind, and `bundle.recovered` with its id. An attempt whose input was not kept, for storage or a failure, leaves nothing when the app is ended.

**Bundles (section 11).**

| Rule | Mechanism |
| --- | --- |
| Contents (11.2, 11.3) | One Apple Archive file (LZFSE), `developer/bundles/<attempt id>.medatabundle`, with the entries listed in [Data Models](#capture-bundle). It is built from the `AttemptRecord` alone. |
| Self-contained (11.2) | The food database's bytes and the estimate order are entries, and each model's output is an entry, so replay needs no other file. |
| Immutable, never seen partly written (11.4) | Written to `developer/tmp/`, hashed, then, in one database write, given its `bundle` row with size and checksum, its log row set to `written`, and moved into `bundles/` by a hard link, which fails where a file is already there; a commit that fails takes the file back; where the attempt's log row has gone because its meal was deleted meanwhile, the temporary file is dropped instead. At launch, `tmp/` is emptied and a bundle file with no row is removed, which also clears the bundle of a meal deleted while the app was not running to remove it. No code path opens an existing bundle for writing. A pull copies only bundles the manifest lists. |
| After display, never fatal (11.5) | Started from `record`. `BundleStore` is an actor, so one bundle is written at a time; entries are streamed to the archive one by one from buffers the record already holds. A write still running when the app enters the background continues under a background task; on expiry the temporary file is abandoned and the state is `failed`. |
| Nothing private (11.7) | `AttemptRecord` has no credential, glucose or insulin field, and photos arrive as estimation stores them, with the card blanked ([estimation 4.16](../estimation/requirements.md#4.16)). |

**Estimation log (section 12).** `EstimationLogEntry(attempt:remote:bundle:)` is the one constructor, used by the phone and by replay, so replay reports the same quantities (8.1). The type has no `Data` member (12.4). `leastMemoryBytes` is what `CaptureModel` measured round `Estimator.run` with `LeastMemory` and set on the record; it is absent after an interrupted attempt, in a replay on the Mac and where the system gives no figure (12.8). Method names and per-method volumes are stored as the estimate gives them, keyed by string.

**Recording a meal.** The review passes `MealExtras.writing(attempt:entry:weighed:)` to `MealRecorder.recordMeal` as its `extras`. Inside the one transaction it calls `WeighedStore.save` with the review's `WeighedRecord`, where there is one (13.4), then sets `meal` on the attempt's `estimation_log` row, or inserts `entry` where there is no row, so the row exists and is tied to its meal whichever of this write and the recorder's task runs first. `entry` is made when the attempt finishes and is nothing while developer mode is off; a row already there is tied to its meal in either case, so the cascade reaches it. A weighed record that cannot be saved fails the whole write, and the review keeps it. The log row is written in a savepoint: a failure there is logged and the meal is recorded (9.6). From meal detail the sheet saves through `WeighedStore.save` in its own write.

**Benchmark (section 14).**

| Figure | Definition | Criterion |
| --- | --- | --- |
| Scored meal | A meal on the scoring side of the split with a complete weighed record, an on-device total and every model `bundled`, once for each method worked out for it ([Benchmark by method](#benchmark-by-method)). Truth: the sum of the weighed record's carbohydrate. | 14.1 |
| Group | `BenchmarkKey`: the capture path and the method. | 14.2 |
| Count | Scored meals under the key | 14.2 |
| Mean absolute error | Mean of the absolute difference between estimate and truth, with ± 1.96 × (sample standard deviation ÷ √n) | 14.2 |
| Mean absolute percentage error | Mean of that absolute difference divided by truth, over meals with truth above 0 g, with its own count | 14.2, 14.5 |
| Within ± 10 g | Share of meals whose absolute difference is 10 g or less | 14.2 |
| Completion rate | Of the log's attempts on the key's path with every model `bundled`, the share in which the key's method was worked out and could be chosen, with the number of attempts. A refusal counts as not completed whatever followed it. | 14.3 |
| Fewer than two | Error figures are `nil`; the count is returned | 14.4 |

`BenchmarkModel` observes the weighed, meal and log tables with one GRDB `ValueObservation` and recomputes on every change (14.8). The same observation counts partial records (14.9).

**Outbox and inbox (15.1, 15.2, 15.9).** `devicectl` copies files and runs nothing on the phone, so the phone publishes what a pull needs.

- `Outbox.publish()` runs at launch, after the bundle of each new attempt is written, when the app enters the background, when the Developer mode switch changes and after `Delete collected data` (Q64). After a deletion's commit, `RecordDeletion` has the outbox remove its snapshot and manifest, so no copy a pull may take holds a deleted record; the next publish writes them again. A publish that fails leaves no snapshot.
- With developer mode on it writes a snapshot of the database to `developer/tmp/` through GRDB's backup, hashes it, writes the manifest, then renames the snapshot and then the manifest into `developer/outbox/`.
- With developer mode off it writes a manifest saying so and removes the snapshot.
- `Inbox.process()` runs at launch and on entering the foreground. For each `developer/inbox/pulled-<id>.json` that has a `pulled-<id>.ready` beside it, it deletes every listed bundle whose stored checksum equals the listed one, with its row, then deletes both files. It deletes nothing else.
- The manifest's `developerMode` is a copy for the Mac alone; nothing on the phone reads it.
- `PullFolder` names the folder that holds `outbox/` and `inbox/`, for the phone and for the Mac, and `PullManifest` and `PulledBundles` are the two files' types on both sides.

### App target

| Piece | Design | Criteria |
| --- | --- | --- |
| Developer slot | `Pages/Settings/Developer/TrainingRows`: the `Capture bundles` toggle (`UserDefaults` key `captureBundles`, default true) and one row per `CollectedKind` with its count and size from `summary()`. The count rows show with the switch on or off, like the platform's size row. | 9.2, 9.3 |
| Note affordance | `Pages/Note/NoteWindow`, a second `UIWindow` above the app's, created while `DeveloperMode.isOn`. It passes every touch through except on the affordance and is the key window only while its sheet is open, so the keyboard stays with the page beneath; it is reachable over tabs, pushed pages, sheets and the capture cover and is never in the main window's hierarchy. A pan gesture on the button moves it, kept inside the safe area, and a tap still opens the sheet; the window keeps the place as a fraction of the safe area, so it holds when the phone turns. | 10.1 |
| Screen identity | Each page applies `.noteScreen("<inventory path>", context:)`, which reports it to `NoteScreens`, in the environment, as it appears, changes and goes; the entry sheet reports `Entry/<mode>`. The topmost at the moment of the tap is stored (Q66). | 10.7, 10.8 |
| Screenshot | Taken at the tap, before the sheet is presented: `drawHierarchy(in:afterScreenUpdates: false)` on the main window. The capture page gives a `NoteScreenshotSource` that returns its current camera image, level with the interface. It is drawn to fill the window, as the preview does, and the hierarchy over it with each pixel the lighter of the two, since the page's ground is opaque black. A failure leaves the note without a screenshot and is logged. | 10.2 |
| Note sheet | Presented by the note window, so nothing beneath is dismissed or re-laid out. While open it is registered with the router as `Surface.pageSheet("Note")` holding work, so a link is deferred ([platform 6.10](../platform/requirements.md#6.10)). One text field; `Save` through the shared `SaveButton`, so a failed save keeps the sheet and its text and says so. With a context, a field for whole grams from 0 to 999. | 10.3, 10.8–10.10 |
| Dictation | `Shared/Dictation`, which the entry sheet uses too ([voice](../voice/design.md#dictation-on-the-entry-sheet)): `SpeechAnalyzer` with `SpeechTranscriber` for the locale `SpeechTranscriber.supportedLocale(equivalentTo: en_IE)`, fed from an `AVAudioEngine` tap. Results are appended to the text field as ordinary text. No audio file is created. `AssetInventory` installs the language asset when it is missing. Microphone and speech access are requested on the first use of the dictation control. | 10.3–10.5 |
| Dictation unavailable | Three states shown in the sheet through `PermissionNotice`: access denied (with the route to system settings), language asset unavailable, no supported locale. Typing works in all of them. | 10.6 |
| Weighed mass | `Pages/WeighedMass/`: each of the meal's displayed foods once, with an optional field for whole grams from 1 to 5,000; swipe to remove; `Add a food` presents the food search the change-food sheet uses. Save is disabled until one food has a mass. On meal review it returns the record to the review, which holds it with its unsaved work and passes it to `Record`; on meal detail it saves at once. It opens filled from `WeighedStore.record(meal:)`. Each food is listed as its food in the food database (Q65), and its carbohydrate is its grams multiplied by that food's value. | 13.1–13.6 |
| Estimation log | `Pages/Settings/EstimationLog/`: a list from an observation ordered by time descending, each row with time, result and total; `ContentUnavailableView` titled `No estimates`. The detail renders every member of the stored entry as labelled rows, generated from the entry's own structure, so a member cannot be left out. No edit or delete control. | 12.5–12.7 |
| Benchmark | `Pages/Settings/Benchmark/`: one section per capture path, with a row per method holding the figures above and the completion rate beside the errors, the chosen method's row marked; the figures by tier; the statement of 1.6; the count of partial records; the scored meals newest first, each pushing `MealDetail/`; `ContentUnavailableView` titled `No weighed meals`. | 14.2–14.9 |

### The `medata` tool

`swift run --package-path Tools/medata medata <command>`. Every command prints a table and its skip tally, and writes the same content as JSON with `--out <file>`: each table under its title, as a list of rows keyed by column, and `skipped`, the count for each reason. A report of accuracy ends with the statement of 1.6, which is `statement` in the JSON. Every command takes `--corpus <dir>`. Arguments are read with Apple's `swift-argument-parser` (Q48).

| Command | Arguments | Behaviour | Criteria |
| --- | --- | --- | --- |
| `pull` | `[--bundles] [--remove-pulled] [--device <id>] [--app <bundle identifier>]`, by default Medata | Below | 15.1–15.9 |
| `corpus init` | | Creates an empty corpus with `corpus.json` and the index | 15.3 |
| `corpus remove` | `<attempt>…` | Removes the capture, its notes, its phone runs and every index row joined to it | 15.8, 18.10 |
| `corpus use` | `<attempt>… training\|evaluation\|none` | Sets the capture's use | 5.3, 15.3 |
| `replay` | `[<attempt>…] [--segmenter <mlpackage>] [--reconstruction <mlpackage>] [--depth-completion <mlpackage>] [--bundled] [--units app\|cpu\|neural-engine\|gpu\|all] [--wait <seconds>] [--food-database <file>] [--calibration <file>] [--order <file>]` | Replays the named captures, or all | 8.1–8.3, 8.13 |
| `benchmark` | The options of `replay`, without attempts | Replays every weighed capture and scores it | 8.4, 8.5, 8.13 |
| `compare` | `[--candidate-segmenter <mlpackage>] [--candidate-reconstruction <mlpackage>] [--candidate-depth-completion <mlpackage>] [--candidate-food-database <file>] [--candidate-calibration <file>]`, and the same with `--incumbent-` | Below | 6.1–6.3, 16.8 |
| `remote-score` | `--model <entry of the bundled list> [--offline] [<attempt>…]` | Below; `--offline` reports from kept answers and makes no call | 8.6–8.9 |
| `derive` | `--out <dir>` | Below | 15.10 |
| `notes report` | `[--out <file.md>]` | First a section, `Spoken requests`: the kept spoken requests, the undone and the changed first, as the [voice design](../voice/design.md#what-is-kept-of-a-request) sets it out. Then every note with no attempt, grouped by screen, each with time, text and the path of its screenshot | 15.11 |
| `food-db build` | `--sources Tools/food_db/sources [--calibration <file>] --out <file>` | Below | 7.9–7.11 |
| `food-list` | `--out <file>` | Writes the estimator's food list in its [own form](#food-list-file) | 4.3 |
| `parity` | `[<attempt>…]` | [Benchmark by method](#benchmark-by-method) | 8.11 |
| `phone-run` | `--model <mlpackage or mlmodelc> --as segmenter\|reconstruction\|depth-completion --capture <attempt> [--units app\|cpu\|neural-engine\|gpu\|all] [--mac-units <the same>, default cpu] [--repeat <n>] [--limit <seconds>] [--device <id>]`, or `--clear [--device <id>]` | [Phone runner](#phone-runner) | 18.1, 18.4–18.10 |
| `dataset-samples` | `<dataset id> --out <dir>` | [Further datasets](#further-datasets) | 7.2, 16.1 |
| `outside-check` | `[--model <entry>]` | [Further datasets](#further-datasets) | 2.8 |
| `shape-volumes` | `--predictions <dir> --targets <dir> [--checkpoint <dir>]` | Food volume of each depth image by the estimator's code, with the food mask of the [target](#shape-target) of the same name and from the plane the image itself shows ([how](#shape-volume)). The table `volumes` has a row for each food of each image: `image`, `food`, `volume_cm3` at the image's own scale, `true_scale_volume_cm3`, and `target_volume_cm3` for the target's depth. `--checkpoint` names the checkpoint's depth images of the same names and adds the table `agreement`, a row for each image: `image`, `volume_cm3` and `checkpoint_volume_cm3`, each the sum over its foods, and `agrees`, `yes` or `no` | 16.3, 16.4 |
| `scale-threshold` | `--model <run or host name>` | [Shape models](#shape-models) | 16.6 |
| `order build` | `--previous <file> --out <file>` | [The estimate order](#the-estimate-order) | 16.10–16.15 |

**Pull.** `devicectl` is run one file at a time: `xcrun devicectl device copy from --device <id> --domain-type appDataContainer --domain-identifier rtob.MeData --source <path> --destination <file>`. Each copy lands under a `.partial` name and is renamed when it completes. `<id>` is a name or identifier that `xcrun devicectl list devices` shows; without `--device` it is `$DEVICE`, then `you`, as for `make dev`.

| Step | Behaviour | Criteria |
| --- | --- | --- |
| 1. Manifest | Copies `Library/Application Support/Medata/developer/outbox/manifest.json`. With no manifest, or `developerMode` false, prints `developer mode is off on the phone; nothing copied` and exits 1. A manifest already ingested, of which nothing asked for is missing from the corpus, leaves the corpus untouched and reports zero added. | 15.2, 15.6 |
| 2. Plan | What a stopped pull of an earlier manifest left in `staging/` is added first, by steps 5 to 7 with the snapshot it belongs to, and the rest of its folder becomes this pull's (Q68). Then lists the snapshot, every note not in the corpus and, with `--bundles`, every bundle not in the corpus. Prints the file count and total bytes before any copy. | 15.1, 15.4 |
| 3. Snapshot | Copies it into `staging/<manifest id>/`, checks its SHA-256 against the manifest, runs `PRAGMA integrity_check` and compares the tables it reads with those of its own build. Where the checksum differs, the phone may have published since: the pull starts again from step 1, once. On any other failure, or a second one, it exits 1 and ingests nothing. A snapshot the corpus already holds is not copied again. | 15.5 |
| 4. Files | Copies each planned file into the staging directory, checks its SHA-256 against the manifest, and prints one line per file with its size and the time both took. The pull's last line has the files and bytes copied and the time of the whole pull. A file that fails is deleted and counted. Files already in the staging directory with the right checksum are not copied again, so a second run after an interruption copies only the rest. | 15.4 |
| 5. Ingest | In one index transaction, with steps 6 and 7: verified bundles are linked into `captures/` notes into `notes/`, a note only with its screenshot, and kept spoken requests into `spoken/`; capture, note, log, weighed, correction and remote-answer rows are inserted or replaced by identity; the snapshot replaces `snapshot/medata.sqlite`. The staged copies are removed after the commit, so a pull stopped at any point loses none, and the staging directory when nothing failed. | 15.3, 15.6 |
| 6. Joins | By attempt identity only, which is also the meal identity. A note, weighed record or log entry whose attempt has no bundle in the corpus is kept with `unjoined_reason` `missing bundle`. The count is printed. | 15.7 |
| 7. Deletions | For each index capture marked `recorded` whose `database_id` equals the snapshot's and whose meal is absent from the snapshot: the capture, its notes and its rows are removed, and its identity is printed. Captures from another database identity, and captures never recorded, are untouched. | 15.8 |
| 8. Removal | With `--remove-pulled`, reads the corpus copy of each bundle in the manifest again, writes `pulled-<pull id>.json` listing those whose checksum is the phone's, copies it to `developer/inbox/` with `devicectl device copy to`, then copies the empty `.ready` file. With none to list it sends nothing. | 15.9 |

**Replay.**

- A bundle is opened and each entry checked against the bundle manifest.
- For each model, the bundle's recorded output is used when the requested model is the one the bundle names, by source and version. Otherwise the model file is compiled and run on the Mac through `Estimation`'s `ModelProvider`. A shape model that is neither recorded nor given is none, as in a build without it.
- With every food where it was and no shape model run, the volume step is given its recorded output whole, the points placed from two photos included.
- `--bundled` gives each model in `Medata/Resources` that no option names. `--units` applies to every model given, and `app` leaves each on the units the app runs it on. `--wait` is the limit of each run (8.13). The error of a shape model that fails is printed to standard error.
- The food database is the bundle's own unless one is given. A calibration given replaces every factor of the database in use, and the database then has the edition its content gives.
- An order given is used whatever order the user had set (Q70).
- `Estimator.run` gives an attempt record. An `EstimationLogEntry` is built from it and reported (8.1), in the table `log_entries` with the whole entry in one cell. It has no remote summary, as a replay sends no request. The table `captures` has each capture's status with the reason, the chosen method, the total, the recorded total and the difference. The table `carbohydrate`, printed last, has the largest and the mean absolute difference and the number of captures with one, as `parity` has them.
- With nothing overridden, the replayed carbohydrate total is compared with the total in the bundle's `result.json`. The difference is reported for every capture, and one above 0.01 g, or a different kind of result, is listed as a mismatch (8.2).

| Status (8.3) | When |
| --- | --- |
| `replayed` | The estimator ran and gave an estimate |
| `no estimate` | The estimator ran and gave a refusal or an error, or a shape model run on the Mac gave no answer ([estimation 7.7](../estimation/requirements.md#7.7)): the phone goes on without it, but figures made without it say nothing of the model being judged. `dataset-samples` counts such a dish the same way |
| `missing bundle` | The index has the attempt and the corpus has no bundle for it |
| `not replayable` | The bundle's format is newer than the tool's, an entry is missing or fails its checksum, or a model file given cannot be loaded, which leaves no capture replayable; or the bundle has no segmentation or no food database for the tool's food list, as after an error on the phone or an interrupted attempt, and none is given. With a segmenter given, or `--bundled`, such a capture is replayed |

**Benchmark and comparison.**

- `benchmark` takes the index's captures with a complete weighed record. It tallies as skipped: `partial weighed record`, `stated amount only`, `stub model`, `used for training`, `missing bundle`, `not replayable`, and `written by a build this medata cannot read` for a log entry, a weighed record or corrections in a form its build does not know (8.5, 1.4, 1.5).
- The table `captures` has a row for each capture that was weighed or whose amount was stated, with its status and the reason: `scored`; `fit side`; `no estimate`, for a refusal or an estimate with no carbohydrate total; `no weighed carbohydrate`, where a weighed food has no value to score against; or the reason it was skipped.
- It builds `ScoredMeal` values from the replays and `AttemptOutcome` values from the corpus's log entries, every logged attempt of the path included, and calls the phone's `benchmark()` (8.4). Truth is the carbohydrate the weighed record stores, worked out with the edition stored on it (13.4), and is never worked out again from another edition.
- The tables are `figures`, by path and method, `tiers`, `depth_agreement` and `foods_missed`. Each row says in `models` whether it is of `bundled` or of `host` models. A meal is a host's where a model that its replay used was one.
- `compare` runs the same captures twice. The incumbent defaults to the files in `Medata/Resources/`, and the candidate to the incumbent's for whatever it is not given; a food database given brings its own factors. Both sides run their models on the Mac, so the two are measured on the same footing: no output the phone recorded is used, and a shape model that a side does not have is none (Q73).
- It reports every figure for both sides with the difference, one figure to a row, the completion rate being of the captures replayed. The verdict compares the mean absolute carbohydrate error of the estimates each side shows, those of its chosen method, over the captures both sides estimated, on either path: `worse`, `not worse`, or `not measured` below two (6.2, Q73). The exit status is 0 for every verdict, and `bundle.py` reads no comparison (6.3).

**Remote scoring.**

- Every capture that is not marked `training` and was not made with a stub is replayed with the incumbent order, which is `Medata/Resources/estimate-order.json` or the default order, and the request is built by `RemoteEstimation` from the replayed attempt, as the phone builds it. A refusal the phone sends a photo after is sent the same way, with no volumes and so no method.
- The answer is kept at `remote/<attempt>/<model identifier>/<request checksum>.json`, with the request body, the method whose volumes it carried, the phone's record of a request (latency, the token counts the provider reports, the answer's text and how the request ended) and the answer where it is valid. The request checksum is the SHA-256 of the body, whose keys are sorted so that the same request gives the same bytes. An existing file is read and no call is made (8.8).
- A capture has one kept answer for a model: a new call's answer takes the place of every other (Q78). No provider reports a cost, so `remote_scores.cost` and the report's `cost_per_call` are empty, and the report gives the mean token counts.
- The key is read from `ANTHROPIC_API_KEY` or `OPENAI_API_KEY` before a capture is read and passed to the client as an argument; without one the command ends with an error. The kept file holds the body only, never headers, and no report type has a member for a key (8.9).
- The table `figures` gives, for each capture path and each way, beside the on-device figure for the same captures: the mean absolute carbohydrate error over weighed captures on the scoring side (7.6). The table `naming` gives, of the foods the user changed to one of the food list (Q60) on captures not on the fit side, the share whose closest food-list name in the answer equals the user's choice, beside the share the phone named so. The table `answers` gives the share of invalid answers, the median latency and the cost per call where reported (8.6).
- Verdict: `eligible`, `not eligible` or `not measured`, by `Verdict` (8.7).
- `--offline` makes no call. It marks `rescore` each kept answer whose method is no longer the one chosen, lists them in the table `rescore`, and reports from the others (8.10).

**Derive.**

| Output | Form | Source |
| --- | --- | --- |
| `labels/<attempt>/photo.png` | The top-down photo's pixels as the phone's models are given them: sRGB, in the sensor's orientation (Q75) | |
| `labels/<attempt>/mask.png` | 8-bit, one channel, the photo's size: the food-list channel of each labelled region, 255 elsewhere | Regions are the bundle's detected foods; after a refusal, the areas inside the outlines of the answer that became the meal, the largest painted first. One whose food is not in the food list (Q60), or that the user removed, is not labelled |
| `labels/<attempt>/label.json` | Capture, use, food-list version, the refusal's reason where the phone refused, and for each region its class and source: `capture`, `use`, `food_list_version`, `refusal_reason`, `regions` [{`class`, `source`}] | `user` where the user chose the food, `Keep` included; the remote model's identifier where a kept answer named it, applied or not; `weighed` where the weighed record gives the food the meal shows a mass. Where two apply, `user` wins, then `weighed` |
| `shape/<attempt>/photo.png` | As in `labels/` | Captures with usable depth |
| `shape/<attempt>/shape.tensors` | A tensor file: `depth`, `food`, `plane` and `lens` as in a [shape target](#shape-target), and `confidence`, `uint8`, the sensor's 0 to 2 for each distance and 0 where there is none | The sensor's depth; the food mask and resting plane of the capture |
| `shape/<attempt>/shape.json` | `capture`, `use`, `food_list_version` | |
| `calibration-samples.jsonl` | One [line](#calibration-sample) per weighed food of the food list (Q60): capture, use, its side of the calibration split, source `weighed`, food, grams, capture path, and the food's volume before any factor under every key the capture's log entry recorded | A partial record gives lines only for the foods it weighs. Two rows of one food are one line, or none where only one of them was weighed. A food added by hand, or of a refused capture, has no volume |

A run replaces what an earlier one wrote to the folder. A capture with a relabel, a kept remote answer or a weighed record and no bundle is tallied `missing bundle`; its calibration samples are written all the same, from its log entry. `prepare.py --exclude-label-source` drops regions by source, setting them to 255, and records the excluded sources in `prepared.json` and so in the lineage.

**Food database (7.9–7.11).**

- **Inputs.** The committed tables in `Tools/food_db/sources/`: `composition.csv`, `densities.csv`, `servings.csv`, each row naming its food, value, source dataset and source record; a density whose source names no record leaves that cell empty. `groups.csv` and CoFID's workbook, for the further foods. The dataset descriptions those rows name. Optionally a calibration file.
- **Output.** One JSON file: the foods in food-list order, then the further foods by name, encoded by `Estimation`'s `FoodDatabase` type, with the members `edition`, `food_list_version`, `sources` (each source table's dataset identifier and version), `calibration` (the calibration's lineage, or absent) and `licence`.
- **Byte-identical (7.10).** Sorted keys, foods in the order above, every other list sorted by identifier, shortest round-trip number text, UTF-8, line feeds, a final newline. The file holds no time, path, host name or tool version.
- **Edition (7.9).** The first 12 hexadecimal digits of the SHA-256 of the file as written with `edition` set to the empty string.
- **Failures (7.11).** Exits non-zero when the foods differ from `FoodList`, when a calibration is given whose `lineage` lacks any member the calibration format requires, when CoFID's workbook is absent, when `groups.csv` has no row for a record's group, when two foods would have one name or identifier, when a row of `servings.csv` names a food the database does not hold, repeats one or lacks a weight or its record, and when a dataset a row names has no description or a file that differs from it (2.1).
- **Printed.** Each food of the food list with its density, carbohydrate and energy; for each CoFID group, how many of its records became further foods and how many were left out; then one line for each check with its count, zero included: datasets absent (2.8); datasets here whose records nothing looks up; cited records the dataset does not hold; values whose row names no record; foods whose row is not a served form; foods whose factors were set to 1 (7.8).

### Further datasets

| Identifier | What is read | Reader | Mapping |
| --- | --- | --- | --- |
| `nutrition5k` | Overhead colour and depth of each dish, and its ingredient masses | `Tools/datasets/nutrition5k.py`, from `archive/research:tools/nutrition5k/` | Ingredient to food-list name |
| `metafood3d` | Scanned meshes, with the colour images of `metafood3d_textures` | `Tools/datasets/metafood3d.py` and its renderer, from `archive/research:tools/metafood3d/` | Category to food-list name |
| `vlm_food_benchmark` | Photos and each food's weighed grams | `medata outside-check` | Food to food-list name |
| `cofid`, `afcd`, `usda_fdc`, `openfoodfacts`, `usda_hg72`, `fao_infoods_density` | Records the food database's source tables cite | `medata food-db build` checks each cited record exists | None |

Facts the readers rely on, measured on `research` (`docs/agent-notes/research-branch-evidence.md`):

- Nutrition5k depth is in units of 10⁻⁴ m. A dish whose median depth is outside 250 to 500 mm is skipped as `depth out of band`, which catches early dishes stored ten times too small. Values above 400 mm are set to no reading. No camera calibration is published, so every dish takes fx = fy = 617, cx = 319.5, cy = 239.5 at 640 × 480, recorded in the dataset's description. These count a pixel's centre at its index; a target's lens adds a half to cx and cy.
- A Nutrition5k plate was photographed again as each food was added, each time as a dish of its own. The dishes in the order of their names, which are times, are of one plate for as long as each holds everything the one before it did.
- MetaFood3D's `.obj` files are in metres, z up, with the lowest point on the ground. A mesh whose largest extent is outside 10 to 400 mm is skipped as `unit check`. A face more than 20 mm outside all but the outermost 0.1 % of the mesh's surface, along any axis, is a stray speck and is left out; ten scans have some. Depth is rendered from above at 350 mm by the ray-caster onto a flat plane, the mesh in the pose it was scanned in, with the mesh's volume as truth. A scan of food in a bowl holds the bowl. Its videos are not read.

`medata dataset-samples <id> --out <dir>` turns each usable dish or render into the estimator's input (photo, depth with every reading at the highest confidence, lens parameters, a downward pose) and runs the estimator on it, so that every volume used in a fit or an evaluation is the phone's own (7.2). It writes `calibration-samples.jsonl` in the form `derive` writes it, with the dataset's identifier as source, and tallies its skips.

- `Tools/datasets/samples.py <id>` reads the dataset and gives each dish on its standard output: a line of JSON with its name, its grams by food-list food (`unknown_food` for what is of none), the lens and the size, then the photo's bytes and the depth image's distances in millimetres. The command runs it and measures one dish at a time.
- There is a line for each food of the food list on the dish. On a dish of one food, all that the estimator finds is that food, whatever the segmenter calls it. On any other, a food's volume is that of the regions the segmenter gives its name, and a food it does not name has none (Q76).
- The weight of a MetaFood3D object is the workbook's (`metafood3d_nutrition`).
- Every dish on a plate with a dish of Nutrition5k's published test split is left out (7.6).
- The models are the build's, and a build with no segmenter is refused.

`medata outside-check --model <entry>` scores `vlm_food_benchmark` and reports it apart from every corpus figure: the share of weighed foods the segmenter named, and for a remote model the share it named and its error in grams, each with its count (2.8). Each photo is run through the estimator as a capture of one photo with no depth, with the build's models, and a remote model is sent the request the phone would send of it. A weighed food counts where the mapping gives it a food of the food list; a model has named it where an answer's closest food is that one, and its error is the answer's grams for that food less the weighed grams. No answer is kept (Q79).

### Calibration

`Tools/calibration/fit.py --samples <file>… --densities Tools/food_db/sources/densities.csv --out <calibration.json>` (Python with NumPy; no random numbers).

| Step | Rule | Criterion |
| --- | --- | --- |
| Samples | Lines from `derive` (corpus captures) and `dataset-samples` (datasets), each with a food, its weighed grams and its volume under every method. Only lines on the fit side of the split are fitted; the scoring side is read for the report alone. A dataset's published test split is never passed in. | 7.2, 7.6 |
| Split | A corpus capture with a complete weighed record is on the fit side when the first byte of SHA-256(`calibration-split-1:` + attempt identity) is even, otherwise on the scoring side. A partial record is on the fit side. The side is written to the index when the capture is first pulled and never changed, so a record completed later keeps it. The index stores the side (15.3). | 7.6 |
| Model | For a corpus line, `ln(M ÷ (V × ρ)) = a[method] + b[class] + c[class, method]`. For a dataset line, `= b[class] + d[dataset, method]`. | 7.3, 7.14 |
| Shrinkage | Least squares with a quadratic penalty on every effect: the effects minimise Σ residual² ÷ σ² + Σ a² ÷ 0.5² + Σ b² ÷ 0.5² + Σ c² ÷ 0.25² + Σ d² ÷ 1². σ² is fixed at 0.09. An effect with few samples stays near zero because the penalty outweighs them. | 7.3 |
| Totals | A line that gives only the total mass of several classes (`foods` in place of `food`) enters as `ln(M_total) = ln Σ V × ρ × e^(effects)`. The system is linearised about the current effects and solved 20 times from zero. | 7.4 |
| Factor | `e^(a + b + c)` for each class and method with at least one corpus or dataset line for the method; a method with no line has no factors. A class with no line of its own has its method's effect. | 7.1, 7.3 |
| Standard error | Of the factor's logarithm: √(lᵀ H⁻¹ l), where H is the penalised normal matrix and l picks out a + b + c. `calibrated` at 0.15 or less. | 7.1, 7.5 |
| Device-verified | The same fit on corpus lines alone. Marked when the factor is `calibrated`, the class and method have five or more weighed corpus captures, and `e^(difference ± 1.645 × the corpus-only standard error)` lies within 0.90 to 1.10. | 7.7 |
| Offset report | A second fit, `M = f × ρ × (V + o)`, by 20 Gauss-Newton steps from the factors above with `o` penalised toward zero at 20 cm³. A dataset's line has no offset, and `V + o` is taken as no less than 1 cm³. The report gives the mean absolute mass error of both forms on the scoring side for each method, and that with each width halved and doubled. The offset is not written to the calibration file. | 7.13 |
| Density | Each factor row records the density it was fitted with. `food-db build` sets a class's factors to 1, `uncalibrated`, when that differs from the database's, and prints the class. | 7.8 |
| Repeatable | Lines are sorted by source and identity before the fit; all arithmetic is 64-bit. | 7.12 |

The four penalty widths and the offset's are starting values (Q43).

### Food database sources

| Rule | Mechanism | Criterion |
| --- | --- | --- |
| Source order | `composition.csv` holds, for each food, one row per source that has it, each naming the source record. `food-db build` takes the row of the first source in the order CoFID, AFCD, USDA FoodData Central Foundation Foods, SR Legacy, Open Food Facts; a value that row leaves empty comes from the next source that has it. Its values are those the [estimation design](../estimation/design.md#mass-carbohydrate-and-the-food-database) describes. | [estimation 5.4](../estimation/requirements.md#5.4) |
| Carbohydrate convention | Each row states how its source expresses carbohydrate: `monosaccharide` (taken as it is), `by_weight` with starch and sugars given (starch × 1.10 + disaccharides × 1.05 + monosaccharides), or `by_difference` with fibre and sugars given (what is left after the fibre and the sugars is the starch, then the `by_weight` rule). The parts are the columns `starch_g`, `disaccharides_g` and `monosaccharides_g`, which the table has once a row needs them. The conversion applied is written to the value's `conversion`. A row that lacks the parts its rule needs is refused, naming the food. | [estimation 5.4](../estimation/requirements.md#5.4) |
| As served | Each row names the form of the food the record describes (`boiled`, `raw`, `as sold`). The build prints every food whose row is not a served form: `dried`, or `raw` for a food that is not eaten raw (the fruit, `salad_leaves`, `tomato`, `cucumber`, `pepper` and `onion` are). A food no source holds as served has several rows of one source, each with its `grams`; the build mixes them by weight, to one decimal place, and the source names each record and its weight. `cordon_bleu` is veal schnitzel, ham and Emmental in the weights of FNDDS food code 27135150 (`usda_fndds`). | [estimation 5.4](../estimation/requirements.md#5.4) |
| Density | `densities.csv` holds either a density with its source, or a measure: grams, the measure's volume in millilitres and the source record. The build divides. A US cup is 236.6 ml, a tablespoon 14.79 ml and a cubic inch 16.39 ml. The column `name` says what the record is and is not read by the build. | [estimation 5.5](../estimation/requirements.md#5.5) |
| Density record | The first of: an FAO/INFOODS or USDA FoodData Central entry for the food, in the form nearest its composition record; the middle weight ÷ volume of MetaFood3D's weighed and scanned objects of the food; the entry of the food most like it, marked `the nearest food with a density` in `name`. | [estimation 5.5](../estimation/requirements.md#5.5) |
| Further foods | `groups.csv` holds, for each CoFID group, the rows that decide what becomes of its records. A row names a `group`, which stands for those beneath it too (`J` for `JA`) and is empty for every group; phrases in `words`, of which a record's name holds one as whole words, or none for the rest of the group; a `kind`, `solid`, `liquid` or `left out`; and either `like`, the food list's foods whose middle density the records take, or a density of their own in the columns of `densities.csv`. The first row that fits a record decides. A record with no value for carbohydrate, energy, protein or fat is left out. Values are CoFID's to two decimal places, with `Tr` as 0 and `N` as none; doubled spaces in a name become one. | [estimation 5.3](../estimation/requirements.md#5.3), [5.5](../estimation/requirements.md#5.5) |
| Alcohol and traces | CoFID's column `X`, in g per 100 g, is written to a food's `alcohol` where it is above 0; `Tr` and `N` there give none. The carbohydrate of a record with alcohol whose cell is `Tr` is 0 with `trace` true, and no other value is marked. A food of the food list takes both from the CoFID record its carbohydrate is from; one mixed from several records takes neither. `checks` lists the foods marked. | [lookup 2.8](../lookup/requirements.md#2.8), [2.9](../lookup/requirements.md#2.9) |
| Serving record | `servings.csv` holds one piece in the weight of the Irish Food Portion Sizes Database, or a piece, spoon or handful in the BDA's where that has no piece, or a named portion of USDA FoodData Central where neither has one. A row's food is the food list's or a further food's identifier (`cofid_11_738`). The columns `usual_grams`, `usual_dataset` and `usual_record` hold the *usual serving*, the median weight adults eat at once in the Irish database, or one piece for a food eaten whole; a row may hold these alone. Every weight names its record. A record of FoodData Central ends with its portion (`SR Legacy 11529, medium whole (2-3/5" dia)`), and the build reads the weight from the dataset's file. A food with no unit is stepped in grams. | [estimation 5.6](../estimation/requirements.md#5.6), [lookup 2.2](../lookup/requirements.md#2.2) |

### Benchmark by method

| Element | Design | Criterion |
| --- | --- | --- |
| Key | `BenchmarkKey(path:method:)`, with the method always set. | 14.2 |
| Scored meal | One per meal and method worked out for it: the estimate is `Estimate.total(by: method)`, the carbohydrate total that method's recorded volumes, factors, densities and compositions give with no correction and no remote answer; the truth is the weighed record's stored carbohydrate. The row for the meal's chosen method is marked. | 14.1 |
| Completion | Of the log's attempts on the path with every model `bundled`, the share whose entry lists the method as worked out and able to be chosen. | 14.3 |
| By tier | A second grouping, `(path, tier)`, over the chosen method's scored meals: count, mean absolute error, share within ± 10 g. The tier is the one the phone gave its own estimate, worked out from the recorded order, total and confidence, because a remote answer applied to the meal replaces the recorded one ([estimation 6.4](../estimation/requirements.md#6.4)). | 14.10 |
| Foods missed | `medata benchmark` joins each weighed record, a partial one and one on the fit side included, to its estimate. A weighed food is joined to every row of it. It is `unknown` when every estimated row of it was `Unknown food`, reported under the name the user gave; `not in the food list` when the user changed a row to it and the list does not hold it; `merged` when the replayed food finder reports its class merged into another; `not detected` otherwise. Each line has captures, weighed grams and carbohydrate, ordered by carbohydrate. | 8.12 |
| Depth agreement | Over corpus captures with usable depth: count, how many of them have a scale factor, which needs a reconstruction model, and of those the median of the recorded factor and the share within 10 % of 1. | 16.7 |
| Statement | Every report, on the phone and from `medata`, ends with `Meals were weighed when the developer chose to, not on days fixed in advance.` | 1.6 |

The split is a function of the attempt identity alone (`CalibrationSplit.side`, in `Training/Benchmark`), so the phone and `medata benchmark` score the same meals: those on the scoring side (7.6, 8.4). The phone's screen also shows how many complete weighed records are on the fit side.

**Remote scoring in two ways (8.6, 8.7, 8.10).** One kept answer is applied twice through `Estimation`'s `MealDraft.apply(answer:way:by:)`, `whole` and `named`, and each is scored and given its verdict. The kept file records the method whose volumes the request carried. When the incumbent order chooses another method for that capture, the row is marked `rescore`, listed by `remote-score`, left out of `order build`, and replaced when the command next runs online.

**Parity (8.11).** `medata parity [<attempt>…]` runs each bundle's inputs through the bundled model files on the Mac and reports, per model and capture, the largest and the mean absolute difference from the recorded output, and the difference between the two carbohydrate totals; then the same over all captures, with each model's version and the compute units it was run with, which are the app's.

- The segmenter's values are its scores for every photo; a shape model's are its distances in millimetres. Each figure states how many values it is from.
- An output is compared when the build has the model it is of, by source and version. Any other is counted as `output of a model that is not the build's` and stays in use for the total (Q69).

### Shape models

`Tools/shape/` holds one set of commands for both models, selected by `--kind reconstruction` or `--kind completion`.

| Command | Does | Criteria |
| --- | --- | --- |
| `shape/prepare.py --kind reconstruction\|completion --sources <id>… [--corpus-pairs <dir>] --split-seed N --out <dir>` | Builds a [set of shape pairs](#shape-pairs): the top-down photo, for `completion` the coarse depth, and the target, which is the measured depth image, its mask of readings, the food mask and the resting plane. A dataset with no mask of its own (Nutrition5k) takes as food every pixel more than 3 mm above the plane fitted to the plate, which is the plane most of the readings lie within 3 mm of, refitted to those by least squares. All images of one plate, one scanned object or one corpus capture go to one split: Nutrition5k's published test split is held out, MetaFood3D is split by the seed as the segmenter's photos are, and a capture goes by its use. Writes `images.jsonl` with the hashes the leak check reads, and leaves out a held-out copy as `segmenter/prepare.py` does. | 16.1, 16.5, 16.13 |
| `shape/train.py --kind reconstruction\|completion --data <dir> --evaluation-set <id> --run <dir> --start <weights id> [--resume] [--input-size WxH] --epochs --batch-size --lr --seed` | Fine-tunes the named starting weights. The loss is the absolute error of height above the target's plane, in metres, over food pixels with a reading, plus, for `reconstruction`, the absolute error of log distance over all pixels with a reading, which is what teaches scale. The target is taken at the pixels of the model's input, each from the nearest of its own. Lineage, version, resume and repeatability are the segmenter's code (3.1 to 3.6). | 16.1 |
| `shape/evaluate.py --candidate <run> [--incumbent <run>] --set <id>` | Writes each model's depth images for the held-out set and calls `medata shape-volumes`. Reports mean absolute and mean signed percentage error of food volume against `target_volume_cm3`, overall, for each source of the set, the corpus among them, and per class with 20 or more samples, at the model's own scale (`volume_cm3`) and at the true scale (`true_scale_volume_cm3`); for `completion` at the true scale alone. An image's volume is that of all its foods, and a food with no measured volume is left out. The leak check and the two-model table are the segmenter's. | 16.4, 16.5 |
| `shape/export.py (--run <dir> \| --published <weights id>) --reference-set <id> [--scale-threshold <report>] [--input-size WxH]` | Writes the Core ML package to the estimation design's contract: inputs `image` and, where the network takes it, `focal`; output `depth` in metres and, for `reconstruction`, `reliability`. Stamps the version, the licence record and, for `reconstruction`, `medata.scaleThreshold`. Reports the weights' size. Fails unless `medata shape-volumes --checkpoint` gives every reference image a row in `agreement` that says `yes`. Reports beside it each image's `target_volume_cm3` and the mean absolute and mean signed percentage error of the package's volumes against it, which fail nothing: agreement alone does not show a checkpoint that is as wrong as its package. `--published` exports starting weights as they are, with the same reference check against those weights run on the Mac; `$MEDATA_DATA/<weights id>/` is their run directory. `--scale-threshold` takes the report `medata scale-threshold` wrote; without it the stamp is 2, which no capture reaches. `--input-size` sets the package's fixed input, for a model too slow or too large at its own: 1008x756 for Prompt Depth Anything and 1536x1152 for Depth Pro (Q62), 1024x768 for Depth Pro 2; a run's model is exported at the size it was trained at. A `completion` package has 32-bit weights and arithmetic and a 32-bit `prompt` and `depth`, and its check runs on the CPU alone, as the app runs it ([Q82](decision_log.md)); a `reconstruction` package is in 16 bits for Depth Pro as published, and in 32 for a trained one and for Depth Pro 2 ([Q91, Q93](decision_log.md)), and is checked on the CPU alone too ([estimation Q71](../estimation/decision_log.md)). | 16.2, 16.3, 16.13 |
| `medata scale-threshold --model <run or host name>` | Below. Its result is what `export.py` stamps. | 16.6 |
| `bundle.py reconstruction <run>`, `bundle.py depth-completion <run>` | As for the segmenter: a passing report is required, the build prints the version, and the package stays out of git. | 4.6 to 4.8 |

**Gaps in the prompt (Q61).** The completion network takes every pixel of its prompt as a reading. Its form in `shape/networks.py`, which training, evaluation, the export and its checkpoint all run, first gives each pixel with no positive, finite distance the mean of the readings in the smallest area that has any: of 2 × 2 pixels, 4 × 4 and so on up to the whole map, drawn bilinearly between the areas' centres. Readings are unchanged. With no reading at all the depth is infinite at every pixel, which the app takes for none.

**Reliability.** A trained reconstruction model has a second output head, trained with the scale term's own error as its target: `reliability = e^(−predicted |ln(scale error)|)`. The error of an image is the mean over its readings of the absolute difference in log distance. The head reads the model's depth, as the mean of its logarithm in each of 8 × 8 areas, and the absolute logarithm of the model's focal length over the phone's; the depth learns nothing from the head's loss ([Q83](decision_log.md)). Depth Pro has no such head; `shape/export.py --published` wraps it so that the package itself gives `1 − |f_model − f_phone| ÷ f_phone`, floored at 0, from the focal length the model estimates and the `focal` input, and the host gives the same. Depth Pro 2 estimates no focal length of its own, and its reliability is 0; it is exported as published and not trained here.

**Scale threshold (16.6).** Over corpus captures with usable depth whose use is not `training`, `medata scale-threshold` replays each with the model and takes its reliability and the ratio of its `own` volume to its `scaled` volume, summed over foods. For each distinct reliability value `t`, ascending, `n` is the captures at or above `t` and `k` those among them whose ratio is outside 0.8 to 1.2. The threshold is the first `t` whose exact one-sided 90 % upper bound on `k ÷ n` (Clopper-Pearson) is 0.10 or less; with none it is 2, which no capture reaches. The report's table `scale_threshold` has one row: `threshold`, `captures`, which is `n`, and `share`, that of all captures that reach it. The table `captures` has the reliability and the ratio of each capture measured, and `model` the model's version.

- **The model (Q74).** `--model` is a run's folder or the identifier of published weights, whose exported `Reconstruction.mlpackage` runs on every capture. Any other name is that of a model a host served, alone for the newest version in the corpus or with its version; its threshold comes from the captures made with it, by the output each bundle holds. A name that is neither ends the command, as does a file that cannot be loaded.
- **Skipped (1.4).** `used for training`, `stub model`, `not made with the model` (for a host's), `missing bundle`, `no usable depth`, `not replayable`, and `no volume to compare`, where no food has a volume by both methods.

**Comparison (16.8).** `medata compare` takes `--candidate-reconstruction` and `--candidate-depth-completion` as it takes a segmenter.

**Reconstruction pairs from the corpus (15.10).** `derive` writes, for each capture with usable depth, `shape/<attempt>/` with the photo and one tensor file holding the sensor's depth, its confidence, the food mask, the resting plane and the lens parameters. In a pair the distances at the highest confidence are the readings, and the coarse depth of a `completion` pair is the sensor's depth as it is, which is what the phone gives the model.

No command trains a model that predicts mass or carbohydrate directly (16.9 permits one; none is built).

### The estimate order

Built after the first working build (Q42). `medata order build --previous <estimate-order.json> --out <file>` writes the file the estimation design defines.

| Step | Rule | Criterion |
| --- | --- | --- |
| Scores | Replay works out every method on every capture (`StandardVolume` always does), so each weighed capture on the scoring side gives an absolute carbohydrate error for every entry it allows: each method, each blend, and each remote entry with a kept answer not marked `rescore`. The replays use the previous order, or the default order, whatever order the user had set, and a kept answer is used only where its method is the one that order chooses for the capture. A capture made with a stub is left out; one made with a model host is used. | 16.10, 16.12 |
| Start | The previous file's order for the path, or the default order; entries the build carries that it lacks are appended in the estimation design's method order, then blends, then remote entries by model identifier. | 16.10 |
| Promotion | Entries are taken in starting order from the second. An entry moves up one place when the test against the entry directly above passes, and is tried again against its new neighbour; it stops at the first failure. | 16.10 |
| Test | Over the captures scored by both, at least 30: `d` is the lower entry's error minus the higher's on each capture. The statistic is the mean of `d`. The differences are taken in the order of the captures' identities. 10,000 times, each `d` is negated or not by the next bit of SplitMix64, started again from seed 0 for every pair, the bits of each of its values taken from the lowest and a set bit negating, and p is the share of those means at or below the observed one, counting the observed. The lower entry moves when p < 0.05; otherwise the pair is `unresolved`. | 16.10 |
| Blends | For each pair of methods with 30 or more shared captures on a path, a blend with the weight, in steps of 0.05, that gives the lowest mean absolute carbohydrate error; where two weights are level, the one that gives the first method less. Its name is the two methods' names in the method table's order, joined by `+`. Its total on a capture at each weight is the estimator's own ([estimation 4.22](../estimation/requirements.md#4.22)). Its error on each capture, and its estimated total for the bound, use the weight fitted without that capture. A blend of the previous order keeps its place with the weights fitted now, and goes where the pair has fewer than 30 (Q81). | 16.14 |
| Bounds | For each entry with nine or more scored captures whose estimated total is above 0 g: the ⌈0.9 × (n + 1)⌉-th smallest of |error| ÷ estimated total. | 16.15 |
| Report | Per path and entry: place, n, mean absolute error with its 95 % interval; per pair tested: shared captures, mean difference, p, and `moved` or `unresolved`; each bound with its n; each blend with its weights and its shared captures. | 16.11 |
| File | Both capture paths, each with its entries and, where it has some, its bounds. `version` is the first twelve digits of the SHA-256 of the paths as written, so the same corpus gives the same bytes (Q80). | 16.10 |
| Bundling | `bundle.py order <file>` copies it to `Medata/Resources/estimate-order.json` byte for byte and records its version and checksum; the build prints `bundled order <version>` and, for each path, a line `bundled order <path>:` with its entries in order, a blend followed by its weights and an entry by its bound. | 16.11 |

### Model host

`uv run --project Tools host/serve.py --reconstruction <run dir or weights id> [--completion <run dir or weights id>] [--segmenter <run dir>] [--port 8791]`.

| Rule | Mechanism | Criterion |
| --- | --- | --- |
| Serves | One route, `POST /v1/shape`, the request the estimation design defines. It runs each named model on the request's top-down photo, depth and lens parameters. | 17.1 |
| Answer | Multipart: a JSON part naming each model's role, name, version and, for the reconstruction, its reliability and scale threshold; and one tensor file per output in the bundle's tensor format, depth in metres at the model's output size. A run directory's name is its folder's and its version its lineage's; published weights take their identifier and the first 12 digits of their file's SHA-256. The scale threshold is the one in the model's `export/export.json`, or 2 with none. Each model runs as its checkpoint in the form its package has (`shape/networks.py`), on the photo prepared as the app prepares it. With no `depth` part nothing is completed. A request that cannot be read is answered 400. | 17.2 |
| Local network | Binds to each of the Mac's IPv4 addresses in 10/8, 172.16/12, 192.168/16 and 169.254/16, and to no other, and prints each with the port as the address to type into the phone. With none it ends. | 17.1 |
| Licence | At start it prints each model's strictest licence, or `<name>: licence not recorded`, and serves either way. | 17.3 |
| Keeps nothing | Request bodies are held in memory for the request and never written; the photos are decoded in memory (`pillow-heif`). The access log holds the time, the sizes and the duration only. | 17.4 |
| In the corpus | The index's source columns hold `host` for such an attempt. The phone's Benchmark and its completion rate take attempts with every model `bundled`; `medata benchmark` reports `host` attempts as their own group; replay runs them with any model given. | 17.5 |

### Phone runner

A model file goes from the Mac to a small app on the phone, runs there through the app's own model wrappers, and its figures come back. `PhoneRun` does the run and is tested on the Mac; the app is a shell over it.

`make phone-runner` builds `Tools/PhoneRunner/PhoneRunner.xcodeproj` and installs it on the phone `DEVICE` names, as `make dev` does for Medata. It is a Release build with the bundle identifier `rtob.MeData.PhoneRunner`, no App Group, no Keychain group and no entitlement that changes its memory, as Medata has none (18.2, 18.3). `make phone-runner INCREASED_MEMORY=1` signs it with the entitlement `com.apple.developer.kernel.increased-memory-limit` as well. Its Info.plist says which it is and has the build stamp ([platform 5.1](../platform/requirements.md#5.1)).

```swift
public struct RunRequest: Codable, Sendable {
    var run: UUID; var role: ModelRole; var model: String   // the model's name on the phone
    var units: Units; var predictions: Int; var limitSeconds: Int
}
public struct RunLine: Codable, Sendable {                  // one line of the results file
    var stage: Stage                                        // started, loading, loaded, predicting(n), predicted(n), saving, done, failed, limit
    var milliseconds: Int?                                  // the load's, or the prediction's
    var available, leastAvailable, peakFootprint: Int?      // bytes
    var thermalState, error: String?
    var runner: Runner?                                     // on `started`: stamp, larger limit or not, iOS, phone model
    var isFirstLoad: Bool?                                  // on `loaded`
}
public struct PhoneRun: Sendable {
    public init(folder: URL)
    public func run(_ request: RunRequest, line: @escaping @Sendable (RunLine) -> Void) async
    public func remove(_ run: UUID) throws
    public func clear() throws
}
```

| Step | Behaviour | Criteria |
| --- | --- | --- |
| 1. Check | `devicectl device info lockState` first: with the phone locked or out of reach the command says so and ends. The model is compiled with `xcrun coremlcompiler compile`, or taken as it is where it is compiled, and passes the wrapper's load checks. The capture's bundle is opened. | 18.1 |
| 2. Send | Files and folders go straight into the runner's `Documents/` with `devicectl device copy to`. The model is `<checksum>.mlmodelc`, the first 16 digits of the SHA-256 over the paths and bytes of the file given, with an empty `<checksum>.ready` sent after it. Where `devicectl device info files` shows the `.ready`, neither is sent, and the runner loads the model from the same path, so iOS can use again what it prepared for it. Then the run's own folder, `<run>/`, with `request.json` and `capture.medatabundle`, the capture's input in the form of a [kept input](#training-module-on-the-phone). | 18.1, 18.4 |
| 3. Run | `devicectl device process launch --console --terminate-existing … -- --run <run>` starts the runner in the foreground and returns when it exits. Its exit code does not tell how a run went, as an abort gives 0; only the lines do. The runner sets `isIdleTimerDisabled`, makes the wrapper over `BundledModels.loadFile` with the units asked for, loads the model with `CoreMLModel.load()`, which `FileModel` has so that a load is timed apart from a prediction, and predicts. It exits when the run ends. At the limit it writes `limit` and exits, as a model cannot be stopped. `devicectl` is given a minute more than the limit. | 18.1, 18.6 |
| 4. Record | Each line is JSON, appended to `<run>/lines.jsonl` and flushed before the work goes on, and printed, so it shows on the Mac as it happens. Each stage has a line before it begins: `started` before the capture is read, `loading`, `predicting n`, and `saving` before the output is written; so the last line names the stage under way. The load and each prediction have a second line with their time, which is that of the model alone, without the wrapper's work on the photo and the output. After a load the runner leaves an empty `<model>.loaded-<units>` beside the model, by which the next load is not the first. The output of the last prediction is `<run>/output.tensors`, in the bundle's tensor format. | 18.6 |
| 5. Memory | Memory left is `os_proc_available_memory`, and the least of it is read every 50 ms by `LeastMemory`, which is in `Platform` for Medata and the runner both. Each time it has fallen by 50 MB since the last line, the runner writes and flushes a line that repeats the last stage with the new figures, so a run ended while loading still has them. The most held is the process's `ledger_phys_footprint_peak`, which covers the whole run, as each run is a process of its own. The memory left at the start shows the limit the runner has. | 18.7 |
| 6. Collect | `lines.jsonl` and `output.tensors` are copied back. The runner is then launched with `--remove <run>`, which deletes the run's folder and exits. A launch with `--run` first deletes the folder of every other run, so what a phone out of reach kept goes then. `--clear` empties `Documents/`, the `.ready` files first (Q90). | 18.5 |
| 7. Compare | `PhoneRun` runs the same compiled file on the same input on the Mac, once, on `--mac-units`. `parity`'s `Difference` compares the two outputs: the segmenter's scores, or a shape model's distances in millimetres. For the segmenter, `same_class` is the share of pixels whose highest score is of the same class in both. | 18.8 |
| 8. Volumes | For a shape model, by `ShapeTarget`, which measures a depth image for `shape-volumes`, made here from the bundle's depth and its recorded food mask: each food's volume at the image's own scale and at depth's. A bundle with no recorded foods or no usable depth is tallied under that reason. | 18.8 |

**A run that is not done (18.9).** With a last line `failed` or `limit` the command prints the error or the limit. Otherwise the runner was ended. The names in `systemCrashLogs` are listed with `devicectl device info files` before the capture is sent, and again for up to 30 seconds after it, and each new `JetsamEvent-*.ips` and `PhoneRunner-*.ips` is copied. A Jetsam report is of this run where the process `PhoneRunner` in it has a `reason`, which is printed with its `rpages` and `lifetimeMax`, the pages it held and the most it held, times the report's `pageSize`. Of a crash report the `termination` is printed, its namespace and its indicator. The file is kept beside the run's report. One that cannot be read yet is read again. With neither the command prints `ended by the system, reason unknown, 84 MB of 3,530 MB left at the last reading`, with the least memory left and that at the start, and never supposes that it was memory. The exit status is 1.

**Report (18.7, 18.10).** The tables are `run` (time, the run's identity, capture, role, model version, checksum, units on the phone and on the Mac, predictions, limit), `runner` (its stamp, whether it was built with the larger memory limit, the phone's model and iOS version, the thermal state at the start and at the end), `figures` (last stage, load time, whether it was the first load, most held, memory left at the start and least left, and `done` or why it ended), `predictions`, `difference`, `volumes` and, printed last, `runs`: a row for each report in the capture's folder, by time, with `role`, `model`, `units`, `last_stage`, `ended`, `load_ms`, `first_load`, `prediction_ms` (the median), `most_held_mb`, the least left, `mac_units` and `mean_difference`. The columns of memory left end in `(camera off)`. The report, without `runs`, is written to a folder of the run's own in the corpus's `phone-runs/` whether or not the run was done, before the Mac's own run and again with the difference, and all of it to `--out` where that is given. A value the run did not get to is absent.

### Trial copy

`make test-phone CAPTURE=<bundle>` runs `Config/scripts/test-phone.sh` (18.11, 18.12). The trial copy is Medata's own Debug build with two build settings given on the command line: `MEDATA_BUNDLE_ID=rtob.MeData.Trial`, on which every target's identifier, the App Group and the Keychain group depend, and `MEDATA_NAME=Medata Trial`, the name on the Home Screen, from which the link scheme `medata-trial` follows. The code asks for Medata's own App Group and Keychain group by name, which iOS refuses the trial copy, so its glucose snapshot stays in its own container and it has no stored key. It is built in `.build/DerivedData/Trial`, apart from what `make dev` installs.

| Step | Behaviour |
| --- | --- |
| 1. Install | The trial copy is built and installed over the one on the phone, which so keeps its access to the camera, and the capture is copied to its `Documents/capture.medatabundle`. |
| 2. Run | `devicectl device process launch --console` starts it with `MEDATA_CAPTURE=stored,shoot=<n>`, developer mode on and stand-ins for the glucose sources. The page, the AR session, its preview and the live segmenter are the app's; each frame the session gives has the stored photo, lens, pose and depth in place of its own and counts as tracked. The photo taken is so the stored one, encoded again. `DebugCapture` opens the page through the router, calls what the shutter button calls once it is enabled, discards the review once the bundle is written, and ends the app after `n` estimates. It prints each step, the memory left before each estimate and its result. `CAMERA=off` adds `no-camera`: the stored frame ten times a second, with no AR session and no request for the camera. |
| 3. End | A launch with `shoot=1` is ended with `SIGKILL`, by the process id it printed, once it prints `Measuring`. The next launch makes the `interrupted` entry. |
| 4. Collect | `medata pull --bundles --remove-pulled --app rtob.MeData.Trial` into a corpus made for the run, `tmp/test-phone/<time>/`. |
| 5. Check | The entries made since the run began are read from the pulled database, printed as a table and checked, and `medata replay` replays every bundle that has a recorded total. |

## Data Models

### Phone: tables

`Training` provides one schema function. Weighed records and log entries are rows in the one database, because a weighed record is written in the transaction that records its meal (13.4).

| Table | Columns |
| --- | --- |
| `estimation_log` | `attempt` text primary key; `meal` text null, references `event(id)`, cascade on delete, set when the attempt is recorded; `time`; `result` (`estimate`, `refusal`, `error`); `carbohydrate` real, null; `path`; `models_bundled` integer; `bundle` (`written`, `skipped`, `off`, `failed`, `pending`); `entry` JSON |
| `weighed_record` | `meal` text primary key, references `event(id)`, cascade on delete; `entered_at`; `database_edition`; `complete` integer; `foods` JSON: `[{food, grams?, carbohydrate?}]` |
| `bundle` | `attempt` text primary key, references `estimation_log(attempt)`, cascade on delete; `bytes`; `sha256`; `written_at` |
| `training_meta` | one row: `database_id`, a UUID made when the table is created |

All four are `developer` in `SchemaCatalogue`, so the export leaves them out. `estimation_log` has an index on `meal`, so the cascade from an event is a lookup.

A count is the row count; a size is the summed length of the JSON column, or `bytes` for bundles (9.3).

### Phone: files

```text
Application Support/Medata/developer/
  notes/<note id>.json, <note id>.png
  spoken/<request id>.json
  bundles/<attempt id>.medatabundle
  tmp/
  inputs/<attempt id>.medatabundle, <attempt id>.stage     until the attempt's bundle is written
  outbox/manifest.json, medata.sqlite
  inbox/pulled-<id>.json, pulled-<id>.ready
```

**Note (10.7, 10.8).** The screenshot is renamed into place before the JSON. At launch a screenshot with no JSON is removed, and so is a note whose `attempt` has neither an event nor a log row, with its screenshot (Q63).

```json
{ "id": "<uuid>", "createdAt": "<ISO 8601>", "screen": "Capture/MealReview",
  "text": "…", "buildStamp": "…", "screenshot": { "file": "<id>.png", "sha256": "…" },
  "link": { "attempt": "<uuid>", "refusalReason": null,
            "displayed": { "total": 62.0, "foods": [ { "name": "…", "grams": 180, "carbohydrate": 31.0 } ] },
            "statedCarbohydrate": 55 } }
```

`link` is absent on a note raised elsewhere. Exactly one of `attempt` and `refusalReason` is set. For a capture that failed before the estimator ran, `refusalReason` is the error's kind, or `error` where it has none.

<a name="capture-bundle"></a>**Capture bundle.** An Apple Archive with these entries:

| Entry | Contents |
| --- | --- |
| `manifest.json` | `format` (1), attempt identity, time, build stamp, each model's role, source and version, food-list version, food-database edition, capture path, the kind of result, and every other entry's name, size and SHA-256 |
| `input.json` | The estimator's input as `Estimation` encodes it, naming its blobs |
| `blobs/<name>` | Each binary input, bytes verbatim |
| `outputs/<role>-<photo>.tensors` | In the tensor format below: the segmenter's scores for each photo (`segmenter-top`, `segmenter-oblique`; tensor `scores`, `float16`, classes × height × width) and the food finder's mask for each (`foods-top`, `foods-oblique`; tensor `classes`, `uint8`, height × width), with the volume step's `reconstruction`, `completion` and `stereo` blobs as `outputs/volume/<name>`, bytes verbatim ([estimation design](../estimation/design.md#inside-the-volume-step)) |
| `outputs.json` | Each model run's scalar values, naming the entries of its tensors and blobs; absent, with every `outputs/` entry, where a model stage failed or the attempt was interrupted |
| `food-database.json` | The food database the estimator used |
| `estimate-order.json` | The estimate order the estimator used |
| `result.json` | The attempt's result as the phone produced it |

The entries are in the manifest's order, and a reader refuses an archive with an entry missing, added, out of order, or of another size or checksum. In `input.json` and `outputs.json` each binary member is the name of its entry. A date is in seconds since 2001-01-01T00:00:00Z, as `Codable` writes it, so an input reads back exactly.

**Tensor file.** `TensorFile` in `Estimation`, which the model host's client and the Mac's tool read with too. The bytes `MDT1`; a 32-bit little-endian header length; a JSON header listing each tensor's name, shape, scalar type (`float16`, `float32`, `uint8`) and byte range; then the tensors' bytes, little-endian, at the precision the model gave.

**Estimation-log entry (12.2, 12.3).** One `Codable` value: time; attempt; recorded; result with the refusal's reason or the error's description; whether a remote model supplied the estimate; capture path; chosen method; build stamp; each model's source and version; food-list version; food-database edition; stage durations; each shape model's role, result and time waited, absent in an entry that has none; per food its class, mass, carbohydrate and, under each method key, volume before and after calibration and the factor; the geometry and confidence values of [estimation 8.2](../estimation/requirements.md#8.2); the least memory left to the app, in bytes; bundle state; and, where remote estimation ran, model tag, outcome, latency and cost.

**Pull manifest.**

```json
{ "format": 1, "id": "<uuid per publish>", "publishedAt": "…", "developerMode": true,
  "buildStamp": "…", "databaseID": "<uuid>",
  "snapshot": { "bytes": 0, "sha256": "…" },
  "notes":   [ { "id": "…", "json": { "bytes": 0, "sha256": "…" }, "screenshot": { "bytes": 0, "sha256": "…" } } ],
  "bundles": [ { "attempt": "…", "bytes": 0, "sha256": "…" } ],
  "spoken":  [ { "id": "…", "bytes": 0, "sha256": "…" } ] }
```

It lists each note that can be read and whose screenshot is there, each bundle that has a row in the snapshot, and each kept spoken request that can be read ([voice design](../voice/design.md#what-is-kept-of-a-request)). With developer mode off it has no `databaseID`, no `snapshot` and no `spoken`, and the other two lists are empty.

**Pulled bundles.** `inbox/pulled-<id>.json`, with the entries of the manifest whose corpus copies passed verification:

```json
{ "bundles": [ { "attempt": "…", "bytes": 0, "sha256": "…" } ] }
```

### Mac: corpus

```text
$MEDATA_CORPUS/
  corpus.json                         { "format": 1 }
  index.sqlite
  captures/<attempt id>.medatabundle
  notes/<note id>.json, <note id>.png
  spoken/<request id>.json           kept spoken requests (voice design)
  snapshot/medata.sqlite              the latest database snapshot
  remote/<attempt>/<model identifier>/<request checksum>.json
  phone-runs/<attempt>/<run>/report.json, and the phone's report of its end beside it as .ips
  staging/<manifest id>/              a pull in progress
```

`medata` refuses a directory whose `corpus.json` is missing or names another format. There is one copy of each capture, and no command slims one.

| Index table | Columns |
| --- | --- |
| `pulls` | `id`; `pulled_at`; `device`; `manifest_id`; `database_id`; `build_stamp`; `captures_added`; `notes_added`; `captures_removed`; `unjoined` |
| `captures` | `attempt` primary key; `pull`; `time`; `database_id`; `result`; `refusal_reason`; `path`; `methods` (JSON list, as recorded); `chosen_method`; `build_stamp`; `split` (`fit`, `score` or null); `segmenter_source`; `segmenter_version`; `reconstruction_source`; `reconstruction_version`; `depth_completion_source`; `depth_completion_version`; `food_list_version`; `database_edition`; `remote_supplied`; `recorded`; `weighed` (`none`, `partial`, `complete`); `use` (`training`, `evaluation` or null); `has_bundle`; `bundle_bytes`; `bundle_sha256`; `unjoined_reason` |
| `log_entries` | `attempt` primary key; `entry` JSON |
| `weighed` | `attempt` primary key; `record` JSON |
| `corrections` | `attempt` primary key; `record` JSON |
| `remote_answers` | `attempt`, `model` primary key; `record` JSON (the answer the phone kept) |
| `notes` | `id` primary key; `pull`; `created_at`; `screen`; `text`; `attempt`; `refusal_reason`; `stated_carbohydrate`; `screenshot`; `sha256`; `unjoined_reason` |
| `spoken` | `id` primary key; `pull`; `at`; `route`; `request`; `outcome`; `sha256` (of `spoken/<id>.json`, which holds the rest) |
| `remote_scores` | `attempt`, `model`, `request_sha256` primary key; `method` (whose volumes the request carried); `rescore` integer; `outcome`; `latency_ms`; `cost`; `file` |

A capture row exists for every attempt that a log entry, a weighed record, a bundle or a note in the corpus names, with or without a bundle; what the log would say of it is null where the log has no entry (Q67). Corrections and kept answers are held for the attempts that have a row. `pull` is the pull that first named the attempt or the note. The index holds its own copy of each log entry, weighed record, correction and kept answer, so they outlast a phone whose database has been erased.

### Mac: tooling files

<a name="food-list-file"></a>**Food list (4.3).** `Tools/food_list.json`: `{ "version": "…", "channels": ["white_rice", …] }`, the name of each of the segmenter's output channels in order.

<a name="dataset-description"></a>**Dataset description (2.1).** `Tools/datasets/<id>/dataset.json`:

```json
{ "id": "foodseg103", "name": "FoodSeg103", "version": "…", "source": "https://…",
  "files": [ { "path": "FoodSeg103.zip", "bytes": 0, "sha256": "…" } ],
  "licence": "Apache 2.0", "attribution": "…", "samples": 0, "classes": "classes.txt" }
```

- `path` is relative to `$MEDATA_DATA`, or to the home folder when it starts `~/`, as downloaded weights sit in their library's cache. The files listed are those a tool reads.
- A `path` ending in `/` names every file in that folder except those whose name starts with a dot. Its `bytes` is their total, and its `sha256` is that of the lines `shasum -a 256` prints for them, `<sha256>  <path in the folder>`, in path order.
- A dataset that has not been obtained lists the file it would be, or no file where its checksum is not known; both read as `absent`.
- `classes.txt` has one class name a line, trimmed, each once, in the dataset's own order; it is empty for a food table. `samples` counts images, dishes, scanned objects or food records.
- Weights have no `samples` and no `classes`. Nutrition5k has `lens`: `fx`, `fy`, `cx`, `cy`, `width` and `height`.
- `verified.json` is `{ "files": { "<path>": { "sha256", "bytes", "modified" } } }` with one entry per file, those inside a folder included, and `modified` in nanoseconds since 1970. A folder's checksum is worked out from it.

**Mapping (2.3).** `{ "version", "dataset", "source_classes_sha256", "food_list_version", "map": { "<source class>": "<food-list name>" } }`.

**Prepared set.** The folder `$MEDATA_DATA/prepared/<id>/`, beside the runs in `$MEDATA_DATA/runs/<name>/`. `train.py` takes the folder; `evaluate.py` and `export.py` find it from the identifier in the evaluation set or the lineage. `prepared.json`:

```json
{ "id": "…", "sources": [ { "id": "foodseg103", "version": "…", "sha256": "…" } ],
  "mappings": { "foodseg103": "…" }, "split_seed": 0, "food_list_version": "…", "channels": ["white_rice"],
  "excluded_label_sources": [], "images": { "train": 0, "val": 0, "heldout": 0 }, "images_sha256": "…" }
```

- `mappings` gives each source's mapping version, `channels` the food list's names in order, and `images_sha256` the checksum of `images.jsonl`.
- `images.jsonl` has one object a line for each image: `{ "split", "file", "source", "sha256", "difference_hash" }`. `file` is the path in the prepared folder, `train/images/x.jpg`, and may be a link to the original; its mask is `train/masks/x.png`, one byte a pixel: a channel, or 255 where the label is left out. `sha256` is that of the image file, and `difference_hash` is 16 hexadecimal digits.

<a name="shape-pairs"></a>**Prepared set of shape pairs (16.1, 16.5, 16.13).** A prepared set too, read by the same code. A photo is `<split>/images/<source>_<name>.<ext>` and its target `<split>/targets/<source>_<name>.tensors`.

- `prepared.json` has `kind`, `reconstruction` or `completion`, and no `excluded_label_sources`. `metafood3d` in `sources` is followed by `metafood3d_textures`, which has no mapping. The corpus is in `sources` as `corpus`.
- A line of `images.jsonl` has `object` after `source`: the plate, scanned object or capture that the photo shows, all of whose photos are in one split. A line of `metafood3d` also has `volume_cm3`, the mesh's own volume.
- The target is as below. A dataset gives a photo no class for each pixel, so its food has the class that every ingredient of the dish maps to, or the object's category, and is `unknown_food` where there is no one class. The reference set of an export is 16 held-out pairs, 8 from each dataset.
- The target of a `completion` pair holds one tensor more, `coarse`: `float32`, metres, 0 where there is none. For a dataset it is 192 × 256, each value the mean of the readings its pixel covers.

<a name="shape-target"></a>**Shape target and prediction (16.3, 16.4).** What `medata shape-volumes` reads: one `<image>.tensors` for each image, in the tensor-file format, a prediction and its target under the same name in two folders. A prediction holds `depth` alone, at the model's output size, for the same view as the target's.

| Tensor | Shape | Type | Holds |
| --- | --- | --- | --- |
| `depth` | height × width | `float32` or `float16` | Metres along the lens's axis; 0 or not a number where there is none |
| `readings` | as `depth` | `uint8` | 1 where the depth was measured, 0 elsewhere |
| `food` | height × width, at any size | `uint8` | The food-list channel of each pixel |
| `plane` | 4 | `float32` | The resting plane: its unit normal on the lens's side, so with a negative z, then the lens's height above it in metres. x is right, y down and z away from the lens |
| `lens` | 4 | `float32` | fx, fy, cx and cy in pixels of `depth`, a pixel's centre being at its index plus a half |

`medata shape-volumes` reads every tensor but `plane`, which is what `shape/train.py` measures heights from.

<a name="shape-volume"></a>**How a depth image is measured (16.3, 16.4).** As the phone measures a model's depth image ([estimation design, The resting surface](../estimation/design.md#the-resting-surface-42-43-412-413)), with the target's depth in the sensor's place:

| Step | Rule |
| --- | --- |
| Surface pixels | `RestingSurface.find` on the target's food mask and depth, its `readings` being the depth readings: the pixels round the food that show what it rests on |
| Plane | Fitted through the image's own distances at those pixels (`RestingSurface.plane(through:)`), for a prediction, a checkpoint's image and the target's own depth alike. An error of scale k in a prediction therefore changes its volume by k³, as on the phone |
| `volume_cm3` | `HeightGrid` on the image and its plane: the phone's method `own`, or `fused` for depth completion |
| `true_scale_volume_cm3` | The image and its plane multiplied by `StandardVolume.scaledFactor`, the median ratio of the target's readings to the image over the food: the phone's method `scaled` |
| `agrees` | The two volumes differ by no more than 2 % of the checkpoint's, and the checkpoint's does not round to 0 cm³. An image that cannot be measured has no row, which is not agreement |

**Evaluation set.** `Tools/datasets/evaluation/<id>.json`:

```json
{ "id": "…", "role": "heldout", "prepared": "<prepared set>", "split": "heldout", "images": 0, "images_sha256": "…",
  "tolerance": { "food_iou": 0.0, "mean_iou": 0.0, "class_iou": 0.0 } }
```

- `role` is `heldout` or `reference`. A held-out set is every image of its split. A reference set names its images by SHA-256 in `image_checksums`.
- `images` is their count. `images_sha256` is the checksum of their SHA-256s, one a line in the order of `images.jsonl`, each line ended.
- `tolerance` belongs to a held-out set, with a member for each figure whose run-to-run tolerance is known. The held-out set of the carried model states `mean_iou` 0.025 alone.

**Lineage (3.1).** `lineage.json` in the run directory:

| Member | Holds |
| --- | --- |
| `checkpoint_sha256`, `model_version` | The checksum of `checkpoint.pt` and its first 12 digits |
| `datasets` | `id`, `version`, `sha256`, `licence` and `attribution` for each source of the prepared set |
| `starting_weights` | The same members. With several files, `sha256` is that of the lines `<sha256>  <path>`, in the description's order |
| `mapping_versions` | The prepared set's `mappings` |
| `prepared` | `id` and `images_sha256` |
| `split_seed`, `food_list_version` | The prepared set's |
| `settings` | Every training argument by its name with underscores, the input side being `target_size` and the architecture `arch` |
| `code_commit` | The commit checked out when training started |
| `resumed_from_epoch` | The last completed epoch before the resume, or null |
| `evaluation` | Null until the evaluation has run; then `set` with the figures of 5.1, or `set` with `leaks` |
| `licence` | The licence record |

- The figures are `food_iou`, `mean_iou`, `region_iou`, `boundary_f2` and `shortlist_top3_hit`, each `{ "value", "images" }`, with `regions` too for `region_iou` and `shortlist_top3_hit`, which are means over food regions; `class_iou`, the same by class name; and `absent`, the names of the classes with no held-out image.
- `leaks` has `heldout`, `training` and `distance` for each pair: the two images' `file` and the number of difference-hash bits in which they differ.
- `checkpoint.pt` is a PyTorch file of `{ "model": <state>, "settings", "channels" }`. A reconstruction model's also has `reliability`, the state of its head.
- A shape model's `settings` have `kind`, `start` and `input_size`, width then height. Its `evaluation` is `set`, `figures` and `skipped`, the counts `medata shape-volumes` gave. `figures` holds `{ "value", "images" }` under `own_scale_mean_absolute_error`, `own_scale_mean_signed_error`, `true_scale_mean_absolute_error` and `true_scale_mean_signed_error`, in per cent, and the same under `<source>: ` and `<class>: ` before each name. A held-out set's `tolerance` names a figure without what is before it.

**Evaluation report (5.4).** `evaluation.json`: `set`; the model version of `candidate` and, where one was given, `incumbent`; `absent`; and `figures`, a list of `{ "figure", "images", "candidate" }`, with `incumbent`, `difference` and `mark` for two models. `figure` is a name above or a class name. `mark` is `within tolerance`, `tolerance not stated` or empty.

**Licence record (2.5).** `{ "sources": [ { "name", "kind": "dataset" | "weights", "version", "licence", "attribution" } ], "strictest": ["…"] }`, with `"note": "licence not recorded"` and empty lists where 2.7 applies.

**Export report (4.5).** `{ "model_version", "food_list_version", "weights_sha256", "weights_bytes", "channels", "channels_expected", "reference_set", "pixel_agreement", "max_score_difference", "failures": ["…"], "passed" }`.

**`Config/bundled.json`.** `{ "segmenter": { "version", "weights_sha256", "strictest", "run" }, "reconstruction": { … }, "depth-completion": { … }, "food-database": { "edition", "sha256", "strictest" }, "order": { "version", "sha256" } }`, each present when bundled.

**Calibration file.** Written by `Tools/calibration/fit.py`.

```json
{ "format": 1, "food_list_version": "…",
  "lineage": { "code_commit": "…", "datasets": [], "samples_sha256": "…", "split_seed": 1, "estimator_commit": "…" },
  "licence": { },
  "factors": [ { "food": "white_rice", "key": "<method>", "factor": 1.0, "status": "uncalibrated",
                 "samples": 0, "standard_error": 0.0, "datasets": [], "device_verified": false, "density": 0.0 } ] }
```

- `code_commit` is the commit checked out for the fit and `estimator_commit` the last one that changed `Packages/MedataKit/Sources/Estimation`.
- `datasets` in `lineage` and the licence record hold every dataset the samples were made with, those read beside another included; in a factor's row, those with a sample of the class. The corpus is in neither.
- `samples_sha256` is of the fitted samples in their sorted order. `split_seed` is the number in `calibration-split-1`.

<a name="calibration-sample"></a>**Calibration sample.** A line of `calibration-samples.jsonl`, written by `medata derive` and `medata dataset-samples`:

```json
{ "capture": "<attempt, or the dish's or object's name>", "use": null, "split": "fit|score", "source": "weighed|<dataset id>",
  "path": "oneView|twoView", "food": "white_rice", "grams": 150, "volumes": { "<method>": 180.5 } }
```

A line of which only the mass of several foods together is known has `foods`, a list of `{ "food", "volumes" }`, in place of `food` and `volumes`. No command writes one yet.

## Error Handling

| Condition | Behaviour |
| --- | --- |
| Any collector write fails on the phone | Logged under category `training` with a code; the capture surface, review and estimate are untouched (9.6) |
| A note cannot be saved | `SaveButton` keeps the sheet open with its text and shows its failure line (10.9) |
| Free storage below 1 GB | No bundle; the log entry's bundle state is `skipped` (11.6) |
| Bundle write fails or the background task expires | Temporary file abandoned; state `failed`; logged; the kept input is tried once at the next launch (11.12) |
| App ended while an estimate runs | The next launch makes a bundle and a log entry of the kept input (11.10) |
| An input cannot be kept, or there is less than 1 GB free | Logged where it failed; the estimate runs as without it (11.11) |
| App ended during a bundle write | At launch `tmp/` is emptied, the `pending` entry becomes `failed`, and the bundle is written from the kept input, without the model outputs; the entry is then `written` (11.12) |
| Screenshot cannot be taken | The note is saved without one; logged |
| Speech access denied, asset unavailable or locale unsupported | The sheet states which; typing works (10.6) |
| Outbox publish fails | Logged; no snapshot or manifest is left in place |
| Pull: no phone, phone locked, or a `devicectl` call times out | That file fails and is counted; the pull exits 1 after the remaining files and a second run resumes. Where it is the manifest, what `devicectl` says is printed and the pull ends as with no manifest |
| Pull: a log entry, weighed record, correction, kept answer or note in a form the tool's build cannot read | Counted as `written by a build this medata cannot read`, and the rest is ingested (1.4). A log entry is kept as the phone wrote it |
| Pull: manifest names a snapshot whose checksum does not match | The phone was publishing: the manifest and the snapshot are copied once more; where they differ again, exits 1 and ingests nothing |
| Pull: the snapshot's tables differ from what the tool's build reads | Exits 1 naming the phone's build stamp, and ingests nothing |
| Dataset has no description, or its checksum or class list differs | The tool exits non-zero naming the dataset and the difference (2.1, 2.2) |
| Dataset absent | Reported as absent; other datasets and other work continue (2.8) |
| Licence unknown or outside the order | Recorded and ranked strictest; nothing exits (2.4) |
| Resume asked for with a different setting, or resume state present and not asked for | Exits naming the difference; trains nothing (3.4, 3.5) |
| Export check fails | The report is written with `passed` false and the failures; exit non-zero (4.2–4.5) |
| Bundling a model with no passing report | Refused (4.6) |
| Replay of one capture fails | That capture gets its status; the command continues (1.4, 8.3) |
| Phone run: no phone, phone locked, or no runner on it | What `devicectl` says is printed, with `make phone-runner` where there is no runner; exits 1. Out of reach after the run, its files go at the next run (18.5) |
| Phone run: the model is refused by its load checks, the capture has no bundle, or depth completion is asked for on a capture with no depth | Exits 1 before anything is copied |
| Phone run: the model fails on the Mac | Its error is printed; the phone's figures are reported and the difference is absent |
| Remote scoring with no key in the environment | Exits non-zero before any call; kept answers are still reported with `--offline` |

## Risks and Assumptions

- Risk: `devicectl` cannot read or write `Library/Application Support/Medata/developer/` in the app's data container | Verify: the first pull task copies the manifest from a phone | If wrong: `outbox/` and `inbox/` move to `Documents/`, marked excluded from backup; nothing else changes.
- Risk: the estimator's arithmetic differs between the phone and the Mac by more than 0.01 g on the same inputs and model outputs | Verify: replay of the first bundles pulled, which reports every difference (8.2) | If wrong: the differing stage is the estimation design's to make deterministic; the bundle already carries what is needed to find it.
- Risk: writing the database snapshot takes longer than the time the system allows on entering the background | Verify: on the phone with the developer's database | If wrong: the snapshot is written only when the database has changed since the last one, and a publish cut short leaves the earlier one in place.
- Risk: a bundle's model outputs make it too large to write without memory pressure | Verify: bundle size and peak memory on the reference device | If wrong: tensors are streamed from the model's own buffers one at a time, at the cost of holding those buffers until the write ends.
- Risk: `SpeechTranscriber` supports no locale equivalent to `en_IE` | Verify: on the phone | If wrong: the first supported English locale is used.
- Risk: the published datasets' depth (a fixed rig at about 36 cm, renders of single objects) does not teach shape that carries to a phone held over a real plate | Verify: `shape/evaluate.py` on corpus pairs held out from training, beside the dataset figures | If wrong: corpus pairs are weighted up in training as they accumulate; the depth path does not depend on it.
- Risk: one factor for a method covers both capture paths, though 2-view volumes are cut by the oblique outline and 1-view volumes are not | Verify: the benchmark's figures by path, once both paths have weighed captures | If wrong: the calibration lines' capture path becomes part of the factor's key.
- Risk: the penalised fit's fixed widths shrink a well-sampled class too much or a thin one too little | Verify: the offset report's scoring-side mass error with each width halved and doubled | If wrong: the widths are changed and recorded in the calibration's lineage.
- Risk: the host's reliability value for a model without a trained head predicts nothing about scale | Verify: `scale-threshold` reports the share of captures that reach the threshold | If wrong: the threshold is 2 and `own` is never chosen with that model, which is the safe outcome.
- Risk: storing the kept input delays the estimate noticeably | Verify: `ms` of `input.kept` on the phone | If wrong: the input is written without compression.
- Risk: iOS prepares a model again although it is at the same path | Verify: the load time of a second run of one model | If wrong: every run pays for the preparation, which its load time shows.
- Assumption: a model re-run on the Mac does not give the output the phone's neural engine gave. This is why a bundle holds each model's output, and why `compare` runs both sides on the Mac.

## Testing Strategy

`Training` tests use Swift Testing and run on macOS with `swift test`.

| Area | Tests |
| --- | --- |
| `benchmark()` | A table of hand-worked cases for every figure of 14.2; zero-truth meals are out of the percentage and in the rest (14.5); one meal gives a count and no error figures (14.4); completion counts refusals as not completed (14.3); a key with a method part groups separately from one without |
| `Verdict`, `SkipTally` | Below two samples is `not measured` (1.3); every reason prints, zero included (1.4) |
| `KeptInputs`, recovery | An input kept and read back is the one given, with its context; the switch or developer mode off, or under 1 GB free, keeps none; one goes once the bundle is written, `off` or `skipped`, and on a cancellation, and stays after a bundle write that throws or is cancelled (11.9); each row of the design's launch table gives what it says, the result of a `failed` row unchanged and its state `written` (11.10, 11.12); each kept input is tried once, a try that is cut short included; a deleted meal's goes with it, and one left with the mark `ended` and no row gives no entry (9.5); a cut-short file is removed and gives no entry (11.11); a folder that cannot be written throws nothing to the capture |
| `CaptureBundle` | Write then read gives equal entries; a truncated archive and a changed entry are rejected; a second write for the same attempt throws and leaves the first file's bytes unchanged (11.4); the written file appears in `bundles/` only complete; a fixture record with every field set contains no credential, glucose or insulin key (11.7) |
| `AttemptRecorder` | Developer mode off writes nothing; `Capture bundles` off writes a log entry with `off` and no bundle (9.2); low free space gives `skipped` (11.6); a throwing bundle store gives `failed` and does not throw to the caller (9.6); `record` returns before the bundle is written (11.5); a bundle written is followed by one publish, and one not written by none (15.12) |
| `EstimationLogEntry` | Every member of 12.2, 12.3 and 12.8 survives encode and decode; the type has no data member (12.4) |
| `NoteStore` | A saved note decodes with every member of 10.7 and 10.8; a failed write throws; a screenshot without JSON is removed at launch |
| `WeighedStore` | Save replaces (13.5); complete and partial are derived from the foods (13.2); a correction to a meal's grams changes no weighed row (13.6) |
| Collectors | Delete-all empties the four kinds and leaves events, artefacts, presets and settings (9.4); deleting a meal's event removes its log entry, weighed record and bundle row by cascade, and the collectors remove its bundle file and linked notes, leaving others (9.5); `summary()` counts and sizes (9.3) |
| `PhoneRun` | With a tiny model for each role made by the test, on the CPU: the lines of a run in order, each on disk when it is given; a fall of the memory left gives a line of the same stage; the first load of a model on some units is told from a later one; the output read back equal; a model that throws ends in `failed` and one past the limit in `limit`; a run deletes the folder of every other; `remove` leaves the model and `clear` nothing |
| `Outbox`, `Inbox` | The manifest lists exactly the complete notes and bundles; developer mode off gives a manifest saying so and no snapshot (15.2); a `pulled` file without `.ready` deletes nothing; a listed bundle with another checksum is kept (15.9) |

`Tools/medata` tests run with `swift test --package-path Tools/medata`, against a fake device (a directory standing in for the phone's container) and temporary corpora.

| Area | Tests |
| --- | --- |
| Pull | Developer mode off copies nothing (15.2); total stated before the first copy (15.4); a corrupted copy is rejected and copied again on the next run, and only it (15.4); a bad snapshot adds nothing (15.5); a second pull of the same manifest leaves every corpus file and index row unchanged (15.6); a note for an attempt with no bundle is kept with `missing bundle` (15.7); a meal absent from a later snapshot removes its capture and notes, an unrecorded attempt stays, and a snapshot with another database identity removes nothing (15.8); `--remove-pulled` lists verified bundles only (15.9) |
| Corpus | `remove` deletes the capture and every joined row; `use` is stored and honoured by `benchmark` and `derive` (5.3) |
| Replay | A fixture bundle replays to its recorded total within 0.01 g and a changed result is listed as a mismatch (8.2); one test per status (8.3); replay output has every log member (8.1) |
| Benchmark, compare | Partial and stated-only captures are listed as skipped (8.5); stub captures are excluded (1.5); the three verdicts (6.2); exit status 0 for `worse` (6.3) |
| Remote scoring | With a stub client: a second run makes no call (8.8); kept files and reports contain no key (8.9); the three verdicts (8.7) |
| Derive | A relabel, a kept answer and a weighed record each give regions with the right source; a partial record gives lines for weighed foods only; a food outside the food list gives no region and no line (Q60); a refused capture's labels carry its reason (15.10) |
| Food database | Two builds from the same inputs are byte-identical with one edition (7.10); a changed value changes the edition; a food list difference and an incomplete calibration lineage fail (7.11); the licence record includes the calibration's (2.6) |
| Notes report | It begins with the spoken requests, the undone and the changed first, and says `None.` where there are none; then only unlinked notes, grouped by screen (15.11) |
| Dataset samples | A fixture dish gives an input the estimator accepts and one sample line per mapped food; a dish with depth out of band and a mesh failing the unit check are tallied and skipped |
| Benchmark by method | A meal with three methods gives three scored rows with the chosen one marked (14.1); a fit-side meal is not scored (7.6); completion per method (14.3); figures by tier (14.10); foods missed in each of the four kinds, ordered by carbohydrate (8.12); every report ends with the statement of 1.6 |
| Remote scoring in two ways | One kept answer gives a `whole` and a `named` figure and verdict; a change of chosen method marks it `rescore` and `order build` leaves it out (8.10) |
| Phone run | Against a script standing in for `xcrun`: the calls made, in order; a locked phone ends it before a copy; a model that is there is not copied again (18.4); each file of the run is removed after a run that ends in any way (18.5); no `done` line gives exit 1 with the stage under way and the figures it got to (18.7); a new Jetsam report in which the runner has a reason gives that reason and size, and a new crash report its termination; an older report, or a Jetsam report in which the runner has no reason, is not taken; none says so (18.9); the last table has a row for each run of the capture, done or not, and the reports go with it (18.10); the units of both sides and the share of the same class (18.8). One test does a whole run with a tiny model and a made capture, on a real phone where `MEDATA_PHONE` names one |
| Parity | Identical outputs report zero; a perturbed output reports its largest difference and the change in total (8.11) |
| Scale threshold | 22 captures with none out give the lowest reliability present; 21 give 2; one out of 38 passes and one out of 37 does not (16.6) |
| Order | With fewer than 30 shared captures every pair is `unresolved` and the starting order is returned; a clearly better lower entry moves up and a noisy one does not; the same corpus gives byte-equal files; a blend's reported error uses weights fitted without each capture (16.14); the bound is the stated rank, and absent below nine (16.15) |

Python tests run with `uv run --project Tools pytest Tools`; tests that need PyTorch skip without it. `ruff check Tools` lints.

| Area | Tests |
| --- | --- |
| Datasets | No description, a checksum mismatch and a class-list difference each refuse (2.1, 2.2); an absent dataset is reported and the others proceed (2.8); an unmapped class becomes `unknown food` (2.3) |
| Licence | The order; an unlisted licence ranks strictest under its own name (2.4); the record's strictest over mixed sources (2.5) |
| Training | Carried resume tests, plus: a class-name or mapping-version difference exits naming it (3.4); resume state without `--resume` refuses (3.5); the lineage holds every member of 3.1; the version is 12 digits of the checkpoint's checksum (3.2); label 255 adds no loss |
| Evaluation | An identical and a near-identical image each fail naming it (5.2); a class with 19 images has no row (5.1); differences below tolerance are marked (5.4) |
| Export | Carried gate tests for size, channels and agreement (4.2–4.4); a failing export still writes its report (4.5); metadata carries the three keys (4.1) |
| Calibration | Synthetic samples with known effects are recovered within their standard errors; a class with two samples is pulled toward the method's effect and marked `uncalibrated`; a total-mass sample moves its classes' factors (7.4); a dataset line has no method or class-and-method term in its row of the system (7.14); the same samples in another order give byte-equal output (7.12); the split of an attempt identity is stable (7.6); device verification at its boundaries (7.7); the offset is reported and not written (7.13) |
| Food database sources | The first source in the order wins and a value it lacks comes from the next; rows with grams are mixed by weight; each carbohydrate convention converts as stated and records it; a row lacking its parts is refused; a measure gives its density; the first row of `groups.csv` that fits a CoFID record gives its kind and density or leaves it out |
| Shape tooling | A pair's target plane is the one the depth gives; all images of one dish share a split (16.5); a depth image that is the target's times 0.9, 0.99, 1.01 or 1.1 has the target's volume times that factor's cube, and the target's volume at the true scale (16.4); the export fails when a reference volume differs by more than 2 % or shows no food, and still writes its report (16.3); `--published` stamps a version and licence record; the package has the contract's inputs and outputs |
| Model host | A request returns each named model's output in the tensor format with name and version; nothing is written to disk during a request; a model with no licence record is served and the line is printed (17.2 to 17.4) |
| Bundling | No passing report refuses (4.6); a model with no licence record is bundled with the `licence not recorded` record and the line is printed (2.7); `print-bundled.sh` prints the version (4.7) |

App tests run on the simulator with a Debug stub build.

| Area | Tests |
| --- | --- |
| Developer screen (UI test) | The `Capture bundles` toggle persists across launches; the four count rows show (9.2, 9.3) |
| Note (UI test) | The affordance is present on a tab, a pushed page, the entry sheet and the capture cover; saving from the entry sheet leaves its typed value in place (10.1, 10.10); the grams field shows only with a context (10.8) |
| Weighed mass (UI test) | Save disabled with no mass; reopening shows the saved record; `Discard` on the review leaves no weighed row (13.3–13.5) |
| Estimation log, Benchmark (UI test) | Both empty states by title; a row opens its detail; saving a weighed record changes the Benchmark with no further action (12.5, 14.7, 14.8) |

The whole app is tested on the phone by `make test-phone CAPTURE=<bundle>` ([Trial copy](#trial-copy)); no capture is in git. `test_phone_test.sh` checks, with nothing built, that its commands name the trial copy alone, and that its check of the entries passes whole ones and fails each kind that 18.12 names.

Checked on the phone once the app is built:

- The first three risks above.
- A note raised on the capture surface has the camera image in its screenshot and no note sheet (10.2).
- Dictation: first use asks for microphone and speech access and installs the language asset; with the phone in aeroplane mode and the asset installed it still transcribes; no audio file exists afterwards; the log has a line for each access answer, the locale chosen and the asset's state before and after its download (10.4, 10.5).
- A bundle is written after the review appears, which the log's `result.shown` and `bundle.started` lines for the attempt show, and the review's appearance is not delayed with `Capture bundles` on (11.5).
- A pull with the phone on a cable and Wi-Fi off; an interrupted pull resumed; `--remove-pulled` frees the space after the next launch (15.4, 15.9).
- The app ended from the Mac during an estimate (`devicectl device process signal --signal SIGKILL`): at the next launch the Estimation log has the attempt with `interrupted` and the stage, its bundle can be pulled with no trip to the background, and `medata replay --bundled` gives an estimate from it (11.8–11.10, 15.12).
- `input.kept` gives the time an input took to store; no input is left once a bundle is written and after a closed capture (11.9).
- An entry shows the least memory left (12.8).
- The phone smoke test: `make phone-runner`, then `MEDATA_PHONE=<name> swift test --package-path Tools/medata --filter PhoneRunSmoke` (18.1–18.8).
- The bundled depth-completion model run twice with `medata phone-run`: the second run copies no model and loads sooner (18.4).
- A model too large for the runner: the command names the stage and gives the reason and the size from the phone's Jetsam report (18.9). The same with `make phone-runner INCREASED_MEMORY=1`, which starts with more memory left (18.3).
- A meal deleted on the phone is removed from the corpus by the next pull (15.8).
- The first segmenter, trained, exported and bundled by these commands, reports its version in the launch line and in a bundle's manifest (4.1, 4.7).
- A run of `train.py` interrupted and resumed on the Mac, and two runs with equal lineage inputs compared against the tolerance (3.3, 3.6).

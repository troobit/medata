# From datasets to a model on the phone

How a model is trained on the Mac, checked, put in the app and confirmed on the phone. The rules are in [the training requirements](../specs/training/requirements.md) and [design](../specs/training/design.md); this file is the path through them. A training run is a run, so it has a row in [RUNBOOK.md](RUNBOOK.md) before it starts.

## The process

Every model the app carries takes the same seven steps. Each step reads only what the step before wrote, and refuses to start if that is missing or does not match.

| Step | What happens | Written | What stops it |
| --- | --- | --- | --- |
| 1. Describe | Each dataset, and each set of starting weights, gets a description: source, files with checksums, licence, attribution, classes | `Tools/datasets/<id>/dataset.json`, `classes.txt` | |
| 2. Verify | The files on disk are checked against the description | `$MEDATA_DATA/<id>/verified.json` | Every later tool refuses a dataset that is not verified |
| 3. Map | The dataset's classes are mapped to the app's food list | `Tools/food_list.json`, `Tools/datasets/<id>/mapping.json` | A mapping made for another food list or class list is refused |
| 4. Prepare | Sources are merged, resized and split into training, validation and held-out photos | `$MEDATA_DATA/prepared/<set id>/` | The held-out set names the prepared set and a checksum of its images; a different split is refused |
| 5. Train | The network is trained and then scored once on the held-out photos | `$MEDATA_DATA/runs/<run>/`: `train.log`, `checkpoint.pt`, `lineage.json` | A held-out photo found in training fails the run. No score is a gate |
| 6. Export | The checkpoint is converted to Core ML and both are run on reference images | `<run>/export/<Model>.mlpackage`, `export.json` | `export.json` says `"passed": false` when the two disagree |
| 7. Bundle | The package is copied into the app and recorded | `Medata/Resources/<Model>.mlpackage`, `Config/bundled.json` | Refused without a passing `export.json`, or when the weights are not the ones it names |

Then the app is built, installed and checked ([below](#build-install-and-confirm)).

What ties the steps together:

- **The version** of a model is the first 12 digits of its checkpoint's SHA-256 (the food model in the app is `5492381a83a0`). It is in `lineage.json`, in the package's metadata, in `Config/bundled.json` and in the phone's launch line.
- **The lineage** (`lineage.json`) holds every setting of the run, the datasets and their licences, and the held-out scores. A run can be repeated from its `settings` block.
- **Nothing is bundled by hand.** `Medata/Resources/` and `Config/bundled.json` are written by `Tools/bundle.py` only, and both are committed.

`$MEDATA_DATA` is `<repository>/data` unless set. It is not in git and is the only copy. Python tools run as `uv run --project Tools <script>`; the Swift tool as `swift run --package-path Tools/medata medata <command>`.

## The food model (segmenter)

The commands of the model in the app, run `r16_size641_foods101_seed1`.

```sh
# 2. Verify the datasets and the starting weights
uv run --project Tools Tools/datasets/datasets.py status
uv run --project Tools Tools/datasets/datasets.py verify foodseg103
uv run --project Tools Tools/datasets/datasets.py verify foodrec2022
uv run --project Tools Tools/datasets/datasets.py verify deeplabv3_mobilenet_v3_large

# 3. Write the food list the mappings are checked against
swift run --package-path Tools/medata medata food-list --out Tools/food_list.json

# 4. Prepare. The folder must be new; its name is the set's id
uv run --project Tools Tools/segmenter/prepare.py --sources foodseg103 foodrec2022 \
  --split-seed 20260715 --out data/prepared/foodseg103_foodrec2022

# 5. Train: about ten hours on the Mac
R=data/runs/r16_size641_foods101_seed1
uv run --project Tools Tools/segmenter/train.py --data data/prepared/foodseg103_foodrec2022 \
  --evaluation-set foodseg103_foodrec2022_heldout --run $R --photometric-augment --seed 1

# 6. Export
uv run --project Tools Tools/segmenter/export.py --run $R \
  --reference-set foodseg103_foodrec2022_reference

# 7. Bundle
uv run --project Tools Tools/bundle.py segmenter $R
```

- The mappings (`mapping.json`) and the evaluation sets (`Tools/datasets/evaluation/foodseg103_foodrec2022_heldout.json`, `…_reference.json`) are written by hand; no tool makes them.
- Training settings not given are the defaults: DeepLabV3 MobileNetV3-Large, 641 px, 12 passes, batch 16. `--resume` with the same settings continues a stopped run from its last complete pass; a change to any setting but `--device` and `--workers` is refused.
- To compare two runs on a set: `Tools/segmenter/evaluate.py --candidate <run> [--incumbent <run>] --set <id>`, which writes `<run>/evaluation.json`.
- Export passes when the package has the food list's channel count, agrees with the checkpoint on more than 99 % of pixels, and no score differs by 0.5 or more. This model: 99.99 % and 0.09.

Details that are not obvious are in `docs/agent-notes/`: `training-datasets.md`, `training-segmenter-data.md`, `training-segmenter-trainer.md`, `training-segmenter-export.md`.

## The shape models

`Reconstruction.mlpackage` (the food's shape from the top-down photo) and `DepthCompletion.mlpackage` (the upper surface from photo and depth) follow the same steps with `Tools/shape/`. Neither is in the app.

```sh
# 4. Prepare shape pairs
uv run --project Tools Tools/shape/prepare.py --kind reconstruction \
  --sources nutrition5k metafood3d --split-seed 20260715 --out data/prepared/<set id>

# 6. Export a published model as it is, or a trained run
uv run --project Tools Tools/shape/export.py --kind reconstruction --published <weights id> \
  --reference-set <id>
uv run --project Tools Tools/shape/export.py --kind completion --run <run> --reference-set <id>

# 7. Bundle
uv run --project Tools Tools/bundle.py reconstruction <run>
uv run --project Tools Tools/bundle.py depth-completion <run>
```

The export's check compares food volumes, worked out by `medata shape-volumes`, in place of pixels. Notes: `training-shape-pairs.md`, `training-shape-export.md`.

## The food database and calibration

The food database (`FoodDatabase.json`: composition, density and servings for each food) is built from source tables, not trained, and bundled the same way. Its version is its edition; the one in the app is `8bb8b2e8132e`.

```sh
swift run --package-path Tools/medata medata food-db build --sources Tools/food_db/sources \
  [--calibration <calibration.json>] --out <file>
uv run --project Tools Tools/bundle.py food-database <file>
```

Calibration factors are fitted from weighed captures and built into the database:

```sh
swift run --package-path Tools/medata medata derive --out <dir>
uv run --project Tools Tools/calibration/fit.py --samples <dir>/calibration-samples.jsonl \
  --densities Tools/food_db/sources/densities.csv --out <calibration.json>
```

Notes: `training-derive.md`, `training-calibration.md`.

## Build, install and confirm

1. **Build.** The app target's build phases check the bundle: `Check models` fails a Release build when `Config/bundled.json` is absent or names a model that is not in `Medata/Resources/`; `Print bundled` prints `bundled segmenter 5492381a83a0` for each model and warns when a file's checksum is not the recorded one. `make` builds are quiet, so the lines appear only with a warning; `SRCROOT=$PWD Config/print-bundled.sh` prints them at any time.
2. **Test.** `make lint` and `make test`. The app's tests run with stub models, so they do not exercise the new model; the export's check in step 6 is what does.
3. **Commit** the package and `Config/bundled.json`, and tag the commit `phone-test-<n>`.
4. **Install.** `make dev TAG=phone-test-<n>` builds that tag in its own worktree, signed for the phone, and installs it. The phone is named by `DEVICE=<name>` as `xcrun devicectl list devices` shows it.
5. **Confirm.** At launch the app logs `event=launch … segmenter=5492381a83a0` (category `app`); the version there is the one in `Config/bundled.json`. About shows the build stamp and each model's licence and attribution.

## Judging a model on real meals

A model is judged on the user's own weighed meals, which reach the Mac from the phone in developer mode. A capture used to fit calibration is never scored.

```sh
medata corpus init                 # once; the corpus is ~/repos/medata-corpus unless MEDATA_CORPUS is set
medata pull --bundles              # copy records and capture bundles from the phone
medata replay <attempt>            # run the estimator on the Mac from a capture's recorded model outputs
medata parity                      # the phone's result beside the Mac's models
medata benchmark --out <file>      # score every method on the weighed captures
medata compare --candidate-segmenter <package> --out <file>   # a candidate against what the app carries
```

Each is `swift run --package-path Tools/medata medata …`; `--help` on a command lists its options. `compare` takes `--candidate-…` and `--incumbent-…` for `segmenter`, `reconstruction`, `depth-completion`, `food-database` and `calibration`. Notes: `training-corpus.md`, `training-replay.md`, `training-mac-benchmark.md`.

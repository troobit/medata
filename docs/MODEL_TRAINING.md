# From datasets to a model on the phone

How Medata's models are made on the Mac, put in the app and confirmed on the phone. The idea comes first, then the seven steps every model takes, then the commands. The rules are in the training [requirements](../specs/training/requirements.md) and [design](../specs/training/design.md).

## What a model does in an estimate

A person looking at a plate sees rice here and chicken there. A phone has only pixels. **Segmentation** is the work of giving every pixel of a photo a class: this one is `white_rice`, that one `chicken`, that one background. The program that does it is the **segmenter**, a neural network that has learnt from about 45,000 photos in which people had already marked each food.

The segmenter says what the foods are and where they are. It knows nothing of size or carbohydrate. The rest of an estimate is worked out from its answer:

```text
photo ──▶ segmenter ──▶ a class for every pixel ──▶ the foods and their outlines
depth or a shape model ──▶ the height of each food above its plate ──▶ volume, cm³
volume × calibration factor × density ──▶ mass, g ──▶ × composition ──▶ carbohydrate, g
```

The calibration factor corrects a method that measures a food too large or too small; it is fitted from meals weighed on a kitchen scale.

| Part | Gives | Made by | In the app |
| --- | --- | --- | --- |
| Segmenter, the food model | For each pixel, a score for each of 104 classes: 101 foods, background, unknown food and unsupported liquid. The highest score wins | Training | Yes |
| Reconstruction model | The shape of the food from the top-down photo alone | Published weights, or training | No |
| Depth-completion model | The surface of the food from the photo and the phone's depth reading together | Published weights, or training | No |
| Food database | Each food's density, composition and servings, and its calibration factors | Built from source tables | Yes |

With no shape model in the app, volume comes from the phone's depth sensor alone. How the app does all this is in the [estimation design](../specs/estimation/design.md#data-flow-of-one-capture).

The food list, the 104 classes in a fixed order, ties the parts together. It is defined in Swift, and `Tools/food_list.json` is the copy the Python tools read. The segmenter, the mappings, the prepared photos and the food database each name the version they were made for, and one made for another version is refused.

## The seven steps

A wrong model does not crash: it gives a wrong answer. So each step reads only what the step before wrote, and refuses to start if that is missing or does not match.

| Step | What happens | Written | What stops it |
| --- | --- | --- | --- |
| 1. Describe | A dataset, or a set of published starting weights, is downloaded by hand and described: source, checksums, licence, attribution and, for a dataset, its classes | `Tools/datasets/<id>/dataset.json` and `classes.txt`, or `Tools/datasets/weights/<id>.json` | |
| 2. Verify | The files on disk are checked against the description | `$MEDATA_DATA/<id>/verified.json` | Every later tool refuses a dataset that is not verified |
| 3. Map | Each class of the dataset is matched by hand to a food in the food list. One left out becomes unknown food | `Tools/datasets/<id>/mapping.json` | A mapping made for another food list or class list is refused |
| 4. Prepare | The datasets are merged into the app's classes and split: photos to train on, photos to follow progress with, and **held-out** photos, which the model never learns from | `$MEDATA_DATA/prepared/<set id>/` | A folder that exists is refused |
| 5. Train | The network goes over the training photos several times, then is scored once on the held-out ones | `$MEDATA_DATA/runs/<run>/`: `train.log`, `checkpoint.pt` (the trained network), `lineage.json` (what made it) | A held-out photo found in training fails the run. A low score stops nothing |
| 6. Export | The checkpoint is converted to Core ML, the format the iPhone runs, and both are run on a few **reference** photos | `<run>/export/<Model>.mlpackage`, `export.json` | `export.json` says `"passed": false` when the two disagree |
| 7. Bundle | The package is copied into the app and recorded | `Medata/Resources/<Model>.mlpackage`, `Config/bundled.json` | Refused without a passing `export.json`, or when the weights are not the ones it names |

Then the app is [built, installed and checked](#build-install-and-confirm), and the model is [judged on real meals](#judging-a-model-on-real-meals).

- **The version** of a model is the first 12 digits of its checkpoint's SHA-256. The food model in the app is `5492381a83a0`. The same version is in `lineage.json`, in the package, in `Config/bundled.json` and in the phone's launch line, so a model on a phone can be traced to its run.
- **The lineage** holds the run's settings, its datasets and their licences, and the held-out scores. A run can be repeated from its `settings` block.
- **The held-out and reference sets** are described in `Tools/datasets/evaluation/<id>.json`, written by hand. Each names a prepared set and a checksum of its photos, so a prepared set that was split differently is refused.
- **Nothing is bundled by hand.** `Tools/bundle.py` alone writes the models, the food database and `Config/bundled.json`.
- **Models stay in `data/`, never in git.** `Config/bundled.json`, which is in git, records each model's version, checksum and run. `make models` puts the recorded ones in `Medata/Resources/`, which git ignores for models. `make debug`, `make release` and `make dev` do it themselves; before a build in Xcode, run `make models`. Keep `data/`: it holds the only copy of what was trained.

## Before the commands

- Run them from the repository root. Python tools run as `uv run --project Tools <script>`, the Swift tool as `swift run --package-path Tools/medata medata <command>`. `--help` lists the options of either.
- `$MEDATA_DATA` holds the datasets, prepared sets and runs. It is `data/` in the checkout unless set. It is not in git and is the only copy. In a second worktree, set it to the first one's `data/` and write that path in place of `data/` below; `make models` alone finds it by itself.
- A training run has a row in [RUNBOOK.md](RUNBOOK.md) before it starts.

## The food model (segmenter)

The commands that made the model in the app, run `r16_size641_foods101_seed1`.

```sh
# 2. Verify the datasets and the starting weights
uv run --project Tools Tools/datasets/datasets.py status
uv run --project Tools Tools/datasets/datasets.py verify foodseg103
uv run --project Tools Tools/datasets/datasets.py verify foodrec2022
uv run --project Tools Tools/datasets/datasets.py verify deeplabv3_mobilenet_v3_large

# 3. Only after a change to the app's food list: write the copy the mappings are checked against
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

- **Training.** Settings not given are the defaults: a DeepLabV3 MobileNetV3-Large network, photos fitted to 641 px, 12 passes over the photos, 16 photos at a time. The same command with `--resume` continues a stopped run from its last complete pass; a change to any setting but `--device` and `--workers` is refused.
- **Scores.** Each is an overlap: the area where the model and the label agree, divided by the area either of them marks. 1 is perfect. This model has 0.78 for food against everything else and 0.37 averaged over the foods.
- **Comparing two runs.** `Tools/segmenter/evaluate.py --candidate <run> [--incumbent <run>] --set <id>` writes `<candidate>/evaluation.json`.
- **Export** passes when the package has the food list's number of classes, picks the same class as the checkpoint on more than 99 % of pixels, and no score differs by 0.5 or more. This model: 99.99 % and 0.09.

What is not obvious in each step: [datasets](agent-notes/training-datasets.md), [preparing](agent-notes/training-segmenter-data.md), [training](agent-notes/training-segmenter-trainer.md), [export and bundling](agent-notes/training-segmenter-export.md).

## The shape models

The reconstruction and depth-completion models take the same steps with `Tools/shape/`. A published model needs no training: its weights are described and verified, then exported as they are. The photos its export is checked on still come from a prepared set.

**Both published models are in the app**, exported as they are, with their packages in `$MEDATA_DATA/<weights id>/export/`. Neither has been run on the phone. To take one out of a build, remove its entry from `Config/bundled.json`; the next `make` removes the package.

| Model | Published weights | Size | Not yet known |
| --- | --- | --- | --- |
| Depth completion | `prompt_depth_anything_small` | 99.3 MiB | Its time on the phone |
| Reconstruction | `depth_pro` | 1,814 MiB | Whether the phone has the memory and time to run it. On the Mac it takes 4.3 GB or more |

```sh
# 4. Prepare pairs of a photo and its measured shape; --kind is reconstruction or completion
uv run --project Tools Tools/shape/prepare.py --kind completion \
  --sources nutrition5k metafood3d --split-seed 20260715 \
  --out data/prepared/nutrition5k_metafood3d_completion_foods101

# 5. Train from published weights, then score on the held-out pairs
uv run --project Tools Tools/shape/train.py --kind completion \
  --data data/prepared/nutrition5k_metafood3d_completion_foods101 \
  --evaluation-set nutrition5k_metafood3d_completion_heldout \
  --run data/runs/<run> --start prompt_depth_anything_small --seed 1
uv run --project Tools Tools/shape/evaluate.py --candidate data/runs/<run> \
  --set nutrition5k_metafood3d_completion_heldout

# 6. Export published weights (depth_pro, prompt_depth_anything_small) or a run's checkpoint
uv run --project Tools Tools/shape/export.py --kind completion \
  --published prompt_depth_anything_small --reference-set nutrition5k_metafood3d_completion_reference
uv run --project Tools Tools/shape/export.py --kind completion --run data/runs/<run> \
  --reference-set nutrition5k_metafood3d_completion_reference

# 7. Bundle; the run of published weights is $MEDATA_DATA/<weights id>
uv run --project Tools Tools/bundle.py depth-completion <run>
```

For the reconstruction model put `reconstruction` in place of `completion` throughout, start from `depth_pro`, and bundle with `bundle.py reconstruction <run>`.

The export's check compares food volumes, which it has `medata shape-volumes` work out, in place of pixels. The reference set has to be of the current food list. Notes: [pairs](agent-notes/training-shape-pairs.md), [training and evaluation](agent-notes/training-shape-trainer.md), [export](agent-notes/training-shape-export.md).

### Trying a model without bundling it

The **model host** runs models on the Mac and answers the phone over the local network. The phone sends a capture's photo and depth, and uses the answer in place of its own models'.

```sh
uv run --project Tools Tools/host/serve.py --reconstruction depth_pro \
  --completion prompt_depth_anything_small --segmenter data/runs/r16_size641_foods101_seed1
```

It prints the address to type into **Settings > Developer > Model host**. The phone waits 10 seconds for an answer, then uses its own models. Notes: [model host](agent-notes/training-host.md).

## The food database and calibration

The food database, `FoodDatabase.json`, is built from the source tables in `Tools/food_db/sources/`, not trained. It needs no export. Its version is called its edition; the one in the app is `8bb8b2e8132e`.

```sh
swift run --package-path Tools/medata medata food-db build --sources Tools/food_db/sources \
  [--calibration <calibration.json>] --out <file>
uv run --project Tools Tools/bundle.py food-database <file>
```

A calibration factor corrects the volume a method measures for a food. Factors are fitted to meals whose foods were weighed, then built into the database with `--calibration`:

```sh
swift run --package-path Tools/medata medata derive --out <dir>
uv run --project Tools Tools/calibration/fit.py --samples <dir>/calibration-samples.jsonl \
  --densities Tools/food_db/sources/densities.csv --out <calibration.json>
```

`derive` takes its samples from the [corpus](#judging-a-model-on-real-meals). `medata dataset-samples <id> --out <dir>` makes them from Nutrition5k or MetaFood3D, and `--samples` takes several files. Notes: [derive](agent-notes/training-derive.md), [calibration](agent-notes/training-calibration.md).

## Build, install and confirm

1. **Check the bundle.** `SRCROOT=$PWD Config/print-bundled.sh` prints a line such as `bundled segmenter 5492381a83a0` for each entry of `Config/bundled.json`, and warns when a file's checksum is not the recorded one. Every build runs it, but `make` builds are quiet and show its lines only with a warning. A Release build fails when `Config/bundled.json` is absent or names a model that is not in `Medata/Resources/`. `make models` puts a missing model back.
2. **Test.** `make lint`, `make test` and `make test-ui`. The app's tests run with stub models, so they say nothing of the new one. The export's check, step 6 of the seven, does.
3. **Commit** `Config/bundled.json`, and tag the commit `phone-test-<n>`. The package is not committed.
4. **Install.** `git checkout phone-test-<n>`, then `make dev DEVICE=<name>`, which builds what is checked out, signed for the phone, and installs it. The name is the one `xcrun devicectl list devices` shows.
5. **Confirm.** Open Console on the Mac, select the phone, turn on Action > Include Info Messages, start streaming with the filter `subsystem:rtob.MeData`, and open the app on the phone. It logs `event=launch … segmenter=5492381a83a0`, which should be the version in `Config/bundled.json`. About shows the build stamp and each model's licence and attribution.

## Judging a model on real meals

Held-out scores say how well a model outlines foods, not how near the carbohydrate is. That is judged on the user's own meals, weighed on a kitchen scale and recorded on the phone in developer mode. They are copied to the **corpus**, a folder on the Mac, where the phone's own estimator runs on them again. A meal used to fit calibration is never scored.

```sh
medata corpus init                 # once, in a new or empty folder: ~/repos/medata-corpus, or $MEDATA_CORPUS
medata pull --bundles              # copy records and capture bundles from the phone
medata replay <attempt>            # run the estimator again from what the models gave on the phone
medata parity                      # what the app's models give on the Mac, beside what they gave on the phone
medata benchmark --out <file>      # score every method on the weighed captures
medata compare --candidate-segmenter <package> --out <file>   # a candidate against what the app carries
```

Here `medata` is short for `swift run --package-path Tools/medata medata`, and an attempt is the identifier of one capture. `compare` takes `--candidate-…` and `--incumbent-…` for `segmenter`, `reconstruction`, `depth-completion`, `food-database` and `calibration`; its verdict stops nothing from being bundled.

Two more commands judge the remote models. With a model named, each makes calls that are paid for, using the key in `ANTHROPIC_API_KEY` or `OPENAI_API_KEY`:

- `medata remote-score --model <model>` asks a remote model about the weighed captures and keeps its answers, so a second run makes no call. `--offline` reports from the kept answers alone.
- `medata outside-check` counts how many weighed foods of a public dataset the food model names. With `--model <model>` it asks a remote model too, and keeps nothing: every run pays for all 200 photos.

Notes: [corpus](agent-notes/training-corpus.md), [replay and parity](agent-notes/training-replay.md), [benchmark and compare](agent-notes/training-mac-benchmark.md), [remote scoring](agent-notes/training-remote-score.md).

## The estimate order

An estimate can be made by several methods, and the **estimate order** says which one the app shows: the first in the order that the capture allows. The app has a default order. `medata order build` makes one from evidence: it scores every method on the weighed meals and moves one up only when it is clearly better than the one above, over 30 or more shared meals. With fewer, it gives the default order back.

```sh
medata order build [--previous <estimate-order.json>] --out <file>
uv run --project Tools Tools/bundle.py order <file>
```

No order file is in the app, because no weighed meals have been collected to make one from. Notes: [estimate order](agent-notes/training-order.md).

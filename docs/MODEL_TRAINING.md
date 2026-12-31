# From datasets to a model on the phone

How Medata's models are made on a Mac, from an empty data folder to a model placed in the app. It is written for someone who knows Python and a shell and has never trained a model. The idea comes first, then the seven steps every model takes, then each step with its commands, what they print and what to do when one refuses. [RELEASE.md](RELEASE.md#promote-a-model) takes over from there, to the phone and back. The rules are in the training [requirements](../specs/training/requirements.md) and [design](../specs/training/design.md).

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
| Reconstruction model | The shape of the food from the top-down photo alone | Published weights, or training | Yes, as published ([figures on the phone](#the-shape-models)) |
| Depth-completion model | The surface of the food from the photo and the phone's depth reading together | Published weights, or training | Yes, as published |
| Food database | Each food's density, composition and servings, and its calibration factors | Built from source tables | Yes |

The last two models are called the *shape models*. How the app uses all this is in the [estimation design](../specs/estimation/design.md#data-flow-of-one-capture).

The food list, the 104 classes in a fixed order, ties the parts together. It is defined in Swift, and `Tools/food_list.json` is the copy the Python tools read. The mappings, the prepared photos, the food model and the food database each name the version they were made for, and one made for another version is refused.

### Words used here

| Word | Meaning |
| --- | --- |
| Weights | The numbers inside a network. Training is changing them; a model is a network with its weights |
| Starting weights | Weights someone else trained on ordinary photos and published. Training from them needs far fewer photos than training from nothing |
| Label, or mask | The right answer for a photo: an image in which each pixel's value is its class |
| Pass, or epoch | Once through all the training photos |
| Step | One small change of the weights, made from one *batch* of photos, 16 here. A pass is 2,844 steps |
| Loss | How wrong the network is on a batch, as one number. Training makes it smaller. It can be compared only between runs with the same settings |
| Overlap, or IoU | The area where the model and the label agree, divided by the area either of them marks. 1 is perfect, 0 is no overlap |
| Held-out photos | Photos the model never learns from, kept to score it. A score on photos it has learnt from says nothing |
| Checkpoint | A file with the weights, `checkpoint.pt` |
| Core ML package | The form of a model the iPhone runs, a folder named `….mlpackage` |

## The seven steps

A wrong model does not crash: it gives a wrong answer. So each step reads only what the step before wrote, and refuses to start if that is missing or does not match.

| Step | What happens | Written | What stops it |
| --- | --- | --- | --- |
| 1. Describe | A dataset, or a set of starting weights, is downloaded by hand and described: source, checksums, licence, attribution and, for a dataset, its classes | `Tools/datasets/<id>/dataset.json` and `classes.txt`, or `Tools/datasets/weights/<id>.json` | |
| 2. Verify | The files on disk are checked against the description | `$MEDATA_DATA/<id>/verified.json` | Every later tool refuses a dataset that is not verified |
| 3. Map | Each class of the dataset is matched by hand to a food in the food list. One left out becomes unknown food | `Tools/datasets/<id>/mapping.json` | A mapping made for another food list or class list is refused |
| 4. Prepare | The datasets are merged into the app's classes and split: photos to train on, photos to follow progress with, and held-out photos | `$MEDATA_DATA/prepared/<set id>/` | A folder that exists stops it with `FileExistsError` |
| 5. Train | The network goes over the training photos several times, then is scored once on the held-out ones | `$MEDATA_DATA/runs/<run>/`: `train.log`, `checkpoint.pt`, `lineage.json` (what made it, and its scores) | A held-out photo found in training fails the run. A low score stops nothing |
| 6. Export | The checkpoint is converted to a Core ML package, and both are run on a few **reference** photos | `<run>/export/<Model>.mlpackage`, `export.json` | Exit status 1, and both in `<run>/export-unpassed/` with `"passed": false`, when the two disagree |
| 7. Bundle | The package is copied into the app and recorded | `Medata/Resources/<Model>.mlpackage`, `Config/bundled.json` | Refused without a passing `export.json`, or when the weights are not the ones it names |

Steps 1 and 3 are done for every dataset used here, and their files are in git. With an empty data folder, you download, then start at step 2.

- **The version** of a model is the first 12 digits of its checkpoint's SHA-256. The food model in the app is `5492381a83a0`. The same version is in `lineage.json`, in the package, in `Config/bundled.json` and in the phone's launch line, so a model on a phone can be traced to its run.
- **The lineage** holds the run's settings, its datasets and their licences, the commit and the held-out scores. A run can be repeated from its `settings` block.
- **The held-out and reference sets** are described in `Tools/datasets/evaluation/<id>.json`. Each names a prepared set and a checksum of its photos, so a prepared set that was split differently is refused.
- **Nothing is bundled by hand.** `Tools/bundle.py` alone writes the models, the food database and `Config/bundled.json`.
- **Models stay in `data/`, never in git.** `Config/bundled.json`, which is in git, records each model's version, checksum and run. `make models` puts the recorded ones in `Medata/Resources/`, which git ignores for models. `make debug`, `make release` and `make dev` do it themselves; before a build in Xcode, run `make models`. `data/` holds the only copy of what was trained. The datasets can be downloaded again and prepared again; a run cannot be made again exactly. So back up each run's `checkpoint.pt`, `lineage.json` and `export/`, and the [corpus](#judging-a-model-on-real-meals).

## What it takes

Every figure in this document was measured on one Mac, a MacBook Pro with an M5 Pro and 64 GB of memory. Nothing was recorded on another. Sizes are in units of 1,000.

| | Food model | Shape models |
| --- | --- | --- |
| Downloads | 6.6 GB | 17 GB |
| Disk for everything, archives included | 12 GB | 75 GB |
| Longest step | Training, 10 hours | Exporting the reconstruction model, 8 minutes. Nobody has trained either beyond a trial |
| Most memory | 19 GB, training | 27 GB, exporting the reconstruction model |

You also need `uv` (`brew install uv`), which builds the Python environment at the first command (0.8 GB), and Xcode for the Swift tool `medata` ([QUICKSTART.md](QUICKSTART.md#prerequisites)).

- Run every command from the repository root. Python tools run as `uv run --project Tools <script>`, the Swift tool as `swift run --package-path Tools/medata medata <command>`. `--help` lists the options of either.
- `$MEDATA_DATA` is the data folder: datasets, prepared sets and runs. The tools use `data/` in the checkout when it is not set. It is not in git. Set it once in each shell, as a full path, and the commands below work from any checkout:

  ```sh
  export MEDATA_DATA=$PWD/data     # in a second worktree, the first one's data/
  mkdir -p $MEDATA_DATA
  ```

- Converting a model prints `Torch version 2.16.0 has not been tested with coremltools`, and so does bundling one. It means nothing here: the export's own check is what tells.
- [RUNBOOK.md](RUNBOOK.md) lists every run. A new one gets its row there before it starts.

To see that the tools work before downloading anything, run their tests. They train tiny networks on made-up photos:

```sh
uv run --project Tools pytest Tools/segmenter     # about a minute; ends "231 passed"
```

## Getting the data

`Tools/datasets/<id>/dataset.json` gives each dataset's source, files and checksums. After each download, `verify` hashes the files, and its last line must be `<id>: verified`. That is the proof that you have the same bytes the models here were made from.

```sh
uv run --project Tools Tools/datasets/datasets.py status          # the state of every dataset
uv run --project Tools Tools/datasets/datasets.py verify <id>     # check one
```

`status` lists `verified`, `absent`, `not verified` or `checksum mismatch`. Only what a model is made from has to be verified for it.

| Dataset | What it is | Download | On disk, as used | For |
| --- | --- | --- | --- | --- |
| `foodseg103` | 7,118 photos, each pixel labelled by hand | 1.3 GB | 1.3 GB | Food model |
| `foodrec2022` | 40,962 photos from a food diary app, foods outlined | 5.3 GB | 2.5 GB | Food model |
| `deeplabv3_mobilenet_v3_large` | Starting weights | 44 MB | 44 MB | Food model |
| `nutrition5k` | 3,490 canteen plates from above, with a depth camera | 3.2 GB | 3.2 GB | Shape models |
| `metafood3d` and `metafood3d_textures` | 3D scans of 637 foods, and their colours | 11.8 GB | 40.2 GB | Shape models |
| `prompt_depth_anything_small` | Weights of the depth-completion model | 100 MB | 100 MB | Shape models |
| `depth_pro` | Weights of Depth Pro, a second reconstruction model, not in the app. `train.py` trains it | 1.9 GB | 1.9 GB | Shape models |
| `depth_pro_2_l` | Weights of the reconstruction model, Depth Pro 2 L | 1.3 GB | 1.3 GB | Shape models |

The food database's sources, and what is odd in each dataset, are in the [dataset notes](agent-notes/training-datasets.md).

### For the food model

FoodSeg103 comes as four Parquet files, which hold the photos and masks. The second command unpacks them, in a few seconds:

```sh
mkdir -p $MEDATA_DATA/foodseg103 $MEDATA_DATA/foodseg103_hf
for file in train-0000{0,1,2}-of-00003 validation-00000-of-00001; do
  curl -fL -C - -o $MEDATA_DATA/foodseg103_hf/$file.parquet \
    https://huggingface.co/datasets/EduardoPacheco/FoodSeg103/resolve/main/data/$file.parquet
done
curl -fL -o $MEDATA_DATA/foodseg103/category_id.txt \
  https://huggingface.co/datasets/justinsiow/FoodSeg103/resolve/main/category_id.txt

uv run --project Tools --with pyarrow python - <<'EOF'
import os
from pathlib import Path
import pyarrow.parquet as pq

data = Path(os.environ["MEDATA_DATA"])
for file in sorted((data / "foodseg103_hf").glob("*.parquet")):
    split = "train" if file.name.startswith("train") else "test"
    photos, masks = (data / f"foodseg103/Images/{kind}/{split}" for kind in ("img_dir", "ann_dir"))
    photos.mkdir(parents=True, exist_ok=True)
    masks.mkdir(parents=True, exist_ok=True)
    for batch in pq.ParquetFile(file).iter_batches(100, columns=["image", "label"]):
        for row in batch.to_pylist():
            name = Path(row["image"]["path"])
            (photos / name.name).write_bytes(row["image"]["bytes"])
            (masks / f"{name.stem}.png").write_bytes(row["label"]["bytes"])
EOF
```

Food Recognition 2022 is on Kaggle, which needs a free account and an API token (`uvx kaggle --help` says where to put it). The archive can be downloaded in a browser instead, from the dataset's `source` address, into the same folder:

```sh
uvx kaggle datasets download sainikhileshreddy/food-recognition-2022 -p $MEDATA_DATA/foodrec2022/raw
unzip -q $MEDATA_DATA/foodrec2022/raw/food-recognition-2022.zip 'raw_data/*' -d $MEDATA_DATA/foodrec2022
```

The starting weights go in PyTorch's own cache, where the description looks for them:

```sh
curl -fL --create-dirs -o ~/.cache/torch/hub/checkpoints/deeplabv3_mobilenet_v3_large-fc3c493d.pth \
  https://download.pytorch.org/models/deeplabv3_mobilenet_v3_large-fc3c493d.pth
```

Then verify all three. Each takes seconds:

```sh
for id in foodseg103 foodrec2022 deeplabv3_mobilenet_v3_large; do
  uv run --project Tools Tools/datasets/datasets.py verify $id
done
```

Once they are verified, `foodseg103_hf/` and `foodrec2022/raw/` can go; no tool reads them.

### For the shape models

Nutrition5k is a public Google Cloud folder. This took 8 minutes. The two `-o` settings matter: with its default of several processes, `gsutil` stopped for good on this Mac. The same command again fetches only what is missing (`-n`).

```sh
mkdir -p $MEDATA_DATA/n5k $MEDATA_DATA/dish_ids
from=gs://nutrition5k_dataset/nutrition5k_dataset
get() { uvx gsutil -o GSUtil:parallel_process_count=1 -o GSUtil:parallel_thread_count=24 -m cp -n -r "$@"; }
get $from/imagery/realsense_overhead $MEDATA_DATA/n5k/
get $from/metadata $MEDATA_DATA/
get $from/dish_ids/splits $MEDATA_DATA/dish_ids/
```

MetaFood3D is downloaded in a browser from <https://lorenz.ecn.purdue.edu/~food3d/>, after its access form. Two files are needed, `3D_Mesh.tar.gz` and the nutrition workbook. The browser puts `_MetaFood3D_new_` before their names; move them to `$MEDATA_DATA` under those names. The page also offers renders and videos, 233 GB, which no tool reads. The scans and their colour images are unpacked apart, in under two minutes:

```sh
mkdir -p $MEDATA_DATA/metafood3d $MEDATA_DATA/metafood3d_textures
meshes=$MEDATA_DATA/_MetaFood3D_new_3D_Mesh.tar.gz
tar xzf $meshes -C $MEDATA_DATA/metafood3d --include='*.obj'
tar xzf $meshes -C $MEDATA_DATA/metafood3d_textures --include='*.jpg' --include='*.png'
```

`metafood3d` also lists a small table made from the workbook, `metadata.csv`. Run the script that makes it, from the [dataset notes](agent-notes/training-datasets.md#metafood3ds-table), before verifying.

The weights come from Hugging Face, at the exact revision described:

```sh
uv run --project Tools hf download depth-anything/prompt-depth-anything-vits-hf \
  config.json model.safetensors preprocessor_config.json --revision 6f3768a5383d95a904ec00d2a7ca3bd186f8797e
uv run --project Tools hf download apple/DepthPro-hf \
  config.json model.safetensors preprocessor_config.json --revision de816c8ce7168afcb231f96d501d72b869d0beda
uv run --project Tools hf download apple/DepthPro2-L config.json model.safetensors \
  --revision 849dc5461267e0bc006ec63ab46920ea1ed98702 --local-dir ${MEDATA_DATA:-data}/depth_pro_2_l
for id in nutrition5k metafood3d metafood3d_textures prompt_depth_anything_small depth_pro depth_pro_2_l; do
  uv run --project Tools Tools/datasets/datasets.py verify $id
done
```

## The food model (segmenter)

The commands below made the model in the app, run `r16_size641_foods101_seed1`.

### Prepare

```sh
uv run --project Tools Tools/segmenter/prepare.py --sources foodseg103 foodrec2022 \
  --split-seed 20260715 --out $MEDATA_DATA/prepared/foodseg103_foodrec2022
```

It takes 30 seconds and 280 MB, as the photos are links to the originals. The folder must be new, and its name is the set's id. The end of the output should read:

```text
skipped                        26
  …
  copy of a training image     26
  …
foodseg103_foodrec2022: 45515 train, 711 val, 1828 heldout
```

A held-out photo that is nearly the same as a training photo is left out, because scoring on it would flatter the model. **Read these lines.** A dataset that is missing is only reported, as `foodrec2022: absent: …`, and the set is made without it.

The same sources and seed always give the same split, so a prepared set can be deleted and made again. Another seed or source gives another split, which needs [its own evaluation sets](#a-new-dataset-or-split).

### Train

```sh
R=$MEDATA_DATA/runs/<run>        # a new name for each run
caffeinate -is uv run --project Tools Tools/segmenter/train.py \
  --data $MEDATA_DATA/prepared/foodseg103_foodrec2022 \
  --evaluation-set foodseg103_foodrec2022_heldout --run $R \
  --loss combined --photometric-augment --seed 1
```

- **Time.** The run took 9 hours 50 minutes to train, 47 to 57 minutes a pass, and 9 minutes to score.
- **Keep the Mac awake:** on mains power with the lid open, and a charger that [keeps up](#a-run-that-slows-to-nothing). `caffeinate` holds off idle sleep, not a closed lid. Do other heavy work on another day: a second job on the GPU slows both.
- **Train from a clean commit, in a checkout nobody edits.** Python helpers that start late read the code as it then is on disk, and the lineage records the commit but not uncommitted changes. A worktree does it: `git worktree add --detach .worktrees/train`, with `MEDATA_DATA` still the main checkout's folder.
- **To close the terminal meanwhile,** put `nohup` before the command and `> /dev/null 2>&1 &` after it. Everything is in `train.log` as well.

What the settings mean, and their value in this run. All but the three on the command line are defaults:

| Setting | Value | Meaning |
| --- | --- | --- |
| `--loss` | `combined`; the default is `ce` | How an error is counted: half by pixel (cross-entropy), half by overlap (dice), so that small foods count |
| `--photometric-augment` | On; off by default | Vary each photo's brightness, contrast and colour at random, so that lighting is not what is learnt |
| `--seed` | 1; none by default | Fixes the order of the photos and the random numbers. Two runs with one seed still differ a little |
| `--arch` | `deeplab_mnv3` | The network: DeepLabV3 with a MobileNetV3-Large base, 11 million weights. `deeplabv3plus_mnv3` is the other, about 1.5 times slower |
| `--target-size` | 641 | Pixels on the longer side of the photo as the network sees it. The time grows with its square |
| `--epochs` | 12 | Passes over the photos |
| `--batch-size` | 16 | Photos in a step. More needs more memory |
| `--lr` | 0.001 | Learning rate: how large a step is. It falls during the run |

### Watch it

```sh
tail -f $R/train.log
```

The first two lines come within seconds. The first must say that no held-out image is used in training, and the second `on mps`, the Mac's GPU; `on cpu` would be far slower:

```text
02:02:44 evaluation set foodseg103_foodrec2022_heldout: 1828 images, 0 of them used in training
02:02:45 training deeplab_mnv3 on mps: 45515 images, 711 for validation, epochs 1 to 12, PyTorch 2.16.0, commit e9be0549cbfe
02:03:46 epoch 1 step 59/2844, loss 1.3369, 15.5 images/s, finish 2026-12-24 11:59
```

If the first line does not say `0 of them`, stop: the run would train to the end and then refuse to give a score.

Then there is a line a minute, and one at the end of each pass:

```text
02:59:19 epoch 1/12 complete, loss 0.8752, validation food-class overlap 0.0916, learning rate 1.00e-03
```

From this run:

| Pass | Loss | Validation overlap |
| --- | --- | --- |
| 1 | 0.8752 | 0.0916 |
| 2 | 0.7731 | 0.1108 |
| 4 | 0.6999 | 0.1657 |
| 8 | 0.5951 | 0.2279 |
| 11 | 0.5233 | 0.2685 |
| 12 | 0.5036 | 0.2650 |

The **validation overlap** is measured on 711 photos kept apart to follow progress. It is a sign of life, not the score: some of those photos are near copies of training ones, and it counts differently from the final figures.

| What you see | What it means |
| --- | --- |
| Loss falls quickly in the first pass, then slowly; the overlap rises, with small dips | Healthy |
| Loss goes on falling while the overlap falls over several passes | The network is learning the photos by heart (*overfitting*). More passes will not help |
| Loss does not fall in the first pass | The settings or the labels are wrong. Stop it |
| `stopped: the loss is nan at epoch …` | The numbers ran away, usually from too high a learning rate. It is a new run with a lower `--lr` |
| `images/s` falls from about 15 to under 1, and the finish date moves out by days | Something is starving the run, most often memory. See [below](#a-run-that-slows-to-nothing) |
| No line for some minutes at the end of a pass | Normal: the validation prints nothing |
| The process stays for a minute after its last line | Normal: its helpers are closing |

The last two lines are the model's version and its score:

```text
11:52:37 saved …/runs/r16_size641_foods101_seed1/checkpoint.pt, version 5492381a83a0
12:01:24 evaluated on foodseg103_foodrec2022_heldout: food 0.7830, classes 0.3741, 1828 images
```

### Stop and resume

Control-C stops a run. One in the background is stopped with `kill $!` in the terminal that started it, or from another with `pkill -f segmenter/train.py`; `tail -1 $R/train.log` then no longer changes. The work since the last complete pass is lost. To go on, give the same command with `--resume`. If it was stopped in the first pass there is nothing to resume, and the command is given again without it.

Every setting but `--device` and `--workers` must be what it was; the tool names the one that differs. A run stopped while it was being scored also takes `--resume`, and only scores.

#### A run that slows to nothing

The run `r19_dlv3plus_641_foods101_seed1` is an example. It ran at 10 images a second for four hours, fell to under 1 within four minutes in its third pass, and after each restart soon after was as slow or ended with:

```text
torch.OutOfMemoryError: MPS command buffer execution failed: Insufficient Memory …
```

Resumed later from its last complete pass, it ran at 7 to 9 images a second. What else held the memory was not recorded. Look at Memory Pressure in Activity Monitor, close what is large (other training, simulators, local language models), restart the Mac if it stays high, then resume. The last complete pass is safe. A smaller `--batch-size` also needs less memory, but that is a new run, not a resume.

**A smaller drop, by a tenth or so, can have other causes.** One to check is power: a charger too weak for the Mac lets the battery drain during a run, though it is plugged in.

```sh
pmset -g batt                                       # the battery's charge, and whether it is charging
system_profiler SPPowerDataType | grep -i wattage   # what the charger gives, in watts
```

Run the first again after half an hour: a charge that falls on `AC Power` means the charger does not keep up. In one afternoon `r19` went from 8.7 to 7.9 images a second while the battery fell to 15 %. Other work ran on the Mac too, so the cause is not proven.

### Judge the run

The scores are in the `evaluation` block of `lineage.json`:

| Figure | Bundled model | What it says |
| --- | --- | --- |
| `food_iou` | 0.78 | Overlap of food against everything else, whatever the food. This decides how much of the plate is measured |
| `mean_iou` | 0.37 | Overlap of each food, averaged over the foods. A food given the wrong name counts as wrong twice |
| `region_iou` | 0.48 | Overlap of each separate patch of food |
| `boundary_f2` | 0.34 | How well the outlines match, to 2 pixels |
| `shortlist_top3_hit` | 0.74 | How often the right food is among the model's first three for a patch |
| `class_iou` | 0.76 broccoli, 0.58 white rice, 0.06 pork | Each food with 20 or more held-out photos: 51 of the 101 |

Those numbers look low because 101 foods that resemble each other are hard to tell apart. They are for comparing models, not for saying how near the carbohydrate is.

To compare two runs, score both on the same set:

```sh
uv run --project Tools Tools/segmenter/evaluate.py --candidate $R \
  --incumbent $MEDATA_DATA/runs/<other run> --set foodseg103_foodrec2022_heldout
```

It takes about 8 minutes for each model, prints a table and writes `<candidate>/evaluation.json`. The bundled model beside a checkpoint of 4 passes with the same recipe:

```text
figure              images  candidate  incumbent  difference  mark
food_iou            1828    0.7830     0.7285     +0.0545     tolerance not stated
mean_iou            1828    0.3741     0.2188     +0.1553
white_rice          150     0.5830     0.4346     +0.1484     tolerance not stated
pork                98      0.0571     0.0088     +0.0483     tolerance not stated
```

How to read it:

1. **Small differences are noise.** Two runs of one recipe do not score the same. `mean_iou` is marked `within tolerance` when the difference is under 0.025, and then neither model is shown to be better. The other figures have no stated tolerance: only one full run of the recipe has been made on this set, so how much they move by chance is not measured. To be surer of a small gain, train both recipes again with another seed.
2. **Change one setting a run.** Otherwise you cannot tell which one helped.
3. **Compare on the same held-out set only.** Figures from another set, or from the training log, are not comparable.
4. **Look at the foods that carry carbohydrate:** rice, pasta, bread, potato. A better average can hide a worse staple. A food with few photos moves a lot by chance.
5. **Choosing is left to you.** No rule in the tools or the spec weighs one figure against another. A reasonable reading: a candidate is better when `mean_iou` is up by more than the tolerance and `food_iou` is not down. Where the average rises and a staple falls, these scores cannot settle it.
6. **The last word is [real meals](#judging-a-model-on-real-meals).** No score stops a model from being bundled.

### Export

```sh
uv run --project Tools Tools/segmenter/export.py --run $R \
  --reference-set foodseg103_foodrec2022_reference
```

It takes 15 seconds and ends with its report, for this model:

```text
weights_bytes         44141376
channels              104
channels_expected     104
pixel_agreement       0.99987
max_score_difference  0.0928
passed                True
```

Converting can change a model's answers, so the package and the checkpoint are both run on 16 photos. It passes when they pick the same class on more than 99 % of pixels, no score differs by 0.5 or more, and the number of classes is the food list's. Otherwise it prints `failed: …` and exits with 1. The failed package and its report stay in `<run>/export-unpassed/`, and `<run>/export/` still holds the last one that passed, which is what `bundle.py` takes. A pass says that the package is the model you trained, not that the model is good.

### Bundle

```sh
uv run --project Tools Tools/bundle.py segmenter $R      # prints: bundled segmenter <version>
git diff Config/bundled.json
```

The files go into the checkout the command is run from. Bundling the model that is already recorded changes nothing, so the `git diff` is empty.

**Every model `Config/bundled.json` lists must be in the data folder**, or `make models` stops with `no export report`, and with it `make debug`, `make release` and `make dev`. Starting from an empty data folder, that means the two shape models as well: [export them](#put-a-published-model-in-the-app), or delete the `reconstruction` and `depth-completion` entries.
 From here, [RELEASE.md](RELEASE.md#promote-a-model) has the commit, the install, the check on the phone and the way back.

What is not obvious in each step: [datasets](agent-notes/training-datasets.md), [preparing](agent-notes/training-segmenter-data.md), [training](agent-notes/training-segmenter-trainer.md), [export and bundling](agent-notes/training-segmenter-export.md).

## When a step refuses

A refusal is one line and exit status 1. A Python traceback is a fault, except after Control-C and in the two cases marked here.

| Message | What to do |
| --- | --- |
| `<id>: absent: … is not on this Mac` | Download it, or set `MEDATA_DATA` to the folder that has it |
| `<id>: not verified: …` | `datasets.py verify <id>`. It is also said when a file was added, removed or changed since |
| `checksum mismatch` | The files are not those described: a broken download, or a newer release. Download it again; a newer release needs its description and mapping looked at again |
| `FileExistsError … prepared/<id>` (a traceback) | The set is there already. Use it, or delete the folder and prepare again |
| `its mapping was made for food list …` | The food list has changed. See [below](#a-change-to-the-food-list) |
| `… now gives <n> images, checksum …` | The prepared set is not the one the evaluation set describes: other sources or another seed |
| `… holds a finished run` or `an interrupted run` | Give `--resume`, or another run name |
| `… holds no completed epoch to resume from` | Give the command without `--resume` |
| `cannot resume …: it was started with lr 0.001, not 0.0005` | Give the settings it was started with, or start a new run |
| `… held-out images were used in training` | The scores would be false. The checkpoint is kept, but the split has to be made again |
| `torch.OutOfMemoryError` (a traceback) | [Free memory](#a-run-that-slows-to-nothing), then `--resume` |
| `checkpoint.pt is …, its lineage names …` | The file is not the one that was trained. Copy the run again from where it was made |
| `…: no export report`, `its export did not pass` | Export the run, and read why it failed |
| `…: not in the data folder …, where a build looks for it` | Move the run under `$MEDATA_DATA`, or set `MEDATA_DATA` |

## Changing what is trained

### A new dataset or split

1. **Describe it.** Write `Tools/datasets/<id>/dataset.json` in the form of the others, with zeros for each `sha256`, and `classes.txt`, one class name a line. Run `verify`: it prints the sizes and checksums to copy in.
2. **Map it.** Write `mapping.json`: the dataset's class names against names in `Tools/food_list.json`. `source_classes_sha256` is what `shasum -a 256 classes.txt` prints. Leave out a class you are not sure of.
3. **Read it.** Add a function to `SOURCES` in `Tools/segmenter/prepare.py` that gives its photos and masks. `foodseg103` there is the shortest example, for a dataset with a mask image for each photo.
4. **Prepare** under a new name.
5. **Write its two evaluation sets** in `Tools/datasets/evaluation/`, copied from the present ones, with the new prepared set's name. The held-out one names the whole split. The reference one lists the `sha256` of 16 held-out photos, from the set's `images.jsonl`. To learn the `images` and `images_sha256` to fill in, read the set once; the refusal prints them:

   ```sh
   uv run --project Tools python -c \
     "from segmenter.prepared import read_evaluation_set as read; read('<id>', 'heldout')"
   ```

Scores on a new held-out set cannot be set beside scores on the old one. Score the model in the app on the new set too, with `evaluate.py --incumbent`; it is refused if the new held-out photos were in its training.

### A change to the food list

The list is in `Packages/MedataKit/Sources/Estimation/Segmentation/FoodList.swift`, with its version. A new food is a new output of the network, so everything after it is made again: write the copy with

```sh
swift run --package-path Tools/medata medata food-list --out Tools/food_list.json
```

then look through each `mapping.json` and set its `food_list_version`, move the old prepared sets away and prepare again, train, export, and build the [food database](#the-food-database-and-calibration). A model made for the old list is refused by the tools and by the app.

## The shape models

The reconstruction and depth-completion models take the same steps with `Tools/shape/`. A published model needs no training: its weights are verified, then exported as they are. The photos its export is checked on still come from a prepared set.

**Two published models are in the app**, exported as they are, with their packages in `$MEDATA_DATA/<weights id>/export/`. Both are in 32 bits and run on the CPU alone. To take one out of a build, remove its entry from `Config/bundled.json`; the next `make` removes the package.

| Model | Published weights | Package | On the phone: load, a photo, memory | Within 2 % of its checkpoint on the CPU |
| --- | --- | --- | --- | --- |
| Depth completion, in the app | `prompt_depth_anything_small` | 104 MB | 0.15 s, 1.1 to 1.2 s, 0.53 GB | 16 of 16 images |
| Reconstruction, in the app | `depth_pro_2_l` (Depth Pro 2 L) | 1.34 GB | 2.5 s, 8 to 11 s, 1.18 GB | 16 of 16 images |
| Reconstruction, not in the app | `depth_pro` (Depth Pro) | 1.9 GB | 5 to 7 s, 11 to 16 s, 1.65 GB | 2 of 16 images |

The phone figures are from the [phone runner](#try-a-model-on-the-phone). They are with the camera off. In the app itself, with the camera on, four estimates of one plate took 16 to 22 s: 13 to 19 s for Depth Pro 2 L and 2.4 to 2.5 s for depth completion, with at least 1.1 GB of memory left. With the camera off, 18 estimates took 8 to 16 s each. What has been checked, and how sure it is, is in [CHECKING_ESTIMATES.md](CHECKING_ESTIMATES.md#what-is-known-so-far).

**Why Depth Pro 2 L:** on 140 dishes of Nutrition5k, sized by the measured distance, its volumes are a median 17.4 % out and Depth Pro's 30.7 %. On four photos from the phone it was the further out, 31 % against 19 %, which is too few to settle it ([estimation Q72](../specs/estimation/decision_log.md)).

**`depth_pro` does not pass on the CPU**, which is where an export is checked: exporting it again fails and leaves the package in `export/` as it is ([why](agent-notes/training-shape-export.md#bits)).

### Put a published model in the app

```sh
# 4. Prepare pairs of a photo and its measured shape. --kind is reconstruction or completion
PYTHON_CPU_COUNT=6 uv run --project Tools Tools/shape/prepare.py --kind completion \
  --sources nutrition5k metafood3d --split-seed 20260715 \
  --out $MEDATA_DATA/prepared/nutrition5k_metafood3d_completion_foods101

# 6. Export the published weights
uv run --project Tools Tools/shape/export.py --kind completion \
  --published prompt_depth_anything_small --reference-set nutrition5k_metafood3d_completion_reference

# 7. Bundle. The run of published weights is the folder named after them
uv run --project Tools Tools/bundle.py depth-completion $MEDATA_DATA/prompt_depth_anything_small
```

For the reconstruction model put `reconstruction` in place of `completion` throughout, and `depth_pro_2_l` for the weights; the last command is `bundle.py reconstruction $MEDATA_DATA/depth_pro_2_l`.

| | Depth completion | Reconstruction |
| --- | --- | --- |
| Preparing, with six processes of 1 to 3 GB each | 2 to 6 minutes, 8.0 GB on disk | 2 to 6 minutes, 7.3 GB on disk |
| Exporting | 40 seconds, 5 GB of memory | 4 to 5 minutes, 10 GB of memory |

Preparing ends with `nutrition5k_metafood3d_completion_foods101: 3157 train, 371 val, 400 heldout`, for either kind. `PYTHON_CPU_COUNT` limits the processes.

The export's check compares food volumes in place of pixels. `medata shape-volumes` measures the food in each of 16 depth images as the phone would, and the package's volume must be within 2 % of the checkpoint's in all 16. The report also has the error against the *measured* volume, which stops nothing:

```text
images_that_agree     16
mean_absolute_percentage_error 6.2
passed                True
```

For `depth_pro_2_l` that error is 1,530 %, and its export passes: the published model is that wrong about size, and its package is faithfully as wrong. It gives the food's shape but not its scale, so the app takes its shape and sets the scale by another reading.

### Train one further

Neither model has been trained beyond trials of one pass, and no trained one is in the app. Depth Pro 2 L is not trained here: for a reconstruction model the start is `depth_pro`. A trained Depth Pro is exported in 32 bits, about 3.8 GB, because the published one does not pass on the CPU in 16. **Not proven:** that its export passes at full size, and that the package fits in the phone's memory and in an estimate's 30 seconds.

```sh
R=$MEDATA_DATA/runs/<run>
caffeinate -is uv run --project Tools Tools/shape/train.py --kind completion \
  --data $MEDATA_DATA/prepared/nutrition5k_metafood3d_completion_foods101 \
  --evaluation-set nutrition5k_metafood3d_completion_heldout \
  --run $R --start prompt_depth_anything_small --seed 1
uv run --project Tools Tools/shape/export.py --kind completion --run $R \
  --reference-set nutrition5k_metafood3d_completion_reference
uv run --project Tools Tools/bundle.py depth-completion $R
```

- **Watching, stopping and resuming** are as for the food model. The log has a `validation loss`, which should fall, in place of the overlap.
- **Time.** The trial `smoke_completion_504` made one pass in 4 minutes at a quarter of the pixels (`--input-size 504x378 --batch-size 8 --epochs 1`). The defaults are the full size, 2 pairs a step and 5 passes; how long that takes was not recorded. The reconstruction model has not been trained at its full size.
- **Scores** are percentages: how far the food's volume is from the measured one on 400 held-out pairs. `mean_absolute_error` is the size of the error and `mean_signed_error` its direction, above 0 being too large. The trial has 1.1 % and +0.4 %. The rough depth it was given was made from the right answer itself, so this says nothing of the phone's sensor.
- **Comparing two runs:** `Tools/shape/evaluate.py --candidate <run> [--incumbent <run>] --set nutrition5k_metafood3d_completion_heldout`. No tolerance is stated for these sets.

The measured shapes have faults of their own, such as plate rims labelled as food: read [how good the pairs are](agent-notes/training-shape-pairs.md#what-the-targets-are-worth) before trusting a small gain. Notes: [pairs](agent-notes/training-shape-pairs.md), [training and evaluation](agent-notes/training-shape-trainer.md), [export](agent-notes/training-shape-export.md).

### Let the reconstruction's own size count

An estimate from one photo with no depth reading has only the reconstruction model to size the food by. The app takes that size (the method `own`) only when the model's *reliability* for the photo, 0 to 1, reaches the **scale threshold** written in its package. An export given no threshold carries 2, which nothing reaches, and so does the package in the app. **So one photo with no depth gives no figure.**

On the phone, a depth reading gives the scale instead. So can two photos (2-VIEW), with a bank card in view or enough movement between them.

The threshold is found from captures that have a depth reading, by comparing the two sizes. It takes at least 22 in the [corpus](#judging-a-model-on-real-meals), more if any is over 20 % out. Then export again with it, and bundle. This is for a trained Depth Pro. **`depth_pro` as published does not pass on the CPU**, so it cannot be exported again with a threshold, and `depth_pro_2_l` always gives a reliability of 0:

```sh
swift run --package-path Tools/medata medata scale-threshold --model $R --out <report.json>
uv run --project Tools Tools/shape/export.py --kind reconstruction --run $R \
  --reference-set nutrition5k_metafood3d_reconstruction_reference --scale-threshold <report.json>
uv run --project Tools Tools/bundle.py reconstruction $R
```

Notes: [scale threshold](agent-notes/training-scale-threshold.md).

### Try a model on the phone

Before a model is bundled, `medata phone-run` runs it on the phone and says whether it fits in memory, how long it takes and whether it answers as on the Mac. Nothing of the app is built or touched: the model runs in an app of its own, the **phone runner**. Connect and unlock the phone, then install the runner once:

```sh
make phone-runner                        # the memory limit Medata has
```

Then run any model file on a capture of the [corpus](#judging-a-model-on-real-meals), here the three the app has:

```sh
export MEDATA_CORPUS=<corpus>            # the folder with corpus.json
sqlite3 $MEDATA_CORPUS/index.sqlite 'SELECT attempt, time, result FROM captures WHERE has_bundle'

run() { swift run -c release --package-path Tools/medata medata phone-run --capture <attempt> "$@"; }
run --as segmenter         --model Medata/Resources/Segmenter.mlpackage --repeat 3
run --as depth-completion  --model Medata/Resources/DepthCompletion.mlpackage --units cpu --repeat 3
run --as reconstruction    --model Medata/Resources/Reconstruction.mlpackage
```

- `--units` is `app` (what the app gives the model), `cpu`, `neural-engine`, `gpu` or `all`. `--limit` is the seconds the run may take, 600 by default.
- Each stage shows as it happens. The report's last table, `runs`, has a row for each run of that capture, done or not. A run that is not done exits with 1 and names its stage and the reason the phone gives.
- The difference is between the phone and the Mac, which runs the model on the CPU unless `--mac-units` names others. It is not an error of the phone.
- Memory is measured with the camera off, so a model that only just fits here may not fit in Medata.
- The first load of a model on some units takes longer, as iOS prepares it. The model stays on the phone; the capture goes when the run ends. `medata phone-run --clear` removes the models too.
- `make phone-runner INCREASED_MEMORY=1` installs the runner with the larger memory limit iOS offers, which Medata has not.

Notes: [phone runner](agent-notes/training-phone-runner.md).

### Trying a model without bundling it

The **model host** runs models on the Mac and answers the phone over the local network. The phone sends a capture's photo and depth, and uses the answer in place of its own models'. It is the quickest way to try a run on real food.

```sh
uv run --project Tools Tools/host/serve.py --reconstruction depth_pro \
  --completion prompt_depth_anything_small --segmenter $MEDATA_DATA/runs/<run>
```

It prints the address to type into **Settings > Developer > Model host**. The phone waits 10 seconds for an answer, then uses its own models. Control-C ends it. Notes: [model host](agent-notes/training-host.md).

## The food database and calibration

The food database, `FoodDatabase.json`, is built from the source tables in `Tools/food_db/sources/`, not trained. It needs no export. Its version is called its edition; the one in the app is `2611ebaaa225`. It is in git, so it is built again only when a table or a calibration changes.

```sh
swift run --package-path Tools/medata medata food-db build --sources Tools/food_db/sources \
  [--calibration <calibration.json>] --out <file>
uv run --project Tools Tools/bundle.py food-database <file>
```

The build takes 10 seconds and needs the workbook of `cofid`, the UK's food tables, and the files of `usda_fdc`, the USDA's, in the data folder. Its last table, `checks`, lists what to look at. The same tables give the same file, byte for byte.

A calibration factor corrects the volume a method measures for a food. Factors are fitted to meals whose foods were weighed, then built into the database with `--calibration`:

```sh
swift run --package-path Tools/medata medata derive --out <dir>
uv run --project Tools Tools/calibration/fit.py --samples <dir>/calibration-samples.jsonl \
  --densities Tools/food_db/sources/densities.csv --out <calibration.json>
```

`derive` takes its samples from the [corpus](#judging-a-model-on-real-meals). `medata dataset-samples <id> --out <dir>` makes them from Nutrition5k or MetaFood3D, and `--samples` takes several files. No calibration is in the app, because no meals have been weighed for one. Notes: [derive](agent-notes/training-derive.md), [calibration](agent-notes/training-calibration.md).

## Build, install and confirm

[RELEASE.md](RELEASE.md#promote-a-model) has the whole of it. The app's tests run with stub models, so they say nothing of a new model; the export's check does. To see that the bundled packages load through the app's own code before a phone is involved, run `parity` on an empty corpus. It takes about 20 seconds, prints tables with no rows, and ends with an error if a package does not load:

```sh
make models
swift run --package-path Tools/medata medata corpus init --corpus tmp/empty-corpus
swift run --package-path Tools/medata medata parity --corpus tmp/empty-corpus
```

## Judging a model on real meals

Held-out scores say how well a model outlines foods, not how near the carbohydrate is. That is judged on the user's own meals, weighed on a kitchen scale and recorded on the phone in developer mode. They are copied to the **corpus**, a folder on the Mac, where the phone's own estimator runs on them again. A meal used to fit calibration is never scored.

```sh
medata corpus init                 # once, in $MEDATA_CORPUS, or ~/repos/medata-corpus when it is not set
medata pull --bundles              # copy records and capture bundles from the phone
medata replay <attempt>            # run the estimator again from what the models gave on the phone
medata parity                      # what the app's models give on the Mac, beside what they gave on the phone
medata benchmark --out <file>      # score every method on the weighed captures
medata compare --candidate-segmenter <run>/export/Segmenter.mlpackage --out <file>   # beside what the app carries
```

Here `medata` is short for `swift run --package-path Tools/medata medata`, and an attempt is the identifier of one capture. If `corpus init` says `not empty`, the folder holds something else: set `MEDATA_CORPUS` to a new one. How to weigh a plate, step by step, and how to read the result is in [CHECKING_ESTIMATES.md](CHECKING_ESTIMATES.md).

`replay` and `benchmark` also run models on the captures. `--bundled` gives every model the app carries, each run where the capture was made with another version or without it, and `--segmenter`, `--reconstruction` and `--depth-completion` name others:

```sh
medata replay <attempt> --bundled --wait 120
```

`compare` takes `--candidate-…` and `--incumbent-…` for `segmenter`, `reconstruction`, `depth-completion`, `food-database` and `calibration`. It says `worse`, `not worse` or, with fewer than two scored meals, `not measured`. Its verdict stops nothing from being bundled, and rests on as few meals as it has: read the count beside it. No meal with a `Weighed mass` record has been scored, so the bundled models have not been judged this way.

Two more commands judge the remote models. With a model named, each makes calls that are paid for, using the key in `ANTHROPIC_API_KEY` or `OPENAI_API_KEY`:

- `medata remote-score --model <model>` asks a remote model about the weighed captures and keeps its answers, so a second run makes no call. `--offline` reports from the kept answers alone.
- `medata outside-check` counts how many weighed foods of a public dataset the food model names. With `--model <model>` it asks a remote model too, and keeps nothing: every run pays for all 200 photos.

Notes: [corpus](agent-notes/training-corpus.md), [replay and parity](agent-notes/training-replay.md), [benchmark and compare](agent-notes/training-mac-benchmark.md), [remote scoring](agent-notes/training-remote-score.md).

## The estimate order

An estimate can be made by several methods, and the **estimate order** says which one the app shows: the first in the order that the capture allows. The app has a default order. `medata order build` makes one from evidence: it scores every method on the weighed meals and moves one up only when it is clearly better than the one above, over 30 or more shared meals. With fewer, it gives the default order back.

```sh
swift run --package-path Tools/medata medata order build [--previous <estimate-order.json>] --out <file>
uv run --project Tools Tools/bundle.py order <file>
```

No order file is in the app, because there are too few weighed meals to make one from. Notes: [estimate order](agent-notes/training-order.md).

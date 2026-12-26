# Training: the segmenter's trainer and evaluation

`Tools/segmenter/train.py` trains the segmenter, the network that gives each pixel of a photo a food, and scores it once on held-out photos; `evaluate.py` scores a finished run, alone or beside another. They use `prepared.py` (reading a prepared set), `archs.py` (the networks), `loss_config.py`, `mask_quality.py` (the figures of the food areas), `loading.py` and `lineage.py`. The rules are [training 3](../../specs/training/requirements.md#3-segmenter-training) and [5](../../specs/training/requirements.md#5-segmenter-evaluation), and the design's [Segmenter tooling](../../specs/training/design.md#segmenter-tooling).

## Running it

- The command is in [MODEL_TRAINING.md](../MODEL_TRAINING.md#train). `--loss combined` and `--photometric-augment` are part of the recipe and not defaults: without them `train.py` trains another recipe (`--loss ce`) and says nothing. Why the recipe is the earlier app's R16 is in training [Q47](../../specs/training/decision_log.md).
- After a stop, the same line with `--resume`. If neither `resume.pt` nor `checkpoint.pt` is there yet, the same line without it.
- **Run from a checkout that nobody edits**, such as a detached worktree with its own `uv sync`. The processes that read images for the validation and the evaluation start late and import the code as it then is on disk.
- The Mac must not sleep: mains power and, with the lid closed, `SleepDisabled 1` in `pmset -g`. `caffeinate` alone does not hold a closed lid.
- What the end of the run needs (the evaluation set, the lineage, whether there is a leak) is read before the first step, so a mistake shows in the first minute.
- The bundled model's run on the M5 Pro took 9 hours 50 minutes to train, 47 to 57 minutes an epoch with its validation, at 16 images a second in the median of its log's lines, and 9 minutes to evaluate. The GPU is the limit, and 4 workers are as good as 8. `channels_last` is 2.6 times slower. A second job on the GPU costs about a third of the speed. The process holds 19 GB.
- `runs/r19_dlv3plus_641_foods101_seed1` is unfinished: `deeplabv3plus_mnv3`, 75 to 82 minutes an epoch, stopped in epoch 3 when its speed fell from 10 images a second to under 0.1; most later attempts ended in `torch.OutOfMemoryError`. What else held the memory was not recorded. Its `launcher.sh` starts `train.py` again with `--resume` after a crash or 20 minutes with no new log line.

## What is not obvious

- **Each worker takes 5 seconds to stop** (PyTorch 2.16, macOS), so the process ends up to a minute after its last log line. It has not hung.
- Workers live for the whole run. After a resume they draw the augmentation anew, so the weights differ from an unstopped run's. With `--workers 0` they are equal bit for bit. The number of workers changes the augmentation too; it is in the lineage's `settings`.
- Each loader has a random generator of its own. The validation loader would otherwise draw from PyTorch's and change the dropout of the next epoch.
- `resume.pt` is saved before the validation, so a fault in the validation costs no epoch.
- `load_state_dict(strict=True)` accepts `aux_classifier.*` keys that the network does not have, because torchvision keeps the member as `None`. `archs.load_checkpoint` compares the key sets itself.
- Pillow averages when it makes a photo smaller, in training and evaluation alike. The app does not (`export.letterbox` copies it), so a large photo is sharper and noisier on the phone than any the network has seen.
- The validation overlap in the log shows progress only: 16 of the 711 `val` images are near copies of one in `train`.

## Evaluation

- `mean_iou` is over the foods labelled in the set. `background`, `unknown_food` and `unsupported_liquid` are not in it; the last two have a figure of their own in `class_iou`. A food that is predicted and never labelled is in `absent`, and lowers only the food it was taken for.
- `background` and `unsupported_liquid` are not food in `food_iou`. The trainer on `archive/research`, the tag that holds the earlier app, counts `unsupported_liquid` as food, so its food figure is of something slightly different.
- `food_iou` and the figures of regions and boundaries are taken at 513 pixels on the longer side whatever the network's input, without the padding, because the boundary figure depends on the size. `mean_iou` and `class_iou` are at the network's own side with the padding, which is labelled background.
- `evaluate.py` takes about 8 minutes a model and holds 9 GB. Its progress lines come late when the output goes to a file, because Python buffers them.
- Two models trained on different prepared sets can be compared on one evaluation set: each is checked for leaks against its own training images.

## Beside the `research` trainer

One epoch on the CPU at 193 pixels with the same 48 images, seed and settings gives the same checkpoint as `archive/research:tools/segmenter/train.py`: all 352 tensors bit for bit. `mask_quality.py` gives `research`'s figures on random label maps. Label 255 is the one addition to the loss: it is left out of every term, dice included.

## Tests

The tests of `train.py` run whole trainings of 5 images at 64 pixels on the CPU, about half a second each. `kitchen` in `Tools/segmenter/tests/conftest.py` makes prepared sets and evaluation sets in a temporary `$MEDATA_DATA`. `monkeypatch.undo()` in a test that uses it also undoes that folder; patch with `pytest.MonkeyPatch.context()` instead.

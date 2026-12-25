# Training: training and evaluating the shape models

`Tools/shape/train.py` trains a shape model further from published weights, and `Tools/shape/evaluate.py` scores one, by food volume, on held-out pairs. The *reconstruction* model (Depth Pro) works out a food's shape from the photo alone; the *depth-completion* model (Prompt Depth Anything Small) refines the phone's depth reading with the photo. The networks' trained form is in `Tools/shape/networks.py`. No shape model has been trained beyond the one-epoch trials below. The rules are the design's [Shape models](../../specs/training/design.md#shape-models), with Q44 and Q83 on the reliability. The pairs are in [training-shape-pairs.md](training-shape-pairs.md), the export in [training-shape-export.md](training-shape-export.md).

Numbers such as 16.13 are criteria of the [training requirements](../../specs/training/requirements.md), and `Q` numbers rows of the [decision log](../../specs/training/decision_log.md).

## Running it

```sh
uv run --project Tools Tools/shape/train.py --kind completion \
  --data $MEDATA_DATA/prepared/nutrition5k_metafood3d_completion_foods101 \
  --evaluation-set nutrition5k_metafood3d_completion_heldout \
  --run $MEDATA_DATA/runs/<name> --start prompt_depth_anything_small --epochs 5 --batch-size 2 --lr 1e-5 --seed 1
uv run --project Tools Tools/shape/evaluate.py --candidate $MEDATA_DATA/runs/<name> [--incumbent <run>] \
  --set nutrition5k_metafood3d_completion_heldout
uv run --project Tools Tools/shape/export.py --kind completion --run $MEDATA_DATA/runs/<name> \
  --reference-set nutrition5k_metafood3d_completion_reference
```

- `reconstruction`, `depth_pro` and the `…_reconstruction_…` sets are the same for Depth Pro. `--input-size WxH` trains at another size, which the lineage keeps and evaluation, the export and the host read.
- The held-out sets state no tolerance, so every row of a two-model table says `tolerance not stated`.

## What is the segmenter's code

These functions are shared, so a change to one changes both trainers: `only_evaluation_is_left`, `seeded`, `read_state`, `save`, `random_state`, `restore_random`, `check_evaluation`, `finish` and `logged` of `segmenter/train.py`; `unseen` (the lineage and the leak check), `rows`, `mark` and `table_text` of `segmenter/evaluate.py`; and `segmenter/lineage.py`. `finish` and `rows` take the shape model's evaluation and figures as arguments. The epoch loop is written again in `shape/train.py`.

## The networks

- `networks.load(kind, weights, size, to_train=True)` gives the form a run trains, and with a checkpoint the one it trained. For `completion` it is the published form. For `reconstruction` it is `TrainedReconstruction`, whose `scale_error` head gives the reliability.
- `networks.state_of` is what a checkpoint holds: `model`, the publisher's network, and `reliability`, the head. The buffers `fixed_positions` are left out. They are worked out from the position embeddings when a form is made, and those embeddings are not trained, since the network reads the buffer.
- Depth Pro's field-of-view head is trained by nothing: no term of the loss reads it. It still feeds the reliability head.
- A batch of focal lengths is one for each image: `measured` reshapes it, which a package of one image does not need.
- The form is in `train()` mode while it trains. Neither network has batch normalisation or a dropout above 0.

## The loss

- `Pairs` gives what `export.inputs` gives the package for a photo, so training, the export's check and the host prepare a photo with one function.
- `on_grid` puts the target on the input's pixels by the nearest of its own: `depth`, `reading`, `food` and `slope`. `slope` times a distance along a pixel's ray is the height above the plane less the lens's, so the error of height is the error of distance times `slope`.
- The model's depth is brought to the input's size before the loss. Depth Pro's is a square.
- Where a target has no reading its distance is not read, so a NaN there does no harm. A model's depth of infinity, which the completion form gives for a prompt with no reading, makes the loss infinite and stops the run.
- Heights are in metres and log distance has no unit. At 350 mm a millimetre of distance moves the scale term three times as much as the height term.

## Evaluation

- The depth images are written by `export.write_depths`, one photo at a time on `--device`, and measured by one call of `medata shape-volumes` (`export.shape_volumes`). `--workers` of the trainer is not used by it.
- A sample of the whole set, and of a source, is an image: the sum of its foods' volumes. A sample of a class is one row. A row with a target volume of 0 is left out of both.
- A completion model's figures are of `true_scale_volume_cm3` alone (16.13). The volume the phone's `fused` method gives is `volume_cm3`, which the export's report compares with the target's.
- The tests stand in for `medata` with `shape/tests/conftest.py`'s `Volumes`, patched in as `export.subprocess`.

## A run on this Mac

One epoch of the completion model at 504 × 378, batch 8, `--lr 1e-5`, `--seed 1`, on the GPU of an M5 Pro (`$MEDATA_DATA/runs/smoke_completion_504`, version `2ea19fca6fce`): 4 minutes at 12 to 15 pairs a second, the loss from 0.0006 to 0.0004, and 70 s to evaluate the 400 held-out pairs.

| Figure, at the true scale | Pairs | Mean absolute | Mean signed |
| --- | --- | --- | --- |
| All | 400 | 1.1 % | +0.4 % |
| Nutrition5k | 370 | 1.1 % | +0.5 % |
| MetaFood3D | 30 | 1.7 % | −1.6 % |
| `unknown_food` | 336 | 1.0 % | +0.4 % |

Its export at that size passed, 16 of 16, with volumes 1.4 % from the targets' in the mean. A dataset pair's coarse depth is made from the target itself, so these say nothing of the phone's sensor.

One epoch of Depth Pro at 512 × 384 on 24 pairs, batch 2, ran in 40 s on the GPU with 9 GB, was evaluated and went through `export.py --run`: the head converts and the package runs. Its export did not pass, 4 of 16: at that size the model gives a food no shape (below), and volumes of a few cm³ do not agree to 2 %. Nothing has been trained at Depth Pro's own size, where a forward pass alone takes 18 s an image on the CPU.

## Depth Pro at a smaller input

The published weights on four reference pairs: the middle distance off the food less that on it, with the depth brought to the true scale, against the target's.

| Pair | Target | 512 × 384 | 1024 × 768 | 1536 × 1152 |
| --- | --- | --- | --- | --- |
| `nutrition5k_dish_1557936645` | 10 mm | −16 mm | 19 mm | 20 mm |
| `nutrition5k_dish_1563565289` | 29 mm | −2 mm | 28 mm | 37 mm |
| `metafood3d_Burrito__burrito_1` | 30 mm | −6 mm | 31 mm | 39 mm |
| `metafood3d_Lasagna__new_lasagna_3` | 23 mm | 27 mm | 37 mm | 67 mm |

At 512 the food's shape is gone on three of the four. At 1024 it is no worse than at 1536. Its distances are 3.2 to 4.4 times the measured ones at 512, 1.7 to 3.3 at 1024 and 1.4 to 2.6 at 1536.

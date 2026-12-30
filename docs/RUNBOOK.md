# Run book: training runs

A **run** is one training of a model: `train.py` started with one set of data and settings, and everything it writes in `$MEDATA_DATA/runs/<run>/`. This file lists every run, what came of it and which one is in the app. The commands, and what each setting and score means, are in [MODEL_TRAINING.md](MODEL_TRAINING.md).

## In the app

`Config/bundled.json` decides which models a build carries.

| Model | From | Version |
| --- | --- | --- |
| Food model (segmenter) | Run `r16_size641_foods101_seed1` | `5492381a83a0` |
| Depth completion | Published weights `prompt_depth_anything_small`, not trained here | `b8dcec4ab96b` |
| Reconstruction | Published weights `depth_pro_2_l`, not trained here | `d799d8a91f2e` |

## Food model runs

Both runs train on the prepared set `foodseg103_foodrec2022` (45,515 photos, split seed 20260715) and are scored on `foodseg103_foodrec2022_heldout` (1,828 photos). `food_iou` is the overlap of food against everything else; `mean_iou` is the overlap of each food, averaged.

| Run | Started | What it tries | Passes | `food_iou` | `mean_iou` | Result |
| --- | --- | --- | --- | --- | --- | --- |
| `r19_dlv3plus_641_foods101_seed1` | 24 Dec 2026 | The larger network, `deeplabv3plus_mnv3`, with the other settings of `r16` | 12 of 12 | 0.780 | 0.347 | Not in the app: not shown to be better than `r16` ([below](#r19-against-r16)). It ran out of memory in pass 3 and was resumed from there ([what happened](MODEL_TRAINING.md#a-run-that-slows-to-nothing)) |
| `r16_size641_foods101_seed1` | 24 Dec 2026 | The first full training: `deeplab_mnv3`, 641 pixels, combined loss, photometric augmentation, seed 1 | 12 of 12 | 0.783 | 0.374 | **In the app** |

### `r19` against `r16`

Both were scored on the 1,828 held-out photos, and run on six photos taken with the app.

| | `r16` | `r19` |
| --- | --- | --- |
| Food against everything else (`food_iou`) | 0.783 | 0.780 |
| Each food, averaged (`mean_iou`) | 0.374 | 0.347 |
| White rice, pasta, boiled potato | 0.583, 0.485, 0.477 | 0.587, 0.499, 0.482 |
| White bread, wholemeal bread | 0.480, 0.429 | 0.491, 0.474 |
| Cherries, grapes, ham, avocado | 0.388, 0.715, 0.324, 0.405 | 0.200, 0.604, 0.221, 0.319 |
| Two plates of whole potatoes: share of the food's volume named potato | 22 % and 56 % | 58 % and 100 % |
| Three bowls of chicken curry with rice | Chicken or curry named in two; rice in none | Chicken, curry and rice named in none |

`mean_iou` is 0.027 lower, just past the 0.025 that chance can give. The foods that carry most carbohydrate are level or slightly better; the loss is mostly in fruit and in foods with few photos. The six photos point both ways. The larger network alone is not a gain, so a next run changes something else. Neither model can be scored on curry, which has too few held-out photos, and both miss it and the rice under it in the app's own photos.

`data/runs/early_pass4_foods101` (`dec574f50c69`) is not a run of its own. It is the `r16` recipe at 4 passes, kept as something to compare with: `food_iou` 0.729, `mean_iou` 0.219.

## Shape model runs

| Run | Started | What it tries | Passes | Volume error at the true scale, held out | Result |
| --- | --- | --- | --- | --- | --- |
| `smoke_completion_504` | 25 Dec 2026 | A trial of the depth-completion trainer, at 504 × 378 pixels | 1 of 1 | 1.1 %, on 400 images | `2ea19fca6fce`. Shows that training, scoring and export work. Not in the app |

The reconstruction model has not been trained here.

## Recording a run

1. **Before it starts,** agree it with the owner of the app, since a full run takes the Mac for about ten hours. Add its row here, with what it tries, and commit. Change one setting from the run it will be compared with.
2. **Name it** `r<number>_<what differs>_<food list>_seed<n>`, with the next free number. The name is also its folder in `data/runs/`.
3. **Train it** from a clean commit ([Train](MODEL_TRAINING.md#train)). `lineage.json` records the commit, data, settings and scores, so the row needs only what tells runs apart.
4. **When it ends,** fill in the passes, scores and result. A run that failed or was stopped keeps its row, with the reason.
5. **Compare it** with the model in the app on the same held-out set ([Judge the run](MODEL_TRAINING.md#judge-the-run)).
6. **If it is chosen,** export and bundle it, change [In the app](#in-the-app) in the same commit as `Config/bundled.json`, and [promote it](RELEASE.md#promote-a-model).
7. **Back it up:** `checkpoint.pt`, `lineage.json` and `export/`. A run cannot be made again exactly.

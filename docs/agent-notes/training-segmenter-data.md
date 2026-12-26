# Training: mappings and the segmenter's prepared set

The segmenter gives each pixel of a photo a food, and learns from public datasets whose labels are other people's food names. A *mapping* says which of the app's foods each of those names is; *preparing* merges the datasets by their mappings into one set and splits it into train, val and held out. Sources: `Tools/datasets/mapping.py` and `mapping.json` in each dataset's folder; `Tools/segmenter/prepare.py`. The rules are [training 2 and 3](../../specs/training/requirements.md#3-segmenter-training); the files' forms are in the design's [Mac: tooling files](../../specs/training/design.md#mac-tooling-files). The command is in [MODEL_TRAINING.md](../MODEL_TRAINING.md#the-food-model-segmenter).

`archive/research` is the tag that holds the earlier app.

Numbers such as 2.9 are criteria of the [training requirements](../../specs/training/requirements.md), and `Q` numbers rows of the [decision log](../../specs/training/decision_log.md).

## Mappings

- `read_mapping(describe(id))["map"]` names a food-list class for every source class. A class left out of the file comes back as `unknown_food`, so a file lists only what has a food-list class.
- Sauces, spreads, oils and herbs map to `background`, not to `unknown_food`: they are not foods the estimator weighs, and they lie on foods that are.
- `nutrition5k` and `metafood3d` map only a food whose preparation is certain, as calibration needs; a name that could be two foods of the list (`rice`, `bread`, `potatoes`, `berries`, `squash`) is left out. What a food covers is as in `foodrec2022`.
- `nutrition5k` names are settled by the nutrients of `metadata/ingredients_metadata.csv`: `chips` are crisps, `wraps` the bread, `hot dogs` the sausage, `figs` dried and `noodles` boiled egg noodles; `pepper` is the spice, `veggie burgers` the patty, `biscuits` scones and `fried chicken` has no coating, so these four are left out.
- `metafood3d` categories are settled by the scans. Every `Chicken_thighs` is coated; of `Chicken_breast` one is grilled and three are coated, and some `Shrimp` and all `Fried mushrooms` are coated, so these three are left out. `Green_beans`, `Yogurt`, `Ice_cream`, `Guacamole` and the `(bowl)` categories are left out because half or more of their scans hold a bowl or tub. `Corn_Stick`, and `corn on the cob` in `nutrition5k`, are left out because the food is the kernels. One of the six `Pie`s is pecan.
- `vlm_food_benchmark` follows what `foodrec2022` maps the same food to, since that is what the segmenter learns: baked potato is `boiled_potato`, Brussels sprouts `cabbage`, beans `kidney_beans`. Its photos settle two words: a chicken or fish cutlet is breaded and a pork one is not, and a hamburger is a patty without a bun, which is left out. A dish named for one food of the list with something added has that food's class; one of several foods is left out. Two spellings of a name in `vlm_food_benchmark` have one class.
- Nuggets, cordon bleu, coated fish and green beans have foods of their own (2.9, Q52). Coriander and mint are `background`, as the other herbs are.
- Jam, honey and chocolate spread are `background` although they are mostly sugar: a food's volume is the whole column above the table, so jam on a slice of bread would be measured as jam down to the plate.
- When the food list's version changes, every mapping is refused until its `food_list_version` is set to the new one.

## The prepared set

- `$MEDATA_DATA/prepared/foodseg103_foodrec2022/`: 45,515 train, 711 val, 1,828 held out, 277 MB, about 30 seconds to make. Its images are links relative to the set's folder, so the set and the datasets must stay where they are to each other.
- An absent source is reported and the others are prepared (2.8), so read the output before training on a set. `prepare.py` reads the two datasets that have pixel labels, and the corpus; it refuses another by name.
- `--out` must not exist (a `FileExistsError` traceback, not a refusal), and its name is the set's `id`. The same sources and seed give the same `images.jsonl`, so a set can be deleted and made again.
- Masks are stored upright. A reader turns the photo with `ImageOps.exif_transpose` and leaves the mask alone. 17 of the photos named `.jpg` are PNG files.
- Overlapping polygons of Food Recognition 2022 are painted largest first, by the area they enclose.
- The leak rule is a difference hash within 5 bits, in `Tools/datasets/copies.py`, which every preparation and evaluation uses. It leaves out 26 held-out images; two of them are different photos. It does not see a photo that has been moved, turned or mirrored: `foodrec2022_139482`, held out, is a second shot of the training photo `foodrec2022_139485`, 8 bits away, and one user's water glass is in both splits many times.
- `val` is not checked for copies: 16 of its 711 images are near copies of one in `train`, so the overlap a training log prints for it reads high. It is FoodSeg103 only.

## What the labels hold

- `baked_beans` has no image in either dataset, and `curry` none held out. 50 of the foods have fewer than 20 held-out images, so no figure of their own (5.1).
- `cereal` has 592 training photos, 50 of them porridge; two of its corn-flakes labels are a slice of cake.
- 446 training masks are background alone: photos of butter, jam, a sauce or another spread and nothing else.

## Beside the `research` corpus

`$MEDATA_DATA/merged_foodseg_foodrec2022` is what R16, the earlier app's model, was trained on. FoodSeg103's splits differ, and so do the labels:

- There the food list has 33 foods; 68 more have a class of their own here.
- 1,336 FoodSeg103 masks there hold `sauce` and `other ingredients` as `wine`: `archive/research:tools/segmenter/prepare_dataset.py` writes a dropped class as channel 32, which is `wine` in a list of 36 channels. A `wine` figure of a run on that corpus is mostly a figure for sauce.
- The masks of 31 turned Food Recognition photos do not fit the upright photo there.

R16 was scored on `heldout_leakfree_v3`, 2,506 images: the FoodSeg103 held-out and `val` images and the Food Recognition validation photos. The held-out set here leaves out the `val` images, and its rule for a copy differs, so the two sets of figures are near each other and not comparable to the last digit.

## Evaluation sets

`Tools/datasets/evaluation/foodseg103_foodrec2022_heldout.json` is the whole `heldout` split. `foodseg103_foodrec2022_reference.json` names 16 of its images, chosen to hold as many classes as 16 images can, 66 of the 102 with a held-out image. A set prepared again with other sources or another seed needs new ones: `images_sha256` is of the split's checksums in `images.jsonl` order, one a line.

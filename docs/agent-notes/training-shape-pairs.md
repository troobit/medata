# Training: shape pairs

The shape models learn from pairs: a photo of food and its measured shape. `Tools/shape/prepare.py` makes a set of them from Nutrition5k (plates photographed from above with a depth camera), MetaFood3D (3D scans of single foods, rendered) and the corpus. A pair for the *reconstruction* model is the photo and the shape; one for the *depth-completion* model has a coarse depth image as well, standing for the phone's sensor. This note also says how good the pairs are. `Tools/datasets/nutrition5k.py` and `metafood3d.py` read the two datasets, and `Tools/shape/tensors.py` the tensor files; splitting, copies and the description files are the functions of `Tools/segmenter/prepare.py`. The forms are in the design's [Mac: tooling files](../../specs/training/design.md#mac-tooling-files), Prepared set of shape pairs.

## The sets

- `$MEDATA_DATA/prepared/nutrition5k_metafood3d_reconstruction_foods101/` (6.8 GB) and `…_completion_foods101/` (7.5 GB) list the same 3,928 images: 3,157 train, 371 val, 400 held out. The folders without `_foods101` are of an earlier food list, which every tool refuses. Each takes 2 to 6 minutes with six processes. A process holds 1 to 3 GB while it renders the large meshes, so six need more memory than is free beside a training run.

      MEDATA_DATA=… PYTHON_CPU_COUNT=6 uv run --project Tools Tools/shape/prepare.py --kind reconstruction \
          --sources nutrition5k metafood3d --split-seed 20260715 \
          --out $MEDATA_DATA/prepared/nutrition5k_metafood3d_reconstruction_foods101

| | Train | Val | Held out | Left out |
| --- | --- | --- | --- | --- |
| Nutrition5k dishes (plates) | 2,659 (1,046) | 308 (116) | 370 (140) | 148 copies, 4 `depth out of band`, 1 unreadable |
| MetaFood3D objects | 498 | 63 | 30 | 46 copies |

- `PYTHON_CPU_COUNT` limits the processes. Stop a run by its parent and then its workers, which outlive it. The photos of Nutrition5k and the corpus are links relative to the set; the renders are files.
- The same sources and seed give the same files, target for target: the plane's search has a fixed seed.
- The exports' reference sets are `Tools/datasets/evaluation/<set>_reference.json`, 16 held-out pairs of 120 to 1,330 cm³, the same in both sets. The held-out sets of evaluation are `nutrition5k_metafood3d_<kind>_heldout.json`, all 400.
- `medata shape-volumes` with a set's `targets/` as both `--predictions` and `--targets` gives the volume of every target. All 3,928 can be measured.

## What the targets are worth

A *target* is the measured shape of a pair, with a mask of what is food in it.

MetaFood3D, volume `medata` gives against the mesh's own (485 objects with a volume in the workbook): median 39 % more, quartiles 22 % and 64 %. The meshes and the tool are right; what is left is the space under a food.

| Compared | Median | Quartiles |
| --- | --- | --- |
| Mesh volume here against the `Volume` column of the dataset's workbook, 523 objects | 0 % | 0 %, 0 % |
| Everything from the top surface straight down to the plane, against the mesh, the same 485 | 35 % more | 16 %, 63 % |
| `medata`, against everything from the top surface straight down to the plane, 591 objects | 3 % more | 1 %, 6 % |

A ball on a table has 25 % more under its top surface than in it. Every volume measured from above has this in it, the phone's included, so a volume from above is not to be judged against a mesh's.

Nutrition5k, the dish's grams for each cm³ (3,337 dishes): median 0.55, quartiles 0.30 and 0.95, 5th and 95th percentiles 0.11 and 2.05. 73 % are between 0.2 and 1.3, 15 % below and 12 % above. The share in range flatters the masks, because the two faults below pull opposite ways:

| Share of the plate's outline labelled food | Dishes | Median g/cm³ | Below 0.2 | Above 1.3 |
| --- | --- | --- | --- | --- |
| under 10 % | 280 | 1.76 | 3 % | 70 % |
| 10 to 25 % | 535 | 1.04 | 1 % | 28 % |
| 25 to 50 % | 814 | 0.80 | 2 % | 7 % |
| 50 to 75 % | 666 | 0.44 | 13 % | 1 % |
| over 75 % | 1,042 | 0.25 | 36 % | 0 % |

- **The 3 mm rule takes in the plate.** The plates are dished: the rim stands 5 to 10 mm above the well, so it is food by the rule. On 51 % of dishes it is labelled food along more than half of the plate's outline, on 75 % along more than a quarter, and on 8 % along less than a tenth.
- **It also misses food.** Where food covers the well, or the plate is a bowl, most readings lie on the food or the rim, and the plane with them. In 48 random dishes, by eye, 9 had half or more of their food below the plane (last section).
- The heights are right either way. What is wrong is which pixels count as food, and so the volume and the class.
- The published lens (fx = 617) is right to about 5 %: 37 single whole apples, sized by their mass at 0.82 g/cm³, give 563, with their outline found about 3 pixels inside the fruit on each side. The Nutrition5k paper's area of a pixel would be 465.

## What a model does not see in them

- Distance hardly varies: every render is at 350 mm, and the lens is 302 to 371 mm above the plane of 98 % of dishes.
- A render has no plate, no shadow and no light of its own, on one plain grey. The leak rule matches unlike renders for that reason: it leaves out 46 of 76 held-out objects, most of them small.
- A scan of food in a bowl, tray or wrapper is labelled food as a whole: about 100 of the 591, counted by eye.
- Most pairs have no class of their own: 183 dishes and 73 objects have one, and the other 3,672 are `unknown_food`.
- 14 renders are cut off by the edge of the picture, so their volume is less than the mesh's.
- The plane of a dish is tilted by 2.5° in the median and by more than 5° in 14 %.
- The coarse depth of a dataset pair is made from the target itself, so it has none of the errors of the phone's sensor.

## Reading the datasets

- MetaFood3D's `.obj` files hold triangles but for one, which has larger faces. A point may have a colour after its place.
- `metafood3d.render` casts nine rays a pixel. The middle one is through the pixel's centre and gives the depth, so a flat top comes out flat to the last digit; the mean of the nine gives the colour.
- A mesh's volume is the sum of the tetrahedra on its faces. Most scans have small holes; for nine in ten the volume is the same to 0.1 % wherever the tetrahedra meet.
- `nutrition5k.read_dishes` puts a dish on the plate of the one before it when it holds at least as much of everything.
- The corpus's form is tested with fixtures here, and with what `medata derive` writes in `DeriveTests`.

## The 48 dishes judged by eye

Drawn at random from the 3,337, to compare another mask with the one of the 3 mm rule. Each number is a `dish_<number>` of `$MEDATA_DATA/n5k/realsense_overhead/`; its mask is the `food` of `targets/nutrition5k_dish_<number>.tensors`.

| Rim or bowl labelled food | Food labelled food | Dishes |
| --- | --- | --- |
| all round | nearly all | 16: 1562169729, 1566414754, 1571931594, 1557853229, 1561405356, 1560443437, 1566934366, 1562611580, 1558723671, 1561577678, 1558640418, 1561134102, 1558629878, 1563217736, 1559667948, 1559678651 |
| all round | under half | 3: 1563389114, 1563389626, 1566317742 |
| in part | nearly all | 3: 1564170967, 1562688524, 1559751744 |
| in part | most | 17: 1566333255, 1560454539, 1566938088, 1563391708, 1560441339, 1562686577, 1565208611, 1560443474, 1559578599, 1562871363, 1562700957, 1566847043, 1565811025, 1558460908, 1558547205, 1558030435, 1562168399 |
| in part | under half | 1: 1566317801 |
| none | most | 3: 1558114484, 1564590288, 1574443257 |
| none | under half | 5: 1558640008, 1558375583, 1558114441, 1560975346, 1557862783 |

In `1566414754` the mask also holds part of a second plate, and in `1557853229` patches of the paper under the bowl.

# Training: Python environment and dataset descriptions

`Tools/` holds the Python side of training. This note covers its environment, how a dataset is described and verified, and what is odd in each dataset. `Tools/datasets/datasets.py` is the one reader of dataset and weights descriptions; the form of `dataset.json`, `classes.txt` and `verified.json` is in the design's [Mac: tooling files](../../specs/training/design.md#mac-tooling-files). The rules are [training 2](../../specs/training/requirements.md#2-datasets-and-licence-records).

Numbers such as 2.8 are criteria of the [training requirements](../../specs/training/requirements.md).

## Environment

- `uv run --project Tools …` from the repository root, with `MEDATA_DATA` set in a worktree (the default is `data/` at that worktree's own root, which does not exist).
- `Tools/` is installed editable, so every folder in it is importable from any script: `from datasets.datasets import require`, `from datasets.licence import record`, `from datasets.skips import SkipTally`. Only `datasets` is named in `[tool.uv.build-backend]`; the others need no entry and no `__init__.py`.
- A file inside `Tools/datasets/` that imports `datasets.…` must be run as `python -m datasets.<name>`. Run by path, Python finds `datasets.py` in that folder in place of the package. `datasets.py` itself imports nothing of ours, so it runs by path.
- The package name hides the Hugging Face `datasets` library; do not add that library.
- `pytest Tools`, not bare `pytest`: from the repository root pytest finds the settings only through the path it is given (`importlib` import mode, which lets two folders each have a `test_prepare.py`).
- Python is held at 3.13 because coremltools 9.0 has no wheel for a later one.
- PyTorch 2.16 has no `torch.jit.trace`. Converting through `torch.export.export(model, (x,)).run_decompositions({})` and `ct.convert` works with coremltools 9.0: the torchvision DeepLabV3 MobileNetV3-Large at 641 agreed with PyTorch on every pixel of a random input, largest score difference 0.09. coremltools prints that it was tested only up to PyTorch 2.7.

## Descriptions

- `status` and `require` compare size and modification time only (about a second for 41,000 files); `verify` hashes. A file added to or removed from a described folder makes the dataset `not verified`.
- `Refused` is a `SystemExit`, so an uncaught refusal ends a tool with its message and status 1, and an `except Exception` around one input does not swallow it. `Absent` is the subclass to catch where a missing source is reported and the rest go on (2.8).
- `record(ids)` takes any identifier without a description to be weights with the licence `not recorded`. Datasets never reach it that way, because `require` refuses them first.
- To describe a new dataset: write `dataset.json` with zeros for `sha256`, run `verify`, and copy the checksums and sizes it prints.

- `verify` reads as fast as the disk: 2 to 7 seconds for each of the datasets of photos and scans.

How each dataset the models use is downloaded and unpacked is in [MODEL_TRAINING.md](../MODEL_TRAINING.md#getting-the-data). Files unpacked that way match the described checksums.

## Where the files are

Paths in a description are not always under the dataset's identifier: Nutrition5k is in `n5k/`, `metadata/` and `dish_ids/`. `verified.json` is always in `$MEDATA_DATA/<id>/`, for weights too.

| Identifier | Note |
| --- | --- |
| `foodseg103` | Class names are the second column of `category_id.txt`, trimmed (two begin with a space); the row number is the pixel value. Four training images have an EXIF orientation. The mask of `00006505` follows it. Those of `00000273`, `00002585` and `00003969` have the size of the upright photo but were drawn on the stored one and cut off at row 384, so they do not fit it; `foodseg103/SOURCE.md` compared sizes only |
| `foodrec2022` | Class names are `categories[].name` in the file's order, the same in both `annotations.json`; the category `id` is not the position. 31 training photos have an EXIF orientation, and their polygons are drawn on the pixels as stored. The test split has no annotations and is not described |
| `nutrition5k` | Ingredient names, trimmed; `deprecated` is the name of several identifiers. The overhead photo and depth image of a dish are of one view. `depth_raw.png` of `dish_1564159636` cannot be opened |
| `metafood3d` | One `.obj` per object, `3D_Mesh/<category>/<object>/`, in metres. The folder has no colour images. An object's name alone is not unique, category and object together are. The class list is the capitalised folder names; the mapping on `archive/research`, the tag that holds the earlier app, is keyed by normalised names |
| `metafood3d_textures` | The colour image of each of the 637 meshes, in the same folders, taken from `_MetaFood3D_new_3D_Mesh.tar.gz`. 2.7 GB |
| `cofid` | Sheet `1.3 Proximates`, column `Food Code`, first record in row 4; code `13-669` is there twice. Specific gravity is in sheet `1.2 Factors`, for 54 records only |
| `afcd` | Sheet `All solids & liquids per 100 g`, column `Public Food Key` |
| `usda_fdc` | JSON: `FoundationFoods[]` and `SRLegacyFoods[]`, record number `ndbNumber`, measures in `foodPortions`. The CSV archive of the 2026-10-29 Foundation Foods release has no `food.csv`, `food_nutrient.csv` or `food_portion.csv`; the JSON one is whole |
| `usda_hg72` | The GovInfo copy of the PDF; the Agricultural Research Service's address answers 403 to a script |
| `vlm_food_benchmark` | The photos and `labels_flat.csv` of one commit. Its class list is the 363 food names as written, 314 when case is ignored |
| `fao_infoods_density` | A PDF of 638 densities. Most are of raw or dry foods in bulk, with some cooked ones (lasagne, cake, stew, ice cream, crisps). It has two entries for boiled pasta (0.55 and 0.59). `Biscuits`, 0.41 to 0.53, are the American scone, not the food `biscuits` |
| `metafood3d_nutrition` | The workbook at the root of `$MEDATA_DATA`, one row per object: category, weight, volume, FNDDS code. Its record is the category in column A of `Sheet1`. Some volumes are 0. It is a dataset of its own because `metafood3d` lists the 37 GB of meshes, which the Swift build cannot hash as a file. Its volume is the scan's own, not the one a density needs ([food densities](training-medata-tool.md#food-db-build)) |
| `iuna_portion_sizes` | A PDF of Irish portion weights: a piece for some foods, and the median weight eaten at once for each. `servings.csv` takes both, the median from Table 4, adults of 18 to 64 |
| `usda_fndds` | One record of FoodData Central's API, cordon bleu, for the weights its parts are mixed in. No row of the source tables names it |
| `dehais_2017`, `research_branch`, `bda_portion_sizes` | What the food database's densities and servings name as their source. No file is listed, so they read as `absent`. No row names `food_portion_sizes`. `research_branch` is the `research` branch's own weighings and estimates (`tools/food_db/generate.py`) |
| `openfoodfacts` | Nothing cites a record yet, so nothing is downloaded |
| `deeplabv3_mobilenet_v3_large` | What the segmenter's recipe, R16, starts from: `archs.py` builds with torchvision's `DeepLabV3_MobileNet_V3_Large_Weights.DEFAULT` and replaces the head. The timm MobileNetV3 weights are for `--init-checkpoint`, which R16 does not pass |

## MetaFood3D's table

`metafood3d/metadata.csv` is described with the meshes, so `verify` needs it, though no tool reads it. This makes it from the workbook, byte for byte. It reads the workbook's XML itself, because a spreadsheet library rounds one weight (`0.54549999999999998`) and the checksum then differs.

```sh
uv run --project Tools python - <<'EOF'
import csv, os, zipfile
from pathlib import Path
from xml.etree import ElementTree

NS = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
data = Path(os.environ["MEDATA_DATA"])
book = zipfile.ZipFile(data / "_MetaFood3D_new_complete_dataset_nutrition_v2.xlsx")
strings = ElementTree.fromstring(book.read("xl/sharedStrings.xml")).findall(f"{NS}si")
sheet = ElementTree.fromstring(book.read("xl/worksheets/sheet1.xml"))


def text(cell):
    value = cell.findtext(f"{NS}v") or ""
    return "".join(strings[int(value)].itertext()).strip() if cell.get("t") == "s" else value


rows = [[text(cell) for cell in row] for row in sheet.iter(f"{NS}row")][1:]
with open(data / "metafood3d/metadata.csv", "w", newline="") as file:
    csv.writer(file).writerows([["object_id", "category", "weight_g"], *([r[1], r[0], r[3]] for r in rows)])
EOF
```

"""The committed descriptions hold every member of the design's form (requirements 2.1, 2.8)."""

import hashlib
import json

import pytest

from datasets.datasets import DESCRIPTIONS, describe, described

DATASETS = {
    "afcd",
    "bda_portion_sizes",
    "cofid",
    "dehais_2017",
    "fao_infoods_density",
    "food_portion_sizes",
    "foodrec2022",
    "foodseg103",
    "iuna_portion_sizes",
    "metafood3d",
    "metafood3d_nutrition",
    "metafood3d_textures",
    "nutrition5k",
    "openfoodfacts",
    "research_branch",
    "usda_fdc",
    "usda_fndds",
    "usda_hg72",
    "vlm_food_benchmark",
}
WEIGHTS = {"deeplabv3_mobilenet_v3_large", "depth_pro", "depth_pro_2_l", "prompt_depth_anything_small"}


def test_every_dataset_and_set_of_weights_is_described():
    assert set(described()) == DATASETS | WEIGHTS


@pytest.mark.parametrize("id", sorted(DATASETS | WEIGHTS))
def test_a_description_holds_every_member(id):
    description = describe(id)
    assert description["id"] == id
    assert description["kind"] == ("dataset" if id in DATASETS else "weights")
    assert description["source"].startswith("https://")
    for member in ("name", "version", "licence", "attribution"):
        assert description[member], member
    for entry in description["files"]:
        assert set(entry) == {"path", "bytes", "sha256"}
        assert entry["bytes"] > 0 and len(entry["sha256"]) == 64
    if id in DATASETS:
        assert isinstance(description["samples"], int)
        assert len(set(description["classes"])) == len(description["classes"])


def test_the_segmentation_datasets_list_their_classes():
    assert len(describe("foodseg103")["classes"]) == 104
    assert len(describe("foodrec2022")["classes"]) == 498
    assert len(describe("metafood3d")["classes"]) == 108


def test_nutrition5k_records_the_lens_every_dish_takes():
    lens = describe("nutrition5k")["lens"]
    assert lens == {"fx": 617, "fy": 617, "cx": 319.5, "cy": 239.5, "width": 640, "height": 480}


EVALUATION = sorted((DESCRIPTIONS / "evaluation").glob("*.json"))


@pytest.mark.parametrize("file", EVALUATION, ids=lambda file: file.stem)
def test_an_evaluation_set_holds_every_member(file):
    content = json.loads(file.read_text())
    members = {"id", "role", "prepared", "split", "images", "images_sha256"}
    if content["role"] == "heldout":
        assert set(content) == members | {"tolerance"}
        assert set(content["tolerance"]) <= {"food_iou", "mean_iou", "class_iou"}
    else:
        assert content["role"] == "reference"
        assert set(content) == members | {"image_checksums"}
        checksums = content["image_checksums"]
        assert content["images"] == len(set(checksums)) == len(checksums) == 16
        listing = "".join(f"{checksum}\n" for checksum in checksums)
        assert content["images_sha256"] == hashlib.sha256(listing.encode()).hexdigest()
    assert content["id"] == file.stem
    assert content["split"] == "heldout"


def test_the_carried_models_held_out_set_states_its_tolerance():
    content = json.loads((DESCRIPTIONS / "evaluation/foodseg103_foodrec2022_heldout.json").read_text())
    assert content["tolerance"]["mean_iou"] == 0.025

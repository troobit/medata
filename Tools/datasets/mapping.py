"""The mapping of a dataset's classes to the estimator's food list (specs/training/design.md, Mapping).

`Tools/datasets/<id>/mapping.json` names a food-list class for each source class it covers; a source class
it leaves out is `unknown_food` (2.3).
"""

import hashlib
import json
from pathlib import Path

from datasets import datasets
from datasets.datasets import Refused

FOOD_LIST = Path(__file__).resolve().parents[1] / "food_list.json"
UNKNOWN_FOOD = "unknown_food"


def food_list() -> dict:
    """`version` and `channels`, the segmenter's output channels in order."""
    return json.loads(FOOD_LIST.read_text())


def classes_checksum(classes: list[str]) -> str:
    """The SHA-256 of `classes.txt`: one name a line."""
    return hashlib.sha256("".join(f"{name}\n" for name in classes).encode()).hexdigest()


def read_mapping(description: dict) -> dict:
    """The mapping of a described dataset, its `map` naming a food-list class for every source class. One made
    for another class list or another food list is `Refused`."""
    id = description["id"]
    file = datasets.DESCRIPTIONS / id / "mapping.json"
    if not file.is_file():
        raise Refused(f"{id}: no mapping")
    mapping = json.loads(file.read_text())
    foods = food_list()
    if mapping["source_classes_sha256"] != classes_checksum(description["classes"]):
        raise Refused(f"{id}: its mapping was made for another class list")
    if mapping["food_list_version"] != foods["version"]:
        raise Refused(
            f"{id}: its mapping was made for food list {mapping['food_list_version']}, not {foods['version']}"
        )
    unknown = sorted(set(mapping["map"]) - set(description["classes"]))
    unknown += sorted(set(mapping["map"].values()) - set(foods["channels"]))
    if unknown:
        raise Refused(f"{id}: its mapping names what is in neither list: {unknown}")
    complete = {name: mapping["map"].get(name, UNKNOWN_FOOD) for name in description["classes"]}
    return mapping | {"map": complete}

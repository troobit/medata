"""Reads Nutrition5k's overhead dishes: colour, depth and each ingredient's mass (specs/training/design.md,
Further datasets). The photo and the depth image are of one view, whose lens is in the dataset's description.
"""

import csv
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image

from datasets.datasets import locate
from datasets.skips import Skipped

OUT_OF_BAND = "depth out of band"
UNITS_PER_MM = 10
BAND_MM = (250, 500)
"""Where a dish's median depth lies. Early dishes were stored ten times too small."""
FARTHEST_MM = 400
"""The table lies beyond it, the plate and its food within."""


@dataclass
class Dish:
    name: str
    photo: Path
    depth: Path
    ingredients: dict[str, float]
    """Grams by ingredient."""
    plate: str
    """The first dish of the plate this one is on: a plate was photographed again as each food was added."""
    held_out: bool
    """Whether a dish of its plate is in the published test split."""


def read_dishes() -> list[Dish]:
    """Every dish with an overhead photo, in the order they were taken, which their names give."""
    ingredients = _ingredients()
    test = set(locate("dish_ids/splits/depth_test_ids.txt").read_text().split())
    names = [
        folder.name for folder in locate("n5k/realsense_overhead").iterdir() if folder.name in ingredients
    ]
    plates: list[list[str]] = []
    for name in sorted(names, key=lambda name: int(name.removeprefix("dish_"))):
        if plates and _adds_to(ingredients[plates[-1][-1]], ingredients[name]):
            plates[-1].append(name)
        else:
            plates.append([name])
    return [
        Dish(
            name=name,
            photo=locate(f"n5k/realsense_overhead/{name}/rgb.png"),
            depth=locate(f"n5k/realsense_overhead/{name}/depth_raw.png"),
            ingredients=ingredients[name],
            plate=plate[0],
            held_out=not test.isdisjoint(plate),
        )
        for plate in plates
        for name in plate
    ]


def _ingredients() -> dict[str, dict[str, float]]:
    """A row is the dish, its energy, mass, fat, carbohydrate and protein, then seven columns an ingredient:
    identifier, name, grams, energy, fat, carbohydrate and protein."""
    dishes = {}
    for cafe in (1, 2):
        with locate(f"metadata/dish_metadata_cafe{cafe}.csv").open(newline="") as file:
            for row in csv.reader(file):
                grams = dishes[row[0]] = {}
                for name, mass in zip(row[7::7], row[8::7], strict=False):
                    grams[name.strip()] = grams.get(name.strip(), 0.0) + float(mass)
    return dishes


def _adds_to(before: dict[str, float], after: dict[str, float]) -> bool:
    """Whether a dish holds everything of the one before it."""
    return all(after.get(name, 0.0) >= grams for name, grams in before.items())


def read_depth(file: Path) -> np.ndarray:
    with Image.open(file) as image:
        return millimetres(np.asarray(image))


def millimetres(raw: np.ndarray) -> np.ndarray:
    """A stored depth image in millimetres, 0 where there is no reading."""
    depth = raw / UNITS_PER_MM
    readings = depth[raw > 0]
    if not readings.size or not BAND_MM[0] <= np.median(readings) <= BAND_MM[1]:
        raise Skipped(OUT_OF_BAND)
    return np.where(depth > FARTHEST_MM, 0, depth)

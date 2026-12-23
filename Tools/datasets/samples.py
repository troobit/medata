"""Gives `medata dataset-samples` a dataset's dishes or renders as the phone's estimator is to see them
(specs/training/design.md, Further datasets).

    uv run --project Tools python -m datasets.samples <id>

Each is a line of JSON on standard output with its photo and its depth image after it. One that is left out
is a line alone, with the reason. The writer waits while the reader works, so nothing is kept on the disk.
"""

import argparse
import json
import sys
from collections.abc import Iterator, Sequence
from dataclasses import dataclass
from io import BytesIO
from typing import BinaryIO

import numpy as np
from PIL import Image

from datasets import metafood3d, nutrition5k
from datasets.datasets import Refused, require
from datasets.mapping import UNKNOWN_FOOD, read_mapping
from datasets.skips import Skipped

TEST_SPLIT = "published test split"
NO_FOOD = "no food of the food list"
NO_WEIGHT = "no weight"
READ_WITH = {"metafood3d": ["metafood3d_textures", "metafood3d_nutrition"]}
"""What a dataset is read with: datasets described apart."""


@dataclass
class Sample:
    grams: dict[str, float]
    """By food of the food list, and `unknown_food` for what is of none."""
    lens: list[float]
    """fx, fy, cx and cy in pixels, a pixel's centre being at its index plus a half."""
    photo: bytes
    depth: np.ndarray
    """Millimetres along the lens's axis, of the photo's view and size; 0 where there is none."""


def nutrition5k_samples(description: dict, foods: dict[str, str]) -> Iterator[tuple[str, Sample | str]]:
    """Every dish but those on a plate of the published test split, which is never fitted on (7.6)."""
    fx, fy, cx, cy = (description["lens"][name] for name in ("fx", "fy", "cx", "cy"))
    for dish in nutrition5k.read_dishes():
        if dish.held_out:
            yield dish.name, TEST_SPLIT
            continue
        grams: dict[str, float] = {}
        for name, mass in dish.ingredients.items():
            # Some ingredients are listed with no mass.
            if mass > 0:
                food = foods.get(name, UNKNOWN_FOOD)
                grams[food] = grams.get(food, 0) + mass
        if not grams.keys() - {UNKNOWN_FOOD}:
            yield dish.name, NO_FOOD
            continue
        try:
            depth = nutrition5k.read_depth(dish.depth)
        except Skipped as skipped:
            yield dish.name, str(skipped)
            continue
        # The dataset counts from a pixel's centre.
        yield dish.name, Sample(grams, [fx, fy, cx + 0.5, cy + 0.5], dish.photo.read_bytes(), depth)


def metafood3d_samples(description: dict, foods: dict[str, str]) -> Iterator[tuple[str, Sample | str]]:
    weights = metafood3d.read_weights()
    for object in metafood3d.read_objects():
        food, grams = foods[object.category], weights.get(object.name.lower())
        if food == UNKNOWN_FOOD or grams is None:
            yield object.name, NO_FOOD if food == UNKNOWN_FOOD else NO_WEIGHT
            continue
        try:
            mesh = metafood3d.read_mesh(object.mesh)
        except Skipped as skipped:
            yield object.name, str(skipped)
            continue
        with Image.open(object.texture) as texture:
            view = metafood3d.render(mesh, texture)
        photo = BytesIO()
        view.photo.save(photo, "PNG")
        yield object.name, Sample({food: grams}, list(metafood3d.LENS), photo.getvalue(), view.depth)


SOURCES = {"nutrition5k": nutrition5k_samples, "metafood3d": metafood3d_samples}


def write(name: str, sample: Sample | str, out: BinaryIO) -> None:
    if isinstance(sample, str):
        out.write(json.dumps({"name": name, "skipped": sample}).encode() + b"\n")
        return
    height, width = sample.depth.shape
    line = {"name": name, "grams": sample.grams, "size": [width, height], "lens": sample.lens}
    out.write(json.dumps(line | {"photo_bytes": len(sample.photo)}).encode() + b"\n")
    out.write(sample.photo)
    out.write(sample.depth.astype("<f4").tobytes())


def main(arguments: Sequence[str] | None = None, out: BinaryIO | None = None) -> int:
    parser = argparse.ArgumentParser(prog="samples.py", description="A dataset's dishes for the estimator.")
    parser.add_argument("id")
    id = parser.parse_args(arguments).id
    if id not in SOURCES:
        raise Refused(f"{id}: no depth and weights to make samples from")
    descriptions = [require(each) for each in [id, *READ_WITH.get(id, [])]]
    out = out or sys.stdout.buffer
    for name, sample in SOURCES[id](descriptions[0], read_mapping(descriptions[0])["map"]):
        write(name, sample, out)
        out.flush()
    return 0


if __name__ == "__main__":
    sys.exit(main())

"""Turns datasets with depth, scanned meshes and corpus captures into one prepared set of shape pairs
(specs/training/design.md, Shape models).

    uv run --project Tools Tools/shape/prepare.py --kind reconstruction --sources nutrition5k metafood3d \\
        --split-seed 20260715 --out $MEDATA_DATA/prepared/<id>

Each split holds `images/`, the top-down photos, and `targets/`, a tensor file of the measured shape for each,
which `medata shape-volumes` reads. A pair for depth completion also holds the coarse depth.
"""

import argparse
import json
import sys
from collections.abc import Callable, Sequence
from concurrent.futures import ProcessPoolExecutor
from dataclasses import dataclass, field
from enum import StrEnum
from functools import partial
from pathlib import Path

import numpy as np
from PIL import Image

from datasets import metafood3d, nutrition5k
from datasets.copies import fingerprint
from datasets.datasets import Refused
from datasets.mapping import UNKNOWN_FOOD, food_list, read_mapping
from datasets.skips import Skipped, SkipTally
from segmenter.prepare import (
    BACKGROUND,
    SPLITS,
    as_source,
    carve,
    copied,
    corpus_source,
    describe_set,
    link,
    present,
)
from shape.tensors import read_tensors, write_tensors

KINDS = ("reconstruction", "completion")
FOOD_ABOVE = 0.003
"""Metres above the plate from which a pixel of a dataset without a food mask is food."""
COARSE = (256, 192)
"""The size of the phone's depth map, width first."""
HIGHEST_CONFIDENCE = 2
"""The confidence of a sensor's depth that is a reading (estimation 4.11)."""
ALSO = {"metafood3d": ["metafood3d_textures"]}
"""What a source is read with: a dataset described apart."""


class Skip(StrEnum):
    UNREADABLE = "unreadable photo or shape"
    OUT_OF_BAND = nutrition5k.OUT_OF_BAND
    UNIT_CHECK = metafood3d.UNIT_CHECK
    NO_FOOD = "no food above the plate"
    COPY = "copy of a training image"
    NO_USE = "no use"
    FOOD_LIST = "labels of another food list"


@dataclass
class Shape:
    photo: Path | Image.Image
    """The original, or one rendered."""
    tensors: dict[str, np.ndarray]
    coarse: np.ndarray
    """The depth a completion model is given: metres, 0 where there is none."""
    truth: dict[str, float] = field(default_factory=dict)
    """What else the source knows of it, for its line in `images.jsonl`."""


@dataclass
class Pair:
    name: str
    source: str
    object: str
    """The plate, scanned object or capture it shows: all pairs of one are in one split (16.5)."""
    split: str
    read: Callable[[], Shape]
    """Called in another process. Raises `Skipped`."""


# Nutrition5k


def nutrition5k_pairs(description: dict, channels: dict[str, int], seed: int) -> list[Pair]:
    """The published test split held out, with every other dish on its plates; the other plates split by the
    seed into training and `val`."""
    lens = [description["lens"][name] for name in ("fx", "fy", "cx", "cy")]
    # The dataset counts from a pixel's centre, a target from its corner.
    lens = np.array(lens) + (0, 0, 0.5, 0.5)
    dishes = nutrition5k.read_dishes()
    splits = carve({dish.plate: set() for dish in dishes if not dish.held_out}, seed, share=0)
    return [
        Pair(
            name=dish.name,
            source="nutrition5k",
            object=dish.plate,
            split="heldout" if dish.held_out else splits[dish.plate],
            read=partial(_dish, dish, lens, _food_of(dish.ingredients, channels)),
        )
        for dish in dishes
    ]


def _food_of(ingredients: dict[str, float], channels: dict[str, int]) -> int:
    """The class of a dish whose ingredients are all of one, and unknown food for any other, as nothing says
    where in the photo each ingredient is."""
    unknown = food_list()["channels"].index(UNKNOWN_FOOD)
    foods = {channels.get(name, unknown) for name in ingredients}
    return foods.pop() if len(foods) == 1 else unknown


def _dish(dish: nutrition5k.Dish, lens: np.ndarray, food: int) -> Shape:
    depth = nutrition5k.read_depth(dish.depth) / 1000
    readings = depth > 0
    if not readings.any():
        raise Skipped(Skip.NO_FOOD)
    points = in_space(depth, lens)
    plane = plate_plane(points[readings])
    above = readings & (points @ plane[:3] + plane[3] > FOOD_ABOVE)
    if not above.any():
        raise Skipped(Skip.NO_FOOD)
    return Shape(dish.photo, _target(depth, readings, above, food, plane, lens), _coarse(depth))


def in_space(depth: np.ndarray, lens: np.ndarray) -> np.ndarray:
    """The point each pixel of a depth image shows: x right, y down, z away from the lens."""
    fx, fy, cx, cy = lens
    row, column = np.indices(depth.shape) + 0.5
    return np.stack([(column - cx) / fx * depth, (row - cy) / fy * depth, depth], axis=-1)


def plate_plane(points: np.ndarray) -> np.ndarray:
    """The plane that most points lie on, to within `FOOD_ABOVE`: the best of 300 through three points each,
    fitted three times by least squares to the points it passes. As a target's `plane`: its unit normal
    towards the lens, then the lens's height above it."""
    random = np.random.default_rng(0)
    sample = points[random.integers(0, len(points), 4000)]
    a, b, c = np.moveaxis(points[random.integers(0, len(points), (300, 3))], 1, 0)
    normals = np.cross(b - a, c - a)
    lengths = np.linalg.norm(normals, axis=1)
    sound = lengths > 0
    normals = normals[sound] / lengths[sound, None]
    offsets = -np.einsum("ij,ij->i", normals, a[sound])
    best = (np.abs(sample @ normals.T + offsets) < FOOD_ABOVE).sum(axis=0).argmax()
    normal, offset = normals[best], offsets[best]
    for _ in range(3):
        near = points[np.abs(points @ normal + offset) < FOOD_ABOVE]
        centre = near.mean(axis=0)
        normal = np.linalg.eigh(np.cov((near - centre).T)).eigenvectors[:, 0]
        offset = -normal @ centre
    return np.array([*normal, offset]) * (-1 if normal[2] > 0 else 1)


# MetaFood3D


def metafood3d_pairs(description: dict, channels: dict[str, int], seed: int) -> list[Pair]:
    objects = metafood3d.read_objects()
    splits = carve({object.name: set() for object in objects}, seed)
    return [
        Pair(
            name=object.name,
            source="metafood3d",
            object=object.name,
            split=splits[object.name],
            read=partial(_object, object, channels[object.category]),
        )
        for object in objects
    ]


def _object(object: metafood3d.Object, food: int) -> Shape:
    mesh = metafood3d.read_mesh(object.mesh)
    with Image.open(object.texture) as texture:
        view = metafood3d.render(mesh, texture)
    depth = view.depth / 1000
    plane = np.array([0, 0, -1, metafood3d.PLANE_MM / 1000])
    target = _target(depth, depth > 0, view.food, food, plane, np.array(metafood3d.LENS))
    return Shape(view.photo, target, _coarse(depth), {"volume_cm3": metafood3d.volume_cm3(mesh)})


# The corpus


def corpus_pairs(folder: Path, tally: SkipTally) -> list[Pair]:
    """The pairs `medata derive` wrote to `folder`: a capture's use is its split (5.3)."""
    pairs = []
    for file in sorted(folder.glob("shape/*/shape.json")):
        capture = json.loads(file.read_text())
        if capture["use"] is None:
            tally.skip(Skip.NO_USE)
            continue
        if capture["food_list_version"] != food_list()["version"]:
            tally.skip(Skip.FOOD_LIST)
            continue
        split = {"training": "train", "evaluation": "heldout"}[capture["use"]]
        pairs.append(
            Pair(capture["capture"], "corpus", capture["capture"], split, partial(_capture, file.parent))
        )
    return pairs


def _capture(folder: Path) -> Shape:
    measured = read_tensors(folder / "shape.tensors")
    target = {
        "depth": measured["depth"],
        "readings": (measured["confidence"] == HIGHEST_CONFIDENCE).astype(np.uint8),
        **{name: measured[name] for name in ("food", "plane", "lens")},
    }
    return Shape(next(folder.glob("photo.*")), target, measured["depth"])


# The set

# What reads each source: given its description, the channel of each of its classes and the seed.
SOURCES = {"nutrition5k": nutrition5k_pairs, "metafood3d": metafood3d_pairs}


def _target(depth, readings, above, food: int, plane, lens) -> dict[str, np.ndarray]:
    background = food_list()["channels"].index(BACKGROUND)
    return {
        "depth": depth.astype(np.float32),
        "readings": readings.astype(np.uint8),
        "food": np.where(above, food, background).astype(np.uint8),
        "plane": plane.astype(np.float32),
        "lens": lens.astype(np.float32),
    }


def _coarse(depth: np.ndarray) -> np.ndarray:
    """The depth at the size of the phone's depth map: the mean of the readings in each of its pixels."""

    def mean(values: np.ndarray) -> np.ndarray:
        image = Image.fromarray(values.astype(np.float32))
        return np.asarray(image.resize(COARSE, Image.Resampling.BOX))

    share = mean(depth > 0)
    return np.divide(mean(depth), share, out=np.zeros_like(share), where=share > 0)


def _write(pair: Pair, out: Path, kind: str) -> dict | str:
    """Writes a pair and gives its line in `images.jsonl`, or the reason it is skipped."""
    try:
        shape = pair.read()
        place = out / pair.split / "images"
        if isinstance(shape.photo, Path):
            file = place / f"{pair.source}_{pair.name}{shape.photo.suffix}"
            link(shape.photo, file)
        else:
            file = place / f"{pair.source}_{pair.name}.png"
            shape.photo.save(file)
        found = fingerprint(file.read_bytes())
    except Skipped as skipped:
        return str(skipped)
    except (OSError, ValueError):
        return Skip.UNREADABLE
    coarse = {"coarse": shape.coarse} if kind == "completion" else {}
    write_tensors(_target_of(file), shape.tensors | coarse)
    line = {"split": pair.split, "file": file.relative_to(out).as_posix(), "source": pair.source}
    return line | {"object": pair.object} | found | shape.truth


def _target_of(image: Path) -> Path:
    return image.parent.parent / "targets" / f"{image.stem}.tensors"


def write_set(pairs: list[Pair], out: Path, kind: str, tally: SkipTally) -> list[dict]:
    """Writes the three splits and gives the line of each pair in them."""
    for split in SPLITS:
        (out / split / "images").mkdir(parents=True)
        (out / split / "targets").mkdir()
    with ProcessPoolExecutor() as pool:
        written = list(pool.map(partial(_write, out=out, kind=kind), pairs, chunksize=8))
    lines = [line for line in written if isinstance(line, dict)]
    for reason in written:
        if not isinstance(reason, dict):
            tally.skip(reason)
    copies = copied(lines, tally)
    for file in copies:
        (out / file).unlink()
        _target_of(out / file).unlink()
    return [line for line in lines if line["file"] not in copies]


def main(arguments: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="prepare.py", description="Prepares a set of shape pairs.")
    parser.add_argument("--kind", choices=KINDS, required=True)
    parser.add_argument("--sources", nargs="+", required=True, metavar="ID", help="described datasets")
    parser.add_argument("--corpus-pairs", type=Path, metavar="DIR", help="what `medata derive --out` wrote")
    parser.add_argument("--split-seed", type=int, required=True)
    parser.add_argument("--out", type=Path, required=True, help="a new folder; its name is the set's id")
    options = parser.parse_args(arguments)

    channel = {name: number for number, name in enumerate(food_list()["channels"])}
    tally = SkipTally(Skip)
    sources, mappings, pairs = [], {}, []
    for id in options.sources:
        also = ALSO.get(id, [])
        found = present([id, *also], [*SOURCES, *also], "shape")
        if len(found) <= len(also):
            continue
        mapping = read_mapping(found[0])
        channels = {name: channel[food] for name, food in mapping["map"].items()}
        pairs += SOURCES[id](found[0], channels, options.split_seed)
        sources += [as_source(description) for description in found]
        mappings[id] = mapping["version"]
    if options.corpus_pairs:
        pairs += corpus_pairs(options.corpus_pairs, tally)
        sources.append(corpus_source(options.corpus_pairs / "shape"))

    if not sources:
        raise Refused("no source to prepare")

    options.out.mkdir(parents=True)
    lines = write_set(pairs, options.out, options.kind, tally)
    describe_set(
        options.out,
        lines,
        tally,
        kind=options.kind,
        sources=sources,
        mappings=mappings,
        split_seed=options.split_seed,
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())

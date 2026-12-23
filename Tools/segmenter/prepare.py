"""Turns labelled photos into one prepared set for the segmenter (specs/training/design.md, Segmenter
tooling).

    uv run --project Tools Tools/segmenter/prepare.py --sources foodseg103 foodrec2022 \\
        --split-seed 20260715 --out $MEDATA_DATA/prepared/<id>

Each split holds `images/`, links to the original photos, and `masks/`, one 8-bit image of food-list channels
for each. A photo may carry an EXIF orientation: it is to be read upright (`ImageOps.exif_transpose`), and
its mask is stored upright.
"""

import argparse
import hashlib
import json
import math
import os
import random
import sys
from collections.abc import Callable, Iterable, Sequence
from concurrent.futures import ProcessPoolExecutor
from dataclasses import dataclass
from enum import StrEnum
from functools import partial
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageOps

from datasets.copies import find_leaks, fingerprint
from datasets.datasets import Absent, Refused, dataset_checksum, locate, require
from datasets.mapping import food_list, read_mapping
from datasets.skips import SkipTally

SPLITS = ("train", "val", "heldout")
BACKGROUND = "background"
IGNORED = 255  # A pixel with no label; training and evaluation leave it out.
ORIENTATION = 0x0112  # The EXIF tag.

# The high-carbohydrate foods, in food-list order, each sure of a place among FoodSeg103's held-out images.
STAPLES = (
    "white_rice",
    "brown_rice",
    "pasta",
    "white_bread",
    "wholemeal_bread",
    "boiled_potato",
    "mashed_potato",
    "chips",
)
HELDOUT_SHARE = 0.12
VAL_SHARE = 0.1


class Skip(StrEnum):
    UNREADABLE = "unreadable photo or mask"
    NO_LABELS = "no labels"
    SIZE = "mask of another size"
    COPY = "copy of a training image"
    NO_USE = "no use"
    FOOD_LIST = "labels of another food list"


@dataclass
class Photo:
    name: str
    path: Path
    source: str
    split: str
    mask: Callable[[], Image.Image]
    """Its labels as food-list channels, upright. Called in another process."""


# FoodSeg103


def foodseg103(channels: dict[str, int], seed: int, tally: SkipTally) -> list[Photo]:
    """Its two published splits pooled, then split by the seed."""
    rows = locate("foodseg103/category_id.txt").read_text().splitlines()
    names = [row.split("\t")[1].strip() for row in rows]
    require("foodseg103", names)
    table = np.array([channels[name] for name in names], dtype=np.uint8)

    masks = {file.stem: file for file in sorted(locate("foodseg103/Images/ann_dir").glob("*/*.png"))}
    paths = list(masks.values())
    with ProcessPoolExecutor() as pool:
        present = pool.map(partial(_foods, table=table), paths, chunksize=64)
        foods = dict(zip(masks, present, strict=True))
    splits = carve(foods, seed)
    images = locate("foodseg103/Images/img_dir")
    return [
        Photo(
            name=stem,
            path=images / file.parent.name / f"{stem}.jpg",
            source="foodseg103",
            split=splits[stem],
            mask=partial(_looked_up, file, table),
        )
        for stem, file in masks.items()
    ]


def _looked_up(file: Path, table: np.ndarray) -> Image.Image:
    with Image.open(file) as mask:
        return Image.fromarray(table[np.asarray(mask)])


def _foods(file: Path, table: np.ndarray) -> set[str]:
    present = np.unique(np.asarray(_looked_up(file, table)))
    names = food_list()["channels"]
    return {names[channel] for channel in present}


def staple_quota(count: int) -> int:
    """How many of the images that hold a staple are held out: its share, 3 at least, a third at most."""
    if count < 3:
        return min(count, 1)
    return min(max(3, math.ceil(HELDOUT_SHARE * count)), count // 3)


def carve(foods: dict[str, set[str]], seed: int, share: float = HELDOUT_SHARE) -> dict[str, str]:
    """The split of each image, given the foods in it. Each staple's quota is held out first, then the rest is
    shuffled and cut into what is still to be held out of the `share`, `val` and `train`."""
    names = sorted(foods)
    shuffle = random.Random(seed).shuffle
    heldout: set[str] = set()
    for staple in STAPLES:
        members = [name for name in names if staple in foods[name]]
        candidates = [name for name in members if name not in heldout]
        wanted = staple_quota(len(members)) - (len(members) - len(candidates))
        if wanted > 0:
            shuffle(candidates)
            heldout.update(candidates[:wanted])
    rest = [name for name in names if name not in heldout]
    shuffle(rest)
    more = max(0, int(len(names) * share) - len(heldout))
    val = more + int(len(names) * VAL_SHARE)
    splits = dict.fromkeys(names, "train") | dict.fromkeys(heldout | set(rest[:more]), "heldout")
    return splits | dict.fromkeys(rest[more:val], "val")


# Food Recognition 2022


def foodrec2022(channels: dict[str, int], seed: int, tally: SkipTally) -> list[Photo]:
    """Its published training photos for training, its published validation photos held out."""
    background = food_list()["channels"].index(BACKGROUND)
    photos = []
    for release, split in (
        ("public_training_set_release_2.0", "train"),
        ("public_validation_set_2.0", "heldout"),
    ):
        folder = locate(f"foodrec2022/raw_data/{release}")
        content = json.loads((folder / "annotations.json").read_text())
        require("foodrec2022", [category["name"] for category in content["categories"]])
        painted = {category["id"]: channels[category["name"]] for category in content["categories"]}
        regions: dict[int, list] = {image["id"]: [] for image in content["images"]}
        for region in content["annotations"]:
            regions[region["image_id"]].append(region)
        for image in sorted(content["images"], key=lambda image: image["file_name"]):
            # A mask of background alone would teach that the food in the photo is background.
            if not regions[image["id"]]:
                tally.skip(Skip.NO_LABELS)
                continue
            path = folder / "images" / image["file_name"]
            # Largest first, so a food lying on another stays visible; of two equal ones the later is on top.
            ordered = sorted(regions[image["id"]], key=lambda region: (-_area(region), region["id"]))
            polygons = [
                (painted[region["category_id"]], [_points(part) for part in region["segmentation"]])
                for region in ordered
            ]
            mask = partial(_drawn, path, (image["width"], image["height"]), background, polygons)
            photos.append(Photo(path.stem, path, "foodrec2022", split, mask))
    return photos


def _points(part: Sequence[float]) -> list[tuple[float, float]]:
    return list(zip(part[0::2], part[1::2], strict=True))


def _area(region: dict) -> float:
    """The area its polygons enclose; the `area` the dataset states is not always that."""
    area = 0.0
    for part in region["segmentation"]:
        x, y = np.asarray(part[0::2]), np.asarray(part[1::2])
        area += abs(np.dot(x, np.roll(y, -1)) - np.dot(y, np.roll(x, -1))) / 2
    return area


def _drawn(path: Path, size: tuple[int, int], background: int, regions: list) -> Image.Image:
    mask = Image.new("L", size, background)
    draw = ImageDraw.Draw(mask)
    for channel, parts in regions:
        for points in parts:
            if len(points) >= 3:
                draw.polygon(points, fill=channel)
    # The polygons are drawn on the photo's pixels as stored.
    with Image.open(path) as photo:
        mask.getexif()[ORIENTATION] = photo.getexif().get(ORIENTATION, 1)
    return ImageOps.exif_transpose(mask)


# The corpus


def corpus(folder: Path, excluded: Sequence[str], tally: SkipTally) -> list[Photo]:
    """The labels `medata derive` wrote to `folder`: a capture's use is its split (5.3)."""
    foods = food_list()
    photos = []
    for file in sorted(folder.glob("labels/*/label.json")):
        label = json.loads(file.read_text())
        if label["use"] is None:
            tally.skip(Skip.NO_USE)
            continue
        if label["food_list_version"] != foods["version"]:
            tally.skip(Skip.FOOD_LIST)
            continue
        without = [region["class"] for region in label["regions"] if region["source"] in excluded]
        channels = [foods["channels"].index(name) for name in without]
        photo = next(file.parent.glob("photo.*"))
        split = {"training": "train", "evaluation": "heldout"}[label["use"]]
        mask = partial(_without, file.parent / "mask.png", channels)
        photos.append(Photo(label["capture"], photo, "corpus", split, mask))
    return photos


def _without(file: Path, channels: list[int]) -> Image.Image:
    with Image.open(file) as mask:
        labels = np.array(mask)
    labels[np.isin(labels, channels)] = IGNORED
    return Image.fromarray(labels)


# The set

# What reads each source: given the channel of each of its classes, the seed and the tally of skips.
SOURCES = {"foodseg103": foodseg103, "foodrec2022": foodrec2022}


def _line(photo: Photo) -> dict | None:
    try:
        found = fingerprint(photo.path.read_bytes())
    except OSError:
        return None
    file = f"{photo.split}/images/{photo.source}_{photo.name}{photo.path.suffix}"
    return {"split": photo.split, "file": file, "source": photo.source} | found


def _write(photo: Photo, file: Path) -> Skip | None:
    """Writes the photo's mask and links the photo itself."""
    try:
        mask = photo.mask()
        with Image.open(photo.path) as image:
            width, height = image.size
            turned = image.getexif().get(ORIENTATION, 1) >= 5
    except OSError:
        return Skip.UNREADABLE
    if mask.size != ((height, width) if turned else (width, height)):
        return Skip.SIZE
    if (np.asarray(mask) == IGNORED).all():
        return Skip.NO_LABELS
    mask.save(file.parent.parent / "masks" / f"{file.stem}.png")
    link(photo.path, file)
    return None


def link(photo: Path, file: Path) -> None:
    """Puts an original photo in the set as a link relative to it."""
    file.symlink_to(os.path.relpath(photo.resolve(), file.parent.resolve()))


def copied(lines: list[dict], tally: SkipTally) -> set[str]:
    """The held-out images that the leak rule finds among the training images (5.2), reported and counted."""
    of = {split: [line for line in lines if line["split"] == split] for split in SPLITS}
    leaks = find_leaks(of["heldout"], of["train"])
    for leak in leaks:
        tally.skip(Skip.COPY)
        print(f"left out {leak['heldout']}: a copy of {leak['training']}")
    return {leak["heldout"] for leak in leaks}


def write_set(photos: list[Photo], out: Path, tally: SkipTally) -> list[dict]:
    """Writes the three splits and gives the line of each image in them."""
    for split in SPLITS:
        (out / split / "images").mkdir(parents=True)
        (out / split / "masks").mkdir()
    with ProcessPoolExecutor() as pool:
        lines = list(pool.map(_line, photos, chunksize=32))
        for _ in range(lines.count(None)):
            tally.skip(Skip.UNREADABLE)
        read = [(photo, line) for photo, line in zip(photos, lines, strict=True) if line]
        copies = copied([line for _, line in read], tally)
        kept = [(photo, line) for photo, line in read if line["file"] not in copies]
        files = [out / line["file"] for _, line in kept]
        skips = list(pool.map(_write, [photo for photo, _ in kept], files, chunksize=32))
    for skip in filter(None, skips):
        tally.skip(skip)
    return [line for (_, line), skip in zip(kept, skips, strict=True) if skip is None]


def present(ids: Sequence[str], readable: Iterable[str], lacks: str) -> list[dict]:
    """The description of each source on this Mac; one that is absent is reported (2.8). One no reader is for
    is refused, as it `lacks` what the set is made of."""
    descriptions = []
    for id in ids:
        try:
            description = require(id)
        except Absent as absent:
            print(absent)
            continue
        if id not in readable:
            raise Refused(f"{id}: no {lacks} to prepare")
        descriptions.append(description)
    return descriptions


def as_source(description: dict) -> dict:
    """A dataset's entry in the set's `sources`."""
    return {
        "id": description["id"],
        "version": description["version"],
        "sha256": dataset_checksum(description),
    }


def folder_checksum(folder: Path) -> str:
    """As a described folder's: of what `shasum -a 256` prints for its files in path order."""
    files = sorted((file.relative_to(folder).as_posix(), file) for file in folder.rglob("[!.]*"))
    lines = [
        f"{hashlib.sha256(file.read_bytes()).hexdigest()}  {name}\n" for name, file in files if file.is_file()
    ]
    return hashlib.sha256("".join(lines).encode()).hexdigest()


def corpus_source(folder: Path) -> dict:
    """The corpus's entry in `sources`, for the folder `medata derive` wrote."""
    return {"id": "corpus", "version": "", "sha256": folder_checksum(folder)}


def describe_set(out: Path, lines: list[dict], tally: SkipTally, **members) -> None:
    """Writes `images.jsonl` and `prepared.json`, and prints what was skipped and what is there."""
    listing = "".join(json.dumps(line) + "\n" for line in lines)
    (out / "images.jsonl").write_text(listing)
    foods = food_list()
    prepared = {
        "id": out.name,
        **members,
        "food_list_version": foods["version"],
        "channels": foods["channels"],
        "images": {split: sum(line["split"] == split for line in lines) for split in SPLITS},
        "images_sha256": hashlib.sha256(listing.encode()).hexdigest(),
    }
    (out / "prepared.json").write_text(json.dumps(prepared, indent=2) + "\n")
    print(tally)
    print(f"{out.name}: " + ", ".join(f"{count} {split}" for split, count in prepared["images"].items()))


def main(arguments: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="prepare.py", description="Prepares a set for the segmenter.")
    parser.add_argument("--sources", nargs="+", required=True, metavar="ID", help="described datasets")
    parser.add_argument("--corpus-labels", type=Path, metavar="DIR", help="what `medata derive --out` wrote")
    parser.add_argument("--exclude-label-source", nargs="+", default=[], metavar="SOURCE")
    parser.add_argument("--split-seed", type=int, required=True)
    parser.add_argument("--out", type=Path, required=True, help="a new folder; its name is the set's id")
    options = parser.parse_args(arguments)

    channel = {name: number for number, name in enumerate(food_list()["channels"])}
    tally = SkipTally(Skip)
    sources, mappings, photos = [], {}, []
    for description in present(options.sources, SOURCES, "pixel labels"):
        id, mapping = description["id"], read_mapping(description)
        channels = {name: channel[food] for name, food in mapping["map"].items()}
        photos += SOURCES[id](channels, options.split_seed, tally)
        sources.append(as_source(description))
        mappings[id] = mapping["version"]
    if options.corpus_labels:
        photos += corpus(options.corpus_labels, options.exclude_label_source, tally)
        sources.append(corpus_source(options.corpus_labels / "labels"))

    if not sources:
        raise Refused("no source to prepare")

    options.out.mkdir(parents=True)
    lines = write_set(photos, options.out, tally)
    describe_set(
        options.out,
        lines,
        tally,
        sources=sources,
        mappings=mappings,
        split_seed=options.split_seed,
        excluded_label_sources=options.exclude_label_source,
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())

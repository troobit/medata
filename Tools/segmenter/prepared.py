"""The prepared set and the evaluation sets the segmenter's tools read (specs/training/design.md, Tooling
files), and how a photo and its mask become a sample.

A prepared set is `$MEDATA_DATA/prepared/<id>/`, written by `prepare.py`. An evaluation set is
`Tools/datasets/evaluation/<id>.json` and names images of a prepared set.
"""

import json
import random
from collections.abc import Sequence
from dataclasses import dataclass
from hashlib import sha256
from pathlib import Path

import numpy as np
from PIL import Image, ImageEnhance, ImageOps

from datasets import datasets
from datasets.datasets import Refused
from segmenter import loss_config

FOOD_LIST = Path(__file__).resolve().parents[1] / "food_list.json"

BACKGROUND, UNKNOWN_FOOD, UNSUPPORTED_LIQUID = "background", "unknown_food", "unsupported_liquid"

IGNORED = 255
"""The label of a pixel that is left out of the loss and of every figure."""

# The normalisation of the published starting weights, and the app's.
MEAN = np.array([0.485, 0.456, 0.406], dtype=np.float32)
DEVIATION = np.array([0.229, 0.224, 0.225], dtype=np.float32)

JITTER = (0.8, 1.2)
"""The range of the factor for each of brightness, contrast and colour under photometric augmentation."""


@dataclass(frozen=True)
class PreparedSet:
    folder: Path
    description: dict
    """`prepared.json`."""
    images: list[dict]
    """The lines of `images.jsonl`, in order."""

    def split(self, name: str) -> list[dict]:
        return [image for image in self.images if image["split"] == name]


def folder_of(id: str) -> Path:
    return datasets.data_dir() / "prepared" / id


def read_prepared(folder: Path) -> PreparedSet:
    """A prepared set in the food list's classes and with the image list it was written with; anything else
    is `Refused`."""
    folder = Path(folder)
    if not (folder / "prepared.json").is_file():
        raise Refused(f"{folder}: no prepared.json")
    description = json.loads((folder / "prepared.json").read_text())
    food_list = json.loads(FOOD_LIST.read_text())
    if description["channels"] != food_list["channels"]:
        differing = sorted(set(description["channels"]) ^ set(food_list["channels"]))
        raise Refused(f"{folder}: class list differs from {FOOD_LIST.name}: {differing or 'another order'}")
    if description["food_list_version"] != food_list["version"]:
        theirs = description["food_list_version"]
        raise Refused(f"{folder}: food list {theirs}, {FOOD_LIST.name} is {food_list['version']}")
    listing = (folder / "images.jsonl").read_bytes()
    if sha256(listing).hexdigest() != description["images_sha256"]:
        raise Refused(f"{folder}: images.jsonl is not the one prepared.json describes")
    return PreparedSet(folder, description, [json.loads(line) for line in listing.splitlines()])


@dataclass(frozen=True)
class EvaluationSet:
    description: dict
    prepared: PreparedSet
    images: list[dict]


def read_evaluation_set(id: str, role: str) -> EvaluationSet:
    """An evaluation set and its images, in the order of `images.jsonl`. One of another role, and one whose
    images are not those it was described with, is `Refused`."""
    file = datasets.DESCRIPTIONS / "evaluation" / f"{id}.json"
    if not file.is_file():
        raise Refused(f"{id}: no evaluation set at {file}")
    description = json.loads(file.read_text())
    if description["role"] != role:
        raise Refused(f"{id}: its role is {description['role']}, not {role}")
    prepared = read_prepared(folder_of(description["prepared"]))
    images = prepared.split(description["split"])
    if role == "reference":
        named = set(description["image_checksums"])
        images = [image for image in images if image["sha256"] in named]
    found = (len(images), image_list_sha256(images))
    if found != (description["images"], description["images_sha256"]):
        raise Refused(f"{id}: {prepared.folder} now gives {found[0]} images, checksum {found[1]}")
    return EvaluationSet(description, prepared, images)


def image_list_sha256(images: Sequence[dict]) -> str:
    return sha256("".join(f"{image['sha256']}\n" for image in images).encode()).hexdigest()


class LabelledImages:
    """Images of one prepared set with their masks, as a map-style PyTorch dataset: `(image, labels)`, and
    with `boundary_weight` the weight of each pixel in the loss as a third tensor.

    An image is scaled so that its longer side is the input's and put at the top left; the rest is black and
    labelled background. Pillow averages when it makes a photo smaller, which the app's `Letterbox` does not.
    `augment` flips it either way, scales it by a further 0.75 to 1 and moves it within the input.
    `photometric` changes its brightness, contrast and colour, never its labels.
    """

    def __init__(
        self,
        prepared: PreparedSet,
        images: Sequence[dict],
        side: int,
        *,
        augment: bool = False,
        photometric: bool = False,
        boundary_weight: float | None = None,
        boundary_band_px: int = loss_config.DEFAULT_BOUNDARY_BAND_PX,
    ):
        self.files = [prepared.folder / image["file"] for image in images]
        self.masks = [file.parent.parent / "masks" / f"{file.stem}.png" for file in self.files]
        absent = [file for file in (*self.files, *self.masks) if not file.is_file()]
        if absent:
            raise Refused(f"{prepared.folder}: {len(absent)} files are missing, the first {absent[0]}")
        self.side = side
        self.background = prepared.description["channels"].index(BACKGROUND)
        self.augment = augment
        self.photometric = photometric
        self.boundary_weight = boundary_weight
        self.boundary_band_px = boundary_band_px

    def __len__(self) -> int:
        return len(self.files)

    def mask(self, index: int) -> np.ndarray:
        """The labels at the photo's own size."""
        with Image.open(self.masks[index]) as mask:
            return np.asarray(mask)

    def content_size(self, index: int, side: int) -> tuple[int, int]:
        """The width and height the image fills of a square of `side`."""
        with Image.open(self.masks[index]) as mask:
            return _scaled(mask.size, side)

    def __getitem__(self, index: int):
        import torch

        image, mask = _open(self.files[index]), Image.open(self.masks[index])
        if self.photometric:
            for change in (ImageEnhance.Brightness, ImageEnhance.Contrast, ImageEnhance.Color):
                image = change(image).enhance(random.uniform(*JITTER))
        shrink, corner = 1.0, (0, 0)
        if self.augment:
            for flip in (Image.Transpose.FLIP_LEFT_RIGHT, Image.Transpose.FLIP_TOP_BOTTOM):
                if random.random() < 0.5:
                    image, mask = image.transpose(flip), mask.transpose(flip)
            shrink = random.uniform(0.75, 1.0)
        width, height = size = _scaled(image.size, self.side, shrink)
        if self.augment:
            corner = (random.randint(0, self.side - width), random.randint(0, self.side - height))

        left, top = corner
        labels = np.full((self.side, self.side), self.background, dtype=np.int64)
        labels[top : top + height, left : left + width] = mask.resize(size, Image.Resampling.NEAREST)
        sample = [_normalised(image, size, corner, self.side), labels]
        if self.boundary_weight is not None:
            sample.append(
                loss_config.boundary_weight_map(
                    labels, self.boundary_band_px, self.boundary_weight, ignore=(IGNORED,)
                )
            )
        return tuple(torch.from_numpy(part) for part in sample)


def _open(file: Path) -> Image.Image:
    # A few FoodSeg103 photos carry an EXIF orientation, and their masks are of the turned photo.
    with Image.open(file) as image:
        return ImageOps.exif_transpose(image).convert("RGB")


def _scaled(size: tuple[int, int], side: int, shrink: float = 1.0) -> tuple[int, int]:
    scale = side / max(size) * shrink
    width, height = (max(1, min(side, round(length * scale))) for length in size)
    return width, height


def _normalised(image: Image.Image, size: tuple[int, int], corner: tuple[int, int], side: int) -> np.ndarray:
    canvas = Image.new("RGB", (side, side))
    canvas.paste(image.resize(size, Image.Resampling.BILINEAR), corner)
    pixels = np.asarray(canvas, dtype=np.float32) / 255.0
    return np.ascontiguousarray(((pixels - MEAN) / DEVIATION).transpose(2, 0, 1))

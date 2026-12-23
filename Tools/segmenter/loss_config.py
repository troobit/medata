"""The choice of loss, class weights, repeat factors and boundary weights for `train.py`. Needs no PyTorch."""

import math
from collections.abc import Iterable, Sequence

import numpy as np

LOSSES = ("ce", "weighted_ce", "focal", "dice", "combined")
WEIGHTED_LOSSES = ("weighted_ce", "combined")
"""The losses whose cross-entropy takes a weight for each class."""

WEIGHTINGS = ("none", "sqrt_inverse")
"""Inverse frequency itself is left out: on `research` it lost the staple foods."""

DEFAULT_LOSS = "ce"
DEFAULT_WEIGHTING = "none"
DEFAULT_DICE_WEIGHT = 0.5
DEFAULT_BOUNDARY_BAND_PX = 2
FOCAL_GAMMA = 2.0
DICE_SMOOTH = 1.0
"""Added above and below the dice ratio, so that a class absent from a batch has one."""
MAX_CLASS_WEIGHT = 10.0


def resolve_loss(
    loss: str, class_weighting: str = DEFAULT_WEIGHTING, dice_weight: float = DEFAULT_DICE_WEIGHT
) -> dict:
    """The loss with the parameters it uses and no other. `combined` is `dice_weight` of the dice loss and
    the rest cross-entropy."""
    if loss not in LOSSES:
        raise ValueError(f"unknown loss {loss!r}: choose one of {', '.join(LOSSES)}")
    if class_weighting not in WEIGHTINGS:
        raise ValueError(
            f"unknown class weighting {class_weighting!r}: choose one of {', '.join(WEIGHTINGS)}"
        )
    if loss == "weighted_ce" and class_weighting == "none":
        raise ValueError("--loss weighted_ce without a --class-weighting is --loss ce")
    spec = {"loss": loss}
    if loss == "focal":
        spec["focal_gamma"] = FOCAL_GAMMA
    if loss == "combined":
        spec["dice_weight"] = dice_weight
    if loss in WEIGHTED_LOSSES:
        spec["class_weighting"] = class_weighting
    return spec


def uses_class_weights(spec: dict) -> bool:
    return spec.get("class_weighting", "none") != "none"


def class_weights(pixel_counts: Sequence[float]) -> list[float]:
    """The `sqrt_inverse` weight of each class: the square root of its inverse frequency, scaled so that the
    mean over the classes present is 1, and at most `MAX_CLASS_WEIGHT`. A class with no pixel weighs 1; it is
    never a target, and its raw weight would shrink every other."""
    if any(count < 0 for count in pixel_counts):
        raise ValueError("a pixel count is negative")
    total, classes = sum(pixel_counts), len(pixel_counts)
    raw = [math.sqrt(total / (classes * (count + 1.0))) if count else None for count in pixel_counts]
    present = [weight for weight in raw if weight is not None]
    mean = sum(present) / len(present) if present else 1.0
    return [1.0 if weight is None else min(weight / mean, MAX_CLASS_WEIGHT) for weight in raw]


def repeat_factors(
    present: Sequence[Iterable[int]], threshold: float, exclude: Sequence[int] = ()
) -> list[float]:
    """How often to draw each image, given the classes in it: 1, or the square root of `threshold` over the
    share of images that hold its rarest class where that is more (LVIS repeat-factor sampling, Gupta and
    others 2019). `exclude` names classes that never count."""
    if not 0.0 < threshold <= 1.0:
        raise ValueError("the repeat-factor threshold must be above 0 and at most 1")
    counted = [set(classes) - set(exclude) for classes in present]
    images: dict[int, int] = {}
    for classes in counted:
        for number in classes:
            images[number] = images.get(number, 0) + 1
    share = {number: count / len(counted) for number, count in images.items()}
    return [max([1.0, *(math.sqrt(threshold / share[number]) for number in classes)]) for classes in counted]


NEIGHBOURS = [(down, right) for down in (-1, 0, 1) for right in (-1, 0, 1) if (down, right) != (0, 0)]


def boundary_weight_map(
    labels: np.ndarray, band_px: int, weight: float, ignore: Sequence[int] = ()
) -> np.ndarray:
    """`weight` at every pixel within `band_px` of a change of label, 1 elsewhere. Distance counts a diagonal
    step as one. A label in `ignore` makes no boundary and keeps 1."""
    if labels.ndim != 2:
        raise ValueError(f"labels must be height by width, not {labels.shape}")
    if band_px < 1:
        raise ValueError("band_px must be at least 1")
    if weight <= 0.0:
        raise ValueError("weight must be positive")
    valid = ~np.isin(labels, ignore)
    band = np.zeros(labels.shape, dtype=bool)
    for step in NEIGHBOURS:
        band |= (labels != _shifted(labels, *step)) & valid & _shifted(valid, *step)
    for _ in range(band_px - 1):
        grown = band.copy()
        for step in NEIGHBOURS:
            grown |= _shifted(band, *step)
        band = grown & valid
    return np.where(band, np.float32(weight), np.float32(1.0))


def _shifted(values: np.ndarray, down: int, right: int) -> np.ndarray:
    """`values` moved by one step, its edge repeated, so that the edge of an image is never a change."""
    padded = np.pad(values, 1, mode="edge")
    height, width = values.shape
    return padded[1 - down : 1 - down + height, 1 - right : 1 - right + width]

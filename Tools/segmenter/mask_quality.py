"""How good the segmenter's food areas are, whatever class it gives them. Needs no PyTorch.

Each figure is worked out with the image scaled so that its longer side is `SCORE_SIZE` and without its
padding, so that a boundary tolerance of 2 pixels is the same distance for models of any input size.
`non_food` is the channels that are not food.

- `food_iou`: overlap of the food area, predicted and labelled.
- `region_ious`: for each labelled food region, the overlap with the predicted region that shares most of it.
  A region is the connected pixels of one class, diagonals included, `MIN_REGION_PX` or more of them.
- `boundary_f`: harmonic mean of the shares of the predicted and of the labelled food boundary that lie
  within `BOUNDARY_TOLERANCE` pixels of the other (the DAVIS benchmark's F).
- `shortlist_hits`: for each labelled region, whether its class is among the `SHORTLIST` food channels with
  the highest mean score over it.
"""

from collections.abc import Collection, Sequence

import numpy as np

SCORE_SIZE = 513
BOUNDARY_TOLERANCE = 2
MIN_REGION_PX = 64
SHORTLIST = 3


def resample(values: np.ndarray, width: int, height: int) -> np.ndarray:
    """The last two axes of label or score planes at another size, each pixel the one nearest its centre."""
    rows, columns = values.shape[-2:]
    if (rows, columns) == (height, width):
        return values
    row = ((np.arange(height) + 0.5) * rows / height).astype(np.intp)
    column = ((np.arange(width) + 0.5) * columns / width).astype(np.intp)
    return values[..., row[:, None], column[None, :]]


def score_image(labels: np.ndarray, scores: np.ndarray, non_food: Collection[int], ignored: int) -> dict:
    """The figures of one image: `labels` by pixel, and `scores` by channel and pixel. A pixel labelled
    `ignored` counts on neither side."""
    left_out = labels == ignored
    nothing = min(non_food)
    labels = np.where(left_out, nothing, labels)
    predicted = np.where(left_out, nothing, scores.argmax(axis=0))
    food, predicted_food = ~np.isin(labels, list(non_food)), ~np.isin(predicted, list(non_food))
    regions, classes = find_regions(labels, non_food, MIN_REGION_PX)
    predicted_regions, _ = find_regions(predicted, non_food, 1)
    return {
        "food_iou": iou(predicted_food, food),
        "boundary_f": boundary_f(predicted_food, food),
        "region_ious": best_overlaps(regions, predicted_regions),
        "shortlist_hits": shortlist_hits(scores, regions, classes, non_food),
    }


def summarise(images: Sequence[dict]) -> dict:
    """The means over a set, each with the number of images and, for a mean over regions, of regions."""
    count = len(images)
    regions = [value for image in images for value in image["region_ious"]]
    hits = [value for image in images for value in image["shortlist_hits"]]
    return {
        "food_iou": {"value": _mean([image["food_iou"] for image in images]), "images": count},
        "region_iou": {"value": _mean(regions), "images": count, "regions": len(regions)},
        "boundary_f2": {"value": _mean([image["boundary_f"] for image in images]), "images": count},
        "shortlist_top3_hit": {"value": _mean(hits), "images": count, "regions": len(hits)},
    }


def _mean(values: Sequence[float]) -> float | None:
    return float(np.mean(values)) if values else None


def iou(one: np.ndarray, other: np.ndarray) -> float:
    """1 where both are empty."""
    union = (one | other).sum()
    return float((one & other).sum() / union) if union else 1.0


def boundary_f(predicted: np.ndarray, labelled: np.ndarray, tolerance: int = BOUNDARY_TOLERANCE) -> float:
    one, other = boundary(predicted), boundary(labelled)
    if not one.any() and not other.any():
        return 1.0
    if not one.any() or not other.any():
        return 0.0
    precision = (one & dilate(other, tolerance)).sum() / one.sum()
    recall = (other & dilate(one, tolerance)).sum() / other.sum()
    return float(2 * precision * recall / (precision + recall)) if precision + recall else 0.0


def boundary(mask: np.ndarray) -> np.ndarray:
    """The pixels of a mask that touch one outside it; past the image's edge is outside."""
    return mask & dilate(~mask, 1, beyond=True)


def dilate(mask: np.ndarray, steps: int, beyond: bool = False) -> np.ndarray:
    """A mask grown by `steps` pixels, diagonals included. `beyond` is what lies past the image's edge."""
    for _ in range(steps):
        padded = np.pad(mask, 1, constant_values=beyond)
        rows = padded[:-2] | padded[1:-1] | padded[2:]
        mask = rows[:, :-2] | rows[:, 1:-1] | rows[:, 2:]
    return mask


def find_regions(
    labels: np.ndarray, non_food: Collection[int], minimum: int
) -> tuple[np.ndarray, np.ndarray]:
    """The regions of `minimum` pixels or more, numbered from 1 in class order, 0 elsewhere; and each one's
    class."""
    numbered = np.zeros(labels.shape, dtype=np.int64)
    classes: list[int] = []
    for number in np.unique(labels):
        if number in non_food:
            continue
        parts, count = connected(labels == number)
        kept = np.bincount(parts.ravel(), minlength=count + 1) >= minimum
        kept[0] = False
        names = np.where(kept, np.cumsum(kept) + len(classes), 0)
        numbered += names[parts]
        classes += [int(number)] * int(kept.sum())
    return numbered, np.asarray(classes, dtype=np.int64)


def connected(mask: np.ndarray) -> tuple[np.ndarray, int]:
    """The connected parts of a mask, diagonals included, numbered from 1 in the order of their first pixel;
    and how many there are."""
    numbered = np.zeros(mask.shape, dtype=np.int64)
    count = int(mask.sum())
    index = np.full(mask.shape, -1, dtype=np.int64)
    index[mask] = np.arange(count)
    # Every pair of neighbours once: to the right, and below to the left, straight and to the right.
    pairs = [
        (index[:, :-1], index[:, 1:]),
        (index[:-1, 1:], index[1:, :-1]),
        (index[:-1], index[1:]),
        (index[:-1, :-1], index[1:, 1:]),
    ]
    joined = [(one >= 0) & (other >= 0) for one, other in pairs]
    one = np.concatenate([pair[0][both] for pair, both in zip(pairs, joined, strict=True)])
    other = np.concatenate([pair[1][both] for pair, both in zip(pairs, joined, strict=True)])

    parent = np.arange(count)
    while True:
        while not np.array_equal(higher := parent[parent], parent):
            parent = higher
        differ = parent[one] != parent[other]
        if not differ.any():
            break
        low = np.minimum(parent[one], parent[other])[differ]
        high = np.maximum(parent[one], parent[other])[differ]
        np.minimum.at(parent, high, low)
    roots, numbers = np.unique(parent, return_inverse=True)
    numbered[mask] = numbers + 1
    return numbered, len(roots)


def best_overlaps(regions: np.ndarray, predicted: np.ndarray) -> list[float]:
    """For each region, in order, its overlap with the predicted one that shares most pixels with it; 0 where
    none does."""
    rows, columns = int(regions.max()) + 1, int(predicted.max()) + 1
    shared = np.bincount((regions * columns + predicted).ravel(), minlength=rows * columns)
    shared = shared.reshape(rows, columns)
    sizes, predicted_sizes = shared.sum(axis=1), shared.sum(axis=0)
    overlaps = []
    for region in range(1, rows):
        best = int(shared[region, 1:].argmax()) + 1 if columns > 1 else 0
        common = int(shared[region, best]) if best else 0
        overlaps.append(common / int(sizes[region] + predicted_sizes[best] - common) if common else 0.0)
    return overlaps


def shortlist_hits(
    scores: np.ndarray, regions: np.ndarray, classes: np.ndarray, non_food: Collection[int]
) -> list[bool]:
    if not len(classes):
        return []
    where = regions.ravel()
    totals = [np.bincount(where, weights=plane.ravel(), minlength=len(classes) + 1)[1:] for plane in scores]
    ranked = np.stack(totals, axis=1)
    ranked[:, list(non_food)] = -np.inf
    top = np.argsort(-ranked, axis=1, kind="stable")[:, :SHORTLIST]
    return (top == classes[:, None]).any(axis=1).tolist()

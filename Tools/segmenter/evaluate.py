"""Scores a trained segmenter on held-out images, beside the incumbent where one is given (requirements,
section 5).

    uv run --project Tools Tools/segmenter/evaluate.py --candidate <run dir> [--incumbent <run dir>] \\
        --set <id> [--out <file>]

`train.py` runs `evaluate` at the end of a run. Nothing is gated on a figure (decision Q10).
"""

import argparse
import json
import sys
from collections.abc import Callable, Sequence
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

from datasets.datasets import Refused
from segmenter import archs, mask_quality
from segmenter.lineage import read_lineage
from segmenter.loading import Pace, loader, pick_device
from segmenter.prepared import (
    BACKGROUND,
    IGNORED,
    UNKNOWN_FOOD,
    UNSUPPORTED_LIQUID,
    EvaluationSet,
    LabelledImages,
    folder_of,
    read_evaluation_set,
    read_prepared,
)

NEAR = 5
"""The most bits in which the difference hashes of two copies of one picture differ (5.2)."""

ENOUGH_IMAGES = 20
"""A class with fewer held-out images has no row of its own (5.1)."""


FIGURES = ("food_iou", "mean_iou", "region_iou", "boundary_f2", "shortlist_top3_hit")
"""The figures over the whole set, before those of each class."""


class Leak(SystemExit):
    """Held-out images the model was trained on. Uncaught, it ends the tool with their names and status 1."""

    def __init__(self, leaks: list[dict]):
        self.leaks = leaks
        pairs = [f"{leak['heldout']} is {leak['training']} ({leak['distance']} bits apart)" for leak in leaks]
        super().__init__("\n".join([f"{len(leaks)} held-out images were used in training:", *pairs]))


def find_leaks(heldout: Sequence[dict], training: Sequence[dict]) -> list[dict]:
    """Each held-out image that is, or nearly is, a training image, with the nearest one."""
    if not training:
        return []
    hashes = np.array([int(image["difference_hash"], 16) for image in training], dtype=np.uint64)
    same = {image["sha256"]: number for number, image in enumerate(training)}
    leaks = []
    for image in heldout:
        distances = np.bitwise_count(hashes ^ np.uint64(int(image["difference_hash"], 16)))
        nearest = same.get(image["sha256"], int(distances.argmin()))
        if image["sha256"] in same or distances[nearest] <= NEAR:
            found = {"training": training[nearest]["file"], "distance": int(distances[nearest])}
            leaks.append({"heldout": image["file"]} | found)
    return leaks


def evaluate(run: Path, set_id: str, *, device: str, workers: int, log: Callable[[str], None]) -> dict:
    """The figures of 5.1 for the model in a run directory. Raises `Leak` before scoring anything."""
    lineage = read_lineage(run)
    chosen = read_evaluation_set(set_id, "heldout")
    trained_on = read_prepared(folder_of(lineage["prepared"]["id"]))
    if trained_on.description["images_sha256"] != lineage["prepared"]["images_sha256"]:
        raise Refused(f"{run}: {trained_on.folder} is no longer the set this model was trained on")
    if leaks := find_leaks(chosen.images, trained_on.split("train")):
        raise Leak(leaks)
    return {"set": set_id} | score(run, lineage["settings"], chosen, device=device, workers=workers, log=log)


def score(
    run: Path, settings: dict, chosen: EvaluationSet, *, device: str, workers: int, log: Callable[[str], None]
) -> dict:
    import torch

    channels = chosen.prepared.description["channels"]
    background = channels.index(BACKGROUND)
    not_foods = (background, channels.index(UNSUPPORTED_LIQUID))
    side = settings["target_size"]
    images = LabelledImages(chosen.prepared, chosen.images, side)
    arch, target = archs.get(settings["arch"]), pick_device(device)
    model = arch.load_checkpoint(len(channels), run / "checkpoint.pt").to(target)

    confusion = np.zeros((len(channels), len(channels)), dtype=np.int64)
    quality: list[dict] = []
    pace = Pace(len(images))
    with torch.no_grad():
        for batch, labels in loader(images, settings["batch_size"], workers):
            scores = torch.softmax(arch.forward_logits(model, batch.to(target)), dim=1).cpu().numpy()
            count_pixels(confusion, labels.numpy(), scores.argmax(axis=1))
            for plane, mask in zip(scores, labels.numpy(), strict=True):
                index = len(quality)
                width, height = images.content_size(index, side)
                scored = images.content_size(index, mask_quality.SCORE_SIZE)
                quality.append(
                    mask_quality.score_image(
                        mask_quality.resample(mask[:height, :width], *scored),
                        mask_quality.resample(plane[:, :height, :width], *scored),
                        not_foods,
                        IGNORED,
                    )
                )
            if pace.due():
                log(f"evaluating {len(quality)}/{len(images)}, {pace.report(len(quality))}")

    held = images_by_class(images, len(channels))
    overlaps = class_overlaps(confusion)
    named = {name: (overlaps[number], int(held[number])) for number, name in enumerate(channels)}
    del named[BACKGROUND]
    foods = food_classes(channels)
    summary = mask_quality.summarise(quality)
    present = [named[name][0] for name in foods if named[name][1] and not np.isnan(named[name][0])]
    return {
        "food_iou": summary.pop("food_iou"),
        "mean_iou": {"value": float(np.mean(present)) if present else None, "images": len(images)},
        **summary,
        "class_iou": {
            name: {"value": float(overlap), "images": count}
            for name, (overlap, count) in named.items()
            if count >= ENOUGH_IMAGES
        },
        "absent": [name for name, (_, count) in named.items() if count == 0],
    }


def food_classes(channels: Sequence[str]) -> list[str]:
    """The foods the food list names, which leaves out its last three channels."""
    return [name for name in channels if name not in (BACKGROUND, UNKNOWN_FOOD, UNSUPPORTED_LIQUID)]


def count_pixels(confusion: np.ndarray, labels: np.ndarray, predicted: np.ndarray) -> None:
    """Adds the pixels of some images to `confusion`, by label and prediction."""
    counted = labels != IGNORED
    pairs = labels[counted].astype(np.int64) * len(confusion) + predicted[counted]
    confusion += np.bincount(pairs, minlength=confusion.size).reshape(confusion.shape)


def class_overlaps(confusion: np.ndarray) -> np.ndarray:
    """Intersection over union of each class; not a number where a class is neither labelled nor predicted."""
    common = np.diag(confusion)
    union = confusion.sum(axis=0) + confusion.sum(axis=1) - common
    return np.divide(common, union, out=np.full(len(confusion), np.nan), where=union > 0)


def images_by_class(images: LabelledImages, classes: int) -> np.ndarray:
    """How many images hold each class, by their masks at full size, so the same for every model."""

    def present(index: int) -> np.ndarray:
        return np.bincount(images.mask(index).ravel(), minlength=256)[:classes] > 0

    with ThreadPoolExecutor() as pool:
        return np.sum(list(pool.map(present, range(len(images)))), axis=0)


# The report


def rows(candidate: dict, incumbent: dict | None, tolerance: dict) -> list[dict]:
    """A row for each figure, with both models' where there are two."""

    def figures(model: dict) -> dict[str, tuple[str, dict]]:
        """Each figure by its label in the report, with the member of `tolerance` that applies to it."""
        return {name: (name, model[name]) for name in FIGURES} | {
            name: ("class_iou", figure) for name, figure in model["class_iou"].items()
        }

    others = figures(incumbent) if incumbent else {}
    table = []
    for label, (kind, figure) in figures(candidate).items():
        row = {"figure": label, "images": figure["images"], "candidate": figure["value"]}
        if incumbent:
            row["incumbent"] = other = others[label][1]["value"]
            row["difference"] = None if None in (figure["value"], other) else figure["value"] - other
            row["mark"] = mark(row["difference"], tolerance.get(kind))
        table.append(row)
    return table


def mark(difference: float | None, tolerance: float | None) -> str:
    if tolerance is None:
        return "tolerance not stated"
    return "within tolerance" if difference is not None and abs(difference) < tolerance else ""


def table_text(table: list[dict]) -> str:
    columns = list(table[0])
    signed = {"difference": "+.4f"}

    def text(column: str, value) -> str:
        if value is None:
            return "-"
        return format(value, signed.get(column, ".4f")) if isinstance(value, float) else str(value)

    lines = [columns] + [[text(column, row[column]) for column in columns] for row in table]
    widths = [max(len(line[number]) for line in lines) for number in range(len(columns))]
    return "\n".join(
        "  ".join(cell.ljust(width) for cell, width in zip(line, widths, strict=True)).rstrip()
        for line in lines
    )


def main(arguments: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="evaluate.py", description="Scores a segmenter on held-out images.")
    parser.add_argument("--candidate", type=Path, required=True, metavar="RUN")
    parser.add_argument("--incumbent", type=Path, metavar="RUN")
    parser.add_argument("--set", required=True, metavar="ID", help="an evaluation set")
    parser.add_argument("--out", type=Path, help="default: evaluation.json in the candidate's run")
    parser.add_argument("--device", default="auto", help="auto, mps or cpu")
    parser.add_argument("--workers", type=int, default=4, help="processes that read images")
    options = parser.parse_args(arguments)

    runs = {"candidate": options.candidate} | ({"incumbent": options.incumbent} if options.incumbent else {})
    versions = {role: read_lineage(run)["model_version"] for role, run in runs.items()}
    found = {
        role: evaluate(run, options.set, device=options.device, workers=options.workers, log=print)
        for role, run in runs.items()
    }
    tolerance = read_evaluation_set(options.set, "heldout").description.get("tolerance", {})
    table = rows(found["candidate"], found.get("incumbent"), tolerance)
    absent = found["candidate"]["absent"]
    print(f"{options.set}: " + ", ".join(f"{role} {version}" for role, version in versions.items()))
    print(table_text(table))
    print(f"absent: {', '.join(absent) or 'none'}")
    report = {"set": options.set, **versions, "figures": table, "absent": absent}
    out = options.out or options.candidate / "evaluation.json"
    out.write_text(json.dumps(report, indent=2) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())

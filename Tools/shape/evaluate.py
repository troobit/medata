"""Scores a trained shape model on held-out pairs, beside the incumbent where one is given (requirements
16.4, 16.5 and 16.13).

    uv run --project Tools Tools/shape/evaluate.py --candidate <run dir> [--incumbent <run dir>] \\
        --set <id> [--out <file>]

Each model's depth image of every held-out photo is measured by `medata shape-volumes`, the estimator's own
code. The figures are percentages: the mean absolute and the mean signed error of an image's food volume
against the measured one, at the model's own scale and at the true scale, over the whole set, for each source
and for each class with 20 or more samples. A completion model has no scale of its own, so only the second.
`train.py` runs `evaluate` at the end of a run. Nothing is gated on a figure (decision Q10).
"""

import argparse
import json
import sys
from collections import defaultdict
from collections.abc import Callable, Iterable, Sequence
from functools import partial
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np

from segmenter.evaluate import ENOUGH_IMAGES, rows, table_text, unseen
from segmenter.lineage import read_lineage
from segmenter.loading import Pace, pick_device
from segmenter.prepared import EvaluationSet, read_evaluation_set
from shape import export, networks

SCALES = {"own_scale": "volume_cm3", "true_scale": "true_scale_volume_cm3"}
"""Each scale a volume is reported at, with its column in `medata shape-volumes`."""


def evaluate(run: Path, set_id: str, *, device: str, workers: int, log: Callable[[str], None]) -> dict:
    """The figures of 16.4 for the model in a run directory. Raises `Leak` before measuring anything. The
    photos are read one by one, so `workers` is not used."""
    lineage, chosen = unseen(run, set_id)
    return {"set": set_id} | score(run, lineage, chosen, device=device, log=log)


def score(
    run: Path, lineage: dict, chosen: EvaluationSet, *, device: str, log: Callable[[str], None]
) -> dict:
    settings = lineage["settings"]
    kind, size = settings["kind"], tuple(settings["input_size"])
    network = networks.load(kind, lineage["starting_weights"]["id"], size, run / "checkpoint.pt")
    network.to(pick_device(device))
    folder = chosen.prepared.folder
    targets = folder / chosen.description["split"] / "targets"
    pace = Pace(len(chosen.images))

    def progress(done: int) -> None:
        if pace.due():
            log(f"evaluating {done}/{len(chosen.images)}, {pace.report(done)}")

    with TemporaryDirectory() as temporary:
        depths = Path(temporary) / "depths"
        photos = [folder / image["file"] for image in chosen.images]
        depth_of = partial(export.network_depth, network)
        export.write_depths(depths, kind, photos, targets, size, depth_of, progress)
        del network
        tables = export.shape_volumes(depths, targets)

    sources = {Path(image["file"]).stem: image["source"] for image in chosen.images}
    scales = [scale for scale in SCALES if kind == "reconstruction" or scale == "true_scale"]
    return {"figures": figures_of(tables["volumes"], sources, scales), "skipped": tables.get("skipped", {})}


def figures_of(volumes: list[dict], sources: dict[str, str], scales: Iterable[str]) -> dict[str, dict]:
    """Each figure by its name, as `{"value", "images"}`: over every image, then `<source>: ` for each source
    and `<class>: ` for each class with enough samples. A sample is the food of one image, all of it or of one
    class, with a measured volume above 0."""
    images: dict[str, list[dict]] = defaultdict(list)
    classes: dict[str, list[dict]] = defaultdict(list)
    for row in volumes:
        if row["target_volume_cm3"] > 0:
            images[row["image"]].append(row)
            classes[row["food"]].append(row)
    whole = {image: summed(foods) for image, foods in images.items()}
    groups = {"": list(whole.values())}
    for source in sorted(set(sources.values())):
        groups[f"{source}: "] = [sample for image, sample in whole.items() if sources[image] == source]
    for name, samples in sorted(classes.items()):
        if len(samples) >= ENOUGH_IMAGES:
            groups[f"{name}: "] = samples

    figures = {}
    for group, samples in groups.items():
        for scale in scales:
            errors = [100 * (sample[SCALES[scale]] / sample["target_volume_cm3"] - 1) for sample in samples]
            for sign, values in (("absolute", np.abs(errors)), ("signed", errors)):
                value = float(np.mean(values)) if samples else None
                figures[f"{group}{scale}_mean_{sign}_error"] = {"value": value, "images": len(samples)}
    return figures


def summed(foods: list[dict]) -> dict:
    return {column: sum(food[column] for food in foods) for column in (*SCALES.values(), "target_volume_cm3")}


def labelled(model: dict) -> dict[str, tuple[str, dict]]:
    """Each figure by its label in the report, with the member of `tolerance` that applies to it: its name
    without the source or the class."""
    return {label: (label.rsplit(": ", 1)[-1], figure) for label, figure in model["figures"].items()}


def summary(figures: dict) -> str:
    """The log's line at the end of a run."""
    absolute, signed = (
        figures["figures"][f"true_scale_mean_{sign}_error"] for sign in ("absolute", "signed")
    )
    if absolute["value"] is None:
        return "no image could be measured"
    return (
        f"volume at the true scale {absolute['value']:.1f} % off, {signed['value']:+.1f} % in the mean, "
        f"{absolute['images']} images"
    )


def main(arguments: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="evaluate.py", description="Scores a shape model on held-out pairs."
    )
    parser.add_argument("--candidate", type=Path, required=True, metavar="RUN")
    parser.add_argument("--incumbent", type=Path, metavar="RUN")
    parser.add_argument("--set", required=True, metavar="ID", help="an evaluation set")
    parser.add_argument("--out", type=Path, help="default: evaluation.json in the candidate's run")
    parser.add_argument("--device", default="auto", help="auto, mps or cpu")
    options = parser.parse_args(arguments)

    runs = {"candidate": options.candidate} | ({"incumbent": options.incumbent} if options.incumbent else {})
    versions = {role: read_lineage(run)["model_version"] for role, run in runs.items()}
    found = {
        role: evaluate(run, options.set, device=options.device, workers=0, log=print)
        for role, run in runs.items()
    }
    tolerance = read_evaluation_set(options.set, "heldout").description.get("tolerance", {})
    table = rows(found["candidate"], found.get("incumbent"), tolerance, labelled)
    print(f"{options.set}: " + ", ".join(f"{role} {version}" for role, version in versions.items()))
    print(table_text(table))
    for role, figures in found.items():
        for reason, count in figures["skipped"].items():
            if count:
                print(f"{role} skipped, {reason}: {count}")
    report = {"set": options.set, **versions, "figures": table}
    report |= {"skipped": {role: figures["skipped"] for role, figures in found.items()}}
    out = options.out or options.candidate / "evaluation.json"
    out.write_text(json.dumps(report, indent=2) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())

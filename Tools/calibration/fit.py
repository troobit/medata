"""Fits a calibration factor for each food and method to weighed food (specs/training/design.md, Calibration).

    uv run --project Tools Tools/calibration/fit.py --samples <calibration-samples.jsonl>… \\
        --densities Tools/food_db/sources/densities.csv --out <calibration.json>

The logarithm of a food's mass is that of its volume × density with an effect of the method, one of the food
and one of the two together added, each drawn toward zero. A dataset's line has an effect of its dataset and
method in place of the first and the last, so it says something of the food alone. `medata food-db build` and
`medata replay` read the file.
"""

import argparse
import csv
import json
import math
import os
import subprocess
import sys
from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from enum import StrEnum
from hashlib import sha256
from pathlib import Path

import numpy as np

from datasets.licence import record
from datasets.mapping import food_list
from datasets.samples import READ_WITH
from datasets.skips import SkipTally
from segmenter.lineage import code_commit

CORPUS = "weighed"
"""The source of a line from the corpus; any other is a dataset's identifier."""
VARIANCE = 0.09
"""Of the logarithm of one sample's mass about the model."""
WIDTHS = {"method": 0.5, "food": 0.5, "food and method": 0.25, "dataset and method": 1.0, "offset": 20.0}
"""How far from zero each kind of effect is expected to lie: starting values (Q43). The offset's is in cm³."""
STEPS = 20
CALIBRATED = 0.15
"""The greatest standard error of a calibrated factor's logarithm."""
VERIFIED_CAPTURES, VERIFIED_RATIO = 5, (0.90, 1.10)
LEAST_VOLUME = 1.0
"""In cm³, of a volume with its offset, which has to have a logarithm."""
SPLIT_SEED = 1
"""The one in `calibration-split-1`, by which `CalibrationSplit` gives a capture its side."""
ESTIMATOR = "Packages/MedataKit/Sources/Estimation"


class Skip(StrEnum):
    NO_VOLUME = "no volume"


@dataclass(frozen=True, order=True)
class Part:
    food: str
    volumes: tuple[tuple[str, float], ...]
    """In cm³ by method, before any factor."""


@dataclass(frozen=True, order=True)
class Sample:
    source: str
    capture: str
    grams: float
    parts: tuple[Part, ...]
    """One food, or several of which only the mass together is known (7.4)."""
    side: str
    """`fit` or `score`."""

    @property
    def methods(self) -> list[str]:
        """Those that gave every food of it a volume."""
        return sorted(set.intersection(*({method for method, _ in part.volumes} for part in self.parts)))


def read_samples(files: Iterable[Path]) -> list[Sample]:
    """Every line, sorted, so that nothing worked out from them depends on the order they came in. Only the
    members named here are read: nothing of carbohydrate or energy can enter a fit (7.3)."""
    samples = []
    for file in files:
        for text in file.read_text().splitlines():
            line = json.loads(text)
            parts = sorted(
                Part(part["food"], tuple(sorted((m, float(v)) for m, v in part["volumes"].items() if v > 0)))
                for part in line.get("foods", [line])
            )
            samples.append(
                Sample(line["source"], line["capture"], float(line["grams"]), tuple(parts), line["split"])
            )
    return sorted(samples)


def read_densities(file: Path) -> dict[str, float]:
    """In g/cm³ by food: stated, or a measure's grams ÷ its millilitres, as `medata food-db build` has it."""
    with file.open(newline="") as rows:
        return {
            row["food"]: float(row["density"] or 0) or float(row["grams"]) / float(row["millilitres"])
            for row in csv.DictReader(rows)
        }


class Model:
    """The effects, as places in one list of unknowns, and the samples as sums over them."""

    def __init__(self, samples: Sequence[Sample], densities: dict[str, float], methods: Sequence[str]):
        datasets = sorted({sample.source for sample in samples} - {CORPUS})
        names = [("method", method) for method in methods]
        names += [("food", food) for food in densities]
        names += [("food and method", food, method) for food in densities for method in methods]
        names += [("dataset and method", dataset, method) for dataset in datasets for method in methods]
        names += [("offset", food, method) for food in densities for method in methods]
        self.kinds = [name[0] for name in names]
        self.place = {name: number for number, name in enumerate(names)}

        # A row for each food of each sample by each method. A place of `none` is no effect.
        none = len(names)
        rows, masses, whose, volumes, weights = [], [], [], [], []
        for sample in samples:
            for method in sample.methods:
                for part in sample.parts:
                    if sample.source == CORPUS:
                        effects = [("method", method), ("food and method", part.food, method)]
                        offset = self.place["offset", part.food, method]
                    else:
                        effects = [("dataset and method", sample.source, method)]
                        offset = none
                    places = [self.place["food", part.food], *(self.place[effect] for effect in effects)]
                    rows.append(places + [none] * (3 - len(places)) + [offset])
                    whose.append(len(masses))
                    volumes.append(dict(part.volumes)[method])
                    weights.append(densities[part.food])
                masses.append(math.log(sample.grams))
        self.places = np.array(rows, dtype=np.int64).reshape(-1, 4)
        self.masses = np.array(masses, dtype=np.float64)
        self.whose = np.array(whose, dtype=np.int64)
        self.volumes = np.array(volumes, dtype=np.float64)
        self.densities = np.array(weights, dtype=np.float64)
        # Every two rows of one sample, a row with itself included.
        sizes = np.bincount(self.whose, minlength=len(masses))
        starts = np.cumsum(sizes) - sizes
        pairs = [
            (start + a, start + b)
            for start, size in zip(starts, sizes, strict=True)
            for a in range(size)
            for b in range(size)
        ]
        self.pairs = np.array(pairs, dtype=np.int64).reshape(-1, 2)

    def solve(self, widths: dict[str, float], start: np.ndarray | None = None) -> np.ndarray:
        """The effects that minimise Σ residual² ÷ σ² + Σ effect² ÷ width². A sum of several foods is
        linearised about the effects before it, 20 times from zero. With a `start`, offsets are fitted too."""
        effects = np.zeros(len(self.kinds)) if start is None else start
        for _ in range(STEPS):
            normal, right = self.system(widths, effects, with_offsets=start is not None)
            effects = np.linalg.solve(normal, right)
        return effects

    def system(self, widths, effects, with_offsets=False) -> tuple[np.ndarray, np.ndarray]:
        """The penalised normal matrix and the right-hand side, linearised about `effects`."""
        size = len(effects)
        known = np.append(effects, 0.0)[self.places]
        with_offset = self.volumes + known[:, 3]
        volumes = np.maximum(with_offset, LEAST_VOLUME)
        masses = volumes * self.densities * np.exp(known[:, :3].sum(axis=1))
        totals = np.bincount(self.whose, masses, minlength=len(self.masses))
        shares = masses / totals[self.whose]

        # How the logarithm of a sample's mass moves with each unknown of each of its rows.
        slopes = np.repeat(shares[:, None], 4, axis=1)
        slopes[:, 3] = np.where(with_offset > LEAST_VOLUME, shares / volumes, 0) if with_offsets else 0
        moved = np.bincount(self.whose, (slopes * known).sum(axis=1), minlength=len(self.masses))
        target = self.masses - np.log(totals) + moved

        # Added up in the samples' order, which is why they are sorted.
        right = np.bincount(
            self.places.ravel(), (slopes * target[self.whose, None]).ravel(), minlength=size + 1
        )
        first, second = self.pairs.T
        places = self.places[first][:, :, None] * (size + 1) + self.places[second][:, None, :]
        products = slopes[first][:, :, None] * slopes[second][:, None, :]
        normal = np.bincount(places.ravel(), products.ravel(), minlength=(size + 1) ** 2)
        normal = normal.reshape(size + 1, size + 1)[:size, :size] / VARIANCE
        normal[np.diag_indices(size)] += [1 / widths[kind] ** 2 for kind in self.kinds]
        return normal, right[:size] / VARIANCE

    def of(self, food: str, method: str) -> list[int]:
        """The places of the three effects of a factor."""
        return [
            self.place[name]
            for name in (("method", method), ("food", food), ("food and method", food, method))
        ]


@dataclass
class Fit:
    model: Model
    effects: np.ndarray
    covariance: np.ndarray

    @classmethod
    def to(cls, samples: Sequence[Sample], densities: dict[str, float], methods: Sequence[str]) -> "Fit":
        model = Model(samples, densities, methods)
        effects = model.solve(WIDTHS)
        return cls(model, effects, np.linalg.inv(model.system(WIDTHS, effects)[0]))

    def logarithm(self, food: str, method: str) -> float:
        return float(self.effects[self.model.of(food, method)].sum())

    def standard_error(self, food: str, method: str) -> float:
        """Of the factor's logarithm: √(lᵀ H⁻¹ l), where l picks out its three effects."""
        places = self.model.of(food, method)
        return math.sqrt(float(self.covariance[np.ix_(places, places)].sum()))


def status(standard_error: float) -> str:
    return "calibrated" if standard_error <= CALIBRATED else "uncalibrated"


def is_device_verified(status: str, captures: int, difference: float, standard_error: float) -> bool:
    """`difference` is the logarithm of the factor from the corpus alone less that of the full fit, and
    `standard_error` that of the first (7.7)."""
    low, high = (math.exp(difference + side * 1.645 * standard_error) for side in (-1, 1))
    within = VERIFIED_RATIO[0] <= low and high <= VERIFIED_RATIO[1]
    return status == "calibrated" and captures >= VERIFIED_CAPTURES and within


def factors(samples: Sequence[Sample], densities: dict[str, float]) -> list[dict]:
    """A row for every food and every method that a sample has a volume by."""
    methods = sorted({method for sample in samples for method in sample.methods})
    if not methods:
        return []
    corpus = [sample for sample in samples if sample.source == CORPUS]
    whole, alone = (Fit.to(part, densities, methods) for part in (samples, corpus))
    rows = []
    for food in densities:
        holding = [sample for sample in samples if any(part.food == food for part in sample.parts)]
        for method in methods:
            measured = [sample for sample in holding if method in sample.methods]
            captures = {sample.capture for sample in measured if sample.source == CORPUS}
            logarithm, error = whole.logarithm(food, method), whole.standard_error(food, method)
            verified = is_device_verified(
                status(error),
                len(captures),
                alone.logarithm(food, method) - logarithm,
                alone.standard_error(food, method),
            )
            rows.append(
                {
                    "food": food,
                    "key": method,
                    "factor": math.exp(logarithm),
                    "status": status(error),
                    "samples": len(measured),
                    "standard_error": error,
                    # A dataset's line says something of the food, whichever method it is by.
                    "datasets": sorted({sample.source for sample in holding} - {CORPUS}),
                    "device_verified": verified,
                    "density": densities[food],
                }
            )
    return rows


# What is only reported


def mass_errors(samples: Sequence[Sample], densities: dict[str, float]) -> list[str]:
    """The mean absolute error in grams of each food weighed on the scoring side, by method: with the factors,
    with a volume offset fitted beside them (7.13), and with each width halved and doubled."""
    fitted = [sample for sample in samples if sample.side == "fit"]
    methods = sorted({method for sample in fitted for method in sample.methods})
    scored = [sample for sample in samples if sample.side == "score" and len(sample.parts) == 1]
    counts = [sum(method in sample.methods for sample in scored) for method in methods]
    if not any(counts):
        return ["no weighed food on the scoring side to report an error on"]
    model = Model(fitted, densities, methods)

    def errors(effects: np.ndarray) -> list[str]:
        cells = []
        for method in methods:
            found = []
            for sample in scored:
                if method not in sample.methods:
                    continue
                [part] = sample.parts
                volume = dict(part.volumes)[method] + effects[model.place["offset", part.food, method]]
                factor = math.exp(effects[model.of(part.food, method)].sum())
                mass = max(volume, LEAST_VOLUME) * densities[part.food] * factor
                found.append(abs(mass - sample.grams))
            cells.append(f"{sum(found) / len(found):.1f}" if found else "-")
        return cells

    own = model.solve(WIDTHS)
    lines = [
        ["mean absolute mass error in g on the scoring side", *methods],
        ["weighed foods", *map(str, counts)],
        ["factor", *errors(own)],
        ["factor and offset", *errors(model.solve(WIDTHS, start=own))],
    ]
    for kind, width in WIDTHS.items():
        for changed in (width / 2, width * 2):
            widths = WIDTHS | {kind: changed}
            effects = model.solve(widths)
            if kind == "offset":
                effects = model.solve(widths, start=effects)
            lines.append([f"  width of {kind} {changed:g}", *errors(effects)])
    columns = [max(map(len, column)) for column in zip(*lines, strict=True)]
    return [
        "  ".join(
            [
                line[0].ljust(columns[0]),
                *(cell.rjust(w) for cell, w in zip(line[1:], columns[1:], strict=True)),
            ]
        )
        for line in lines
    ]


# The file


def estimator_commit() -> str:
    """The last commit that changed the estimator."""
    command = ["git", "log", "-1", "--format=%H", "--", f":/{ESTIMATOR}"]
    try:
        found = subprocess.run(command, capture_output=True, text=True, cwd=Path(__file__).parent)
    except FileNotFoundError:
        return "unknown"
    return found.stdout.strip() or "unknown"


def checksum(samples: Iterable[Sample]) -> str:
    """Of the samples fitted, a line each, in their order."""
    lines = [
        json.dumps(
            [sample.source, sample.capture, sample.grams, [[p.food, dict(p.volumes)] for p in sample.parts]]
        )
        for sample in samples
    ]
    return sha256("".join(f"{line}\n" for line in lines).encode()).hexdigest()


def calibration(samples: Sequence[Sample], densities: dict[str, float]) -> dict:
    sources = sorted({sample.source for sample in samples} - {CORPUS})
    datasets = [id for source in sources for id in (source, *READ_WITH.get(source, []))]
    return {
        "format": 1,
        "food_list_version": food_list()["version"],
        "lineage": {
            "code_commit": code_commit(),
            "datasets": datasets,
            "samples_sha256": checksum(samples),
            "split_seed": SPLIT_SEED,
            "estimator_commit": estimator_commit(),
        },
        "licence": record(datasets),
        "factors": factors(samples, densities),
    }


def main(arguments: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="fit.py", description="Fits the calibration factors.")
    parser.add_argument("--samples", nargs="+", type=Path, required=True, metavar="FILE")
    parser.add_argument("--densities", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    options = parser.parse_args(arguments)

    densities, tally, samples = read_densities(options.densities), SkipTally(Skip), []
    for sample in read_samples(options.samples):
        if sample.methods:
            samples.append(sample)
        else:
            tally.skip(Skip.NO_VOLUME)
    made = calibration([sample for sample in samples if sample.side == "fit"], densities)
    partial = options.out.with_name(options.out.name + ".tmp")
    partial.write_text(json.dumps(made, indent=2) + "\n")
    os.replace(partial, options.out)

    for sources in sorted({(sample.source, sample.side) for sample in samples}):
        count = sum((sample.source, sample.side) == sources for sample in samples)
        print(f"{count} samples of {sources[0]} on the side `{sources[1]}`")
    print(tally)
    calibrated = [row for row in made["factors"] if row["status"] == "calibrated"]
    verified = sum(row["device_verified"] for row in calibrated)
    print(f"{len(made['factors'])} factors, {len(calibrated)} calibrated, {verified} device-verified")
    print("\n".join(mass_errors(samples, densities)))
    return 0


if __name__ == "__main__":
    sys.exit(main())

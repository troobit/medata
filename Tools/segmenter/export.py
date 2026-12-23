"""Turns a run's checkpoint into the model file the app bundles (specs/training/design.md, Segmenter tooling).

    uv run --project Tools Tools/segmenter/export.py --run <run dir> --reference-set <id>

Writes `<run>/export/Segmenter.mlpackage`, checks it against the checkpoint on the reference set, and
last writes `<run>/export/export.json`, pass or fail. What the app reads of the package is in
specs/estimation/design.md, Segmenter.
"""

import argparse
import json
import shutil
import sys
from collections.abc import Iterable, Sequence
from pathlib import Path

import numpy as np
from PIL import Image

from datasets import datasets
from datasets.datasets import Refused
from segmenter.lineage import file_sha256, read_lineage

MEAN = np.array([0.485, 0.456, 0.406], dtype=np.float32)
DEVIATION = np.array([0.229, 0.224, 0.225], dtype=np.float32)
LEAST_AGREEMENT = 0.99
SCORE_DIFFERENCE = 0.5


def export(run: Path, reference_set: str) -> dict:
    """Writes the package and its report, and gives the report."""
    lineage = read_lineage(run)
    photos = reference_photos(reference_set)
    food_list = json.loads((datasets.REPOSITORY / "Tools/food_list.json").read_text())
    side = lineage["settings"]["target_size"]

    folder = run / "export"
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir()
    file = folder / "Segmenter.mlpackage"
    network = load_network(run / "checkpoint.pt", lineage["settings"]["arch"])
    model = convert(network, side)
    model.user_defined_metadata["medata.modelVersion"] = lineage["model_version"]
    model.user_defined_metadata["medata.foodListVersion"] = lineage["food_list_version"]
    model.user_defined_metadata["medata.licenceRecord"] = json.dumps(lineage["licence"], ensure_ascii=False)
    model.save(str(file))

    package = open_package(file)
    prepared = (letterbox(Image.open(photo), side) for photo in photos)
    pixel_agreement, max_score_difference = agreement(
        (network_scores(network, photo), package_scores(package, photo)) for photo in prepared
    )
    weights = Path(package.weights_dir) / "weight.bin"
    report = {
        "model_version": lineage["model_version"],
        "food_list_version": lineage["food_list_version"],
        "weights_sha256": file_sha256(weights),
        "weights_bytes": weights.stat().st_size,
        "channels": package.get_spec().description.output[0].type.multiArrayType.shape[-3],
        "channels_expected": len(food_list["channels"]),
        "reference_set": reference_set,
        "pixel_agreement": pixel_agreement,
        "max_score_difference": max_score_difference,
    }
    failures = failures_of(report)
    report |= {"failures": failures, "passed": not failures}
    (folder / "export.json").write_text(json.dumps(report, indent=2) + "\n")
    return report


def failures_of(figures: dict) -> list[str]:
    failures = []
    if figures["channels"] != figures["channels_expected"]:
        failures.append(
            f"{figures['channels']} output channels, {figures['channels_expected']} in the food list"
        )
    if not figures["pixel_agreement"] > LEAST_AGREEMENT:
        failures.append(f"the same class on {figures['pixel_agreement']:.4%} of pixels, not more than 99 %")
    if not figures["max_score_difference"] < SCORE_DIFFERENCE:
        failures.append(f"a class score differs by {figures['max_score_difference']:.4f}, not less than 0.5")
    return failures


def reference_photos(id: str) -> list[Path]:
    """The images a reference set names, from the prepared set it is of."""
    reference = json.loads((datasets.DESCRIPTIONS / "evaluation" / f"{id}.json").read_text())
    folder = datasets.data_dir() / "prepared" / reference["prepared"]
    lines = map(json.loads, (folder / "images.jsonl").read_text().splitlines())
    files = {line["sha256"]: folder / line["file"] for line in lines}
    missing = [checksum for checksum in reference["image_checksums"] if checksum not in files]
    if missing:
        raise Refused(f"{id}: not in {folder}: {', '.join(missing)}")
    return [files[checksum] for checksum in reference["image_checksums"]]


def letterbox(photo: Image.Image, side: int) -> np.ndarray:
    """A photo as the app's `Letterbox` gives it to the model: scaled to fit the side, bilinear, at the
    top-left, normalised, black elsewhere; 1 × 3 × side × side."""
    rgb = np.asarray(photo.convert("RGB"), dtype=np.float32)
    # Halves are rounded up, where Python's `round` goes to the even number.
    height, width = (max(1, int(length * side / max(rgb.shape[:2]) + 0.5)) for length in rgb.shape[:2])
    left, right, across = _samples(width, rgb.shape[1])
    upper, lower, down = _samples(height, rgb.shape[0])
    across, down = across[None, :, None], down[:, None, None]
    rows = [rgb[row][:, left] * (1 - across) + rgb[row][:, right] * across for row in (upper, lower)]
    square = np.zeros((side, side, 3), dtype=np.float32)
    square[:height, :width] = (rows[0] * (1 - down) + rows[1] * down) / 255
    return ((square - MEAN) / DEVIATION).transpose(2, 0, 1)[None]


def _samples(count: int, length: int) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """For each of `count` outputs along an axis of `length`: its two neighbours and the second's weight."""
    position = np.clip((np.arange(count) + 0.5) * length / count - 0.5, 0, length - 1)
    low = position.astype(int)
    return low, np.minimum(low + 1, length - 1), (position - low).astype(np.float32)


def load_network(checkpoint: Path, arch: str):
    """The checkpoint's network as a module that gives one score per class per pixel at the input's size."""
    import torch

    from segmenter.archs import get

    architecture = get(arch)
    channels = torch.load(checkpoint, map_location="cpu")["channels"]

    class Scores(torch.nn.Module):
        def __init__(self):
            super().__init__()
            self.network = architecture.load_checkpoint(len(channels), checkpoint)

        def forward(self, image):
            return architecture.forward_logits(self.network, image.float())

    return Scores().eval()


def convert(network, side: int):
    """The network as a Core ML model with 16-bit weights, input and output. coremltools takes the input's
    form from the exported program, so the program is given a 16-bit one."""
    import coremltools as ct
    import torch

    with torch.no_grad():
        image = torch.zeros(1, 3, side, side, dtype=torch.float16)
        program = torch.export.export(network, (image,)).run_decompositions({})
    return ct.convert(
        program,
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.iOS26,
        compute_precision=ct.precision.FLOAT16,
        skip_model_load=True,
    )


def open_package(file: Path):
    """The package as written, run on all compute units, as the app runs it."""
    import coremltools as ct

    return ct.models.MLModel(str(file), compute_units=ct.ComputeUnit.ALL)


def network_scores(network, photo: np.ndarray) -> np.ndarray:
    import torch

    with torch.no_grad():
        return network(torch.from_numpy(photo)).numpy()


def package_scores(package, photo: np.ndarray) -> np.ndarray:
    (name,) = (given.name for given in package.get_spec().description.input)
    (scores,) = package.predict({name: photo.astype(np.float16)}).values()
    return scores.astype(np.float32)


def agreement(images: Iterable[tuple[np.ndarray, np.ndarray]]) -> tuple[float, float]:
    """Over every pixel of every image: the share both models give the same class, and the largest
    difference in a class's score."""
    same, differences = [], []
    for first, second in images:
        same.append(np.mean(first.argmax(axis=1) == second.argmax(axis=1)))
        differences.append(np.abs(first - second).max())
    # NumPy's maximum keeps a score that is not a number; Python's may not.
    return float(np.mean(same)), float(np.max(differences))


def main(arguments: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="export.py", description="Exports a run's segmenter to Core ML.")
    parser.add_argument("--run", type=Path, required=True, help="the run directory")
    parser.add_argument("--reference-set", required=True, help="an id under Tools/datasets/evaluation/")
    options = parser.parse_args(arguments)

    report = export(options.run, options.reference_set)
    for figure, value in report.items():
        if figure != "failures":
            print(f"{figure:<22}{value}")
    for failure in report["failures"]:
        print(f"failed: {failure}")
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())

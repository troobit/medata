"""Turns a run's checkpoint into the model file the app bundles (specs/training/design.md, Segmenter tooling).

    uv run --project Tools Tools/segmenter/export.py --run <run dir> --reference-set <id>

Writes `Segmenter.mlpackage`, checks it against the checkpoint on the reference set, and last writes
`export.json`, pass or fail. Both are in `<run>/export/` once they pass, and in `<run>/export-unpassed/`
until then. What the app reads of the package is in specs/estimation/design.md, Segmenter.
"""

import argparse
import json
import shutil
import sys
from collections.abc import Iterable, Sequence
from pathlib import Path

import numpy as np
from PIL import Image

from segmenter import archs
from segmenter.lineage import file_sha256, read_lineage
from segmenter.prepared import DEVIATION, FOOD_LIST, MEAN, read_evaluation_set

LEAST_AGREEMENT = 0.99
SCORE_DIFFERENCE = 0.5


def export(run: Path, reference_set: str) -> dict:
    """Writes the package and its report, and gives the report."""
    lineage = read_lineage(run)
    reference = read_evaluation_set(reference_set, "reference")
    side = lineage["settings"]["target_size"]

    folder = new_export(run)
    file = folder / "Segmenter.mlpackage"
    network = load_network(run / "checkpoint.pt", lineage["settings"]["arch"])
    model = convert(network, _example(side), in_16_bits=False)
    model.user_defined_metadata["medata.modelVersion"] = lineage["model_version"]
    model.user_defined_metadata["medata.foodListVersion"] = lineage["food_list_version"]
    model.user_defined_metadata["medata.licenceRecord"] = json.dumps(lineage["licence"], ensure_ascii=False)
    model.save(str(file))

    package = open_package(file)
    photos = (
        letterbox(Image.open(reference.prepared.folder / image["file"]), side) for image in reference.images
    )
    pixel_agreement, max_score_difference = agreement(
        (network_scores(network, photo), package_scores(package, photo)) for photo in photos
    )
    report = {
        "model_version": lineage["model_version"],
        "food_list_version": lineage["food_list_version"],
        **weights_of(package),
        "channels": package.get_spec().description.output[0].type.multiArrayType.shape[-3],
        "channels_expected": len(json.loads(FOOD_LIST.read_text())["channels"]),
        "reference_set": reference_set,
        "pixel_agreement": pixel_agreement,
        "max_score_difference": max_score_difference,
    }
    return write_report(folder, report, failures_of(report))


def weights_of(package) -> dict:
    """What a report says of a package's weights."""
    weights = Path(package.weights_dir) / "weight.bin"
    return {"weights_sha256": file_sha256(weights), "weights_bytes": weights.stat().st_size}


def new_export(run: Path) -> Path:
    """An empty folder to make an export in, beside the run's last one that passed, which a build may need."""
    folder = run / "export-unpassed"
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    return folder


def write_report(folder: Path, figures: dict, failures: list[str]) -> dict:
    """Writes `export.json`, pass or fail, and gives it. An export that passes becomes the run's `export/`."""
    report = figures | {"failures": failures, "passed": not failures}
    (folder / "export.json").write_text(json.dumps(report, indent=2) + "\n")
    if report["passed"]:
        shutil.rmtree(folder.with_name("export"), ignore_errors=True)
        folder.rename(folder.with_name("export"))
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


def letterbox(photo: Image.Image, side: int) -> np.ndarray:
    """A photo as the app's `Letterbox` gives it to the model: scaled to fit the side, bilinear, at the
    top-left, normalised, black elsewhere; 1 × 3 × side × side. The training loader's differs: it averages
    when it makes a photo smaller."""
    content = tuple(max(1, half_up(length * side / max(photo.size))) for length in photo.size)
    square = fitted(photo, content, (side, side)) / 255
    return ((square - MEAN) / DEVIATION).transpose(2, 0, 1)[None]


def half_up(value: float) -> int:
    """The nearest whole number as the app rounds: a half goes up, where Python's `round` goes to the even."""
    return int(value + 0.5)


def fitted(photo: Image.Image, content: tuple[int, int], size: tuple[int, int]) -> np.ndarray:
    """A photo scaled to `content`, bilinear, at the top-left of a black picture of `size`, both width first;
    height × width × 3, 0 to 255."""
    rgb = np.asarray(photo.convert("RGB"), dtype=np.float32)
    width, height = content
    left, right, across = _samples(width, rgb.shape[1])
    upper, lower, down = _samples(height, rgb.shape[0])
    across, down = across[None, :, None], down[:, None, None]
    rows = [rgb[row][:, left] * (1 - across) + rgb[row][:, right] * across for row in (upper, lower)]
    picture = np.zeros((size[1], size[0], 3), dtype=np.float32)
    picture[:height, :width] = rows[0] * (1 - down) + rows[1] * down
    return picture


def _samples(count: int, length: int) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """For each of `count` outputs along an axis of `length`: its two neighbours and the second's weight."""
    position = np.clip((np.arange(count) + 0.5) * length / count - 0.5, 0, length - 1)
    low = position.astype(int)
    return low, np.minimum(low + 1, length - 1), (position - low).astype(np.float32)


def load_network(checkpoint: Path, arch: str):
    """The checkpoint's network as a module that gives one score per class per pixel at the input's size."""
    import torch

    architecture = archs.get(arch)
    channels = torch.load(checkpoint, map_location="cpu")["channels"]

    class Scores(torch.nn.Module):
        def __init__(self):
            super().__init__()
            self.network = architecture.load_checkpoint(len(channels), checkpoint)

        def forward(self, image):
            return architecture.forward_logits(self.network, image.float())

    return Scores().eval()


def _example(side: int) -> tuple:
    """coremltools takes the input's form from the exported program, so the program is given a 16-bit one."""
    import torch

    return (torch.zeros(1, 3, side, side, dtype=torch.float16),)


IN_32_BITS = {"reduce_min", "reduce_max"}
"""What Core ML can get wrong in 16 bits on the CPU: the least and the greatest value of a map."""


def convert(
    network, example: tuple, inputs: list | None = None, outputs: list | None = None, in_16_bits: bool = True
):
    """The network as a Core ML model with a 16-bit output. `example` is what it is exported with; `inputs`
    and `outputs` give them other names or types. `in_16_bits` says whether the weights and the arithmetic
    are in 16 bits; the Neural Engine runs nothing in 32."""
    import coremltools as ct
    import torch

    with torch.no_grad():
        program = torch.export.export(network, example).run_decompositions({})
    return ct.convert(
        program,
        inputs=inputs,
        outputs=outputs,
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.iOS26,
        compute_precision=ct.transform.FP16ComputePrecision(
            lambda op: in_16_bits and op.op_type not in IN_32_BITS
        ),
        skip_model_load=True,
    )


def open_package(file: Path, units: str = "ALL"):
    """The package as written, on the compute units the app runs it on."""
    import coremltools as ct

    return ct.models.MLModel(str(file), compute_units=ct.ComputeUnit[units])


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

    return show(export(options.run, options.reference_set))


def show(report: dict) -> int:
    """Prints a report and gives the exit status."""
    for figure, value in report.items():
        if not isinstance(value, list):
            print(f"{figure:<22}{value}")
    for failure in report["failures"]:
        print(f"failed: {failure}")
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())

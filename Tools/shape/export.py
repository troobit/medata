"""Turns a run's checkpoint, or published weights as they are, into a shape model the app bundles
(specs/training/design.md, Shape models).

    uv run --project Tools Tools/shape/export.py --kind completion --published <id> --reference-set <id>
    uv run --project Tools Tools/shape/export.py --kind reconstruction --run <run dir> --reference-set <id>

Writes `DepthCompletion.mlpackage` or `Reconstruction.mlpackage`, has `medata shape-volumes` compare the
food volumes it gives with the checkpoint's on the reference set, and last writes `export.json`, pass or
fail. Both are in `<run>/export/` once they pass, and in `<run>/export-unpassed/` until then. Published
weights have `$MEDATA_DATA/<id>/` as their run directory.
What the app reads of the package is in specs/estimation/design.md, Shape models.
"""

import argparse
import json
import subprocess
import sys
from collections import Counter
from collections.abc import Iterable, Sequence
from functools import partial
from pathlib import Path
from tempfile import TemporaryDirectory

import coremltools as ct
import numpy as np
import torch
from PIL import Image

from bundle import MODELS
from datasets.datasets import REPOSITORY, data_dir, require
from datasets.licence import record
from segmenter.export import (
    convert,
    fitted,
    half_up,
    new_export,
    open_package,
    show,
    weights_of,
    write_report,
)
from segmenter.lineage import model_version, read_lineage
from segmenter.prepared import read_evaluation_set
from shape import networks
from shape.tensors import read_tensors, write_tensors

FILES = {"completion": MODELS["depth-completion"], "reconstruction": MODELS["reconstruction"]}
PROMPT = (1, 1, 192, 256)
"""The phone's depth map, as the package takes it."""
UNITS = {"completion": "CPU_ONLY", "reconstruction": "CPU_ONLY"}
"""The compute units the app runs each model on (`CoreMLShapeModels.swift`; training Q82, estimation Q71)."""
UNREACHED = 2
"""The scale threshold no capture reaches (16.6)."""


def export(
    kind: str,
    reference_set: str,
    *,
    run: Path | None = None,
    published: str | None = None,
    size: tuple[int, int] | None = None,
    scale_threshold: float = UNREACHED,
) -> dict:
    """Writes the package and its report, and gives the report."""
    if run:
        lineage = read_lineage(run)
        weights, checkpoint = lineage["starting_weights"]["id"], run / "checkpoint.pt"
        version, licence = lineage["model_version"], lineage["licence"]
        size = size or tuple(lineage["settings"].get("input_size") or networks.input_size(kind, weights))
    else:
        run, weights, checkpoint = data_dir() / published, published, None
        files = require(published)["files"]
        version = model_version(next(f["sha256"] for f in files if f["path"].endswith(".safetensors")))
        licence = record([published])
    reference = read_evaluation_set(reference_set, "reference")
    photos = [reference.prepared.folder / image["file"] for image in reference.images]
    targets = reference.prepared.folder / reference.description["split"] / "targets"
    size = size or networks.input_size(kind, weights)

    metadata = {
        "medata.modelVersion": version,
        "medata.licenceRecord": json.dumps(licence, ensure_ascii=False),
    }
    if kind == "reconstruction":
        metadata["medata.scaleThreshold"] = str(scale_threshold)

    folder = new_export(run)
    with TemporaryDirectory() as temporary:
        of_checkpoint, of_package = Path(temporary) / "checkpoint", Path(temporary) / "package"
        # One model is let go before the next is loaded: Depth Pro is 2 GB in 16 bits.
        network = networks.load(kind, weights, size, checkpoint)
        write_depths(of_checkpoint, kind, photos, targets, size, partial(network_depth, network))
        write_package(folder / FILES[kind], network, kind, size, metadata)
        del network
        package = open_package(folder / FILES[kind], UNITS[kind])
        write_depths(of_package, kind, photos, targets, size, partial(package_depth, package))
        volumes = measured(of_package, targets, of_checkpoint)

    report = {
        "model_version": version,
        **weights_of(package),
        "input_size": "{}x{}".format(*size),
        **({"scale_threshold": scale_threshold} if kind == "reconstruction" else {}),
        "reference_set": reference_set,
        "reference_images": len(photos),
        "images_that_agree": sum(row["agrees"] == "yes" for row in volumes),
        **errors_of(volumes),
        "volumes": volumes,
    }
    return write_report(folder, report, failures_of([photo.stem for photo in photos], volumes))


def failures_of(images: Iterable[str], volumes: list[dict]) -> list[str]:
    """What keeps a package from passing: a reference image whose food volume is more than 2 % from the
    checkpoint's, or that has none."""
    rows = {row["image"]: row for row in volumes}
    failures = []
    for image in images:
        if image not in rows:
            failures.append(f"{image}: no volume to compare")
        elif rows[image]["agrees"] != "yes":
            exported, original = rows[image]["volume_cm3"], rows[image]["checkpoint_volume_cm3"]
            failures.append(f"{image}: {exported:.1f} cm³, the checkpoint gives {original:.1f} cm³")
    return failures


def errors_of(volumes: list[dict]) -> dict[str, float]:
    """How far the package's food volumes are from the targets' own. Agreement does not show it: a checkpoint
    may be as wrong as its package."""
    errors = [100 * (row["volume_cm3"] / own - 1) for row in volumes if (own := row["target_volume_cm3"])]
    if not errors:
        return {}
    return {
        "mean_absolute_percentage_error": float(np.mean(np.abs(errors))),
        "mean_signed_percentage_error": float(np.mean(errors)),
    }


def write_package(
    file: Path, network: torch.nn.Module, kind: str, size: tuple[int, int], metadata: dict[str, str]
) -> None:
    """The network as a Core ML package with the inputs and outputs the app reads by name. Depth Pro as
    published is in 16 bits. The others are in 32 throughout, what they take and give too (Q82, Q91, Q93)."""
    shape = (1, 3, size[1], size[0])
    image = ct.ImageType("image", shape, color_layout=ct.colorlayout.RGB)
    if kind == "completion":
        example = (torch.zeros(shape), torch.linspace(0.3, 0.4, 192 * 256).reshape(PROMPT))
        inputs = [image, ct.TensorType("prompt", PROMPT, np.float32)]
        outputs = [ct.TensorType("depth", dtype=np.float32)]
    else:
        example = (torch.zeros(shape), torch.tensor([float(size[0])]))
        inputs = [image, ct.TensorType("focal", (1,), np.float32)]
        given = np.float16 if network.in_16_bits else np.float32
        outputs = [ct.TensorType(name, dtype=given) for name in ("depth", "reliability")]
    model = convert(network, example, inputs, outputs, in_16_bits=network.in_16_bits)
    model.user_defined_metadata.update(metadata)
    model.save(str(file))


def write_depths(
    folder: Path, kind: str, photos: list[Path], targets: Path, size: tuple[int, int], depth_of, progress=None
) -> None:
    """A model's depth image of each photo, as `medata shape-volumes` reads it. `depth_of` gives it from the
    model's inputs as the app makes them. `progress` is told how many are written."""
    folder.mkdir()
    for done, photo in enumerate(photos):
        if progress:
            progress(done)
        target = read_tensors(targets / f"{photo.stem}.tensors")
        with Image.open(photo) as image:
            given, content = inputs(kind, image, target, size)
        depth = covered(depth_of(given), content, size)
        write_tensors(folder / f"{photo.stem}.tensors", {"depth": depth})


def covered(depth: np.ndarray, content: tuple[int, int], size: tuple[int, int]) -> np.ndarray:
    """The part of a model's depth that the photo covers, at the output's own size, as the app keeps it."""
    width, height = (
        max(1, half_up(part * length / whole))
        for part, length, whole in zip(content, depth.shape[:-3:-1], size, strict=True)
    )
    return depth.reshape(depth.shape[-2:])[:height, :width].astype(np.float32)


def inputs(
    kind: str, photo: Image.Image, target: dict, size: tuple[int, int]
) -> tuple[dict[str, np.ndarray], tuple]:
    """What the app gives a shape model for a photo, by the inputs' names, and the width and height the photo
    covers of `image`: scaled to fit, bilinear, in whole numbers from 0 to 255."""
    scale = min(size[0] / photo.width, size[1] / photo.height)
    content = tuple(max(1, half_up(length * scale)) for length in photo.size)
    picture = np.floor(fitted(photo, content, size) + 0.5).astype(np.uint8)
    if kind == "completion":
        # Core ML takes no read-only array, which a tensor file's is.
        return {"image": picture, "prompt": target["coarse"].reshape(PROMPT).copy()}, content
    focal = target["lens"][0] * content[0] / target["depth"].shape[1]
    return {"image": picture, "focal": np.array([focal], dtype=np.float32)}, content


def network_depth(network: torch.nn.Module, given: dict[str, np.ndarray]) -> np.ndarray:
    device = next(network.parameters()).device
    image, other = (torch.from_numpy(values.astype(np.float32)).to(device) for values in given.values())
    with torch.no_grad():
        answer = network(image.permute(2, 0, 1)[None], other)
    return (answer[0] if isinstance(answer, tuple) else answer).cpu().numpy()


def package_depth(package, given: dict[str, np.ndarray]) -> np.ndarray:
    return package.predict(given | {"image": Image.fromarray(given["image"])})["depth"]


def measured(package: Path, targets: Path, checkpoint: Path) -> list[dict]:
    """The table `agreement` of `medata shape-volumes`: a row for each image whose food could be measured in
    both models' depth images, with both volumes and whether they agree. The volume in the target's own depth
    is added."""
    tables = shape_volumes(package, targets, checkpoint)
    own = Counter()
    for row in tables["volumes"]:
        own[row["image"]] += row["target_volume_cm3"]
    return [row | {"target_volume_cm3": own[row["image"]]} for row in tables["agreement"]]


def shape_volumes(predictions: Path, targets: Path, checkpoint: Path | None = None) -> dict:
    """The report of `medata shape-volumes` on a folder of depth images: the table `volumes`, a row for each
    food of each image, `skipped` and, with a checkpoint's images, `agreement`."""
    out = predictions.parent / "volumes.json"
    command = ["swift", "run", "--package-path", str(REPOSITORY / "Tools/medata"), "medata", "shape-volumes"]
    folders = ["--predictions", str(predictions), "--targets", str(targets)]
    if checkpoint:
        folders += ["--checkpoint", str(checkpoint)]
    subprocess.run([*command, *folders, "--out", str(out)], check=True)
    return json.loads(out.read_text())


def input_size(text: str) -> tuple[int, int]:
    width, height = text.split("x")
    return int(width), int(height)


def main(arguments: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="export.py", description="Exports a shape model to Core ML.")
    parser.add_argument("--kind", choices=FILES, required=True)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--run", type=Path, help="the run directory")
    source.add_argument("--published", metavar="ID", help="described starting weights, exported as they are")
    parser.add_argument("--reference-set", required=True, help="an id under Tools/datasets/evaluation/")
    parser.add_argument("--scale-threshold", type=Path, help="the report `medata scale-threshold` wrote")
    parser.add_argument("--input-size", type=input_size, metavar="WxH", help="in place of the network's own")
    options = parser.parse_args(arguments)

    threshold = UNREACHED
    if options.scale_threshold:
        (row,) = json.loads(options.scale_threshold.read_text())["scale_threshold"]
        threshold = row["threshold"]
    return show(
        export(
            options.kind,
            options.reference_set,
            run=options.run,
            published=options.published,
            size=options.input_size,
            scale_threshold=threshold,
        )
    )


if __name__ == "__main__":
    sys.exit(main())

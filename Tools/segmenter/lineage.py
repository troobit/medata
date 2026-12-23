"""The lineage of a training run: `lineage.json` beside the checkpoint it describes
(specs/training/design.md, Lineage). Needs no PyTorch.
"""

import json
import os
import subprocess
from hashlib import file_digest, sha256
from pathlib import Path

from datasets.datasets import Refused, describe, locate
from datasets.licence import NOT_RECORDED, record

VERSION_DIGITS = 12


def file_sha256(path: Path) -> str:
    with Path(path).open("rb") as content:
        return file_digest(content, "sha256").hexdigest()


def model_version(checkpoint_sha256: str) -> str:
    """The model version: the first 12 hexadecimal digits of the checkpoint file's SHA-256."""
    return checkpoint_sha256[:VERSION_DIGITS]


def code_commit() -> str:
    """The commit checked out now. A long run asks at its start, before the checkout can move."""
    command = ["git", "rev-parse", "HEAD"]
    try:
        found = subprocess.run(command, capture_output=True, text=True, cwd=Path(__file__).parent)
    except FileNotFoundError:
        return "unknown"
    return found.stdout.strip() if found.returncode == 0 else "unknown"


def build_lineage(
    checkpoint: Path,
    *,
    prepared: dict,
    weights: str,
    settings: dict,
    code_commit: str,
    resumed_from_epoch: int | None = None,
) -> dict:
    """The lineage of a saved checkpoint. `prepared` is the prepared set's description, `weights` the
    starting weights' identifier, or the path of a file with no description, and `settings` every training
    argument. `evaluation` is null until the evaluation has run."""
    digest = file_sha256(checkpoint)
    return {
        "checkpoint_sha256": digest,
        "model_version": model_version(digest),
        "datasets": [_dataset(source) for source in prepared["sources"]],
        "starting_weights": _weights(weights),
        "mapping_versions": prepared["mappings"],
        "prepared": {"id": prepared["id"], "images_sha256": prepared["images_sha256"]},
        "split_seed": prepared["split_seed"],
        "food_list_version": prepared["food_list_version"],
        "settings": settings,
        "code_commit": code_commit,
        "resumed_from_epoch": resumed_from_epoch,
        "evaluation": None,
        "licence": record([*(source["id"] for source in prepared["sources"]), weights]),
    }


def write_lineage(run: Path, lineage: dict) -> None:
    """Replaces the run's `lineage.json` in one step, so that a reader or a kill never meets half a file."""
    temporary = run / "lineage.json.tmp"
    temporary.write_text(json.dumps(lineage, indent=2) + "\n")
    os.replace(temporary, run / "lineage.json")


def read_lineage(run: Path) -> dict:
    """The lineage of a run whose checkpoint is the one it describes; anything else is `Refused`."""
    for name in ("lineage.json", "checkpoint.pt"):
        if not (run / name).is_file():
            raise Refused(f"{run}: no {name}")
    lineage = json.loads((run / "lineage.json").read_text())
    actual = file_sha256(run / "checkpoint.pt")
    if actual != lineage["checkpoint_sha256"]:
        raise Refused(f"{run}: checkpoint.pt is {actual}, its lineage names {lineage['checkpoint_sha256']}")
    return lineage


def _dataset(source: dict) -> dict:
    """A source at the version and checksum the prepared set was made from. The corpus has no description."""
    return {member: source[member] for member in ("id", "version", "sha256")} | _terms(source["id"])


def _weights(id: str) -> dict:
    try:
        description = describe(id)
        version, digest = description["version"], description_sha256(description)
    except Refused:
        version, digest = "", file_sha256(locate(id))
    return {"id": id, "version": version, "sha256": digest} | _terms(id)


def _terms(id: str) -> dict:
    try:
        description = describe(id)
    except Refused:
        return {"licence": NOT_RECORDED, "attribution": ""}
    return {member: description[member] for member in ("licence", "attribution")}


def description_sha256(description: dict) -> str:
    """One checksum for what a description lists: that of its file or, where it lists several, of the lines
    `<sha256>  <path>` in the description's order."""
    files = description["files"]
    if len(files) == 1:
        return files[0]["sha256"]
    return sha256("".join(f"{file['sha256']}  {file['path']}\n" for file in files).encode()).hexdigest()

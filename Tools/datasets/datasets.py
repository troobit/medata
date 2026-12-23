"""The one reader of dataset and weights descriptions (specs/training/design.md, Dataset description).

    uv run --project Tools Tools/datasets/datasets.py status
    uv run --project Tools Tools/datasets/datasets.py verify <id>

A dataset is described by `Tools/datasets/<id>/dataset.json` with `classes.txt` beside it, starting
weights by `Tools/datasets/weights/<id>.json`. A tool calls `require(id, classes=…)` before it reads one.
"""

import argparse
import hashlib
import json
import os
import sys
from collections.abc import Sequence
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

DESCRIPTIONS = Path(__file__).resolve().parent
REPOSITORY = DESCRIPTIONS.parents[1]


class Refused(SystemExit):
    """A dataset a tool must not read. Uncaught, it ends the tool with its message and exit status 1."""


class Absent(Refused):
    """A dataset whose files are not on this Mac."""


def data_dir() -> Path:
    return Path(os.environ.get("MEDATA_DATA") or REPOSITORY / "data")


def locate(path: str) -> Path:
    """Where a description's `path` is: under `$MEDATA_DATA`, or under the home folder when it starts `~/`."""
    return data_dir() / Path(path).expanduser()


def described() -> list[str]:
    """Every identifier with a description, datasets first."""
    datasets = sorted(file.parent.name for file in DESCRIPTIONS.glob("*/dataset.json"))
    return datasets + sorted(file.stem for file in DESCRIPTIONS.glob("weights/*.json"))


def describe(id: str) -> dict:
    """The description, with its `kind` (`dataset` or `weights`) and, for a dataset, `classes` as names."""
    file = DESCRIPTIONS / id / "dataset.json"
    if file.is_file():
        description = json.loads(file.read_text())
        classes = (file.parent / description["classes"]).read_text().splitlines()
        return description | {"kind": "dataset", "classes": classes}
    file = DESCRIPTIONS / "weights" / f"{id}.json"
    if file.is_file():
        return json.loads(file.read_text()) | {"kind": "weights"}
    raise Refused(f"{id}: no description")


def files_of(path: str) -> dict[str, Path]:
    """The files a description's `path` names: itself, or for a path ending in `/` all files in that folder
    except those whose name starts with a dot."""
    location = locate(path)
    if not path.endswith("/"):
        return {path: location} if location.is_file() else {}
    return {
        f"{path}{file.relative_to(location).as_posix()}": file
        for file in location.rglob("[!.]*")
        if file.is_file()
    }


def checksum(path: str, verified: dict[str, dict]) -> str:
    """The SHA-256 of a file; for a folder, of what `shasum -a 256` prints for its files in path order."""
    if not path.endswith("/"):
        return verified[path]["sha256"]
    names = sorted(name for name in verified if name.startswith(path))
    listing = "".join(f"{verified[name]['sha256']}  {name.removeprefix(path)}\n" for name in names)
    return hashlib.sha256(listing.encode()).hexdigest()


def dataset_checksum(description: dict) -> str:
    """One checksum for all the files described: that of the lines `<sha256>  <path>` in their order."""
    listing = "".join(f"{entry['sha256']}  {entry['path']}\n" for entry in description["files"])
    return hashlib.sha256(listing.encode()).hexdigest()


def verified_file(id: str) -> Path:
    return data_dir() / id / "verified.json"


def check(description: dict) -> tuple[str, str]:
    """The state `status` lists and what is behind it. Reads no file's content."""
    entries = description["files"]
    if not entries:
        return "absent", "its description lists no file"
    found = {}
    for entry in entries:
        files = files_of(entry["path"])
        if not files:
            return "absent", f"{entry['path']} is not on this Mac"
        found |= files

    if not verified_file(description["id"]).is_file():
        return "not verified", f"run datasets.py verify {description['id']}"
    verified = json.loads(verified_file(description["id"]).read_text())["files"]
    for path in sorted(found.keys() | verified.keys()):
        if path not in found or path not in verified or _stamp(found[path]) != _stamp_of(verified[path]):
            return "not verified", f"{path} has changed since datasets.py verify"

    for entry in entries:
        actual = checksum(entry["path"], verified)
        if actual != entry["sha256"]:
            return "checksum mismatch", f"{entry['path']} is {actual}, described as {entry['sha256']}"
    return "verified", ""


def _stamp(file: Path) -> tuple[int, int]:
    status = file.stat()
    return status.st_size, status.st_mtime_ns


def _record(file: Path) -> dict:
    size, modified = _stamp(file)
    with file.open("rb") as content:
        sha256 = hashlib.file_digest(content, "sha256").hexdigest()
    return {"sha256": sha256, "bytes": size, "modified": modified}


def _stamp_of(record: dict) -> tuple[int, int]:
    return record["bytes"], record["modified"]


def require(id: str, classes: Sequence[str] | None = None) -> dict:
    """The description of a dataset or of weights fit to read; anything else is `Refused`. `classes` is the
    class list the caller was asked to use, in the dataset's order."""
    description = describe(id)
    state, detail = check(description)
    if state != "verified":
        raise (Absent if state == "absent" else Refused)(f"{id}: {state}: {detail}")
    if classes is not None and list(classes) != description["classes"]:
        differing = sorted(set(classes) ^ set(description["classes"]))
        raise Refused(f"{id}: class list differs from its description: {differing or 'another order'}")
    return description


def verify(id: str) -> int:
    """Hashes every file described, writes `verified.json` and prints each checksum. 0 when all match."""
    description = describe(id)
    state, detail = check(description)
    if state == "absent":
        print(f"{id}: absent: {detail}")
        return 1

    found = {path: file for entry in description["files"] for path, file in files_of(entry["path"]).items()}
    with ThreadPoolExecutor() as pool:
        verified = dict(zip(found, pool.map(_record, found.values()), strict=True))
    verified_file(id).parent.mkdir(parents=True, exist_ok=True)
    verified_file(id).write_text(json.dumps({"files": verified}, indent=1) + "\n")

    for entry in description["files"]:
        size = sum(verified[path]["bytes"] for path in files_of(entry["path"]))
        print(f"{entry['path']}  {size} bytes  sha256 {checksum(entry['path'], verified)}")
    state, detail = check(description)
    print(f"{id}: {state}" + (f": {detail}" if detail else ""))
    return 0 if state == "verified" else 1


def status() -> int:
    for id in described():
        state, detail = check(describe(id))
        print(f"{id:<32}{state:<20}{detail}".rstrip())
    return 0


def main(arguments: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="datasets.py", description="Dataset and weights descriptions.")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("status", help="list every description and the state of its files")
    commands.add_parser("verify", help="hash a dataset's files and record what was found").add_argument("id")
    options = parser.parse_args(arguments)
    return verify(options.id) if options.command == "verify" else status()


if __name__ == "__main__":
    sys.exit(main())

"""Places a model, the food database or the estimate order in the build (specs/training/design.md, Bundling).

    uv run --project Tools Tools/bundle.py segmenter <run dir>
    uv run --project Tools Tools/bundle.py reconstruction <run dir>
    uv run --project Tools Tools/bundle.py depth-completion <run dir>
    uv run --project Tools Tools/bundle.py food-database <file>
    uv run --project Tools Tools/bundle.py order <file>
    uv run --project Tools Tools/bundle.py models [--repository <checkout>]

A model needs a passing export report. What was bundled is written to `Config/bundled.json`, which
`Config/print-bundled.sh` prints in every build. Model packages are not in git: `models` puts the ones
`Config/bundled.json` records in the build from their runs in the data folder, as `make models` does.
"""

import argparse
import filecmp
import hashlib
import json
import shutil
import sys
from collections.abc import Sequence
from pathlib import Path

from datasets.datasets import REPOSITORY, data_dir
from datasets.licence import strictest

# The package an export writes and the build carries, for each kind of model.
MODELS = {
    "segmenter": "Segmenter.mlpackage",
    "reconstruction": "Reconstruction.mlpackage",
    "depth-completion": "DepthCompletion.mlpackage",
}
# Where coremltools puts a package's network and its weights.
NETWORK = "Data/com.apple.CoreML/model.mlmodel"
WEIGHTS = "Data/com.apple.CoreML/weights/weight.bin"
UNRECORDED = {"sources": [], "strictest": [], "note": "licence not recorded"}


def bundle(kind: str, source: Path, repository: Path = REPOSITORY) -> None:
    resources = repository / "Medata/Resources"
    if kind == "food-database":
        entry = _food_database(source, resources)
    elif kind == "order":
        entry = _order(source, resources)
    else:
        entry = _model(kind, source, resources)
    file = repository / "Config/bundled.json"
    entries = json.loads(file.read_text()) if file.is_file() else {}
    file.write_text(json.dumps(entries | {kind: entry}, indent=2, sort_keys=True) + "\n")
    print(f"bundled {kind} {entry.get('version') or entry.get('edition')}")


def place(repository: Path = REPOSITORY) -> None:
    """Puts the models `Config/bundled.json` records in the build, and removes any it does not record."""
    resources = repository / "Medata/Resources"
    file = repository / "Config/bundled.json"
    entries = json.loads(file.read_text()) if file.is_file() else {}
    for kind, name in MODELS.items():
        copy = resources / name
        if kind not in entries:
            shutil.rmtree(copy, ignore_errors=True)
            continue
        entry = entries[kind]
        run = data_dir() / entry["run"]
        package = run / "export" / name
        report = _report(run / "export/export.json", package)
        if report["weights_sha256"] != entry["weights_sha256"]:
            raise SystemExit(f"{package}: not the {kind} {entry['version']} Config/bundled.json records")
        if not _same(package, copy):
            _model(kind, run, resources)
            print(f"placed {kind} {entry['version']}")


def _same(package: Path, copy: Path) -> bool:
    """Whether the copy has the package's files. A file of the same size and time counts as the same."""
    files, copied = ({p.relative_to(f) for p in f.rglob("*") if p.is_file()} for f in (package, copy))
    return files == copied and all(filecmp.cmp(package / file, copy / file) for file in files)


def _model(kind: str, run: Path, resources: Path) -> dict:
    import coremltools as ct

    if not run.resolve().is_relative_to(data_dir().resolve()):
        raise SystemExit(f"{run}: not in the data folder {data_dir()}, where a build looks for it")
    package = run / "export" / MODELS[kind]
    weights_sha256 = _passed(run / "export/export.json", package)

    copy = resources / MODELS[kind]
    shutil.rmtree(copy, ignore_errors=True)
    # Given the package, coremltools writes its Manifest.json again, and the export is the only copy.
    spec = ct.utils.load_spec(str(package / NETWORK))
    metadata = spec.description.metadata.userDefined
    version = metadata["medata.modelVersion"]
    record = json.loads(metadata.get("medata.licenceRecord", "null"))
    if record:
        shutil.copytree(package, copy)
    else:
        record = UNRECORDED
        metadata["medata.licenceRecord"] = json.dumps(record)
        ct.utils.save_spec(spec, str(copy), weights_dir=str((package / WEIGHTS).parent))
    if record == UNRECORDED:
        print(f"{kind} {version}: licence not recorded")
    return {
        "version": version,
        "weights_sha256": weights_sha256,
        "strictest": record["strictest"],
        "run": run.resolve().relative_to(data_dir().resolve()).as_posix(),
    }


def _report(report_file: Path, package: Path) -> dict:
    """The package's export report, which must have passed."""
    if not report_file.is_file():
        raise SystemExit(f"{package}: no export report")
    report = json.loads(report_file.read_text())
    if not report["passed"]:
        raise SystemExit(f"{package}: its export did not pass: {'; '.join(report['failures'])}")
    return report


def _passed(report_file: Path, package: Path) -> str:
    """The checksum of the package's weights, which the report must have passed and must describe."""
    report = _report(report_file, package)
    weights_sha256 = _sha256(package / WEIGHTS)
    if weights_sha256 != report["weights_sha256"]:
        raise SystemExit(f"{package}: its weights' checksum differs from its export report's")
    return weights_sha256


def _food_database(file: Path, resources: Path) -> dict:
    copy = resources / "FoodDatabase.json"
    database = json.loads(file.read_text())
    records = database.get("licence")
    if records:
        copy.write_bytes(file.read_bytes())
    else:
        records = database["licence"] = [UNRECORDED]
        copy.write_text(json.dumps(database, indent=2, ensure_ascii=False) + "\n")
    if records == [UNRECORDED]:
        print(f"food-database {database['edition']}: licence not recorded")
    names = [name for record in records for name in record["strictest"]]
    return {"edition": database["edition"], "sha256": _sha256(copy), "strictest": strictest(names)}


def _order(file: Path, resources: Path) -> dict:
    """The estimate order `medata order build` wrote, as the app decodes it at launch."""
    copy = resources / "estimate-order.json"
    copy.write_bytes(file.read_bytes())
    return {"version": json.loads(file.read_text())["version"], "sha256": _sha256(copy)}


def _sha256(file: Path) -> str:
    with file.open("rb") as content:
        return hashlib.file_digest(content, "sha256").hexdigest()


def main(arguments: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="bundle.py", description="Places a model, food database or estimate order in the build."
    )
    kinds = parser.add_subparsers(dest="kind", required=True)
    for kind, file in MODELS.items():
        command = kinds.add_parser(kind, help=f"copy a run's exported {file}")
        command.add_argument("source", type=Path, metavar="run")
    command = kinds.add_parser("food-database", help="copy a built food database")
    command.add_argument("source", type=Path, metavar="file")
    command = kinds.add_parser("order", help="copy a built estimate order")
    command.add_argument("source", type=Path, metavar="file")
    command = kinds.add_parser("models", help="put the recorded models in the build")
    command.add_argument("--repository", type=Path, default=REPOSITORY, metavar="checkout")
    options = parser.parse_args(arguments)
    if options.kind == "models":
        place(options.repository)
    else:
        bundle(options.kind, options.source)
    return 0


if __name__ == "__main__":
    sys.exit(main())

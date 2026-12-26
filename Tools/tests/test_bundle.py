"""`bundle.py`: what it refuses, what it copies and what it writes to `Config/bundled.json`."""

import hashlib
import json
import logging
import shutil
from pathlib import Path

import numpy as np
import pytest

import bundle

logging.getLogger("coremltools").setLevel(logging.ERROR)

RECORD = {
    "sources": [
        {
            "name": "Photos",
            "kind": "dataset",
            "version": "1",
            "licence": "CC BY 4.0",
            "attribution": "Photos.",
        }
    ],
    "strictest": ["CC BY 4.0"],
}
UNRECORDED = {"sources": [], "strictest": [], "note": "licence not recorded"}


def sha256(file: Path) -> str:
    return hashlib.sha256(file.read_bytes()).hexdigest()


@pytest.fixture(scope="module")
def package(tmp_path_factory) -> Path:
    """A small Core ML package with a weight file, a version and a licence record."""
    import coremltools as ct
    from coremltools.converters.mil import Builder as mb

    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 3, 8, 8))])
    def program(x):
        return mb.conv(x=x, weight=np.random.default_rng(0).random((36, 3, 3, 3), dtype=np.float32))

    model = ct.convert(program, convert_to="mlprogram", skip_model_load=True)
    model.user_defined_metadata["medata.modelVersion"] = "3f9c2a71d0be"
    model.user_defined_metadata["medata.licenceRecord"] = json.dumps(RECORD)
    file = tmp_path_factory.mktemp("model") / "Model.mlpackage"
    model.save(str(file))
    return file


@pytest.fixture(autouse=True)
def data(tmp_path, monkeypatch) -> Path:
    monkeypatch.setenv("MEDATA_DATA", str(tmp_path))
    return tmp_path


@pytest.fixture
def repository(tmp_path) -> Path:
    (tmp_path / "repository/Medata/Resources").mkdir(parents=True)
    (tmp_path / "repository/Config").mkdir()
    return tmp_path / "repository"


@pytest.fixture
def exported(tmp_path, package):
    """Makes a run directory holding the package under the kind's name, with its export report."""

    def make(name="Segmenter.mlpackage", metadata=None, **report) -> Path:
        import coremltools as ct

        run = tmp_path / "run"
        copy = run / "export" / name
        shutil.copytree(package, copy)
        if metadata is not None:
            spec = ct.utils.load_spec(str(copy))
            spec.description.metadata.userDefined.clear()
            spec.description.metadata.userDefined.update(metadata)
            weights = copy / bundle.WEIGHTS
            (tmp_path / "weights").mkdir()
            shutil.copy(weights, tmp_path / "weights")
            shutil.rmtree(copy)
            ct.utils.save_spec(spec, str(copy), weights_dir=str(tmp_path / "weights"))
        report = {"weights_sha256": sha256(copy / bundle.WEIGHTS), "failures": [], "passed": True} | report
        (run / "export/export.json").write_text(json.dumps(report))
        return run

    return make


def bundled(repository: Path) -> dict:
    return json.loads((repository / "Config/bundled.json").read_text())


def metadata(package: Path) -> dict:
    import coremltools as ct

    return dict(ct.utils.load_spec(str(package)).description.metadata.userDefined)


def test_a_model_with_a_passing_report_is_copied_and_recorded(repository, exported, package, capsys):
    bundle.bundle("segmenter", exported(), repository)

    copy = repository / "Medata/Resources/Segmenter.mlpackage"
    assert metadata(copy) == metadata(package)
    assert bundled(repository) == {
        "segmenter": {
            "version": "3f9c2a71d0be",
            "weights_sha256": sha256(copy / bundle.WEIGHTS),
            "strictest": ["CC BY 4.0"],
            "run": "run",
        }
    }
    assert "licence not recorded" not in capsys.readouterr().out


@pytest.mark.parametrize(
    ("kind", "name"),
    [("reconstruction", "Reconstruction.mlpackage"), ("depth-completion", "DepthCompletion.mlpackage")],
)
def test_a_shape_model_goes_to_its_own_file(repository, exported, kind, name):
    bundle.bundle(kind, exported(name), repository)
    assert (repository / "Medata/Resources" / name / bundle.WEIGHTS).is_file()
    assert list(bundled(repository)) == [kind]


def test_a_model_bundled_again_replaces_the_one_there(repository, exported):
    earlier = repository / "Medata/Resources/Segmenter.mlpackage/Data/earlier"
    earlier.parent.mkdir(parents=True)
    earlier.write_text("")
    bundle.bundle("segmenter", exported(), repository)
    assert not earlier.exists()


def test_a_run_outside_the_data_folder_is_refused(repository, exported, tmp_path, monkeypatch):
    run = exported()
    monkeypatch.setenv("MEDATA_DATA", str(tmp_path / "data"))
    assert "not in the data folder" in refused(repository, run)


def test_the_recorded_models_are_put_in_a_checkout_that_has_none(repository, exported, capsys):
    bundle.bundle("segmenter", exported(), repository)
    copy = repository / "Medata/Resources/Segmenter.mlpackage"
    files = {file.relative_to(copy): sha256(file) for file in copy.rglob("*") if file.is_file()}
    entries = bundled(repository)
    shutil.rmtree(copy)
    capsys.readouterr()

    bundle.place(repository)
    assert {file.relative_to(copy): sha256(file) for file in copy.rglob("*") if file.is_file()} == files
    assert bundled(repository) == entries
    assert "placed segmenter 3f9c2a71d0be" in capsys.readouterr().out

    bundle.place(repository)
    assert capsys.readouterr().out == ""


def test_the_export_is_only_read(repository, exported):
    run = exported()

    def written():
        return {file: file.stat().st_mtime_ns for file in run.rglob("*")}

    before = written()
    bundle.bundle("segmenter", run, repository)
    shutil.rmtree(repository / "Medata/Resources/Segmenter.mlpackage")
    bundle.place(repository)
    assert written() == before


@pytest.mark.parametrize("change", ["weights", "missing"])
def test_a_model_that_is_not_the_recorded_one_is_replaced(repository, exported, change):
    run = exported()
    bundle.bundle("segmenter", run, repository)
    copy = repository / "Medata/Resources/Segmenter.mlpackage"
    if change == "weights":
        (copy / bundle.WEIGHTS).write_bytes(b"other")
    else:
        (copy / "Manifest.json").unlink()
    bundle.place(repository)
    assert bundle._same(run / "export/Segmenter.mlpackage", copy)


def test_a_model_that_is_not_recorded_is_removed(repository):
    stale = repository / "Medata/Resources/Reconstruction.mlpackage/Manifest.json"
    stale.parent.mkdir()
    stale.write_text("{}")
    kept = repository / "Medata/Resources/FoodDatabase.json"
    kept.write_text("{}")
    bundle.place(repository)
    assert not stale.parent.exists()
    assert kept.exists()


def test_an_export_of_other_weights_than_recorded_is_not_placed(repository, exported):
    bundle.bundle("segmenter", exported(), repository)
    file = repository / "Config/bundled.json"
    entries = bundled(repository)
    entries["segmenter"]["weights_sha256"] = "0" * 64
    file.write_text(json.dumps(entries))
    with pytest.raises(SystemExit) as refusal:
        bundle.place(repository)
    assert "not the segmenter 3f9c2a71d0be Config/bundled.json records" in str(refusal.value)


def refused(repository: Path, run: Path) -> str:
    with pytest.raises(SystemExit) as refusal:
        bundle.bundle("segmenter", run, repository)
    assert list((repository / "Medata/Resources").iterdir()) == []
    assert not (repository / "Config/bundled.json").exists()
    return str(refusal.value)


def test_a_model_with_no_report_is_refused(repository, exported):
    run = exported()
    (run / "export/export.json").unlink()
    assert "no export report" in refused(repository, run)


def test_a_model_whose_report_did_not_pass_is_refused_with_its_failures(repository, exported):
    run = exported(passed=False, failures=["35 output channels, 36 expected"])
    assert "35 output channels, 36 expected" in refused(repository, run)


def test_a_report_of_other_weights_is_refused(repository, exported):
    assert "differs" in refused(repository, exported(weights_sha256="0" * 64))


def test_a_model_with_no_licence_record_is_bundled_with_one_that_says_so(repository, exported, capsys):
    run = exported(metadata={"medata.modelVersion": "3f9c2a71d0be", "medata.foodListVersion": "1"})
    bundle.bundle("segmenter", run, repository)

    assert "segmenter 3f9c2a71d0be: licence not recorded" in capsys.readouterr().out.splitlines()
    copy = repository / "Medata/Resources/Segmenter.mlpackage"
    stamped = metadata(copy)
    assert json.loads(stamped.pop("medata.licenceRecord")) == UNRECORDED
    assert stamped == {"medata.modelVersion": "3f9c2a71d0be", "medata.foodListVersion": "1"}
    # The weights are the ones the report describes, and the export keeps its own package.
    assert sha256(copy / bundle.WEIGHTS) == sha256(run / "export/Segmenter.mlpackage" / bundle.WEIGHTS)
    assert "medata.licenceRecord" not in metadata(run / "export/Segmenter.mlpackage")
    assert bundled(repository)["segmenter"]["strictest"] == []


def database(folder: Path, **members) -> Path:
    file = folder / "built.json"
    content = {"edition": "032c0e126131", "food_list_version": "1", "foods": [{"density": 0.85}]}
    file.write_text(json.dumps(content | members))
    return file


def test_a_food_database_is_copied_byte_for_byte_and_recorded(repository, tmp_path, capsys):
    file = database(tmp_path, licence=[RECORD])
    bundle.bundle("food-database", file, repository)

    copy = repository / "Medata/Resources/FoodDatabase.json"
    assert copy.read_bytes() == file.read_bytes()
    assert bundled(repository) == {
        "food-database": {"edition": "032c0e126131", "sha256": sha256(copy), "strictest": ["CC BY 4.0"]}
    }
    assert "licence not recorded" not in capsys.readouterr().out


def test_the_strictest_licence_is_taken_over_every_record_of_a_food_database(repository, tmp_path):
    records = [RECORD, {"sources": [], "strictest": ["Apache 2.0"]}, {"sources": [], "strictest": ["Other"]}]
    bundle.bundle("food-database", database(tmp_path, licence=records), repository)
    assert bundled(repository)["food-database"]["strictest"] == ["Other"]


@pytest.mark.parametrize("members", [{}, {"licence": []}])
def test_a_food_database_with_no_licence_record_is_bundled_with_one_that_says_so(
    repository, tmp_path, capsys, members
):
    bundle.bundle("food-database", database(tmp_path, **members), repository)

    assert "food-database 032c0e126131: licence not recorded" in capsys.readouterr().out.splitlines()
    copy = repository / "Medata/Resources/FoodDatabase.json"
    content = json.loads(copy.read_text())
    assert content["licence"] == [UNRECORDED]
    assert content["foods"] == [{"density": 0.85}]
    assert bundled(repository)["food-database"]["sha256"] == sha256(copy)


def test_a_food_database_whose_record_already_says_so_is_copied_byte_for_byte(repository, tmp_path, capsys):
    file = database(tmp_path, licence=[dict(reversed(UNRECORDED.items()))])
    bundle.bundle("food-database", file, repository)
    assert (repository / "Medata/Resources/FoodDatabase.json").read_bytes() == file.read_bytes()
    assert "food-database 032c0e126131: licence not recorded" in capsys.readouterr().out.splitlines()


def test_the_food_database_already_in_the_build_can_be_recorded(repository):
    file = database(repository / "Medata/Resources", licence=[RECORD])
    file = file.rename(file.with_name("FoodDatabase.json"))
    content = file.read_bytes()
    bundle.bundle("food-database", file, repository)
    assert file.read_bytes() == content
    assert bundled(repository)["food-database"]["sha256"] == sha256(file)


def test_the_entries_of_other_kinds_are_kept(repository, exported, tmp_path):
    other = {"version": "0a1b2c3d4e5f", "weights_sha256": "1" * 64, "strictest": []}
    entries = {"reconstruction": other, "food-database": {"edition": "old"}}
    (repository / "Config/bundled.json").write_text(json.dumps(entries))
    bundle.bundle("food-database", database(tmp_path, licence=[RECORD]), repository)
    bundle.bundle("segmenter", exported(), repository)

    assert bundled(repository)["reconstruction"] == other
    assert bundled(repository)["food-database"]["edition"] == "032c0e126131"
    assert set(bundled(repository)) == {"segmenter", "reconstruction", "food-database"}


ORDER = """{
  "paths" : {
    "oneView" : {
      "bounds" : {
        "depth" : 0.18
      },
      "entries" : [
        {
          "method" : "depth"
        },
        {
          "blend" : "depth+fused",
          "weights" : {
            "depth" : 0.75,
            "fused" : 0.25
          }
        }
      ]
    }
  },
  "version" : "7c1e0b2a9d4f"
}
"""


def test_an_estimate_order_is_copied_byte_for_byte_and_recorded(repository, tmp_path, capsys):
    file = tmp_path / "order.json"
    file.write_text(ORDER)
    (repository / "Config/bundled.json").write_text(json.dumps({"food-database": {"edition": "old"}}))
    bundle.bundle("order", file, repository)

    copy = repository / "Medata/Resources/estimate-order.json"
    assert copy.read_bytes() == file.read_bytes()
    assert bundled(repository) == {
        "food-database": {"edition": "old"},
        "order": {"version": "7c1e0b2a9d4f", "sha256": sha256(copy)},
    }
    assert capsys.readouterr().out.splitlines() == ["bundled order 7c1e0b2a9d4f"]


def test_an_estimate_order_bundled_again_replaces_the_one_there(repository, tmp_path):
    file = tmp_path / "order.json"
    file.write_text(ORDER)
    bundle.bundle("order", file, repository)
    file.write_text(ORDER.replace("7c1e0b2a9d4f", "000000000001"))
    bundle.bundle("order", file, repository)
    assert bundled(repository)["order"]["version"] == "000000000001"
    assert (repository / "Medata/Resources/estimate-order.json").read_bytes() == file.read_bytes()


def test_the_command_takes_an_order_file(monkeypatch):
    asked = []
    monkeypatch.setattr(bundle, "bundle", lambda kind, source: asked.append((kind, source)))
    assert bundle.main(["order", "built/estimate-order.json"]) == 0
    assert asked == [("order", Path("built/estimate-order.json"))]

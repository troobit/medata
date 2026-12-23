"""The lineage of a training run (requirements 3.1, 3.2 and 2.5)."""

import hashlib
import json
import subprocess

import pytest

from datasets.datasets import Refused
from segmenter import lineage

MEMBERS = {
    "checkpoint_sha256",
    "model_version",
    "datasets",
    "starting_weights",
    "mapping_versions",
    "prepared",
    "split_seed",
    "food_list_version",
    "settings",
    "code_commit",
    "resumed_from_epoch",
    "evaluation",
    "licence",
}
PREPARED = {
    "id": "plates-1",
    "sources": [
        {"id": "plates", "version": "2", "sha256": "aa"},
        {"id": "bowls", "version": "5", "sha256": "bb"},
    ],
    "mappings": {"plates": "3", "bowls": "1"},
    "split_seed": 1234,
    "food_list_version": "2026-12-11.1",
    "images_sha256": "cc",
}


@pytest.fixture
def run(store, tmp_path):
    store.describe("plates", [], licence="Apache 2.0", version="2")
    store.describe("bowls", [], licence="CC BY 4.0", version="6")
    store.describe_weights("net", [store.write("net.pth", "weights")], licence="BSD 3-Clause")
    folder = tmp_path / "run"
    folder.mkdir()
    (folder / "checkpoint.pt").write_bytes(b"a trained model")
    return folder


def build(run, **members):
    given = {"prepared": PREPARED, "weights": "net", "settings": {"lr": 1e-3}, "code_commit": "abc"}
    return lineage.build_lineage(run / "checkpoint.pt", **(given | members))


def test_the_version_is_the_first_12_digits_of_the_checkpoints_checksum(run):
    built = build(run)
    assert built["checkpoint_sha256"] == hashlib.sha256(b"a trained model").hexdigest()
    assert built["model_version"] == built["checkpoint_sha256"][:12]


def test_the_lineage_holds_every_member_of_the_design(run):
    built = build(run, resumed_from_epoch=4)
    assert set(built) == MEMBERS
    assert built["mapping_versions"] == {"plates": "3", "bowls": "1"}
    assert built["prepared"] == {"id": "plates-1", "images_sha256": "cc"}
    assert built["split_seed"] == 1234
    assert built["food_list_version"] == "2026-12-11.1"
    assert built["settings"] == {"lr": 1e-3}
    assert built["code_commit"] == "abc"
    assert built["resumed_from_epoch"] == 4
    assert built["evaluation"] is None


def test_a_dataset_keeps_the_version_and_checksum_the_prepared_set_was_made_from(run):
    # The description of `bowls` has moved on to version 6 since.
    assert build(run)["datasets"] == [
        {
            "id": "plates",
            "version": "2",
            "sha256": "aa",
            "licence": "Apache 2.0",
            "attribution": "plates by its authors",
        },
        {
            "id": "bowls",
            "version": "5",
            "sha256": "bb",
            "licence": "CC BY 4.0",
            "attribution": "bowls by its authors",
        },
    ]


def test_the_starting_weights_have_the_same_members_as_a_dataset(run):
    assert build(run)["starting_weights"] == {
        "id": "net",
        "version": "1",
        "sha256": hashlib.sha256(b"weights").hexdigest(),
        "licence": "BSD 3-Clause",
        "attribution": "net by its authors",
    }


def test_weights_with_no_description_are_recorded_as_not_recorded(run, tmp_path):
    file = tmp_path / "found.pth"
    file.write_bytes(b"found somewhere")
    built = build(run, weights=str(file))
    assert built["starting_weights"] == {
        "id": str(file),
        "version": "",
        "sha256": hashlib.sha256(b"found somewhere").hexdigest(),
        "licence": "not recorded",
        "attribution": "",
    }
    assert built["licence"]["strictest"] == ["not recorded"]


def test_a_source_with_no_description_is_recorded_as_not_recorded(run):
    corpus = {"id": "corpus", "version": "", "sha256": "dd"}
    built = build(run, prepared=PREPARED | {"sources": [corpus]})
    assert built["datasets"] == [corpus | {"licence": "not recorded", "attribution": ""}]


def test_the_licence_record_holds_the_datasets_and_the_weights(run):
    licence = build(run)["licence"]
    assert [source["name"] for source in licence["sources"]] == ["Plates", "Bowls", "Net"]
    assert licence["strictest"] == ["BSD 3-Clause"]


def test_weights_of_several_files_have_one_checksum_over_all_of_them():
    files = [{"path": "a", "sha256": "11"}, {"path": "b", "sha256": "22"}]
    assert lineage.description_sha256({"files": files[:1]}) == "11"
    assert lineage.description_sha256({"files": files}) == hashlib.sha256(b"11  a\n22  b\n").hexdigest()


def test_a_written_lineage_reads_back(run):
    lineage.write_lineage(run, build(run))
    assert lineage.read_lineage(run) == json.loads((run / "lineage.json").read_text()) == build(run)
    assert [file.name for file in run.iterdir() if file.suffix == ".tmp"] == []


def test_a_run_whose_checkpoint_is_not_the_one_described_is_refused(run):
    lineage.write_lineage(run, build(run))
    (run / "checkpoint.pt").write_bytes(b"another model")
    with pytest.raises(Refused, match="its lineage names"):
        lineage.read_lineage(run)


@pytest.mark.parametrize("missing", ["lineage.json", "checkpoint.pt"])
def test_a_run_without_its_lineage_or_checkpoint_is_refused(run, missing):
    lineage.write_lineage(run, build(run))
    (run / missing).unlink()
    with pytest.raises(Refused, match=missing):
        lineage.read_lineage(run)


def test_the_commit_is_the_one_checked_out():
    head = subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True, check=True)
    assert lineage.code_commit() == head.stdout.strip()

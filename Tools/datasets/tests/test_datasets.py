"""Descriptions, `verify`, `status` and `require` (requirements 2.1, 2.2, 2.8)."""

import hashlib
import json
import os

import pytest

from datasets import datasets
from datasets.datasets import Absent, Refused, main, require


def folder_sha256(files: dict[str, str]) -> str:
    """The checksum of a folder, as `shasum -a 256` would list its files."""
    lines = (f"{hashlib.sha256(text.encode()).hexdigest()}  {path}\n" for path, text in sorted(files.items()))
    return hashlib.sha256("".join(lines).encode()).hexdigest()


def test_require_gives_the_description_of_a_verified_dataset(store):
    store.describe("plates", [store.write("plates/a.zip", "one")])
    assert main(["verify", "plates"]) == 0

    description = require("plates", classes=["rice", "peas"])

    assert description["name"] == "Plates"
    assert description["classes"] == ["rice", "peas"]


def test_require_refuses_a_dataset_with_no_description(store):
    with pytest.raises(Refused, match="plates: no description"):
        require("plates", classes=[])


def test_require_refuses_a_dataset_that_was_never_verified(store):
    store.describe("plates", [store.write("plates/a.zip", "one")])
    with pytest.raises(Refused, match="plates: not verified"):
        require("plates", classes=["rice", "peas"])


def test_require_refuses_a_checksum_that_differs_from_the_descriptions(store):
    entry = store.write("plates/a.zip", "one")
    store.describe("plates", [entry])
    main(["verify", "plates"])
    store.describe("plates", [entry | {"sha256": "0" * 64}])
    with pytest.raises(Refused, match="plates: checksum mismatch: plates/a.zip"):
        require("plates", classes=["rice", "peas"])


@pytest.mark.parametrize("change", ["size", "modification time"])
def test_require_refuses_a_file_changed_since_it_was_verified(store, change):
    store.describe("plates", [store.write("plates/a.zip", "one")])
    main(["verify", "plates"])
    file = store.data / "plates/a.zip"
    before = file.stat()
    if change == "size":
        file.write_text("one more")
        os.utime(file, ns=(before.st_atime_ns, before.st_mtime_ns))
    else:
        os.utime(file, ns=(before.st_atime_ns, before.st_mtime_ns + 1_000_000_000))
    with pytest.raises(Refused, match="plates: not verified: plates/a.zip"):
        require("plates", classes=["rice", "peas"])


@pytest.mark.parametrize("classes", [["rice"], ["peas", "rice"], ["rice", "peas", "ham"]])
def test_require_refuses_another_class_list(store, classes):
    store.describe("plates", [store.write("plates/a.zip", "one")])
    main(["verify", "plates"])
    with pytest.raises(Refused, match="plates: class list"):
        require("plates", classes=classes)


def test_require_refuses_an_absent_dataset_as_absent(store):
    store.describe("plates", [{"path": "plates/a.zip", "bytes": 3, "sha256": "0" * 64}])
    with pytest.raises(Absent, match="plates: absent"):
        require("plates", classes=["rice", "peas"])


def test_a_refusal_ends_a_tool_with_a_message_and_a_failing_status(store):
    with pytest.raises(SystemExit) as refusal:
        require("plates")
    assert isinstance(refusal.value.code, str)


def test_verify_records_checksum_size_and_modification_time(store):
    entry = store.write("elsewhere/a.zip", "one")
    store.describe("plates", [entry])

    assert main(["verify", "plates"]) == 0

    verified = json.loads((store.data / "plates/verified.json").read_text())
    modified = (store.data / "elsewhere/a.zip").stat().st_mtime_ns
    assert verified["files"] == {
        "elsewhere/a.zip": {"sha256": entry["sha256"], "bytes": 3, "modified": modified}
    }


def test_verify_fails_on_a_mismatch_and_keeps_what_it_found(store, capsys):
    store.describe("plates", [store.write("plates/a.zip", "one") | {"sha256": "0" * 64}])

    assert main(["verify", "plates"]) != 0

    assert "plates/a.zip" in capsys.readouterr().out
    assert datasets.check(datasets.describe("plates"))[0] == "checksum mismatch"


def test_verify_fails_on_an_absent_dataset(store):
    store.describe("plates", [])
    assert main(["verify", "plates"]) != 0
    assert not (store.data / "plates").exists()


def test_a_folder_is_checked_by_every_file_in_it(store):
    files = {"img/1.png": "one", "ann/1.png": "two"}
    for path, text in files.items():
        store.write(f"plates/set/{path}", text)
    store.write("plates/set/.DS_Store", "left by the Finder")
    store.describe("plates", [{"path": "plates/set/", "bytes": 6, "sha256": folder_sha256(files)}])
    assert main(["verify", "plates"]) == 0
    require("plates")

    store.write("plates/set/img/2.png", "three")
    with pytest.raises(Refused, match="plates: not verified: plates/set/img/2.png"):
        require("plates")

    assert main(["verify", "plates"]) != 0
    with pytest.raises(Refused, match="plates: checksum mismatch: plates/set/"):
        require("plates")


def test_a_file_removed_from_a_folder_is_noticed(store):
    files = {"1.png": "one", "2.png": "two"}
    for path, text in files.items():
        store.write(f"plates/set/{path}", text)
    store.describe("plates", [{"path": "plates/set/", "bytes": 6, "sha256": folder_sha256(files)}])
    main(["verify", "plates"])
    (store.data / "plates/set/2.png").unlink()
    with pytest.raises(Refused, match="plates: not verified: plates/set/2.png"):
        require("plates")


def test_weights_are_described_and_verified_the_same_way(store, monkeypatch, tmp_path):
    monkeypatch.setenv("HOME", str(tmp_path / "home"))
    cached = tmp_path / "home/.cache/net.pth"
    cached.parent.mkdir(parents=True)
    cached.write_text("net")
    sha256 = hashlib.sha256(b"net").hexdigest()
    store.describe_weights("net", [{"path": "~/.cache/net.pth", "bytes": 3, "sha256": sha256}])

    assert main(["verify", "net"]) == 0

    assert require("net")["kind"] == "weights"
    assert datasets.locate("~/.cache/net.pth") == cached


def test_status_lists_every_state_and_an_absent_dataset_stops_nothing(store, capsys):
    store.describe("absent_set", [{"path": "absent_set/a.zip", "bytes": 3, "sha256": "0" * 64}])
    store.describe("listed_nothing", [])
    store.describe("new_set", [store.write("new_set/a.zip", "one")])
    store.describe("verified_set", [store.write("verified_set/a.zip", "one")])
    store.describe("wrong_set", [store.write("wrong_set/a.zip", "one") | {"sha256": "0" * 64}])
    store.describe_weights("some_weights", [store.write("some_weights.pth", "net")])
    main(["verify", "verified_set"])
    main(["verify", "wrong_set"])
    capsys.readouterr()

    assert main(["status"]) == 0

    lines = capsys.readouterr().out.splitlines()
    states = {line.split()[0]: line for line in lines}
    assert "absent" in states["absent_set"].split(maxsplit=1)[1]
    assert "absent" in states["listed_nothing"].split(maxsplit=1)[1]
    assert "not verified" in states["new_set"]
    assert "verified" in states["verified_set"] and "not verified" not in states["verified_set"]
    assert "checksum mismatch" in states["wrong_set"]
    assert "not verified" in states["some_weights"]


def test_data_is_the_folder_at_the_repository_root_unless_the_environment_names_one(monkeypatch):
    monkeypatch.delenv("MEDATA_DATA", raising=False)
    assert datasets.data_dir() == datasets.REPOSITORY / "data"
    assert (datasets.REPOSITORY / "Tools/pyproject.toml").is_file()

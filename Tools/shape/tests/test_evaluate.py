"""A shape model's evaluation: the errors of food volume, by whom the volumes are measured, the leak check and
two models side by side (16.4, 16.5, 16.13)."""

import json

import numpy as np
import pytest
import torch

from segmenter import lineage
from segmenter.evaluate import Leak
from segmenter.tests.conftest import store
from shape import evaluate, networks
from shape.tests.conftest import change, medata, shape_pairs
from shape.tests.test_export import SIZES, published, saved

__all__ = ["medata", "published", "saved", "store"]


@pytest.fixture
def make_run(tmp_path, published):
    """A run directory with a network of this kind as its checkpoint, as trained on `prepared`."""

    def make(name: str, kind: str, prepared):
        run = tmp_path / name
        run.mkdir()
        torch.manual_seed(0)
        form = networks.load(kind, f"tiny_{kind}", SIZES[kind], to_train=True)
        torch.save(networks.state_of(form), run / "checkpoint.pt")
        settings = {"kind": kind, "start": f"tiny_{kind}", "input_size": list(SIZES[kind]), "batch_size": 2}
        description = json.loads((prepared / "prepared.json").read_text())
        built = lineage.build_lineage(
            run / "checkpoint.pt",
            prepared=description,
            weights=f"tiny_{kind}",
            settings=settings,
            code_commit="abc",
        )
        lineage.write_lineage(run, built)
        return run

    return make


def figures_of(run) -> dict:
    return evaluate.evaluate(run, "pairs-heldout", device="cpu", workers=0, log=print)


def number(image: str) -> int:
    return int(image)


def test_the_errors_are_of_food_volume_against_the_measured_one_at_both_scales(published, medata, make_run):
    pairs = shape_pairs(published, "reconstruction", {"train": 1, "heldout": 4})
    # Own scale: 10 % over, 30 % under, 20 % over and right. True scale: 5 % under each.
    own = [44, 28, 48, 40]
    medata.rows = lambda image, depth: [("unknown_food", own[number(image)], 38, 40)]
    found = figures_of(make_run("run", "reconstruction", pairs))
    assert found["set"] == "pairs-heldout"
    figures = found["figures"]
    assert figures["own_scale_mean_absolute_error"] == {"value": pytest.approx(15), "images": 4}
    assert figures["own_scale_mean_signed_error"] == {"value": pytest.approx(0), "images": 4}
    assert figures["true_scale_mean_absolute_error"] == {"value": pytest.approx(5), "images": 4}
    assert figures["true_scale_mean_signed_error"] == {"value": pytest.approx(-5), "images": 4}


def test_an_images_volume_is_all_its_foods_and_a_food_with_no_measured_volume_is_left_out(
    published, medata, make_run
):
    pairs = shape_pairs(published, "reconstruction", {"train": 1, "heldout": 2})
    rows = {0: [("white_rice", 30, 30, 20), ("peas", 30, 30, 20)], 1: [("white_rice", 5, 5, 0)]}
    medata.rows = lambda image, depth: rows[number(image)]
    medata.skipped = {"no food in the target": 1}
    found = figures_of(make_run("run", "reconstruction", pairs))
    assert found["figures"]["own_scale_mean_signed_error"] == {"value": pytest.approx(50), "images": 1}
    assert found["skipped"] == {"no food in the target": 1}


def test_a_class_has_figures_from_20_samples_and_not_with_19(published, medata, make_run):
    pairs = shape_pairs(published, "reconstruction", {"train": 1, "heldout": 39})
    medata.rows = lambda image, depth: [("white_rice" if number(image) < 20 else "peas", 30, 50, 40)]
    figures = figures_of(make_run("run", "reconstruction", pairs))["figures"]
    assert figures["white_rice: own_scale_mean_absolute_error"] == {"value": pytest.approx(25), "images": 20}
    assert figures["white_rice: true_scale_mean_signed_error"] == {"value": pytest.approx(25), "images": 20}
    assert not any(name.startswith("peas") for name in figures)


def test_a_completion_model_has_no_figures_at_its_own_scale(published, medata, make_run):
    pairs = shape_pairs(published, "completion", {"train": 1, "heldout": 20})
    medata.rows = lambda image, depth: [("white_rice", 30, 44, 40)]
    figures = figures_of(make_run("run", "completion", pairs))["figures"]
    assert set(figures) == {
        f"{group}true_scale_mean_{sign}_error"
        for group in ("", "plates: ", "white_rice: ")
        for sign in ("absolute", "signed")
    }
    assert figures["true_scale_mean_signed_error"]["value"] == pytest.approx(10)


def test_corpus_pairs_are_reported_apart_from_each_datasets(published, medata, make_run):
    sources = ["plates", "corpus", "scans"]
    pairs = shape_pairs(
        published, "reconstruction", {"train": 1, "heldout": 6}, sources=lambda number: sources[number % 3]
    )
    volumes = {"plates": 44, "corpus": 60, "scans": 36}
    lines = [json.loads(line) for line in (pairs / "images.jsonl").read_text().splitlines()]
    source = {line["file"].split("/")[-1][:3]: line["source"] for line in lines if line["split"] == "heldout"}
    medata.rows = lambda image, depth: [("unknown_food", volumes[source[image]], 40, 40)]
    figures = figures_of(make_run("run", "reconstruction", pairs))["figures"]
    assert figures["plates: own_scale_mean_signed_error"] == {"value": pytest.approx(10), "images": 2}
    assert figures["corpus: own_scale_mean_signed_error"] == {"value": pytest.approx(50), "images": 2}
    assert figures["scans: own_scale_mean_signed_error"] == {"value": pytest.approx(-10), "images": 2}
    assert figures["own_scale_mean_signed_error"] == {"value": pytest.approx(50 / 3), "images": 6}


def test_the_volumes_are_medatas_of_the_depth_images_the_model_gives(published, medata, make_run):
    pairs = shape_pairs(published, "completion", {"train": 1, "heldout": 3})
    run = make_run("run", "completion", pairs)
    figures_of(run)
    (command,) = medata.commands
    assert command[:2] == ["swift", "run"]
    assert command[4:6] == ["medata", "shape-volumes"]
    assert command[command.index("--targets") + 1] == str(pairs / "heldout/targets")
    assert "--checkpoint" not in command
    # Each held-out photo, at the part of the output its square photo covers, as the checkpoint gives it.
    assert {image: depth.shape for image, depth in medata.depths.items()} == dict.fromkeys(
        ("000", "001", "002"), (42, 42)
    )
    assert all(np.isfinite(depth).all() and np.ptp(depth) > 0 for depth in medata.depths.values())


def test_a_leak_stops_the_evaluation_before_anything_is_measured(published, medata, make_run):
    pairs = shape_pairs(published, "completion", {"train": 2, "heldout": 2})
    change(published, pairs, "completion", lambda lines: lines[-1].update(sha256=lines[0]["sha256"]))
    run = make_run("run", "completion", pairs)
    with pytest.raises(Leak, match="1 held-out images were used in training"):
        figures_of(run)
    assert medata.commands == []


def test_two_models_are_reported_side_by_side_with_tolerance_marks(published, medata, make_run, capsys):
    pairs = shape_pairs(published, "reconstruction", {"train": 1, "heldout": 2})
    candidate, incumbent = make_run("new", "reconstruction", pairs), make_run("old", "reconstruction", pairs)
    # The first model measured is the candidate: 5 % and 12.5 % over at the true scale, then 5.5 % and 2.5 %.
    volumes = iter([(44, 42), (44, 45), (48, 42.2), (48, 41)])
    medata.rows = lambda image, depth: [("unknown_food", *next(volumes), 40)]
    arguments = ["--candidate", str(candidate), "--incumbent", str(incumbent), "--set", "pairs-heldout"]
    assert evaluate.main([*arguments, "--device", "cpu"]) == 0

    report = json.loads((candidate / "evaluation.json").read_text())
    assert report["candidate"] == lineage.read_lineage(candidate)["model_version"]
    assert report["incumbent"] == lineage.read_lineage(incumbent)["model_version"]
    rows = {row["figure"]: row for row in report["figures"]}
    row = rows["true_scale_mean_absolute_error"]
    assert (row["images"], row["candidate"], row["incumbent"]) == (2, pytest.approx(8.75), pytest.approx(4))
    assert row["difference"] == pytest.approx(4.75)
    # The set states a tolerance of 1 for this figure and none for the others.
    assert row["mark"] == ""
    assert rows["own_scale_mean_absolute_error"]["mark"] == "tolerance not stated"
    assert rows["plates: true_scale_mean_absolute_error"]["mark"] == ""
    printed = capsys.readouterr().out
    assert "true_scale_mean_absolute_error" in printed and "tolerance not stated" in printed


def test_a_difference_inside_the_tolerance_is_marked(published, medata, make_run):
    pairs = shape_pairs(published, "completion", {"train": 1, "heldout": 1})
    candidate, incumbent = make_run("new", "completion", pairs), make_run("old", "completion", pairs)
    volumes = iter([42, 42.2])
    medata.rows = lambda image, depth: [("unknown_food", 40, next(volumes), 40)]
    arguments = ["--candidate", str(candidate), "--incumbent", str(incumbent), "--set", "pairs-heldout"]
    evaluate.main([*arguments, "--device", "cpu"])
    rows = {row["figure"]: row for row in json.loads((candidate / "evaluation.json").read_text())["figures"]}
    assert rows["true_scale_mean_absolute_error"]["mark"] == "within tolerance"

"""The evaluation: its figures, its leak check and the comparison of two models (5.1, 5.2, 5.4)."""

import json

import numpy as np
import pytest
from PIL import Image

from datasets.datasets import Refused
from datasets.mapping import food_list
from segmenter import archs, evaluate, lineage

torch = pytest.importorskip("torch")

CHANNELS = food_list()["channels"]
BACKGROUND, UNKNOWN, LIQUID = map(CHANNELS.index, ("background", "unknown_food", "unsupported_liquid"))
IGNORED = 255
STEP = 2
"""The red value of a photo that shows channel c is c x STEP."""


class Reader(torch.nn.Module):
    """Reads each pixel's class off the photo, and takes class `wrong` for class `taken_for`."""

    def __init__(self, classes: int):
        super().__init__()
        self.classes = classes
        self.register_buffer("wrong", torch.tensor(-1))
        self.register_buffer("taken_for", torch.tensor(-1))

    def forward(self, images):
        read = ((images[:, 0] * 0.229 + 0.485) * 255 / STEP).round().long()
        read = torch.where(read == self.wrong, self.taken_for, read)
        return torch.nn.functional.one_hot(read, self.classes).permute(0, 3, 1, 2).float() * 10


@pytest.fixture(autouse=True)
def reader(monkeypatch):
    arch = archs.Arch("reader", lambda classes, weights: Reader(classes), lambda model, images: model(images))
    monkeypatch.setitem(archs.ARCHS, "reader", arch)


@pytest.fixture
def make_run(tmp_path, store):
    store.describe_weights("net", [store.write("net.pth", "weights")])

    def make(name: str, prepared, wrong: int = -1, taken_for: int = -1, side: int = 64):
        run = tmp_path / name
        run.mkdir()
        model = Reader(len(CHANNELS))
        model.wrong.fill_(wrong)
        model.taken_for.fill_(taken_for)
        torch.save({"model": model.state_dict()}, run / "checkpoint.pt")
        settings = {"arch": "reader", "target_size": side, "batch_size": 2}
        description = json.loads((prepared / "prepared.json").read_text())
        built = lineage.build_lineage(
            run / "checkpoint.pt", prepared=description, weights="net", settings=settings, code_commit="abc"
        )
        lineage.write_lineage(run, built)
        return run

    return make


@pytest.fixture
def table(kitchen):
    """A prepared set `table` whose held-out photos show the labels they are given, with a held-out set of the
    same name."""

    def lay(labels: list[np.ndarray], shown: list[np.ndarray] | None = None, **members):
        masks = {"train": [np.full((64, 64), 1)], "heldout": labels}
        counts = {split: len(images) for split, images in masks.items()}
        folder = kitchen.prepare("table", counts, mask=lambda split, number: masks[split][number])
        for number, classes in enumerate(shown or labels):
            photo = np.zeros((*classes.shape, 3), dtype=np.uint8)
            photo[:, :, 0] = classes * STEP
            Image.fromarray(photo).save(folder / f"heldout/images/{number:03}.png")
        kitchen.hold_out("table", folder, **members)
        return folder

    return lay


def plate(*foods: int, side: int = 64) -> np.ndarray:
    """Background with a band of 16 rows for each food."""
    labels = np.full((side, side), BACKGROUND)
    for number, food in enumerate(foods):
        labels[16 * number : 16 * (number + 1)] = food
    return labels


def run_evaluation(run, set_id="table"):
    return evaluate.evaluate(run, set_id, device="cpu", workers=0, log=print)


# Figures


def test_a_model_that_reads_every_pixel_right_scores_one(table, make_run):
    found = run_evaluation(make_run("a", table([plate(1, 2), plate(2, UNKNOWN)])))
    assert found["set"] == "table"
    assert found["food_iou"] == {"value": 1.0, "images": 2}
    assert found["mean_iou"] == {"value": 1.0, "images": 2}
    assert found["region_iou"]["value"] == found["boundary_f2"]["value"] == 1.0


def test_the_mean_is_over_the_foods_present_and_the_food_figure_over_all_that_is_food(table, make_run):
    # Class 1 is read as class 2, which has as many pixels: 1 scores 0 and 2 scores a half.
    folder = table([plate(1, 2, UNKNOWN), plate(LIQUID, 3)])
    found = run_evaluation(make_run("a", folder, wrong=1, taken_for=2))
    assert found["mean_iou"]["value"] == pytest.approx((0 + 0.5 + 1) / 3)
    assert found["food_iou"]["value"] == 1.0
    # A food read as an unsupported liquid is no longer food: a third of one image's food is missed.
    found = run_evaluation(make_run("b", folder, wrong=1, taken_for=LIQUID))
    # The figure is taken at 513 pixels a side, where a band of the photo is not a whole number of rows.
    assert found["food_iou"]["value"] == pytest.approx((2 / 3 + 1) / 2, abs=1e-3)


def test_a_predicted_class_with_no_held_out_image_is_absent_and_not_in_the_mean(table, make_run):
    found = run_evaluation(make_run("a", table([plate(1, 2)]), wrong=2, taken_for=18))
    assert found["mean_iou"]["value"] == pytest.approx((1 + 0) / 2)
    assert "baked_beans" in found["absent"]


def test_a_class_has_a_row_from_20_images_and_absent_ones_are_listed(table, make_run):
    labels = [plate(1, 2, UNKNOWN) for _ in range(19)] + [plate(1, 3)]
    found = run_evaluation(make_run("a", table(labels)))
    assert found["class_iou"] == {"brown_rice": {"value": 1.0, "images": 20}}
    assert "white_rice" in found["absent"] and "unsupported_liquid" in found["absent"]
    assert {"brown_rice", "pasta", "white_bread", "unknown_food", "background"}.isdisjoint(found["absent"])
    assert len(found["absent"]) == len(CHANNELS) - 5


def test_a_label_left_out_counts_nowhere(table, make_run):
    labels = plate(1, IGNORED)
    shown = plate(1, 2)
    found = run_evaluation(make_run("a", table([labels], shown=[shown])))
    assert found["mean_iou"]["value"] == found["food_iou"]["value"] == 1.0
    assert "pasta" in found["absent"]


def test_a_model_is_scored_at_the_side_it_was_trained_at(table, make_run, monkeypatch):
    folder = table([plate(1)])
    seen = []
    images = evaluate.LabelledImages
    monkeypatch.setattr(evaluate, "LabelledImages", lambda *given: seen.append(given[2]) or images(*given))
    run_evaluation(make_run("a", folder, side=96))
    assert seen == [96]


def test_the_food_figures_leave_out_the_padding_of_a_photo_that_is_not_square(table, make_run):
    # The padding is black, which this network reads as white rice: a food, where the label is background.
    labels = plate(1)[:32]
    found = run_evaluation(make_run("a", table([labels])))
    assert found["food_iou"]["value"] == 1.0
    assert found["region_iou"] == {"value": 1.0, "images": 1, "regions": 1}


# Leaks


def spread(bits: int) -> str:
    """A difference hash with this many bits set."""
    return f"{(1 << bits) - 1:016x}"


@pytest.mark.parametrize("bits, leaks", [(0, True), (5, True), (6, False), (64, False)])
def test_an_image_within_5_bits_of_a_training_image_is_a_leak(bits, leaks):
    training = [
        {"file": "train/images/far.jpg", "sha256": "aa", "difference_hash": "f" * 16},
        {"file": "train/images/near.jpg", "sha256": "bb", "difference_hash": spread(0)},
    ]
    image = {"file": "heldout/images/x.jpg", "sha256": "cc", "difference_hash": spread(bits)}
    if bits == 64:
        training = training[1:]
    expected = {"heldout": image["file"], "training": "train/images/near.jpg", "distance": bits}
    assert evaluate.find_leaks([image], training) == ([expected] if leaks else [])


def test_the_same_file_is_a_leak_whatever_its_hash():
    training = [{"file": "train/images/a.jpg", "sha256": "aa", "difference_hash": "0" * 16}]
    image = {"file": "heldout/images/b.jpg", "sha256": "aa", "difference_hash": "f" * 16}
    assert evaluate.find_leaks([image], training) == [
        {"heldout": "heldout/images/b.jpg", "training": "train/images/a.jpg", "distance": 64}
    ]


def test_a_leak_stops_the_evaluation_naming_both_images_before_anything_is_scored(
    table, make_run, kitchen, monkeypatch
):
    folder = table([plate(1), plate(2)])

    def copy(lines):
        lines[2]["difference_hash"] = lines[0]["difference_hash"]

    kitchen.change(folder, copy)
    kitchen.hold_out("table", folder)
    run = make_run("a", folder)
    monkeypatch.setattr(evaluate, "score", lambda *given, **named: pytest.fail("scored"))
    with pytest.raises(evaluate.Leak) as raised:
        evaluate.main(["--candidate", str(run), "--set", "table", "--device", "cpu", "--workers", "0"])
    assert "heldout/images/001.png is train/images/000.png" in str(raised.value)


def test_the_training_images_are_those_of_the_set_the_model_names(table, make_run, kitchen):
    """A model trained on another prepared set is checked against that one's training images."""
    folder = table([plate(1)])
    other = kitchen.prepare("other", {"train": 2})
    held = json.loads((folder / "images.jsonl").read_text().splitlines()[1])
    kitchen.change(other, lambda lines: lines[1].update(sha256=held["sha256"]))
    with pytest.raises(evaluate.Leak, match="train/images/001.png"):
        run_evaluation(make_run("a", other))


def test_a_prepared_set_changed_since_training_is_refused(table, make_run, kitchen):
    folder = table([plate(1)])
    other = kitchen.prepare("other", {"train": 2})
    run = make_run("a", other)
    kitchen.change(other, lambda lines: lines.pop())
    with pytest.raises(Refused, match="no longer the set"):
        run_evaluation(run)
    assert folder.is_dir()


# Two models


def test_two_models_are_reported_side_by_side_and_the_exit_status_is_0(table, make_run, capsys, tmp_path):
    folder = table([plate(1, 2) for _ in range(20)], tolerance={"mean_iou": 0.6})
    better, worse = make_run("better", folder), make_run("worse", folder, wrong=2, taken_for=BACKGROUND)
    arguments = ["--set", "table", "--device", "cpu", "--workers", "0"]
    out = tmp_path / "report.json"
    given = ["--candidate", str(worse), "--incumbent", str(better), *arguments, "--out", str(out)]
    assert evaluate.main(given) == 0

    report = json.loads(out.read_text())
    assert report["candidate"] == lineage.read_lineage(worse)["model_version"]
    assert report["incumbent"] == lineage.read_lineage(better)["model_version"]
    rows = {row["figure"]: row for row in report["figures"]}
    assert rows["mean_iou"] == {
        "figure": "mean_iou",
        "images": 20,
        "candidate": 0.5,
        "incumbent": 1.0,
        "difference": -0.5,
        "mark": "within tolerance",
    }
    assert rows["pasta"]["difference"] == -1.0
    assert rows["pasta"]["mark"] == rows["food_iou"]["mark"] == "tolerance not stated"
    printed = capsys.readouterr().out
    assert "within tolerance" in printed and "-0.5000" in printed and "absent: white_rice" in printed


def test_a_difference_at_the_tolerance_is_not_within_it():
    assert evaluate.mark(0.02, 0.025) == evaluate.mark(-0.02, 0.025) == "within tolerance"
    assert evaluate.mark(0.025, 0.025) == evaluate.mark(-0.03, 0.025) == ""
    assert evaluate.mark(0.0, None) == "tolerance not stated"


def test_one_model_is_reported_alone_beside_its_checkpoint(table, make_run):
    run = make_run("a", table([plate(1)]))
    assert (
        evaluate.main(["--candidate", str(run), "--set", "table", "--device", "cpu", "--workers", "0"]) == 0
    )
    report = json.loads((run / "evaluation.json").read_text())
    assert "incumbent" not in report
    assert set(report["figures"][0]) == {"figure", "images", "candidate"}

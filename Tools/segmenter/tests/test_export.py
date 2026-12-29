"""The segmenter's export: its checks, its report, and the package against what the app reads
(requirements 4.1 to 4.5; specs/estimation/design.md, Segmenter)."""

import json

import numpy as np
import pytest
from PIL import Image

from datasets.datasets import Refused
from segmenter import archs, export, lineage
from segmenter.prepared import FOOD_LIST as FOOD_LIST_FILE
from segmenter.prepared import image_list_sha256

SIDE = 16
FOOD_LIST = json.loads(FOOD_LIST_FILE.read_text())
CHANNELS = FOOD_LIST["channels"]
MEAN, DEVIATION = np.array([0.485, 0.456, 0.406]), np.array([0.229, 0.224, 0.225])


# The photo as the app's `Letterbox` prepares it


def grey(*rows: list[int]) -> Image.Image:
    return Image.fromarray(np.repeat(np.array(rows, dtype=np.uint8)[:, :, None], 3, axis=2))


def pixels(tensor: np.ndarray) -> np.ndarray:
    """The 0 to 255 values of a prepared photo, height by width by channel."""
    return (tensor[0].transpose(1, 2, 0) * DEVIATION + MEAN) * 255


def test_a_photo_is_scaled_to_fit_at_the_top_left_with_black_elsewhere():
    prepared = export.letterbox(grey([0, 100, 200, 60], [0, 100, 200, 60]), 2)
    assert prepared.shape == (1, 3, 2, 2)
    assert prepared.dtype == np.float32
    np.testing.assert_allclose(pixels(prepared)[:, :, 0], [[50, 130], [0, 0]], atol=1e-3)


def test_the_channels_are_red_green_blue():
    prepared = export.letterbox(Image.new("RGB", (4, 4), (10, 20, 30)), 4)
    np.testing.assert_allclose(pixels(prepared)[2, 3], [10, 20, 30], atol=1e-3)


def test_a_photo_smaller_than_the_side_is_enlarged_with_its_edges_repeated():
    prepared = export.letterbox(grey([0, 100], [0, 100]), 4)
    np.testing.assert_allclose(pixels(prepared)[0, :, 0], [0, 25, 75, 100], atol=1e-3)


def test_a_length_that_ends_in_a_half_is_rounded_up_as_the_app_rounds_it():
    # 5 rows of 10 columns at a side of 5 are 2.5 rows.
    white = pixels(export.letterbox(Image.new("RGB", (10, 5), "white"), 5))[:, 0, 0]
    np.testing.assert_allclose(white, [255, 255, 255, 0, 0], atol=1e-3)


# The agreement of the two models


def test_agreement_counts_pixels_of_the_same_class_and_takes_the_largest_difference():
    first = np.zeros((1, 3, 2, 2), dtype=np.float32)
    first[0, 1] = 1
    second = first.copy()
    second[0, 2, 0, 0] = 3
    assert export.agreement([(first, first), (first, second)]) == (7 / 8, 3.0)


def test_a_score_that_is_not_a_number_in_any_image_is_carried_into_the_difference():
    scores = np.zeros((1, 3, 2, 2), dtype=np.float32)
    broken = scores.copy()
    broken[0, 0, 0, 0] = np.nan
    _, difference = export.agreement([(scores, scores), (scores, broken), (scores, scores)])
    assert np.isnan(difference)


PASSING = {
    "channels": len(CHANNELS),
    "channels_expected": len(CHANNELS),
    "pixel_agreement": 0.9901,
    "max_score_difference": 0.4999,
}


@pytest.mark.parametrize(
    ("figures", "failures"),
    [
        ({}, 0),
        ({"channels": len(CHANNELS) - 1}, 1),
        ({"channels": 37}, 1),
        ({"pixel_agreement": 0.99}, 1),
        ({"max_score_difference": 0.5}, 1),
        ({"max_score_difference": float("nan")}, 1),
        ({"channels": len(CHANNELS) - 1, "pixel_agreement": 0.5, "max_score_difference": 4.0}, 3),
    ],
)
def test_a_figure_at_its_bound_fails(figures, failures):
    assert len(export.failures_of(PASSING | figures)) == failures


# A whole export of a small network


@pytest.fixture
def run(kitchen, store, tmp_path, monkeypatch):
    """A run directory whose network is one convolution, and `plates-reference`, a reference set of two of
    the three held-out images of its prepared set."""
    torch = pytest.importorskip("torch")

    def network(classes: int, weights=None):
        return torch.nn.Conv2d(3, classes, 3, padding=1)

    monkeypatch.setitem(archs.ARCHS, "tiny", archs.Arch("tiny", network, lambda model, images: model(images)))

    prepared = kitchen.prepare("plates-1", {"train": 1, "heldout": 3})
    images = [json.loads(line) for line in (prepared / "images.jsonl").read_text().splitlines()]
    chosen = [images[1], images[3]]
    kitchen.hold_out(
        "plates-reference",
        prepared,
        role="reference",
        images=2,
        images_sha256=image_list_sha256(chosen),
        image_checksums=[image["sha256"] for image in chosen],
    )
    store.describe_weights("net", [store.write("net.pth", "weights")], licence="CC BY 4.0")
    folder = tmp_path / "run"
    folder.mkdir()

    def make(channels=CHANNELS):
        torch.manual_seed(0)
        checkpoint = {"model": network(len(channels)).state_dict(), "channels": channels, "settings": {}}
        torch.save(checkpoint, folder / "checkpoint.pt")
        described = json.loads((prepared / "prepared.json").read_text())
        settings = {"arch": "tiny", "target_size": SIDE}
        written = lineage.build_lineage(
            folder / "checkpoint.pt", prepared=described, weights="net", settings=settings, code_commit="abc"
        )
        lineage.write_lineage(folder, written)
        return folder

    return make


def report_of(folder, name="export") -> dict:
    return json.loads((folder / name / "export.json").read_text())


def test_an_export_that_agrees_passes_with_every_figure_reported(run):
    folder = run()
    assert export.main(["--run", str(folder), "--reference-set", "plates-reference"]) == 0

    weights = folder / "export/Segmenter.mlpackage/Data/com.apple.CoreML/weights/weight.bin"
    report = report_of(folder)
    assert report.pop("pixel_agreement") > 0.99
    assert 0 < report.pop("max_score_difference") < 0.5
    assert report == {
        "model_version": lineage.file_sha256(folder / "checkpoint.pt")[:12],
        "food_list_version": FOOD_LIST["version"],
        "weights_sha256": lineage.file_sha256(weights),
        "weights_bytes": weights.stat().st_size,
        "channels": len(CHANNELS),
        "channels_expected": len(CHANNELS),
        "reference_set": "plates-reference",
        "failures": [],
        "passed": True,
    }


def test_the_package_is_what_the_app_reads(run):
    import coremltools as ct

    folder = run()
    export.export(folder, "plates-reference")
    spec = ct.utils.load_spec(str(folder / "export/Segmenter.mlpackage"))

    half = ct.proto.FeatureTypes_pb2.ArrayFeatureType.FLOAT16
    (given,), (answered,) = spec.description.input, spec.description.output
    assert list(given.type.multiArrayType.shape) == [1, 3, SIDE, SIDE]
    assert given.type.multiArrayType.dataType == half
    assert list(answered.type.multiArrayType.shape) == [1, len(CHANNELS), SIDE, SIDE]
    assert answered.type.multiArrayType.dataType == half

    written = json.loads((folder / "lineage.json").read_text())
    metadata = dict(spec.description.metadata.userDefined)
    assert metadata["medata.modelVersion"] == written["model_version"]
    assert metadata["medata.foodListVersion"] == FOOD_LIST["version"]
    assert json.loads(metadata["medata.licenceRecord"]) == written["licence"]


def test_the_weights_are_32_bit(run):
    folder = run()
    report = export.export(folder, "plates-reference")
    parameters = len(CHANNELS) * (3 * 3 * 3 + 1)
    # The file has a header, and each tensor begins on a 64-byte boundary.
    assert 4 * parameters <= report["weights_bytes"] < 4 * parameters + 512


def test_the_models_are_compared_on_the_images_the_reference_set_names(run, store, monkeypatch):
    given, seen = export.letterbox, []
    monkeypatch.setattr(
        export, "letterbox", lambda photo, side: seen.append(photo.filename) or given(photo, side)
    )
    export.export(run(), "plates-reference")
    folder = store.data / "prepared/plates-1/heldout/images"
    assert seen == [str(folder / "000.png"), str(folder / "002.png")]


def test_a_reference_set_that_is_not_the_one_described_is_refused_before_anything_is_converted(run, kitchen):
    folder = run()
    kitchen.hold_out("changed", kitchen.data / "prepared/plates-1", role="reference", image_checksums=["ee"])
    with pytest.raises(Refused, match="changed"):
        export.export(folder, "changed")
    assert not (folder / "export").exists()


def test_another_number_of_classes_fails_and_is_reported(run, capsys):
    folder = run(CHANNELS[:-1])
    assert export.main(["--run", str(folder), "--reference-set", "plates-reference"]) == 1
    report = report_of(folder, "export-unpassed")
    assert (report["channels"], report["channels_expected"], report["passed"]) == (
        len(CHANNELS) - 1,
        len(CHANNELS),
        False,
    )
    assert len(report["failures"]) == 1
    assert report["failures"][0] in capsys.readouterr().out
    # The other figures are there too.
    assert report["pixel_agreement"] > 0.99
    assert report["weights_bytes"] > 0


def test_models_that_disagree_fail_and_the_report_says_by_how_much(run, monkeypatch):
    given = export.package_scores
    monkeypatch.setattr(export, "package_scores", lambda *arguments: given(*arguments) + 0.75)
    folder = run()
    assert export.main(["--run", str(folder), "--reference-set", "plates-reference"]) == 1
    report = report_of(folder, "export-unpassed")
    assert report["passed"] is False
    assert report["max_score_difference"] == pytest.approx(0.75, abs=0.05)
    assert len(report["failures"]) == 1


def test_a_checkpoint_other_than_the_one_the_lineage_names_is_refused_before_anything_is_converted(
    run, monkeypatch
):
    folder = run()
    with (folder / "checkpoint.pt").open("ab") as checkpoint:
        checkpoint.write(b"changed")
    monkeypatch.setattr(export, "convert", lambda *_: pytest.fail("converted"))
    with pytest.raises(Refused, match="its lineage names"):
        export.export(folder, "plates-reference")
    assert not (folder / "export").exists()


def test_an_export_that_breaks_off_leaves_the_last_one_that_passed(run, monkeypatch):
    folder = run()
    passed = export.export(folder, "plates-reference")

    def broken(*_, **__):
        raise RuntimeError("no such operator")

    monkeypatch.setattr(export, "convert", broken)
    with pytest.raises(RuntimeError):
        export.export(folder, "plates-reference")
    assert report_of(folder) == passed
    assert (folder / "export/Segmenter.mlpackage").is_dir()


def test_an_export_that_fails_leaves_the_last_one_that_passed_and_its_own_report(run, monkeypatch):
    folder = run()
    passed = export.export(folder, "plates-reference")
    given = export.package_scores
    with monkeypatch.context() as patch:
        patch.setattr(export, "package_scores", lambda *arguments: given(*arguments) + 0.75)
        failed = export.export(folder, "plates-reference")
    assert report_of(folder) == passed
    assert (folder / "export/Segmenter.mlpackage").is_dir()
    assert report_of(folder, "export-unpassed") == failed
    assert failed["passed"] is False

    # One that passes takes its place and leaves no failed one beside it.
    export.export(folder, "plates-reference")
    assert not (folder / "export-unpassed").exists()

"""The shape models' export: its checks, its report, and the package against what the app reads
(requirements 16.2, 16.3 and 16.13; specs/estimation/design.md, Shape models)."""

import json
import shutil
from pathlib import Path
from types import SimpleNamespace

import coremltools as ct
import numpy as np
import pytest
import torch
import transformers
from coremltools.proto import MIL_pb2
from depth_pro_2 import DepthPro2
from depth_pro_2.model import to_normalized_tensor
from PIL import Image

from datasets import datasets
from datasets.datasets import Refused
from datasets.licence import record
from segmenter import lineage
from segmenter.prepared import image_list_sha256
from segmenter.tests.conftest import CHANNELS, Kitchen, store
from shape import export, networks
from shape.tensors import read_tensors, write_tensors

__all__ = ["store"]

SIZES = {"completion": (56, 42), "reconstruction": (64, 48)}
REFERENCE = "pairs-reference"
IMAGES = ["000", "002"]


# Two small networks of the published ones' classes


def completion_network() -> torch.nn.Module:
    backbone = transformers.Dinov2Config(
        hidden_size=12,
        num_attention_heads=2,
        num_hidden_layers=4,
        image_size=70,
        patch_size=14,
        out_indices=[1, 2, 3, 4],
        reshape_hidden_states=False,
    )
    config = transformers.PromptDepthAnythingConfig(
        backbone_config=backbone,
        fusion_hidden_size=8,
        head_hidden_size=4,
        neck_hidden_sizes=[4, 8, 8, 8],
        reassemble_hidden_size=12,
        depth_estimation_type="metric",
        max_depth=1,
    )
    network = transformers.PromptDepthAnythingForDepthEstimation(config).eval()
    # Untrained, it gives every pixel the same distance.
    for layer in network.modules():
        if isinstance(layer, torch.nn.Conv2d | torch.nn.ConvTranspose2d):
            torch.nn.init.kaiming_normal_(layer.weight)
    with torch.no_grad():
        network.head.conv3.weight.mul_(0.02)
    return network


def reconstruction_network() -> torch.nn.Module:
    vit = {
        "model_type": "dinov2",
        "hidden_size": 16,
        "num_attention_heads": 2,
        "num_hidden_layers": 2,
        "image_size": 16,
        "patch_size": 4,
        "use_mask_token": False,
    }
    config = transformers.DepthProConfig(
        patch_size=16,
        image_model_config=vit,
        patch_model_config=vit,
        fov_model_config=vit,
        use_fov_model=True,
        fusion_hidden_size=16,
        intermediate_hook_ids=[1, 0],
        merge_padding_value=2,
        intermediate_feature_dims=[16, 16],
        scaled_images_feature_dims=[16, 16, 8],
        num_fov_head_layers=1,
    )
    network = transformers.DepthProForDepthEstimation(config).eval()
    # Untrained, it gives distances up to infinity. These are an inverse near 2.5 and a view near 60 degrees.
    with torch.no_grad():
        network.head.layers[4].weight.mul_(0.001)
        network.head.layers[4].bias.fill_(2.5)
        network.fov_model.head.layers[-1].bias.fill_(60)
    return network


NETWORKS = {"completion": completion_network, "reconstruction": reconstruction_network}
PREPARATIONS = {
    "completion": {
        "image_mean": [0.485, 0.456, 0.406],
        "image_std": [0.229, 0.224, 0.225],
        "size": {"height": 42, "width": 42},
        "ensure_multiple_of": 14,
        "keep_aspect_ratio": True,
        "prompt_scale_to_meter": 0.001,
    },
    "reconstruction": {"image_mean": 0.5, "image_std": 0.5, "size": {"height": 64, "width": 64}},
}


@pytest.fixture(scope="module")
def saved(tmp_path_factory) -> Path:
    """The two networks as their publishers' files."""
    folder = tmp_path_factory.mktemp("networks")
    for kind, build in NETWORKS.items():
        torch.manual_seed(0)
        build().save_pretrained(folder / kind)
        (folder / kind / "preprocessor_config.json").write_text(json.dumps(PREPARATIONS[kind]))
    return folder


@pytest.fixture
def published(store, saved, monkeypatch):
    """The networks as described weights, `tiny_completion` and `tiny_reconstruction`."""
    monkeypatch.setattr(networks, "SIZE", SIZES)
    for kind in NETWORKS:
        shutil.copytree(saved / kind, store.data / kind)
        names = ["config.json", "model.safetensors", "preprocessor_config.json"]
        files = [
            {
                "path": f"{kind}/{name}",
                "bytes": (store.data / kind / name).stat().st_size,
                "sha256": lineage.file_sha256(store.data / kind / name),
            }
            for name in names
        ]
        store.describe_weights(f"tiny_{kind}", files, licence="Apache 2.0")
        assert datasets.verify(f"tiny_{kind}") == 0
    return store


@pytest.fixture
def depth_pro_2(published, monkeypatch) -> str:
    """The smallest Depth Pro 2 as described weights, with a decoder smaller still."""
    monkeypatch.setattr(networks, "SIZE_2", (64, 32))
    torch.manual_seed(0)
    network = DepthPro2("vit_small_patch16_dinov3", (2, 5, 8, 11), (5, 7, 9, 11), (8, 8, 8, 8), 8, fov=False)
    # Untrained, it gives distances up to infinity. These are an inverse near 2.5.
    with torch.no_grad():
        network.head[4].weight.mul_(0.1)
        network.head[4].bias.fill_(2.5)
    folder = published.data / "second"
    network.save_pretrained(folder)
    files = [
        {
            "path": f"second/{name}",
            "bytes": (folder / name).stat().st_size,
            "sha256": lineage.file_sha256(folder / name),
        }
        for name in ("config.json", "model.safetensors")
    ]
    published.describe_weights("tiny_second", files, licence="Apache 2.0")
    assert datasets.verify("tiny_second") == 0
    return "tiny_second"


def random_gaps(shape: tuple[int, int]) -> np.ndarray:
    return np.random.default_rng(3).random(shape) < 0.3


@pytest.fixture
def pairs(published) -> Path:
    """A prepared set of square photos with `pairs-reference`, a reference set of two of its three held-out
    pairs. Each shows a surface 400 mm away with a food 50 mm high on it. The last has gaps."""
    kitchen = Kitchen(published)
    published.describe("plates", [], licence="CC BY 4.0", version="2")
    prepared = kitchen.prepare("pairs-1", {"train": 1, "heldout": 3})
    (prepared / "heldout/targets").mkdir()
    for number in range(3):
        depth = np.full((192, 256), 0.4, dtype=np.float32)
        depth[80:110, 100:150] = 0.35
        coarse = depth.copy()
        if number == 2:
            coarse[random_gaps(depth.shape)] = 0
            coarse[85:100, 110:140] = 0
        food = np.where(depth < 0.4, CHANNELS.index("unknown_food"), CHANNELS.index("background"))
        target = {
            "depth": depth,
            "readings": np.ones_like(depth, dtype=np.uint8),
            "food": food.astype(np.uint8),
            "plane": np.array([0, 0, -1, 0.4], dtype=np.float32),
            "lens": np.array([240, 240, 128, 96], dtype=np.float32),
            "coarse": coarse,
        }
        write_tensors(prepared / f"heldout/targets/{number:03}.tensors", target)
    images = [json.loads(line) for line in (prepared / "images.jsonl").read_text().splitlines()]
    chosen = [images[1], images[3]]
    kitchen.hold_out(
        REFERENCE,
        prepared,
        role="reference",
        images=2,
        images_sha256=image_list_sha256(chosen),
        image_checksums=[image["sha256"] for image in chosen],
    )
    return prepared


class Tool:
    """In the place of `medata`: takes a depth image's mean in centimetres for its volume, half of it for each
    of two foods, and finds 40 and 20 cm³ in every target."""

    def __init__(self):
        self.command: list[str] = []
        self.depths: dict[str, dict[str, np.ndarray]] = {}
        self.change = lambda rows: rows

    def run(self, command: list[str], check: bool) -> None:
        assert check
        self.command = command
        given = dict(zip(command, command[1:], strict=False))
        folders = {name: Path(given[f"--{name}"]) for name in ("predictions", "checkpoint")}
        self.depths = {
            name: {file.stem: read_tensors(file)["depth"] for file in sorted(folder.iterdir())}
            for name, folder in folders.items()
        }
        rows, foods = [], []
        for image, depth in self.depths["predictions"].items():
            volume, original = (float(d.mean()) * 100 for d in (depth, self.depths["checkpoint"][image]))
            agrees = "yes" if abs(volume - original) <= 0.02 * original else "no"
            row = {"image": image, "volume_cm3": volume, "checkpoint_volume_cm3": original, "agrees": agrees}
            rows.append(row)
            foods += [
                {"image": image, "volume_cm3": volume / 2, "target_volume_cm3": own} for own in (40, 20)
            ]
        content = {"volumes": foods, "agreement": self.change(rows)}
        Path(given["--out"]).write_text(json.dumps(content))


@pytest.fixture
def tool(monkeypatch) -> Tool:
    tool = Tool()
    monkeypatch.setattr(export, "subprocess", tool)
    return tool


def run(kind: str, *arguments: str) -> int:
    return export.main(["--kind", kind, "--reference-set", REFERENCE, *arguments])


def run_published(kind: str, *arguments: str) -> int:
    return run(kind, "--published", f"tiny_{kind}", *arguments)


def report_of(folder: Path, name="export") -> dict:
    return json.loads((folder / name / "export.json").read_text())


def spec_of(folder: Path, kind: str):
    return ct.utils.load_spec(str(folder / "export" / export.FILES[kind]))


HALF, WHOLE = (getattr(ct.proto.FeatureTypes_pb2.ArrayFeatureType, name) for name in ("FLOAT16", "FLOAT32"))


def form_of(features) -> dict:
    """Each input or output by name: an image's width and height, or an array's shape and type."""
    forms = {}
    for feature in features:
        if feature.type.HasField("imageType"):
            image = feature.type.imageType
            assert image.colorSpace == ct.proto.FeatureTypes_pb2.ImageFeatureType.RGB
            forms[feature.name] = (image.width, image.height)
        else:
            array = feature.type.multiArrayType
            forms[feature.name] = (list(array.shape), array.dataType)
    return forms


# A whole export of each network


def test_the_completion_model_as_published_is_what_the_app_reads(pairs, tool, published):
    assert run_published("completion") == 0

    folder = published.data / "tiny_completion"
    description = spec_of(folder, "completion").description
    # In 16 bits a flat surface 350 mm away is 0.1 mm farther at every pixel, and a thin food 3 % larger.
    assert form_of(description.input) == {"image": (56, 42), "prompt": ([1, 1, 192, 256], WHOLE)}
    assert form_of(description.output) == {"depth": ([1, 42, 56], WHOLE)}

    weights = lineage.file_sha256(published.data / "completion/model.safetensors")
    metadata = dict(description.metadata.userDefined)
    assert metadata["medata.modelVersion"] == weights[:12]
    assert json.loads(metadata["medata.licenceRecord"]) == record(["tiny_completion"])
    assert "medata.scaleThreshold" not in metadata


@pytest.mark.parametrize(
    ("kind", "bits"), [("completion", MIL_pb2.FLOAT32), ("reconstruction", MIL_pb2.FLOAT16)]
)
def test_the_completion_model_works_in_32_bits_and_the_reconstruction_model_in_16(
    published, tmp_path, kind, bits
):
    # The CPU, which the completion model runs on, gets the least and greatest of a 16-bit map wrong.
    network = networks.load(kind, f"tiny_{kind}", SIZES[kind])
    export.write_package(tmp_path / "Model.mlpackage", network, kind, SIZES[kind], {})
    spec = ct.utils.load_spec(str(tmp_path / "Model.mlpackage"))
    (block,) = spec.mlProgram.functions["main"].block_specializations.values()
    types = {operation.type: operation.outputs[0].type.tensorType.dataType for operation in block.operations}
    assert types["conv"] == bits
    if kind == "completion":
        assert types["reduce_min"] == types["reduce_max"] == bits


def test_a_flat_surface_is_as_far_in_the_package_as_in_the_network(published, tmp_path):
    # 0.35 is not a 16-bit number: the nearest is 0.1 mm farther.
    form = networks.load("completion", "tiny_completion", SIZES["completion"])
    form.network = Scaling()
    export.write_package(tmp_path / "Model.mlpackage", form, "completion", SIZES["completion"], {})
    package = export.open_package(tmp_path / "Model.mlpackage", export.UNITS["completion"])
    flat = np.full(export.PROMPT, 0.35, dtype=np.float32)
    flat[..., 80:110, 100:150] = 0.345
    depth = export.package_depth(package, {"image": PHOTO, "prompt": flat})
    np.testing.assert_allclose(depth[0], flat[0, 0], atol=1e-6)


def test_the_reconstruction_model_as_published_is_what_the_app_reads(pairs, tool, published):
    assert run_published("reconstruction") == 0

    folder = published.data / "tiny_reconstruction"
    description = spec_of(folder, "reconstruction").description
    assert form_of(description.input) == {"image": (64, 48), "focal": ([1], WHOLE)}
    depth, reliability = form_of(description.output).values()
    assert list(form_of(description.output)) == ["depth", "reliability"]
    assert (depth[0][0], depth[1], reliability) == (1, HALF, ([1], HALF))

    weights = lineage.file_sha256(published.data / "reconstruction/model.safetensors")
    metadata = dict(description.metadata.userDefined)
    assert metadata["medata.modelVersion"] == weights[:12]
    assert json.loads(metadata["medata.licenceRecord"]) == record(["tiny_reconstruction"])
    # No capture reaches 2.
    assert float(metadata["medata.scaleThreshold"]) == 2
    assert report_of(folder)["scale_threshold"] == 2


def test_depth_pro_2_as_published_is_what_the_app_reads(pairs, tool, published, depth_pro_2):
    assert run("reconstruction", "--published", depth_pro_2) == 0
    folder = published.data / depth_pro_2
    description = spec_of(folder, "reconstruction").description
    assert form_of(description.input) == {"image": (64, 32), "focal": ([1], WHOLE)}
    # 16 bits do not hold its largest values.
    assert form_of(description.output) == {"depth": ([1, 32, 64], WHOLE), "reliability": ([1], WHOLE)}
    assert float(dict(description.metadata.userDefined)["medata.scaleThreshold"]) == 2

    package = export.open_package(folder / "export" / export.FILES["reconstruction"], "CPU_ONLY")
    form = networks.load("reconstruction", depth_pro_2, (64, 32))
    given = {"image": np.array(Image.fromarray(PHOTO).resize((64, 32))), "focal": np.array([50], np.float32)}
    depth = export.package_depth(package, given)
    np.testing.assert_allclose(depth, export.network_depth(form, given), rtol=1e-4)
    # As its publisher has it: the focal length over the width and the inverse.
    published_depth = form.network.infer(to_normalized_tensor(given["image"], torch.device("cpu")), f_px=50)
    np.testing.assert_allclose(depth[0], published_depth["depth"], rtol=1e-4)
    answer = package.predict(given | {"image": Image.fromarray(given["image"])})
    assert float(answer["reliability"].reshape(-1)[0]) == 0


def test_depth_pro_2_is_not_trained_and_takes_whole_patches(depth_pro_2):
    with pytest.raises(Refused, match="not trained here"):
        networks.load("reconstruction", depth_pro_2, (64, 32), to_train=True)
    with pytest.raises(Refused, match="multiple of 32"):
        networks.load("reconstruction", depth_pro_2, (64, 48))


def test_the_report_holds_the_size_of_the_weights_and_every_volume(pairs, tool, published):
    run_published("completion")
    folder = published.data / "tiny_completion"
    weights = folder / "export/DepthCompletion.mlpackage/Data/com.apple.CoreML/weights/weight.bin"
    report = report_of(folder)
    volumes = report.pop("volumes")
    assert [row["image"] for row in volumes] == IMAGES
    # Nothing fails for its distance from the target.
    assert [row["target_volume_cm3"] for row in volumes] == [60, 60]
    errors = [100 * (row["volume_cm3"] / 60 - 1) for row in volumes]
    assert report.pop("mean_absolute_percentage_error") == pytest.approx(np.mean(np.abs(errors)))
    assert report.pop("mean_signed_percentage_error") == pytest.approx(np.mean(errors))
    assert report == {
        "model_version": lineage.file_sha256(published.data / "completion/model.safetensors")[:12],
        "weights_sha256": lineage.file_sha256(weights),
        "weights_bytes": weights.stat().st_size,
        "input_size": "56x42",
        "reference_set": REFERENCE,
        "reference_images": 2,
        "images_that_agree": 2,
        "failures": [],
        "passed": True,
    }


def test_the_volumes_are_measured_by_medata_against_the_checkpoints(pairs, tool):
    run_published("completion")
    assert tool.command[:2] == ["swift", "run"]
    assert tool.command[4:6] == ["medata", "shape-volumes"]
    assert tool.command[tool.command.index("--targets") + 1] == str(pairs / "heldout/targets")
    # Only the reference images, each at the part of the output that its square photo covers.
    for depths in tool.depths.values():
        assert {image: depth.shape for image, depth in depths.items()} == dict.fromkeys(IMAGES, (42, 42))
    for image in IMAGES:
        exported, original = (tool.depths[name][image] for name in ("predictions", "checkpoint"))
        assert np.ptp(original) > 0
        np.testing.assert_allclose(exported, original, atol=0.0005)


@pytest.mark.parametrize(
    ("change", "failure"),
    [
        (lambda rows: [rows[0], rows[1] | {"agrees": "no"}], "002: "),
        (lambda rows: rows[:1], "002: no volume"),
        (lambda rows: [], "000: no volume"),
    ],
    ids=["differs", "has no row", "none has a row"],
)
def test_a_reference_image_that_does_not_agree_fails_and_the_report_says_so(
    pairs, tool, published, capsys, change, failure
):
    tool.change = change
    assert run_published("completion") == 1
    report = report_of(published.data / "tiny_completion", "export-unpassed")
    assert report["passed"] is False
    assert report["failures"][0].startswith(failure)
    assert len(report["failures"]) == 2 - report["images_that_agree"]
    assert report["weights_bytes"] > 0
    assert f"failed: {failure}" in capsys.readouterr().out


def test_a_model_that_gives_other_volumes_fails(pairs, tool, published, monkeypatch):
    given = export.package_depth
    monkeypatch.setattr(export, "package_depth", lambda *arguments: given(*arguments) * 1.05)
    assert run_published("completion") == 1
    assert report_of(published.data / "tiny_completion", "export-unpassed")["images_that_agree"] == 0
    # A first export that fails leaves nothing to bundle.
    assert not (published.data / "tiny_completion/export").exists()


def test_an_export_that_fails_leaves_the_last_one_that_passed_and_its_own_report(pairs, tool, published):
    folder = published.data / "tiny_completion"
    assert run_published("completion") == 0
    passed = report_of(folder)
    tool.change = lambda rows: rows[:1]
    assert run_published("completion") == 1
    assert report_of(folder) == passed
    weights = folder / "export/DepthCompletion.mlpackage/Data/com.apple.CoreML/weights/weight.bin"
    assert lineage.file_sha256(weights) == passed["weights_sha256"]
    assert report_of(folder, "export-unpassed")["failures"] == ["002: no volume to compare"]


def test_an_export_that_breaks_off_leaves_the_last_one_that_passed(pairs, tool, published, monkeypatch):
    run_published("completion")
    passed = report_of(published.data / "tiny_completion")

    def broken(*_):
        raise RuntimeError("no such operator")

    monkeypatch.setattr(export, "write_package", broken)
    with pytest.raises(RuntimeError):
        run_published("completion")
    assert report_of(published.data / "tiny_completion") == passed


def test_the_scale_threshold_is_the_one_medata_reported(pairs, tool, published, tmp_path):
    found = tmp_path / "threshold.json"
    found.write_text(json.dumps({"scale_threshold": [{"threshold": 0.8125, "captures": 40, "share": 0.6}]}))
    run_published("reconstruction", "--scale-threshold", str(found))
    folder = published.data / "tiny_reconstruction"
    metadata = spec_of(folder, "reconstruction").description.metadata.userDefined
    assert float(metadata["medata.scaleThreshold"]) == 0.8125
    assert report_of(folder)["scale_threshold"] == 0.8125


def test_another_input_size_is_the_packages(pairs, tool, published):
    assert run_published("completion", "--input-size", "28x28") == 0
    folder = published.data / "tiny_completion"
    description = spec_of(folder, "completion").description
    assert form_of(description.input)["image"] == (28, 28)
    assert form_of(description.output)["depth"][0] == [1, 28, 28]
    assert report_of(folder)["input_size"] == "28x28"


def test_an_input_that_is_not_whole_patches_is_refused(published):
    with pytest.raises(Refused, match="multiple of 14"):
        networks.load("completion", "tiny_completion", (60, 42))


def test_a_reconstruction_model_with_a_narrower_input_does_less_work(published):
    whole, less = (
        networks.load("reconstruction", "tiny_reconstruction", size) for size in ((64, 48), (32, 24))
    )
    focal = torch.tensor([50.0])
    with torch.no_grad():
        depth, _ = whole(as_input(PHOTO), focal)
        smaller, _ = less(as_input(PHOTO), focal)
    # The same distances at half the size: its patches are 8 pixels wide in place of 16.
    assert (smaller.shape[-1], less.network.config.patch_size) == (depth.shape[-1] // 2, 8)
    assert float(smaller.mean()) == pytest.approx(float(depth.mean()), rel=0.05)


def test_a_width_that_cuts_a_token_is_refused(published):
    with pytest.raises(Refused, match="multiple of 32"):
        networks.load("reconstruction", "tiny_reconstruction", (48, 36))


def test_weights_of_the_other_kind_are_refused(published):
    with pytest.raises(Refused, match="not a completion model"):
        networks.load("completion", "tiny_reconstruction", (56, 42))


def test_a_run_gives_its_own_checkpoint_and_lineage(pairs, tool, tmp_path):
    folder = tmp_path / "run"
    folder.mkdir()
    torch.manual_seed(1)
    network = completion_network()
    with torch.no_grad():
        network.head.conv3.weight.zero_()
        network.head.conv3.bias.fill_(1.5)
    torch.save({"model": network.state_dict()}, folder / "checkpoint.pt")
    written = lineage.build_lineage(
        folder / "checkpoint.pt",
        prepared=json.loads((pairs / "prepared.json").read_text()),
        weights="tiny_completion",
        settings={},
        code_commit="abc",
    )
    lineage.write_lineage(folder, written)

    assert run("completion", "--run", str(folder)) == 0
    metadata = spec_of(folder, "completion").description.metadata.userDefined
    assert metadata["medata.modelVersion"] == written["model_version"]
    assert json.loads(metadata["medata.licenceRecord"]) == written["licence"]
    # The checkpoint's own head: the sigmoid of 1.5 is 0.82 of the way from the nearest to the farthest.
    assert tool.depths["predictions"]["000"].mean() == pytest.approx(0.35 + 0.05 * 0.8176, abs=0.002)


def test_a_trained_reconstruction_model_is_exported_with_its_reliability_head(pairs, tool, tmp_path):
    folder = tmp_path / "run"
    folder.mkdir()
    torch.manual_seed(2)
    form = networks.load("reconstruction", "tiny_reconstruction", SIZES["reconstruction"], to_train=True)
    torch.save(networks.state_of(form), folder / "checkpoint.pt")
    written = lineage.build_lineage(
        folder / "checkpoint.pt",
        prepared=json.loads((pairs / "prepared.json").read_text()),
        weights="tiny_reconstruction",
        settings={"kind": "reconstruction", "input_size": list(SIZES["reconstruction"])},
        code_commit="abc",
    )
    lineage.write_lineage(folder, written)

    assert run("reconstruction", "--run", str(folder)) == 0
    # In 32 bits, where the published model's package is in 16.
    output = form_of(spec_of(folder, "reconstruction").description.output)
    assert {kind for _, kind in output.values()} == {WHOLE}
    # With the reliability its head gives.
    package = export.open_package(folder / "export" / export.FILES["reconstruction"], "CPU_ONLY")
    photo = np.random.default_rng(4).integers(0, 256, (48, 64, 3), dtype=np.uint8)
    given = {"image": Image.fromarray(photo), "focal": np.array([40], dtype=np.float32)}
    with torch.no_grad():
        _, expected = form(as_input(photo), torch.tensor([40.0]))
    assert 0 < float(expected) < 1
    assert float(package.predict(given)["reliability"].reshape(-1)[0]) == pytest.approx(
        float(expected), abs=0.01
    )


# What each network is given and gives


PHOTO = np.random.default_rng(0).integers(0, 256, (42, 56, 3), dtype=np.uint8)


def as_input(picture: np.ndarray) -> torch.Tensor:
    return torch.from_numpy(picture).permute(2, 0, 1)[None].float()


def test_the_completion_model_does_to_a_photo_what_its_publisher_does(published):
    form = networks.load("completion", "tiny_completion", SIZES["completion"])
    millimetres = np.random.default_rng(1).integers(300, 500, (192, 256), dtype=np.uint16)
    metres = torch.from_numpy(millimetres / 1000)[None, None].float()

    folder = published.data / "completion"
    prepare = transformers.PromptDepthAnythingImageProcessor.from_pretrained(folder)
    given = prepare(images=Image.fromarray(PHOTO), prompt_depth=millimetres, return_tensors="pt")
    network = transformers.PromptDepthAnythingForDepthEstimation.from_pretrained(folder).eval()
    with torch.no_grad():
        expected = network(**given).predicted_depth
        torch.testing.assert_close(form(as_input(PHOTO), metres), expected, atol=1e-5, rtol=0)


RAMP = torch.linspace(0.3, 0.4, 256).expand(1, 1, 192, 256)
"""A surface that slopes away from the camera, across the image."""


def test_a_prompt_with_no_gap_is_unchanged():
    prompt = torch.rand(1, 1, 192, 256) + 0.2
    assert torch.equal(networks.filled(prompt), prompt)


def test_a_gap_takes_the_distance_of_the_readings_round_it():
    gaps = torch.from_numpy(random_gaps((192, 256)))[None, None]
    given = networks.filled(torch.where(gaps, 0, RAMP))
    assert torch.equal(given[~gaps], RAMP[~gaps])
    # The surface falls 0.4 mm a pixel.
    torch.testing.assert_close(given, RAMP, atol=0.002, rtol=0)


def test_a_large_hole_is_filled_from_the_readings_nearest_to_it():
    # Two surfaces. The hole is in the nearer one, and as large as a food.
    prompt = torch.where(torch.arange(256) < 176, 0.3, 0.4).expand(1, 1, 192, 256).clone()
    prompt[..., 60:120, 40:110] = 0
    given = networks.filled(prompt)
    torch.testing.assert_close(given[..., 60:120, 40:110], torch.full((1, 1, 60, 70), 0.3), atol=0.02, rtol=0)
    assert float(given.min()) >= 0.2999
    assert float(given.max()) <= 0.4001


@pytest.mark.parametrize("none", [torch.nan, torch.inf, -torch.inf, -1.0])
def test_a_reading_that_is_no_distance_is_a_gap(none):
    prompt = RAMP.clone()
    prompt[..., 50:60, 70:90] = 0
    assert torch.equal(networks.filled(torch.where(prompt == 0, none, prompt)), networks.filled(prompt))


def test_a_gap_is_filled_before_the_network_sees_it(published):
    form = networks.load("completion", "tiny_completion", SIZES["completion"])
    gapped = RAMP.clone()
    gapped[..., 60:120, 40:110] = 0
    with torch.no_grad():
        torch.testing.assert_close(
            form(as_input(PHOTO), gapped), form(as_input(PHOTO), networks.filled(gapped)), atol=0, rtol=0
        )
        assert float(form(as_input(PHOTO), gapped).min()) > 0.2


def test_each_map_of_a_batch_is_filled_by_itself(published):
    form = networks.load("completion", "tiny_completion", SIZES["completion"])
    gapped = torch.where(torch.from_numpy(random_gaps((192, 256))), 0, RAMP)
    prompts = torch.cat([gapped, torch.zeros_like(RAMP), RAMP + 0.1])
    images = as_input(PHOTO).expand(3, -1, -1, -1)
    with torch.no_grad():
        together = form(images, prompts)
        alone = torch.cat([form(images[:1], prompt[None]) for prompt in prompts])
    torch.testing.assert_close(together, alone, atol=1e-5, rtol=0)
    assert together.isinf().all(dim=(1, 2)).tolist() == [False, True, False]


class Scaling(torch.nn.Module):
    """What Prompt Depth Anything does to its prompt, with convolutions between that change nothing. The tiny
    network does not run on the Neural Engine; this does."""

    def __init__(self):
        super().__init__()
        sizes = [(1, 32), (32, 32), (32, 1)]
        self.layers = torch.nn.Sequential(*(torch.nn.Conv2d(*size, 3, padding=1) for size in sizes))
        for layer in self.layers:
            torch.nn.init.dirac_(layer.weight)
            torch.nn.init.zeros_(layer.bias)

    def forward(self, pixel_values, prompt_depth):
        low, high = prompt_depth.reshape(1, -1).amin(1), prompt_depth.reshape(1, -1).amax(1)
        depth = self.layers((prompt_depth - low) / (high - low)) * (high - low) + low
        return SimpleNamespace(predicted_depth=(depth + 0 * pixel_values[:, :1, :1, :1])[:, 0])


@pytest.mark.parametrize(("kind", "units"), [("completion", "CPU_ONLY"), ("reconstruction", "CPU_ONLY")])
def test_the_package_is_checked_on_the_units_the_app_runs_it_on(pairs, tool, monkeypatch, kind, units):
    run_on, depth = set(), export.package_depth

    def recorded(package, given):
        run_on.add(package.compute_unit)
        return depth(package, given)

    monkeypatch.setattr(export, "package_depth", recorded)
    assert run_published(kind) == 0
    assert run_on == {ct.ComputeUnit[units]}


@pytest.mark.parametrize("units", ["CPU_ONLY", "CPU_AND_NE"])
def test_a_prompt_with_no_reading_gives_no_depth(published, tmp_path, units):
    form = networks.load("completion", "tiny_completion", SIZES["completion"])
    form.network = Scaling()
    export.write_package(tmp_path / "Model.mlpackage", form, "completion", SIZES["completion"], {})
    package = ct.models.MLModel(str(tmp_path / "Model.mlpackage"), compute_units=ct.ComputeUnit[units])
    given = {"image": PHOTO, "prompt": RAMP.numpy().copy()}
    np.testing.assert_allclose(export.package_depth(package, given)[0], RAMP[0, 0], atol=0.001)
    # The app takes any finite number for a distance, 0 too. The Neural Engine has no NaN and gives 0 for it.
    nothing = given | {"prompt": np.zeros_like(given["prompt"])}
    assert np.isinf(export.package_depth(package, nothing)).all()
    assert np.isinf(export.network_depth(form, nothing)).all()


def test_the_reconstruction_model_does_to_a_photo_what_its_publisher_does(published):
    form = networks.load("reconstruction", "tiny_reconstruction", SIZES["reconstruction"])
    folder = published.data / "reconstruction"
    processor = transformers.DepthProImageProcessor.from_pretrained(folder)
    network = transformers.DepthProForDepthEstimation.from_pretrained(folder).eval()
    with torch.no_grad():
        answer = network(**processor(images=Image.fromarray(PHOTO), return_tensors="pt"))
        size = tuple(answer.predicted_depth.shape[1:])
        # The publisher's distances for the focal length the network estimates.
        (expected,) = processor.post_process_depth_estimation(answer, target_sizes=[size])
        estimate = expected["focal_length"] * PHOTO.shape[1] / size[1]
        depth, reliability = form(as_input(PHOTO), estimate[None])
    torch.testing.assert_close(depth[0], expected["predicted_depth"], atol=1e-4, rtol=1e-4)
    assert float(reliability[0]) == pytest.approx(1, abs=1e-4)


def test_the_patches_are_the_publishers_cut_out_without_unfolding(published):
    images = torch.rand(2, 3, 40, 40)
    for overlap in (0.25, 0.5):
        unfolded = torch.nn.functional.unfold(images, kernel_size=(16, 16), stride=int(16 * (1 - overlap)))
        expected = unfolded.permute(2, 0, 1).reshape(-1, 3, 16, 16)
        assert torch.equal(networks.split_to_patches(images, 16, overlap), expected)
    assert networks.split_to_patches(images, 40, 0.25) is images
    # coremltools makes of an unfolding a weight of 780 GB for the published network's patches.
    form = networks.load("reconstruction", "tiny_reconstruction", SIZES["reconstruction"])
    example = (torch.zeros(1, 3, 48, 64), torch.tensor([64.0]))
    program = torch.export.export(form, example).run_decompositions({})
    assert not any(
        "im2col" in str(node.target) or "unfold" in str(node.target) for node in program.graph.nodes
    )


def test_twice_the_focal_length_is_twice_as_far(published):
    form = networks.load("reconstruction", "tiny_reconstruction", SIZES["reconstruction"])
    with torch.no_grad():
        near, _ = form(as_input(PHOTO), torch.tensor([50.0]))
        far, _ = form(as_input(PHOTO), torch.tensor([100.0]))
    torch.testing.assert_close(far, near * 2)


@pytest.mark.parametrize(
    ("share", "expected"),
    [(1, 1), (0.8, 0.75), (2.1, 1 / 2.1), (0.45, 0)],
    ids=["the estimate", "20 % under it", "110 % over it", "under half of it"],
)
def test_the_reliability_is_how_near_the_estimated_focal_length_is(published, share, expected):
    form = networks.load("reconstruction", "tiny_reconstruction", SIZES["reconstruction"])
    image = as_input(PHOTO)
    with torch.no_grad():
        view = form.network(
            torch.nn.functional.interpolate(form.prepared(image), (64, 64), mode="bilinear")
        ).field_of_view
        estimate = 56 / 2 / np.tan(np.radians(float(view)) / 2)
        _, reliability = form(image, torch.tensor([share * estimate], dtype=torch.float32))
    assert float(reliability[0]) == pytest.approx(expected, abs=1e-3)


def grey(*rows: list[int]) -> Image.Image:
    return Image.fromarray(np.repeat(np.array(rows, dtype=np.uint8)[:, :, None], 3, axis=2))


def test_a_photo_is_given_in_whole_numbers_at_the_top_left_with_black_elsewhere():
    target = {"coarse": np.zeros((192, 256), dtype=np.float32)}
    given, content = export.inputs("completion", grey([0, 101, 200, 61], [0, 101, 200, 60]), target, (2, 3))
    # 50.5 is rounded up and 130.25 down.
    assert given["image"][:, :, 0].tolist() == [[51, 130], [0, 0], [0, 0]]
    assert given["image"].dtype == np.uint8
    assert content == (2, 1)


def test_the_prompt_is_the_coarse_depth_in_metres_with_0_for_none():
    coarse = np.linspace(0.3, 0.4, 192 * 256, dtype=np.float32).reshape(192, 256)
    coarse[5, 7] = 0
    given, _ = export.inputs("completion", grey([0]), {"coarse": coarse}, (14, 14))
    assert given["prompt"].shape == (1, 1, 192, 256)
    np.testing.assert_array_equal(given["prompt"][0, 0], coarse)


def test_the_focal_length_is_in_pixels_of_the_input():
    # 600 pixels of a depth image 640 wide are 300 of the 320 the photo covers.
    target = {"depth": np.zeros((480, 640)), "lens": np.array([600, 600, 320, 240], dtype=np.float32)}
    given, content = export.inputs("reconstruction", Image.new("RGB", (1280, 960)), target, (320, 300))
    assert content == (320, 240)
    assert given["focal"].tolist() == [300]

"""The architectures: what they build, start from and load."""

import pytest

from datasets.datasets import Refused, locate
from segmenter import archs

torch = pytest.importorskip("torch")

BOTH = pytest.mark.parametrize("name", list(archs.ARCHS))


def seeded(build):
    torch.manual_seed(1)
    return build()


def same(one: dict, other: dict) -> bool:
    return one.keys() == other.keys() and all(torch.equal(one[name], other[name]) for name in one)


@pytest.fixture(scope="module")
def saved(tmp_path_factory) -> dict:
    """A checkpoint of each architecture with 36 classes."""
    folder = tmp_path_factory.mktemp("checkpoints")
    files = {}
    for name in archs.ARCHS:
        files[name] = folder / f"{name}.pt"
        torch.save({"model": archs.get(name).build(36, None).state_dict()}, files[name])
    return files


def test_the_default_is_the_carried_architecture():
    assert archs.DEFAULT_ARCH == "deeplab_mnv3"
    assert archs.get("deeplab_mnv3").name == "deeplab_mnv3"


def test_an_unknown_architecture_is_refused_by_name():
    with pytest.raises(Refused, match="segnet"):
        archs.get("segnet")


# 65 is 1 + 2 x 32, as 641 is 1 + 20 x 32, so no enlargement inside the network is by a whole number.
@BOTH
def test_the_scores_are_at_the_inputs_size(name):
    arch = archs.get(name)
    model = arch.build(36, None).eval()
    with torch.no_grad():
        assert arch.forward_logits(model, torch.zeros(1, 3, 65, 65)).shape == (1, 36, 65, 65)


@BOTH
def test_a_checkpoint_loads_whole_and_ready_to_run(name, saved):
    loaded = archs.get(name).load_checkpoint(36, saved[name])
    assert not loaded.training
    assert same(loaded.state_dict(), torch.load(saved[name])["model"])


@BOTH
def test_a_missing_checkpoint_is_refused(name, tmp_path):
    with pytest.raises(Refused, match="no checkpoint"):
        archs.get(name).load_checkpoint(36, tmp_path / "absent.pt")


@BOTH
@pytest.mark.parametrize("change", ["missing", "unexpected"])
def test_a_checkpoint_with_a_tensor_missing_or_unexpected_is_refused(name, change, saved, tmp_path):
    state = torch.load(saved[name])["model"]
    if change == "missing":
        tensor = next(key for key in state if key.endswith("running_mean"))
        del state[tensor]
    else:
        tensor = "aux_classifier.0.weight"
        state[tensor] = torch.zeros(1)
    torch.save({"model": state}, tmp_path / "changed.pt")
    with pytest.raises(Refused, match=tensor):
        archs.get(name).load_checkpoint(36, tmp_path / "changed.pt")


@BOTH
def test_another_architectures_checkpoint_or_another_class_count_is_refused(name, saved):
    other = next(key for key in saved if key != name)
    with pytest.raises(Refused, match=name):
        archs.get(name).load_checkpoint(36, saved[other])
    with pytest.raises(Refused, match="35 classes"):
        archs.get(name).load_checkpoint(35, saved[name])


def test_a_file_that_is_no_checkpoint_is_refused(tmp_path):
    torch.save({"weights": {}}, tmp_path / "other.pt")
    with pytest.raises(Refused, match="deeplab_mnv3"):
        archs.get("deeplab_mnv3").load_checkpoint(36, tmp_path / "other.pt")


@pytest.fixture(scope="module")
def whole_network(tmp_path_factory):
    """The state of torchvision's own network, as its published weights file holds it."""
    from torchvision.models.segmentation import deeplabv3_mobilenet_v3_large

    network = deeplabv3_mobilenet_v3_large(weights=None, weights_backbone=None, num_classes=21, aux_loss=True)
    file = tmp_path_factory.mktemp("weights") / "deeplab.pth"
    torch.save(network.state_dict(), file)
    return file


@BOTH
def test_the_backbone_starts_from_the_weights_and_the_head_does_not(name, whole_network):
    start = torch.load(whole_network)
    built = archs.get(name).build(36, whole_network).state_dict()
    backbone = {key: value for key, value in built.items() if key.startswith("backbone.")}
    assert same(backbone, {key: value for key, value in start.items() if key.startswith("backbone.")})
    assert not any(key.startswith("aux_classifier") for key in built)


@BOTH
def test_a_classifiers_weights_give_the_backbone(name, tmp_path):
    from torchvision.models import mobilenet_v3_large

    classifier = mobilenet_v3_large(weights=None).state_dict()
    torch.save(classifier, tmp_path / "classifier.pth")
    built = archs.get(name).build(36, tmp_path / "classifier.pth").state_dict()
    assert torch.equal(built["backbone.0.0.weight"], classifier["features.0.0.weight"])
    assert torch.equal(built["backbone.16.0.weight"], classifier["features.16.0.weight"])


def test_weights_of_another_network_are_refused(tmp_path):
    torch.save({"stem.weight": torch.zeros(1)}, tmp_path / "other.pth")
    with pytest.raises(Refused, match="does not fit"):
        archs.get("deeplab_mnv3").build(36, tmp_path / "other.pth")


def test_the_published_weights_give_torchvisions_own_construction():
    """What the recipe starts from: the same seed gives the network torchvision builds from its published
    weights with a new head, tensor for tensor."""
    from torchvision.models.segmentation import (
        DeepLabV3_MobileNet_V3_Large_Weights,
        deeplabv3_mobilenet_v3_large,
    )
    from torchvision.models.segmentation.deeplabv3 import DeepLabHead

    published = locate("~/.cache/torch/hub/checkpoints/deeplabv3_mobilenet_v3_large-fc3c493d.pth")
    if not published.is_file():
        pytest.skip("the published weights are not on this Mac")

    def reference():
        weights = DeepLabV3_MobileNet_V3_Large_Weights.DEFAULT
        model = deeplabv3_mobilenet_v3_large(weights=weights, aux_loss=True)
        model.aux_classifier = None
        model.classifier = DeepLabHead(model.classifier[0].convs[0][0].in_channels, 36)
        return model.state_dict()

    built = seeded(lambda: archs.get("deeplab_mnv3").build(36, published).state_dict())
    assert same(built, seeded(reference))


def test_deeplab_plus_keeps_the_backbone_and_changes_the_head():
    plain = archs.get("deeplab_mnv3").build(36, None).state_dict()
    plus = archs.get("deeplabv3plus_mnv3").build(36, None).state_dict()

    def backbone(state):
        return {key: value.shape for key, value in state.items() if key.startswith("backbone.")}

    assert backbone(plus) == backbone(plain)
    assert {key.split(".")[0] for key in plus} == {"backbone", "aspp", "low_proj", "decoder"}

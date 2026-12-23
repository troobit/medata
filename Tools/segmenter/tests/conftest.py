"""A temporary `$MEDATA_DATA` with a small prepared set, its held-out set and starting weights."""

import hashlib
import json
from collections.abc import Callable
from pathlib import Path

import numpy as np
import pytest
from PIL import Image

from datasets import datasets
from datasets.tests.conftest import Store, store
from segmenter.prepared import FOOD_LIST, image_list_sha256

__all__ = ["store"]

FOODS = json.loads(FOOD_LIST.read_text())
CHANNELS = FOODS["channels"]


class Kitchen:
    """Writes prepared sets and evaluation sets to a store."""

    side = 64

    def __init__(self, store: Store):
        self.data = store.data
        self.descriptions = store.descriptions
        self.random = np.random.default_rng(0)

    def prepare(self, id: str, counts: dict[str, int], mask: Callable | None = None, **members) -> Path:
        """A prepared set with this many images in each split. `mask` gives the labels of an image from its
        split and number; by default they are random channels."""
        folder = self.data / "prepared" / id
        lines = []
        for split, count in counts.items():
            (folder / split / "images").mkdir(parents=True)
            (folder / split / "masks").mkdir()
            for number in range(count):
                file = folder / split / "images" / f"{number:03}.png"
                pixels = self.random.integers(0, 256, (self.side, self.side, 3), dtype=np.uint8)
                Image.fromarray(pixels).save(file)
                labels = (
                    mask(split, number)
                    if mask
                    else self.random.integers(0, len(CHANNELS), (self.side, self.side))
                )
                Image.fromarray(labels.astype(np.uint8)).save(folder / split / "masks" / f"{number:03}.png")
                lines.append(
                    {
                        "split": split,
                        "file": f"{split}/images/{number:03}.png",
                        "source": "plates",
                        "sha256": hashlib.sha256(file.read_bytes()).hexdigest(),
                        "difference_hash": self.random.bytes(8).hex(),
                    }
                )
        self.describe(folder, lines, **members)
        return folder

    def describe(self, folder: Path, lines: list[dict], **members) -> None:
        listing = "".join(json.dumps(line) + "\n" for line in lines)
        (folder / "images.jsonl").write_text(listing)
        description = {
            "id": folder.name,
            "sources": [{"id": "plates", "version": "2", "sha256": "aa"}],
            "mappings": {"plates": "3"},
            "split_seed": 1234,
            "food_list_version": FOODS["version"],
            "channels": CHANNELS,
            "excluded_label_sources": [],
            "images": {split: sum(line["split"] == split for line in lines) for split in ("train", "val")},
            "images_sha256": hashlib.sha256(listing.encode()).hexdigest(),
        }
        (folder / "prepared.json").write_text(json.dumps(description | members))

    def change(self, folder: Path, change: Callable[[list[dict]], None]) -> None:
        """Rewrites the image list after `change` has changed its lines."""
        lines = [json.loads(line) for line in (folder / "images.jsonl").read_text().splitlines()]
        change(lines)
        self.describe(folder, lines)

    def hold_out(self, id: str, folder: Path, **members) -> None:
        """Describes the held-out images of a prepared set as an evaluation set."""
        lines = [json.loads(line) for line in (folder / "images.jsonl").read_text().splitlines()]
        images = [line for line in lines if line["split"] == "heldout"]
        description = {
            "id": id,
            "role": "heldout",
            "prepared": folder.name,
            "split": "heldout",
            "images": len(images),
            "images_sha256": image_list_sha256(images),
            "tolerance": {"mean_iou": 0.025},
        }
        (self.descriptions / "evaluation").mkdir(exist_ok=True)
        (self.descriptions / "evaluation" / f"{id}.json").write_text(json.dumps(description | members))


@pytest.fixture
def kitchen(store) -> Kitchen:
    store.describe("plates", [], licence="Apache 2.0", version="2")
    return Kitchen(store)


@pytest.fixture(scope="session")
def network_file(tmp_path_factory) -> Path:
    """Untrained weights in the form of torchvision's published DeepLabV3 file."""
    torch = pytest.importorskip("torch")
    from torchvision.models.segmentation import deeplabv3_mobilenet_v3_large

    torch.manual_seed(0)
    network = deeplabv3_mobilenet_v3_large(weights=None, weights_backbone=None, num_classes=21, aux_loss=True)
    file = tmp_path_factory.mktemp("weights") / "deeplab.pth"
    torch.save(network.state_dict(), file)
    return file


@pytest.fixture
def plates(kitchen, store, network_file) -> Path:
    """A prepared set of 5 training, 2 validation and 2 held-out images, with its held-out set
    `plates-heldout` and the default starting weights, verified."""
    folder = kitchen.prepare("plates-1", {"train": 5, "val": 2, "heldout": 2})
    kitchen.hold_out("plates-heldout", folder)
    weights = store.data / "deeplab.pth"
    weights.write_bytes(network_file.read_bytes())
    checksum = hashlib.sha256(weights.read_bytes()).hexdigest()
    entry = {"path": "deeplab.pth", "bytes": weights.stat().st_size, "sha256": checksum}
    store.describe_weights("deeplabv3_mobilenet_v3_large", [entry], licence="BSD 3-Clause")
    assert datasets.verify("deeplabv3_mobilenet_v3_large") == 0
    return folder

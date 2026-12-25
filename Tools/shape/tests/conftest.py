"""Prepared sets of shape pairs with a target for every photo, and `medata` stood in for."""

import json
from pathlib import Path

import numpy as np
import pytest

from segmenter.tests.conftest import CHANNELS, Kitchen
from shape.tensors import read_tensors, write_tensors

FOOD, BACKGROUND = CHANNELS.index("unknown_food"), CHANNELS.index("background")


def target_of(kind: str, height: float = 0.05) -> dict[str, np.ndarray]:
    """A surface 400 mm from the lens with a food of this height on it, in a depth image of 256 × 192."""
    depth = np.full((192, 256), 0.4, dtype=np.float32)
    depth[80:110, 100:150] -= height
    target = {
        "depth": depth,
        "readings": np.ones_like(depth, dtype=np.uint8),
        "food": np.where(depth < 0.4, FOOD, BACKGROUND).astype(np.uint8),
        "plane": np.array([0, 0, -1, 0.4], dtype=np.float32),
        "lens": np.array([240, 240, 128, 96], dtype=np.float32),
    }
    return target | ({"coarse": depth.copy()} if kind == "completion" else {})


def shape_pairs(store, kind: str, counts: dict[str, int], id: str = "pairs-1", sources=None) -> Path:
    """A prepared set of shape pairs of this kind with its held-out set, `pairs-heldout`. `sources` gives
    the source of each held-out photo by its number."""
    kitchen = Kitchen(store)
    store.describe("plates", [], licence="CC BY 4.0", version="2")
    folder = kitchen.prepare(id, counts, kind=kind)
    for split, count in counts.items():
        (folder / split / "targets").mkdir()
        for number in range(count):
            target = target_of(kind, height=0.03 + 0.005 * (number % 5))
            write_tensors(folder / split / "targets" / f"{number:03}.tensors", target)
    if sources:

        def name(lines: list[dict]) -> None:
            for line in lines:
                if line["split"] == "heldout":
                    line["source"] = sources(int(Path(line["file"]).stem))

        change(store, folder, kind, name)
    else:
        hold_out(kitchen, folder)
    return folder


def change(store, folder: Path, kind: str, change) -> None:
    """Rewrites a set's image list after `change` has changed its lines, and its held-out set with it."""
    kitchen = Kitchen(store)
    lines = [json.loads(line) for line in (folder / "images.jsonl").read_text().splitlines()]
    change(lines)
    kitchen.describe(folder, lines, kind=kind)
    hold_out(kitchen, folder)


def hold_out(kitchen: Kitchen, folder: Path) -> None:
    kitchen.hold_out("pairs-heldout", folder, tolerance={"true_scale_mean_absolute_error": 1.0})


class Volumes:
    """In the place of `medata shape-volumes`: for each depth image it is given, the rows `rows` gives for
    it, by default one `unknown_food` whose volume is the image's mean in centimetres against 40 cm³."""

    def __init__(self):
        self.commands: list[list[str]] = []
        self.depths: dict[str, np.ndarray] = {}
        self.rows = lambda image, depth: [("unknown_food", depth.mean() * 100, depth.mean() * 110, 40)]
        self.skipped: dict[str, int] = {}

    def run(self, command: list[str], check: bool) -> None:
        assert check
        self.commands.append(command)
        given = dict(zip(command, command[1:], strict=False))
        self.depths = {
            file.stem: read_tensors(file)["depth"] for file in sorted(Path(given["--predictions"]).iterdir())
        }
        columns = ("food", "volume_cm3", "true_scale_volume_cm3", "target_volume_cm3")
        rows = [
            {"image": image} | dict(zip(columns, map(plain, row), strict=True))
            for image, depth in self.depths.items()
            for row in self.rows(image, depth)
        ]
        content = {"volumes": rows} | ({"skipped": self.skipped} if self.skipped else {})
        Path(given["--out"]).write_text(json.dumps(content))


def plain(value):
    return value if isinstance(value, str) else float(value)


@pytest.fixture
def medata(monkeypatch) -> Volumes:
    from shape import export

    tool = Volumes()
    monkeypatch.setattr(export, "subprocess", tool)
    return tool

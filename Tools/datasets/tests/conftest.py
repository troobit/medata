"""A temporary `$MEDATA_DATA` and a temporary folder of descriptions."""

import hashlib
import json
from pathlib import Path

import pytest

from datasets import datasets


class Store:
    def __init__(self, root: Path):
        self.data = root / "data"
        self.descriptions = root / "descriptions"
        self.data.mkdir()
        self.descriptions.mkdir()

    def write(self, path: str, content: str) -> dict:
        """Writes one data file and gives its entry for a description's `files`."""
        file = self.data / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(content)
        return {"path": path, "bytes": len(content), "sha256": hashlib.sha256(content.encode()).hexdigest()}

    def describe(self, id: str, files: list[dict], classes=("rice", "peas"), **members) -> None:
        folder = self.descriptions / id
        folder.mkdir(exist_ok=True)
        (folder / "classes.txt").write_text("".join(f"{name}\n" for name in classes))
        self._save(folder / "dataset.json", id, files, {"samples": 2, "classes": "classes.txt"} | members)

    def describe_weights(self, id: str, files: list[dict], **members) -> None:
        (self.descriptions / "weights").mkdir(exist_ok=True)
        self._save(self.descriptions / "weights" / f"{id}.json", id, files, members)

    @staticmethod
    def _save(file: Path, id: str, files: list[dict], members: dict) -> None:
        description = {
            "id": id,
            "name": id.title(),
            "version": "1",
            "source": f"https://example.org/{id}",
            "files": files,
            "licence": "CC BY 4.0",
            "attribution": f"{id} by its authors",
        }
        file.write_text(json.dumps(description | members))


@pytest.fixture
def store(tmp_path, monkeypatch) -> Store:
    store = Store(tmp_path)
    monkeypatch.setenv("MEDATA_DATA", str(store.data))
    monkeypatch.setattr(datasets, "DESCRIPTIONS", store.descriptions)
    return store

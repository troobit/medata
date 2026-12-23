"""The licence order and the licence record (specs/training/design.md, Datasets and licence records).

Licences are recorded as found: nothing here refuses one.
"""

import json
from collections.abc import Iterable
from pathlib import Path

from datasets.datasets import Refused, describe

ORDER: list[list[str]] = json.loads((Path(__file__).parent / "licence_order.json").read_text())
NOT_RECORDED = "not recorded"


def rank(licence: str) -> int:
    """The place in the order, least strict first; a licence outside it ranks above all of it."""
    return next((place for place, names in enumerate(ORDER) if licence in names), len(ORDER))


def record(sources: Iterable[str]) -> dict:
    """The licence record of what derives from these datasets and starting weights, given by identifier."""
    entries = [_source(id) for id in dict.fromkeys(sources)]
    return {"sources": entries, "strictest": strictest(entry["licence"] for entry in entries)}


def strictest(licences: Iterable[str]) -> list[str]:
    """Every licence name at the highest rank present."""
    names = set(licences)
    highest = max(map(rank, names), default=None)
    return sorted(name for name in names if rank(name) == highest)


def _source(id: str) -> dict:
    try:
        description = describe(id)
    except Refused:
        # `require` refuses a dataset with no description, so only weights reach a record without one.
        return {"name": id, "kind": "weights", "version": "", "licence": NOT_RECORDED, "attribution": ""}
    return {member: description[member] for member in ("name", "kind", "version", "licence", "attribution")}

"""The tensor-file format (specs/training/design.md, Tensor file), as `medata` reads and writes it."""

import json
import struct
from pathlib import Path

import numpy as np

MAGIC = b"MDT1"
TYPES = {"float16": "<f2", "float32": "<f4", "uint8": "u1"}


def write_tensors(file: Path, tensors: dict[str, np.ndarray]) -> None:
    header, body = [], b""
    for name, values in tensors.items():
        type = values.dtype.name
        if type not in TYPES:
            raise ValueError(f"{name}: a tensor file holds no {type}")
        content = values.astype(TYPES[type]).tobytes()
        range = [len(body), len(body) + len(content)]
        header.append({"name": name, "shape": list(values.shape), "type": type, "range": range})
        body += content
    listing = json.dumps(header).encode()
    file.write_bytes(MAGIC + struct.pack("<I", len(listing)) + listing + body)


def read_tensors(file: Path) -> dict[str, np.ndarray]:
    content = file.read_bytes()
    if content[:4] != MAGIC:
        raise ValueError(f"{file}: no tensor file")
    start = 8 + struct.unpack("<I", content[4:8])[0]
    tensors = {}
    for entry in json.loads(content[8:start]):
        first, last = entry["range"]
        values = np.frombuffer(content[start + first : start + last], TYPES[entry["type"]])
        tensors[entry["name"]] = values.reshape(entry["shape"])
    return tensors

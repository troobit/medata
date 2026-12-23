"""The tensor-file format (specs/training/design.md, Tensor file)."""

import json
import struct

import numpy as np
import pytest

from shape.tensors import read_tensors, write_tensors

TENSORS = {
    "depth": np.array([[0.25, 0.5, 1.5]], dtype=np.float32),
    "food": np.array([[1], [2]], dtype=np.uint8),
    "half": np.array([0.5, 2], dtype=np.float16),
}


def test_a_file_is_the_magic_the_headers_length_the_header_and_the_bytes(tmp_path):
    write_tensors(tmp_path / "x.tensors", TENSORS)
    content = (tmp_path / "x.tensors").read_bytes()
    assert content[:4] == b"MDT1"
    (length,) = struct.unpack("<I", content[4:8])
    assert json.loads(content[8 : 8 + length]) == [
        {"name": "depth", "shape": [1, 3], "type": "float32", "range": [0, 12]},
        {"name": "food", "shape": [2, 1], "type": "uint8", "range": [12, 14]},
        {"name": "half", "shape": [2], "type": "float16", "range": [14, 18]},
    ]
    assert content[8 + length :] == struct.pack("<3f2B2e", 0.25, 0.5, 1.5, 1, 2, 0.5, 2)


def test_a_written_file_reads_back(tmp_path):
    write_tensors(tmp_path / "x.tensors", TENSORS)
    found = read_tensors(tmp_path / "x.tensors")
    assert list(found) == list(TENSORS)
    for name, values in TENSORS.items():
        assert found[name].dtype == values.dtype and (found[name] == values).all()


def test_values_of_another_type_are_not_written(tmp_path):
    with pytest.raises(ValueError):
        write_tensors(tmp_path / "x.tensors", {"depth": np.zeros(3)})


def test_a_file_that_is_not_one_is_refused(tmp_path):
    (tmp_path / "x.tensors").write_bytes(b"MDT2" + bytes(8))
    with pytest.raises(ValueError):
        read_tensors(tmp_path / "x.tensors")

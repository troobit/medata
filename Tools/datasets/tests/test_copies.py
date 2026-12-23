"""The leak rule both `prepare.py` and `evaluate.py` go by (5.2)."""

import hashlib
from io import BytesIO

import numpy as np
import pytest
from PIL import Image, ImageOps

from datasets.copies import difference_hash, find_leaks, fingerprint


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
    assert find_leaks([image], training) == ([expected] if leaks else [])


def test_the_same_file_is_a_leak_whatever_its_hash():
    training = [{"file": "train/images/a.jpg", "sha256": "aa", "difference_hash": "0" * 16}]
    image = {"file": "heldout/images/b.jpg", "sha256": "aa", "difference_hash": "f" * 16}
    assert find_leaks([image], training) == [
        {"heldout": "heldout/images/b.jpg", "training": "train/images/a.jpg", "distance": 64}
    ]


def test_the_difference_hash_is_of_the_upright_photo():
    blocks = np.random.default_rng(3).integers(0, 256, (8, 9, 3), dtype=np.uint8)
    photo = Image.fromarray(blocks).resize((90, 80), Image.Resampling.NEAREST)
    turned = photo.transpose(Image.Transpose.ROTATE_90)
    turned.getexif()[0x0112] = 6
    assert difference_hash(turned) == difference_hash(photo)
    row = Image.fromarray(np.tile(np.arange(9, dtype=np.uint8) * 20, (8, 1)))
    assert difference_hash(row) == "0" * 16
    assert difference_hash(ImageOps.mirror(row)) == "f" * 16


def test_a_fingerprint_is_of_the_files_bytes_and_its_picture():
    photo, file = Image.linear_gradient("L").rotate(90), BytesIO()
    photo.save(file, "PNG")
    content = file.getvalue()
    expected = {"sha256": hashlib.sha256(content).hexdigest(), "difference_hash": difference_hash(photo)}
    assert fingerprint(content) == expected
    with pytest.raises(OSError):
        fingerprint(b"no picture")

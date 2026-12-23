"""The leak rule (5.2): which held-out images are, or nearly are, training images. `prepare.py` leaves such an
image out of the set it writes and `evaluate.py` refuses a set that holds one, both by `find_leaks`.
"""

import hashlib
from collections.abc import Sequence
from io import BytesIO

import numpy as np
from PIL import Image, ImageOps

NEAR = 5
"""The most bits in which the difference hashes of two copies of one picture differ."""


def difference_hash(photo: Image.Image) -> str:
    """64 bits as 16 hexadecimal digits: the upright photo in grey at 9 × 8, a bit set where a pixel is
    brighter than the one to its right, row by row."""
    grey = ImageOps.exif_transpose(photo).convert("L").resize((9, 8), Image.Resampling.LANCZOS)
    pixels = np.asarray(grey)
    return np.packbits(pixels[:, :-1] > pixels[:, 1:]).tobytes().hex()


def fingerprint(content: bytes) -> dict[str, str]:
    """What `images.jsonl` records of an image file for the leak rule."""
    with Image.open(BytesIO(content)) as photo:
        hash = difference_hash(photo)
    return {"sha256": hashlib.sha256(content).hexdigest(), "difference_hash": hash}


def find_leaks(heldout: Sequence[dict], training: Sequence[dict]) -> list[dict]:
    """Each held-out image that is, or nearly is, a training image, with the nearest one."""
    if not training:
        return []
    hashes = np.array([int(image["difference_hash"], 16) for image in training], dtype=np.uint64)
    same = {image["sha256"]: number for number, image in enumerate(training)}
    leaks = []
    for image in heldout:
        distances = np.bitwise_count(hashes ^ np.uint64(int(image["difference_hash"], 16)))
        nearest = same.get(image["sha256"], int(distances.argmin()))
        if image["sha256"] in same or distances[nearest] <= NEAR:
            found = {"training": training[nearest]["file"], "distance": int(distances[nearest])}
            leaks.append({"heldout": image["file"]} | found)
    return leaks

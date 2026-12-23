"""Reading a prepared set and an evaluation set, and what a photo and its mask become (2.2, 5)."""

import json
import random

import numpy as np
import pytest
from PIL import Image

from datasets.datasets import Refused
from datasets.mapping import food_list
from segmenter.prepared import DEVIATION, IGNORED, MEAN, LabelledImages, read_evaluation_set, read_prepared

BACKGROUND = food_list()["channels"].index("background")


def rewrite(file, **members):
    file.write_text(json.dumps(json.loads(file.read_text()) | members))


def test_a_prepared_set_reads_with_its_splits(kitchen):
    folder = kitchen.prepare("plates-1", {"train": 3, "val": 2, "heldout": 1})
    prepared = read_prepared(folder)
    assert [len(prepared.split(name)) for name in ("train", "val", "heldout")] == [3, 2, 1]


def test_a_set_in_other_classes_is_refused_naming_them(kitchen):
    folder = kitchen.prepare("plates-1", {"train": 1})
    channels = read_prepared(folder).description["channels"]
    rewrite(folder / "prepared.json", channels=["porridge", *channels[1:]])
    with pytest.raises(Refused, match="porridge.*white_rice"):
        read_prepared(folder)
    rewrite(folder / "prepared.json", channels=channels[::-1])
    with pytest.raises(Refused, match="another order"):
        read_prepared(folder)


def test_a_set_of_another_food_list_version_is_refused(kitchen):
    folder = kitchen.prepare("plates-1", {"train": 1}, food_list_version="1999")
    with pytest.raises(Refused, match="1999"):
        read_prepared(folder)


def test_a_set_whose_image_list_has_changed_is_refused(kitchen):
    folder = kitchen.prepare("plates-1", {"train": 2})
    (folder / "images.jsonl").write_text((folder / "images.jsonl").read_text().splitlines()[0] + "\n")
    with pytest.raises(Refused, match="images.jsonl"):
        read_prepared(folder)


def test_a_missing_image_or_mask_is_refused(kitchen):
    folder = kitchen.prepare("plates-1", {"train": 2})
    prepared = read_prepared(folder)
    (folder / "train/masks/001.png").unlink()
    with pytest.raises(Refused, match="001.png"):
        LabelledImages(prepared, prepared.split("train"), 64)


# Evaluation sets


def test_a_held_out_set_is_its_whole_split(kitchen):
    kitchen.hold_out("plates-heldout", kitchen.prepare("plates-1", {"train": 2, "heldout": 3}))
    chosen = read_evaluation_set("plates-heldout", "heldout")
    assert [image["file"] for image in chosen.images] == [f"heldout/images/00{n}.png" for n in range(3)]


def test_a_reference_set_is_the_images_it_names(kitchen, store):
    folder = kitchen.prepare("plates-1", {"heldout": 3})
    from segmenter.prepared import image_list_sha256

    one = read_prepared(folder).images[1]
    kitchen.hold_out(
        "plates-reference",
        folder,
        role="reference",
        images=1,
        images_sha256=image_list_sha256([one]),
        image_checksums=[one["sha256"]],
    )
    assert read_evaluation_set("plates-reference", "reference").images == [one]
    with pytest.raises(Refused, match="role is reference"):
        read_evaluation_set("plates-reference", "heldout")


def test_a_held_out_set_of_other_images_than_described_is_refused(kitchen):
    folder = kitchen.prepare("plates-1", {"heldout": 3})
    kitchen.hold_out("plates-heldout", folder)
    kitchen.change(folder, lambda lines: lines.pop())
    with pytest.raises(Refused, match="now gives 2 images"):
        read_evaluation_set("plates-heldout", "heldout")


def test_an_evaluation_set_with_no_description_is_refused(kitchen):
    with pytest.raises(Refused, match="no evaluation set"):
        read_evaluation_set("absent", "heldout")


# Images


def pixels(image) -> np.ndarray:
    """A sample's image as the 0 to 255 values it came from, height by width by channel."""
    return (image.numpy().transpose(1, 2, 0) * DEVIATION + MEAN) * 255


def one_photo(kitchen, photo: Image.Image, labels: np.ndarray, side: int, exif=None, **options):
    folder = kitchen.prepare(f"photo-{len(list((kitchen.data).glob('prepared/*')))}", {"train": 1})
    photo.save(folder / "train/images/000.png", exif=exif)
    Image.fromarray(labels.astype(np.uint8)).save(folder / "train/masks/000.png")
    prepared = read_prepared(folder)
    return LabelledImages(prepared, prepared.split("train"), side, **options)


pytest.importorskip("torch")


def test_an_image_fills_the_longer_side_from_the_top_left_and_the_rest_is_background(kitchen):
    images = one_photo(kitchen, Image.new("RGB", (40, 20), (200, 100, 50)), np.full((20, 40), 7), 80)
    image, labels = images[0]
    assert image.shape == (3, 80, 80) and labels.shape == (80, 80)
    assert (labels[:40] == 7).all() and (labels[40:] == BACKGROUND).all()
    np.testing.assert_allclose(pixels(image)[:40], np.full((40, 80, 3), (200, 100, 50)), atol=1e-3)
    np.testing.assert_allclose(pixels(image)[40:], 0, atol=1e-3)
    assert images.content_size(0, 80) == (80, 40)


def test_a_photo_with_an_orientation_is_turned_and_its_mask_is_not(kitchen):
    # As stored the photo is 40 wide and 20 high, red on the left. Orientation 6 is shown turned a quarter
    # clockwise: 20 wide and 40 high, red at the top, which is how the mask lies.
    stored = Image.new("RGB", (40, 20), (0, 0, 255))
    stored.paste((255, 0, 0), (0, 0, 20, 20))
    exif = Image.Exif()
    exif[0x0112] = 6
    labels = np.full((40, 20), 2)
    labels[:20] = 1
    images = one_photo(kitchen, stored, labels, 40, exif=exif)
    image, found = images[0]
    assert images.content_size(0, 40) == (20, 40)
    np.testing.assert_array_equal(found[:, :20], labels)
    red = pixels(image)[:, :, 0] > 128
    np.testing.assert_array_equal(red, found.numpy() == 1)


def striped(classes: np.ndarray) -> Image.Image:
    """A photo that shows each pixel's label as its red value."""
    photo = np.zeros((*classes.shape, 3), dtype=np.uint8)
    photo[:, :, 0] = classes * 60
    return Image.fromarray(photo)


def test_augmentation_moves_the_photo_and_its_labels_together(kitchen):
    labels = np.ones((64, 48))
    labels[:32, :24], labels[:32, 24:], labels[32:, :24] = 2, 3, 4
    images = one_photo(kitchen, striped(labels), labels, 64, augment=True)
    random.seed(0)
    corners, sizes = set(), set()
    for _ in range(40):
        image, found = images[0]
        filled = found.numpy() != BACKGROUND
        # All but the seams, where the photo is blended and the labels are not.
        agree = np.abs(pixels(image)[:, :, 0] / 60 - found.numpy()) < 0.01
        assert agree[filled].mean() > 0.9
        rows, columns = np.nonzero(filled)
        corners.add(int(found[rows.min(), columns.min()]))
        sizes.add(int(rows.max() - rows.min()) + 1)
    assert corners == {1, 2, 3, 4}, "each corner of the photo comes to the top left"
    assert min(sizes) >= 48 and max(sizes) <= 64 and len(sizes) > 5


def test_photometric_augmentation_changes_the_photo_and_never_the_labels_or_the_padding(kitchen):
    labels = np.arange(64 * 32).reshape(32, 64) % 30
    plain = one_photo(kitchen, striped(labels / 30 + 1), labels, 64)
    changed = one_photo(kitchen, striped(labels / 30 + 1), labels, 64, photometric=True)
    random.seed(0)
    (image, found), (other, same) = plain[0], changed[0]
    np.testing.assert_array_equal(found, same)
    assert not np.allclose(pixels(image)[:32], pixels(other)[:32], atol=1)
    np.testing.assert_allclose(pixels(other)[32:], 0, atol=1e-3)


def test_a_label_left_out_stays_left_out_and_makes_no_boundary(kitchen):
    labels = np.full((64, 64), 5)
    labels[:, 32:] = IGNORED
    images = one_photo(kitchen, striped(np.ones((64, 64))), labels, 64, boundary_weight=3.0)
    _, found, weights = images[0]
    assert set(np.unique(found)) == {5, IGNORED}
    assert (weights == 1).all()


def test_a_sample_has_boundary_weights_only_when_asked(kitchen):
    labels = np.full((64, 64), 5)
    labels[:, 32:] = 6
    photo = striped(np.ones((64, 64)))
    assert len(one_photo(kitchen, photo, labels, 64)[0]) == 2
    _, found, weights = one_photo(kitchen, photo, labels, 64, boundary_weight=3.0, boundary_band_px=1)[0]
    assert weights.shape == found.shape
    assert (weights[:, 31:33] == 3).all() and weights.sum() == 64 * 64 + 2 * 2 * 64

import hashlib
import json
from pathlib import Path

import numpy as np
import pytest
from PIL import Image, ImageOps

from datasets import datasets, mapping
from datasets.datasets import Refused
from segmenter import prepare

CHANNELS = mapping.food_list()["channels"]
RICE, PASTA, WHITE_BREAD, PEAS, WINE = (
    CHANNELS.index(name) for name in ("white_rice", "pasta", "white_bread", "peas", "wine")
)
BACKGROUND, UNKNOWN = CHANNELS.index("background"), CHANNELS.index("unknown_food")

FOODSEG_CLASSES = ["background", "rice", "bread", "tart"]
FOODREC_CLASSES = ["pasta-spaghetti", "wine-red", "tiramisu", "sauce"]


def picture(seed: int, size=(40, 30)) -> Image.Image:
    """A photo unlike that of any other seed: coarse random blocks."""
    blocks = np.random.default_rng(seed).integers(0, 256, (8, 9, 3), dtype=np.uint8)
    return Image.fromarray(blocks).resize(size, Image.Resampling.NEAREST)


def square(x0, y0, x1, y1):
    return [x0, y0, x1, y0, x1, y1, x0, y1]


class Sources:
    """Small copies of the two datasets in their own layouts, described, verified and mapped."""

    def __init__(self, root: Path):
        self.data = root / "data"
        self.descriptions = root / "descriptions"
        self.out = root / "prepared" / "both"

    def describe(self, id: str, paths: list[str], classes: list[str], map: dict[str, str]) -> None:
        folder = self.descriptions / id
        folder.mkdir(parents=True, exist_ok=True)
        (folder / "classes.txt").write_text("".join(f"{name}\n" for name in classes))
        description = {
            "id": id,
            "name": id,
            "version": f"{id} 1",
            "source": "https://example.org",
            "files": [{"path": path, "bytes": 0, "sha256": ""} for path in paths],
            "licence": "CC BY 4.0",
            "attribution": id,
            "samples": 1,
            "classes": "classes.txt",
        }
        file = folder / "dataset.json"
        file.write_text(json.dumps(description))
        datasets.verify(id)
        verified = json.loads(datasets.verified_file(id).read_text())["files"]
        for entry in description["files"]:
            entry["sha256"] = datasets.checksum(entry["path"], verified)
        file.write_text(json.dumps(description))
        (folder / "mapping.json").write_text(
            json.dumps(
                {
                    "version": f"{id} map 1",
                    "dataset": id,
                    "source_classes_sha256": mapping.classes_checksum(classes),
                    "food_list_version": mapping.food_list()["version"],
                    "map": map,
                }
            )
        )

    def foodseg(self, masks: dict[str, np.ndarray], photos: dict[str, Image.Image] | None = None) -> None:
        root = self.data / "foodseg103"
        for kind in ("img_dir", "ann_dir"):
            for split in ("train", "test"):
                (root / "Images" / kind / split).mkdir(parents=True, exist_ok=True)
        for number, (stem, mask) in enumerate(masks.items()):
            split = "test" if number % 3 == 0 else "train"
            photo = (photos or {}).get(stem) or picture(number, (mask.shape[1], mask.shape[0]))
            photo.save(root / f"Images/img_dir/{split}/{stem}.jpg", quality=95, exif=photo.getexif())
            Image.fromarray(mask).save(root / f"Images/ann_dir/{split}/{stem}.png")
        rows = "".join(f"{number}\t{name}\n" for number, name in enumerate(FOODSEG_CLASSES))
        (root / "category_id.txt").write_text(rows)
        self.describe(
            "foodseg103",
            ["foodseg103/Images/", "foodseg103/category_id.txt"],
            FOODSEG_CLASSES,
            {"background": "background", "rice": "white_rice", "bread": "white_bread"},
        )

    def foodrec(self, training: dict[str, tuple], validation: dict[str, tuple]) -> None:
        """Each photo with its regions, `(class name, polygons)`."""
        releases = ("public_training_set_release_2.0", training), ("public_validation_set_2.0", validation)
        for release, photos in releases:
            root = self.data / "foodrec2022/raw_data" / release
            (root / "images").mkdir(parents=True, exist_ok=True)
            images, annotations = [], []
            for number, (stem, (photo, regions)) in enumerate(photos.items(), 1):
                photo.save(root / f"images/{stem}.jpg", quality=95, exif=photo.getexif())
                width, height = photo.size
                images.append({"id": number, "file_name": f"{stem}.jpg", "width": width, "height": height})
                for name, polygons in regions:
                    region = {"id": len(annotations) + 1, "image_id": number, "segmentation": polygons}
                    annotations.append(region | {"category_id": 100 + FOODREC_CLASSES.index(name)})
            categories = [{"id": 100 + number, "name": name} for number, name in enumerate(FOODREC_CLASSES)]
            content = {"images": images, "annotations": annotations, "categories": categories}
            (root / "annotations.json").write_text(json.dumps(content))
        self.describe(
            "foodrec2022",
            [f"foodrec2022/raw_data/{release}/" for release, _ in releases],
            FOODREC_CLASSES,
            {"pasta-spaghetti": "pasta", "wine-red": "wine", "sauce": "background"},
        )

    def label(
        self, attempt: str, use: str | None, regions: list[tuple[str, str]], seed: int, **members
    ) -> Path:
        """A capture's labels as `medata derive` writes them: one column of the mask for each region."""
        folder = self.data / "derived/labels" / attempt
        folder.mkdir(parents=True)
        picture(seed).save(folder / "photo.jpg")
        mask = np.full((30, 40), 255, dtype=np.uint8)
        for column, (name, _) in enumerate(regions):
            mask[:, column * 10 : column * 10 + 10] = CHANNELS.index(name)
        Image.fromarray(mask).save(folder / "mask.png")
        label = {
            "capture": attempt,
            "use": use,
            "food_list_version": mapping.food_list()["version"],
            "regions": [{"class": name, "source": source} for name, source in regions],
        }
        (folder / "label.json").write_text(json.dumps(label | members))
        return self.data / "derived"

    def prepare(self, *arguments: str, out: Path | None = None, seed: int = 7) -> Path:
        out = out or self.out
        assert prepare.main([*arguments, "--split-seed", str(seed), "--out", str(out)]) == 0
        return out


def lines(prepared: Path) -> list[dict]:
    return [json.loads(line) for line in (prepared / "images.jsonl").read_text().splitlines()]


def skipped(capsys) -> dict[str, int]:
    """The reasons counted, those with none left out."""
    counts = [line.rsplit(None, 1) for line in capsys.readouterr().out.splitlines() if line.startswith("  ")]
    assert {reason.strip() for reason, _ in counts} == {str(reason) for reason in prepare.Skip}
    return {reason.strip(): int(count) for reason, count in counts if count != "0"}


def mask_of(prepared: Path, file: str) -> np.ndarray:
    image = prepared / file
    return np.asarray(Image.open(image.parent.parent / "masks" / f"{image.stem}.png"))


@pytest.fixture
def sources(tmp_path, monkeypatch) -> Sources:
    sources = Sources(tmp_path)
    sources.data.mkdir()
    monkeypatch.setenv("MEDATA_DATA", str(sources.data))
    monkeypatch.setattr(datasets, "DESCRIPTIONS", sources.descriptions)
    return sources


@pytest.fixture
def both(sources) -> Sources:
    band = np.zeros((30, 40), dtype=np.uint8)
    band[:, :10], band[:, 10:20], band[:, 20:30] = 1, 2, 3
    sources.foodseg({f"{number:08}": band for number in range(20)})
    region = [("pasta-spaghetti", [square(0, 0, 19, 14)])]
    sources.foodrec(
        {f"{number:06}": (picture(100 + number), region) for number in range(6)},
        {f"{number:06}": (picture(200 + number), region) for number in range(3)},
    )
    return sources


# The prepared set


def test_images_jsonl_has_one_line_per_image_with_its_checksum_and_hash(both):
    prepared = both.prepare("--sources", "foodseg103", "foodrec2022")
    images = lines(prepared)
    assert len(images) == 29
    for image in images:
        assert list(image) == ["split", "file", "source", "sha256", "difference_hash"]
        file = prepared / image["file"]
        assert image["file"].startswith(f"{image['split']}/images/{image['source']}_")
        assert image["sha256"] == hashlib.sha256(file.read_bytes()).hexdigest()
        with Image.open(file) as photo:
            assert image["difference_hash"] == prepare.difference_hash(photo)
        assert mask_of(prepared, image["file"]).shape == (30, 40)
    for split in ("train", "val", "heldout"):
        files = {f"{split}/images/{file.name}" for file in (prepared / split / "images").iterdir()}
        assert files == {image["file"] for image in images if image["split"] == split}
        assert len(list((prepared / split / "masks").iterdir())) == len(files)


def test_images_are_links_to_the_originals(both):
    prepared = both.prepare("--sources", "foodrec2022")
    file = prepared / "train/images/foodrec2022_000003.jpg"
    assert file.is_symlink()
    original = "foodrec2022/raw_data/public_training_set_release_2.0/images/000003.jpg"
    assert file.resolve() == (both.data / original).resolve()


def test_prepared_json_holds_every_member(both):
    prepared = both.prepare("--sources", "foodseg103", "foodrec2022")
    content = json.loads((prepared / "prepared.json").read_text())
    checksums = {source.pop("id"): source for source in content.pop("sources")}
    assert checksums["foodseg103"]["version"] == "foodseg103 1"
    assert all(len(source["sha256"]) == 64 for source in checksums.values())
    assert list(checksums) == ["foodseg103", "foodrec2022"]
    assert content == {
        "id": "both",
        "mappings": {"foodseg103": "foodseg103 map 1", "foodrec2022": "foodrec2022 map 1"},
        "split_seed": 7,
        "food_list_version": mapping.food_list()["version"],
        "channels": CHANNELS,
        "excluded_label_sources": [],
        "images": {"train": 21, "val": 2, "heldout": 6},
        "images_sha256": hashlib.sha256((prepared / "images.jsonl").read_bytes()).hexdigest(),
    }


def test_the_same_sources_and_seed_give_the_same_set(both, tmp_path):
    first = both.prepare("--sources", "foodseg103", "foodrec2022")
    again = both.prepare("--sources", "foodseg103", "foodrec2022", out=tmp_path / "again")
    other = both.prepare("--sources", "foodseg103", "foodrec2022", out=tmp_path / "other", seed=8)
    assert (first / "images.jsonl").read_bytes() == (again / "images.jsonl").read_bytes()
    assert (first / "images.jsonl").read_bytes() != (other / "images.jsonl").read_bytes()


def test_an_existing_folder_is_not_written_into(both):
    both.prepare("--sources", "foodrec2022")
    with pytest.raises(FileExistsError):
        both.prepare("--sources", "foodrec2022")


# Refusals (2.1 to 2.3)


def test_a_source_without_a_description_is_refused(both):
    with pytest.raises(Refused, match="food999: no description"):
        both.prepare("--sources", "food999")


@pytest.mark.parametrize("id", ["foodseg103", "foodrec2022"])
def test_a_source_whose_classes_differ_from_its_description_is_refused(both, id):
    names = ["background", "rice", "bread", "pie"] if id == "foodseg103" else [*FOODREC_CLASSES[:3], "pie"]
    paths = [entry["path"] for entry in datasets.describe(id)["files"]]
    both.describe(id, paths, names, {})
    with pytest.raises(Refused, match="pie"):
        both.prepare("--sources", id)


def test_a_source_whose_mapping_is_for_other_classes_is_refused(both):
    file = both.descriptions / "foodrec2022/mapping.json"
    file.write_text(json.dumps(json.loads(file.read_text()) | {"source_classes_sha256": "0" * 64}))
    with pytest.raises(Refused, match="another class list"):
        both.prepare("--sources", "foodrec2022")


def test_an_absent_source_is_reported_and_the_others_are_prepared(both, capsys):
    (both.data / "foodseg103/category_id.txt").unlink()
    prepared = both.prepare("--sources", "foodseg103", "foodrec2022")
    assert "foodseg103: absent" in capsys.readouterr().out
    content = json.loads((prepared / "prepared.json").read_text())
    assert [source["id"] for source in content["sources"]] == list(content["mappings"]) == ["foodrec2022"]
    assert content["images"] == {"train": 6, "val": 0, "heldout": 3}


def test_nothing_is_written_when_every_source_is_absent(both):
    (both.data / "foodseg103/category_id.txt").unlink()
    with pytest.raises(Refused, match="no source to prepare"):
        both.prepare("--sources", "foodseg103")
    assert not both.out.exists()


def test_a_dataset_without_pixel_labels_is_refused(both):
    both.describe("weights", ["foodseg103/category_id.txt"], ["pie"], {})
    with pytest.raises(Refused, match="weights: no pixel labels"):
        both.prepare("--sources", "weights")


def test_nothing_is_written_when_a_source_is_refused(both):
    with pytest.raises(Refused):
        both.prepare("--sources", "foodseg103", "food999")
    assert not both.out.exists()


# FoodSeg103


def test_foodseg103_masks_are_remapped(both):
    prepared = both.prepare("--sources", "foodseg103")
    for image in lines(prepared):
        mask = mask_of(prepared, image["file"])
        assert mask.dtype == np.uint8
        assert mask[0, [5, 15, 25, 35]].tolist() == [RICE, WHITE_BREAD, UNKNOWN, BACKGROUND]


def test_foodseg103_is_pooled_and_split_by_the_seed(both):
    """Of 20 images that all hold rice and bread, 3 are held out, the least a staple has, and 10 % are val."""
    prepared = both.prepare("--sources", "foodseg103")
    splits = {image["file"].split("_")[1]: image["split"] for image in lines(prepared)}
    assert [list(splits.values()).count(split) for split in ("train", "val", "heldout")] == [15, 2, 3]


def test_a_photo_with_an_orientation_keeps_the_mask_that_follows_it(sources):
    photo = picture(1, (40, 30))
    photo.getexif()[0x0112] = 6
    mask = np.zeros((40, 30), dtype=np.uint8)
    mask[:10] = 1
    sources.foodseg({"00000000": mask}, {"00000000": photo})
    prepared = sources.prepare("--sources", "foodseg103")
    assert mask_of(prepared, lines(prepared)[0]["file"])[:, 0].tolist() == [RICE] * 10 + [BACKGROUND] * 30


def test_a_mask_of_another_size_is_skipped_and_counted(sources, capsys):
    masks = {f"{number:08}": np.zeros((30, 40), dtype=np.uint8) for number in range(4)}
    sources.foodseg(masks, {"00000002": picture(2, (50, 30))})
    prepared = sources.prepare("--sources", "foodseg103")
    assert not any("00000002" in image["file"] for image in lines(prepared))
    assert skipped(capsys) == {"mask of another size": 1}


# The split


STAPLES = prepare.STAPLES


def carve(foods: dict[str, set[str]], seed: int = 42) -> dict[str, list[str]]:
    splits = prepare.carve(foods, seed)
    return {split: [name for name in splits if splits[name] == split] for split in prepare.SPLITS}


def test_the_staples_are_the_first_channels_of_the_food_list():
    assert list(STAPLES) == CHANNELS[: len(STAPLES)]


def test_every_staple_is_held_out_and_most_of_it_trained_on():
    foods = {f"{number:03}": {STAPLES[number // 6]} if number < 48 else set() for number in range(120)}
    splits = carve(foods)
    assert len(splits["val"]) == 12 and len(splits["heldout"]) >= 14
    for staple in STAPLES:
        held = [name for name in splits["heldout"] if staple in foods[name]]
        assert 2 <= len(held) < 6


@pytest.mark.parametrize("count, quota", [(1, 1), (2, 1), (3, 1), (5, 1), (9, 3), (25, 3), (100, 12)])
def test_a_staples_share_of_the_held_out_images(count, quota):
    assert prepare.staple_quota(count) == quota


def test_an_image_counts_for_every_staple_it_holds():
    foods = {f"{number:03}": set(STAPLES) if number < 3 else set() for number in range(8)}
    # The quota of each is one image, and one image holds them all; 12 % of 8 is none.
    assert len(carve(foods)["heldout"]) == 1


# Food Recognition 2022


def foodrec_mask(sources: Sources, photo: Image.Image, regions) -> np.ndarray:
    sources.foodrec({"000001": (photo, regions)}, {})
    prepared = sources.prepare("--sources", "foodrec2022")
    return mask_of(prepared, "train/images/foodrec2022_000001.jpg")


def test_foodrec2022_keeps_its_own_splits(both):
    prepared = both.prepare("--sources", "foodrec2022")
    assert [image["split"] for image in lines(prepared)] == ["train"] * 6 + ["heldout"] * 3


def test_polygons_are_painted_with_their_food_on_background(sources):
    regions = [
        ("pasta-spaghetti", [square(0, 0, 5, 5), square(20, 0, 25, 5)]),
        ("tiramisu", [square(0, 20, 5, 25)]),
        ("sauce", [square(20, 20, 25, 25)]),
    ]
    mask = foodrec_mask(sources, picture(1), regions)
    assert mask[[3, 3, 23, 23, 15], [3, 23, 3, 23, 15]].tolist() == [
        PASTA,
        PASTA,
        UNKNOWN,
        BACKGROUND,
        BACKGROUND,
    ]


@pytest.mark.parametrize("smaller_first", [True, False])
def test_the_smaller_of_two_overlapping_regions_is_on_top(sources, smaller_first):
    regions = [("pasta-spaghetti", [square(0, 0, 30, 25)]), ("wine-red", [square(10, 10, 15, 15)])]
    mask = foodrec_mask(sources, picture(1), regions[:: -1 if smaller_first else 1])
    assert mask[12, 12] == WINE and mask[2, 2] == PASTA


def test_the_later_of_two_equal_regions_is_on_top(sources):
    regions = [("pasta-spaghetti", [square(0, 0, 9, 9)]), ("wine-red", [square(0, 0, 9, 9)])]
    assert foodrec_mask(sources, picture(1), regions)[5, 5] == WINE


@pytest.mark.parametrize("orientation", [3, 6, 8])
def test_a_mask_is_turned_with_its_photo(sources, orientation):
    """The polygons are drawn on the pixels as stored, which a reader of the photo turns upright."""
    photo = Image.new("RGB", (40, 30), "black")
    photo.paste("white", (0, 0, 20, 10))
    photo.getexif()[0x0112] = orientation
    mask = foodrec_mask(sources, photo, [("pasta-spaghetti", [square(0, 0, 19, 9)])])
    prepared = sources.out / "train/images/foodrec2022_000001.jpg"
    upright = np.asarray(ImageOps.exif_transpose(Image.open(prepared)).convert("L"))
    assert mask.shape == upright.shape
    assert ((mask == PASTA) == (upright > 128)).all()


def test_a_photo_without_regions_is_skipped_and_counted(sources, capsys):
    region = [("pasta-spaghetti", [square(0, 0, 9, 9)])]
    sources.foodrec({"000001": (picture(1), region), "000002": (picture(2), [])}, {})
    prepared = sources.prepare("--sources", "foodrec2022")
    assert [image["file"] for image in lines(prepared)] == ["train/images/foodrec2022_000001.jpg"]
    assert skipped(capsys) == {"no labels": 1}


# Held-out images (5.2)


def test_a_held_out_copy_of_a_training_image_is_left_out(sources, capsys):
    region = [("pasta-spaghetti", [square(0, 0, 9, 9)])]
    lighter = Image.fromarray((np.asarray(picture(1)) * 0.8 + 20).astype(np.uint8))
    sources.foodrec(
        {"000001": (picture(1), region), "000002": (picture(2), region)},
        {"000003": (picture(2), region), "000004": (lighter, region), "000005": (picture(5), region)},
    )
    prepared = sources.prepare("--sources", "foodrec2022")
    heldout = [image["file"] for image in lines(prepared) if image["split"] == "heldout"]
    assert heldout == ["heldout/images/foodrec2022_000005.jpg"]
    assert [file.name for file in (prepared / "heldout/masks").iterdir()] == ["foodrec2022_000005.png"]
    assert json.loads((prepared / "prepared.json").read_text())["images"]["heldout"] == 1
    assert skipped(capsys) == {"copy of a training image": 2}


@pytest.mark.parametrize("bits, copy", [(5, True), (6, False)])
def test_images_within_five_bits_are_copies(bits, copy):
    heldout = [{"sha256": "a", "difference_hash": f"{0:016x}"}]
    train = [{"sha256": "b", "difference_hash": f"{(1 << bits) - 1:016x}"}]
    assert prepare.copies(heldout, train) == ([(heldout[0], train[0])] if copy else [])


def test_an_equal_checksum_is_a_copy_whatever_the_hash():
    heldout, train = ({"sha256": "a", "difference_hash": hash * 16} for hash in "0f")
    assert prepare.copies([heldout], [train]) == [(heldout, train)]


def test_the_difference_hash_is_of_the_upright_photo():
    photo = picture(3, (90, 80))
    turned = photo.transpose(Image.Transpose.ROTATE_90)
    turned.getexif()[0x0112] = 6
    assert prepare.difference_hash(turned) == prepare.difference_hash(photo)
    row = Image.fromarray(np.tile(np.arange(9, dtype=np.uint8) * 20, (8, 1)))
    assert prepare.difference_hash(row) == "0" * 16
    assert prepare.difference_hash(ImageOps.mirror(row)) == "f" * 16


# Corpus labels (5.3, 15.10)


def test_a_captures_use_decides_its_split(both, capsys):
    both.label("training-1", "training", [("peas", "user")], 301)
    both.label("evaluation-1", "evaluation", [("peas", "weighed")], 302)
    derived = both.label("none-1", None, [("peas", "user")], 303)
    prepared = both.prepare("--sources", "foodrec2022", "--corpus-labels", str(derived))
    corpus = {image["file"]: image["split"] for image in lines(prepared) if image["source"] == "corpus"}
    assert corpus == {
        "heldout/images/corpus_evaluation-1.jpg": "heldout",
        "train/images/corpus_training-1.jpg": "train",
    }
    mask = mask_of(prepared, "train/images/corpus_training-1.jpg")
    assert mask[0, 5] == PEAS and mask[0, 15] == prepare.IGNORED == 255
    content = json.loads((prepared / "prepared.json").read_text())
    assert [source["id"] for source in content["sources"]] == ["foodrec2022", "corpus"]
    assert content["mappings"] == {"foodrec2022": "foodrec2022 map 1"}
    assert skipped(capsys) == {"no use": 1}


def test_an_excluded_label_source_is_set_to_255_and_recorded(both, capsys):
    both.label("two", "training", [("peas", "user"), ("pasta", "model-x"), ("wine", "weighed")], 301)
    derived = both.label("one", "training", [("peas", "model-x")], 302)
    prepared = both.prepare(
        "--sources", "foodrec2022", "--corpus-labels", str(derived), "--exclude-label-source", "model-x"
    )
    mask = mask_of(prepared, "train/images/corpus_two.jpg")
    assert mask[0, [5, 15, 25, 35]].tolist() == [PEAS, 255, WINE, 255]
    assert not (prepared / "train/images/corpus_one.jpg").exists()
    assert json.loads((prepared / "prepared.json").read_text())["excluded_label_sources"] == ["model-x"]
    assert skipped(capsys) == {"no labels": 1}


def test_labels_of_another_food_list_are_skipped_and_counted(both, capsys):
    derived = both.label("old", "training", [("peas", "user")], 301, food_list_version="1999-01-01.1")
    prepared = both.prepare("--sources", "foodrec2022", "--corpus-labels", str(derived))
    assert not any(image["source"] == "corpus" for image in lines(prepared))
    assert skipped(capsys) == {"labels of another food list": 1}

import hashlib
import json
from pathlib import Path

import numpy as np
import pytest
from PIL import Image

from datasets import datasets, mapping, metafood3d
from datasets.copies import fingerprint
from datasets.datasets import Refused
from datasets.tests.test_metafood3d import box, write
from segmenter.tests.test_prepare import CHANNELS, Sources, lines, picture
from shape import prepare
from shape.tensors import read_tensors, write_tensors

RICE, PEAS = CHANNELS.index("white_rice"), CHANNELS.index("peas")
BACKGROUND, UNKNOWN = CHANNELS.index("background"), CHANNELS.index("unknown_food")

WIDTH, HEIGHT = 160, 120
FOCAL = 154.0
TILT = np.array([0.05, -0.03, -1.0]) / np.linalg.norm([0.05, -0.03, -1.0])


def dish_depth(food_mm: float = 20, plate_mm: float = 360) -> np.ndarray:
    """A tilted plate as wide as the photo's middle with a food of one height on it, and the table beyond
    400 mm, as Nutrition5k stores them. Its centre is `plate_mm` from the lens."""
    row, column = np.indices((HEIGHT, WIDTH)) + 0.5
    rays = np.stack([(column - WIDTH / 2) / FOCAL, (row - HEIGHT / 2) / FOCAL, np.ones_like(row)], axis=-1)
    away = np.where(food_at(), plate_mm - food_mm, plate_mm)
    depth = -away * -TILT[2] / (rays @ TILT)
    on_plate = np.hypot(row - HEIGHT / 2, column - WIDTH / 2) < 55
    return np.where(on_plate, depth * 10, 4100).round().astype(np.uint16)


def food_at() -> np.ndarray:
    food = np.zeros((HEIGHT, WIDTH), dtype=bool)
    food[50:70, 70:100] = True
    return food


class Kitchen(Sources):
    """Small copies of Nutrition5k and MetaFood3D in their own layouts, and pairs from the corpus."""

    def nutrition5k(self, dishes: dict[str, tuple[dict, np.ndarray]], held_out=()) -> None:
        """Each dish with its ingredients' masses and its raw depth."""
        root = self.data
        for folder in ("metadata", "dish_ids/splits"):
            (root / folder).mkdir(parents=True, exist_ok=True)
        rows = []
        for number, (name, (ingredients, depth)) in enumerate(dishes.items()):
            folder = root / "n5k/realsense_overhead" / name
            folder.mkdir(parents=True)
            picture(number, (WIDTH, HEIGHT)).save(folder / "rgb.png")
            Image.fromarray(depth).save(folder / "depth_raw.png")
            foods = "".join(f",ingr_1,{food},{grams},9,9,9,9" for food, grams in ingredients.items())
            rows.append(f"{name},100,50,1,2,3{foods}\n")
        (root / "metadata/dish_metadata_cafe1.csv").write_text("".join(rows))
        (root / "metadata/dish_metadata_cafe2.csv").write_text("")
        (root / "dish_ids/splits/depth_test_ids.txt").write_text("\n".join(held_out))
        paths = ["n5k/realsense_overhead/", "metadata/dish_metadata_cafe1.csv", "dish_ids/splits/"]
        self.describe("nutrition5k", paths, ["rice", "peas", "salt"], {"rice": "white_rice", "peas": "peas"})
        file = self.descriptions / "nutrition5k/dataset.json"
        lens = {"fx": FOCAL, "fy": FOCAL, "cx": WIDTH / 2 - 0.5, "cy": HEIGHT / 2 - 0.5}
        file.write_text(json.dumps(json.loads(file.read_text()) | {"lens": lens}))

    def metafood3d(self, objects: dict[str, metafood3d.Mesh], scale=0.001) -> None:
        """Each object as `category/name`, textured like no other."""
        for number, (name, mesh) in enumerate(objects.items()):
            for folder in ("metafood3d/3D_Mesh", "metafood3d_textures/3D_Mesh"):
                (self.data / folder / name).mkdir(parents=True)
            write(mesh, self.data / "metafood3d/3D_Mesh" / name / "x.obj", scale)
            picture(1000 + number).save(self.data / "metafood3d_textures/3D_Mesh" / name / "x.png")
        self.describe("metafood3d", ["metafood3d/3D_Mesh/"], ["Rice", "Pie"], {"Rice": "white_rice"})
        self.describe("metafood3d_textures", ["metafood3d_textures/3D_Mesh/"], [], {})

    def capture(self, attempt: str, use: str | None, seed: int, **members) -> Path:
        """A capture's pair as `medata derive` writes it."""
        folder = self.data / "derived/shape" / attempt
        folder.mkdir(parents=True)
        picture(seed, (400, 300)).save(folder / "photo.jpg")
        confidence = np.tile(np.array([0, 1, 2, 2], dtype=np.uint8), (3, 1))
        tensors = {
            "depth": np.linspace(0.3, 0.4, 12, dtype=np.float32).reshape(3, 4),
            "confidence": confidence,
            "food": np.full((6, 8), PEAS, dtype=np.uint8),
            "plane": np.array([0, 0, -1, 0.4], dtype=np.float32),
            "lens": np.array([3, 3, 2, 1.5], dtype=np.float32),
        }
        write_tensors(folder / "shape.tensors", tensors)
        content = {"capture": attempt, "use": use, "food_list_version": mapping.food_list()["version"]}
        (folder / "shape.json").write_text(json.dumps(content | members))
        return self.data / "derived"

    def prepare(self, *arguments: str, kind="reconstruction", out: Path | None = None, seed: int = 7) -> Path:
        out = out or self.out
        given = ["--kind", kind, *arguments, "--split-seed", str(seed), "--out", str(out)]
        assert prepare.main(given) == 0
        return out


def skipped(capsys) -> dict[str, int]:
    """The reasons counted, those with none left out."""
    counts = [line.rsplit(None, 1) for line in capsys.readouterr().out.splitlines() if line.startswith("  ")]
    assert {reason.strip() for reason, _ in counts} == {str(reason) for reason in prepare.Skip}
    return {reason.strip(): int(count) for reason, count in counts if count != "0"}


def target_of(prepared: Path, file: str) -> dict[str, np.ndarray]:
    image = prepared / file
    return read_tensors(image.parent.parent / "targets" / f"{image.stem}.tensors")


@pytest.fixture
def kitchen(tmp_path, monkeypatch) -> Kitchen:
    kitchen = Kitchen(tmp_path)
    kitchen.data.mkdir()
    monkeypatch.setenv("MEDATA_DATA", str(kitchen.data))
    monkeypatch.setattr(datasets, "DESCRIPTIONS", kitchen.descriptions)
    return kitchen


@pytest.fixture
def table(kitchen) -> Kitchen:
    """Thirty plates, one of them photographed three times, and twelve scanned objects."""
    dishes = {f"dish_{number}": ({"rice": 100 - number, "salt": 1}, dish_depth()) for number in range(1, 31)}
    dishes["dish_31"] = ({"peas": 5}, dish_depth())
    dishes["dish_32"] = ({"peas": 5, "rice": 1}, dish_depth())
    dishes["dish_33"] = ({"peas": 9, "rice": 1}, dish_depth())
    kitchen.nutrition5k(dishes, held_out=["dish_4", "dish_32"])
    kitchen.metafood3d(
        {f"{'Rice' if number % 2 else 'Pie'}/x_{number}": box(60 + number, 50, 30) for number in range(12)}
    )
    return kitchen


# The prepared set


def test_images_jsonl_has_one_line_per_pair_with_the_hashes_of_the_leak_check(table):
    prepared = table.prepare("--sources", "nutrition5k", "metafood3d")
    pairs = lines(prepared)
    assert {pair["source"] for pair in pairs} == {"nutrition5k", "metafood3d"}
    for pair in pairs:
        members = ["split", "file", "source", "object", "sha256", "difference_hash"]
        assert list(pair) == members + ["volume_cm3"] * (pair["source"] == "metafood3d")
        content = (prepared / pair["file"]).read_bytes()
        assert pair["file"].startswith(f"{pair['split']}/images/{pair['source']}_")
        assert fingerprint(content) == {name: pair[name] for name in ("sha256", "difference_hash")}
    for split in ("train", "val", "heldout"):
        stems = {Path(pair["file"]).stem for pair in pairs if pair["split"] == split}
        assert stems
        assert {file.stem for file in (prepared / split / "images").iterdir()} == stems
        assert {file.stem for file in (prepared / split / "targets").iterdir()} == stems


def test_prepared_json_holds_every_member(table):
    prepared = table.prepare("--sources", "nutrition5k", "metafood3d", kind="completion")
    content = json.loads((prepared / "prepared.json").read_text())
    sources = {source["id"]: source for source in content.pop("sources")}
    assert list(sources) == ["nutrition5k", "metafood3d", "metafood3d_textures"]
    assert all(set(source) == {"id", "version", "sha256"} for source in sources.values())
    counts = {
        split: sum(pair["split"] == split for pair in lines(prepared))
        for split in ("train", "val", "heldout")
    }
    assert content == {
        "id": "both",
        "kind": "completion",
        "mappings": {"nutrition5k": "nutrition5k map 1", "metafood3d": "metafood3d map 1"},
        "split_seed": 7,
        "food_list_version": mapping.food_list()["version"],
        "channels": CHANNELS,
        "images": counts,
        "images_sha256": hashlib.sha256((prepared / "images.jsonl").read_bytes()).hexdigest(),
    }


def test_all_pairs_of_one_plate_or_object_are_in_one_split(table):
    pairs = lines(table.prepare("--sources", "nutrition5k", "metafood3d"))
    splits = {}
    for pair in pairs:
        splits.setdefault((pair["source"], pair["object"]), set()).add(pair["split"])
    assert all(len(found) == 1 for found in splits.values())
    plate = [pair for pair in pairs if pair["object"] == "dish_31"]
    assert len(plate) == 3 and splits["nutrition5k", "dish_31"] == {"heldout"}


def test_nutrition5k_holds_out_its_published_test_split_and_no_other_plate(table):
    pairs = lines(table.prepare("--sources", "nutrition5k"))
    of = {split: {pair["object"] for pair in pairs if pair["split"] == split} for split in ("val", "heldout")}
    assert of["heldout"] == {"dish_4", "dish_31"}
    assert len(of["val"]) == 2


def test_the_same_sources_and_seed_give_the_same_set(table, tmp_path):
    first = table.prepare("--sources", "nutrition5k", "metafood3d")
    again = table.prepare("--sources", "nutrition5k", "metafood3d", out=tmp_path / "again")
    other = table.prepare("--sources", "nutrition5k", "metafood3d", out=tmp_path / "other", seed=8)
    assert (first / "images.jsonl").read_bytes() == (again / "images.jsonl").read_bytes()
    assert (first / "images.jsonl").read_bytes() != (other / "images.jsonl").read_bytes()
    for pair in lines(first):
        target = pair["file"].replace("images", "targets").replace(".png", ".tensors")
        assert (first / target).read_bytes() == (again / target).read_bytes()


def test_a_held_out_copy_of_a_training_photo_is_left_out_with_its_target(kitchen, capsys):
    dishes = {f"dish_{number}": ({"rice": 50 - number}, dish_depth()) for number in range(3)}
    kitchen.nutrition5k(dishes, held_out=["dish_2"])
    photos = kitchen.data / "n5k/realsense_overhead"
    (photos / "dish_2/rgb.png").write_bytes((photos / "dish_0/rgb.png").read_bytes())
    redescribe(kitchen, "nutrition5k")
    prepared = kitchen.prepare("--sources", "nutrition5k")
    assert {pair["split"] for pair in lines(prepared)} == {"train"}
    assert not list((prepared / "heldout/images").iterdir()) + list((prepared / "heldout/targets").iterdir())
    assert skipped(capsys) == {"copy of a training image": 1}


def test_only_a_completion_pair_holds_the_coarse_depth(table, tmp_path):
    sources = ("--sources", "nutrition5k", "metafood3d")
    reconstruction = table.prepare(*sources)
    completion = table.prepare(*sources, kind="completion", out=tmp_path / "completion")
    tensors = {"depth", "readings", "food", "plane", "lens"}
    for pair in lines(reconstruction):
        assert set(target_of(reconstruction, pair["file"])) == tensors
        found = target_of(completion, pair["file"])
        assert set(found) == tensors | {"coarse"}
        assert found["coarse"].shape == (192, 256) and found["coarse"].dtype == np.float32
        assert 0.3 < np.median(found["coarse"][found["coarse"] > 0]) < 0.4


def test_a_coarse_pixel_is_the_mean_of_the_readings_in_it():
    depth = np.zeros((384, 512))
    depth[:2, :2] = [[0.3, 0.32], [0, 0.34]]
    coarse = prepare._coarse(depth)
    assert coarse[0, 0] == pytest.approx(0.32) and coarse[0, 1] == 0


# Refusals and skips


def test_an_absent_source_is_reported_and_the_others_are_prepared(table, capsys):
    (table.data / "metadata/dish_metadata_cafe1.csv").unlink()
    prepared = table.prepare("--sources", "nutrition5k", "metafood3d")
    assert "nutrition5k: absent" in capsys.readouterr().out
    assert {pair["source"] for pair in lines(prepared)} == {"metafood3d"}
    content = json.loads((prepared / "prepared.json").read_text())
    assert list(content["mappings"]) == ["metafood3d"]


def test_meshes_without_their_textures_are_an_absent_source(table, capsys):
    (table.data / "metafood3d_textures/3D_Mesh").rename(table.data / "elsewhere")
    prepared = table.prepare("--sources", "nutrition5k", "metafood3d")
    assert "metafood3d_textures: absent" in capsys.readouterr().out
    assert {pair["source"] for pair in lines(prepared)} == {"nutrition5k"}
    content = json.loads((prepared / "prepared.json").read_text())
    assert [source["id"] for source in content["sources"]] == ["nutrition5k"]


def test_a_dataset_without_shape_is_refused_and_nothing_is_written(table):
    table.describe("photos", ["metadata/dish_metadata_cafe1.csv"], ["pie"], {})
    with pytest.raises(Refused, match="photos: no shape to prepare"):
        table.prepare("--sources", "nutrition5k", "photos")
    assert not table.out.exists()


def test_what_cannot_be_used_is_counted_and_the_rest_prepared(kitchen, capsys):
    good, near_table = dish_depth(), dish_depth()
    near_table[:] = 4100
    dishes = {
        "dish_1": ({"rice": 9}, good),
        "dish_2": ({"rice": 8}, good // 10),
        "dish_3": ({"rice": 7}, good + 1600),
        "dish_4": ({"rice": 6}, dish_depth(food_mm=0)),
        "dish_5": ({"rice": 5}, near_table),
        "dish_6": ({"rice": 4}, good),
    }
    kitchen.nutrition5k(dishes)
    file = kitchen.data / "n5k/realsense_overhead/dish_6/depth_raw.png"
    content = file.read_bytes()
    file.write_bytes(b"x" * len(content))
    kitchen.metafood3d({"Rice/x_1": box(60, 50, 30)}, scale=1)
    for id in ("nutrition5k", "metafood3d"):
        redescribe(kitchen, id)
    prepared = kitchen.prepare("--sources", "nutrition5k", "metafood3d")
    assert [pair["object"] for pair in lines(prepared)] == ["dish_1"]
    assert skipped(capsys) == {
        "depth out of band": 2,
        "no food above the plate": 2,
        "unreadable photo or shape": 1,
        "unit check": 1,
    }


def redescribe(kitchen: Kitchen, id: str) -> None:
    """Describes a dataset's files as they now are."""
    datasets.verify(id)
    file = kitchen.descriptions / id / "dataset.json"
    content = json.loads(file.read_text())
    verified = json.loads(datasets.verified_file(id).read_text())["files"]
    for entry in content["files"]:
        entry["sha256"] = datasets.checksum(entry["path"], verified)
    file.write_text(json.dumps(content))


# Nutrition5k


@pytest.fixture
def rice(kitchen):
    """The target of one dish of rice, given its raw depth."""

    def prepared(depth: np.ndarray) -> dict[str, np.ndarray]:
        kitchen.nutrition5k({"dish_1": ({"rice": 9}, depth)})
        out = kitchen.prepare("--sources", "nutrition5k")
        assert (out / "train/images/nutrition5k_dish_1.png").is_symlink()
        return target_of(out, "train/images/nutrition5k_dish_1.png")

    return prepared


def test_a_dishs_target_plane_is_the_plates_as_its_depth_gives_it(rice):
    target = rice(dish_depth())
    assert target["plane"][:3] == pytest.approx(TILT, abs=1e-3)
    assert target["plane"][3] == pytest.approx(0.36 * -TILT[2], abs=2e-4)
    assert target["lens"].tolist() == [FOCAL, FOCAL, WIDTH / 2, HEIGHT / 2]


def test_the_plate_is_found_under_noise_and_beside_a_higher_food(rice):
    noise = np.random.default_rng(1).normal(0, 8, (HEIGHT, WIDTH))
    target = rice((dish_depth(food_mm=40) + noise).round().astype(np.uint16))
    assert target["plane"][:3] == pytest.approx(TILT, abs=3e-3)
    assert target["plane"][3] == pytest.approx(0.36 * -TILT[2], abs=5e-4)


@pytest.mark.parametrize("height, is_food", [(2.7, False), (3.3, True), (20, True)])
def test_food_is_what_stands_more_than_3_mm_above_the_plate(rice, height, is_food):
    depth = dish_depth(food_mm=20)
    depth[80:90, 70:90] = dish_depth(food_mm=0)[80:90, 70:90] - round(height * 10)
    food = rice(depth)["food"].copy()
    assert (food[80:90, 70:90] == (RICE if is_food else BACKGROUND)).all()
    food[80:90, 70:90] = BACKGROUND
    assert ((food == RICE) == food_at()).all() and (food[~food_at()] == BACKGROUND).all()


def test_a_dishs_depth_is_in_metres_with_the_readings_marked(rice):
    raw = dish_depth()
    raw[60, 75] = 0
    target = rice(raw)
    near = (raw > 0) & (raw <= 4000)
    assert (target["readings"] == near).all()
    assert target["depth"][near] == pytest.approx(raw[near] / 10_000, abs=1e-6)
    assert (target["depth"][~near] == 0).all() and target["food"][60, 75] == BACKGROUND


@pytest.mark.parametrize(
    "ingredients, food", [({"rice": 9}, RICE), ({"rice": 9, "peas": 1}, UNKNOWN), ({"salt": 1}, UNKNOWN)]
)
def test_a_dish_has_a_class_when_all_its_ingredients_have_the_same(kitchen, ingredients, food):
    kitchen.nutrition5k({"dish_1": (ingredients, dish_depth())})
    prepared = kitchen.prepare("--sources", "nutrition5k")
    target = target_of(prepared, "train/images/nutrition5k_dish_1.png")
    assert set(np.unique(target["food"])) == {food, BACKGROUND}


# MetaFood3D


def test_an_objects_target_is_its_render(kitchen):
    kitchen.metafood3d({"Rice/x_1": box(60, 50, 30), "Pie/x_1": box(80, 50, 20)})
    prepared = kitchen.prepare("--sources", "metafood3d")
    rice, pie = sorted(lines(prepared), key=lambda pair: pair["object"], reverse=True)
    assert rice["object"] == "Rice__x_1" and rice["volume_cm3"] == pytest.approx(90)
    target = target_of(prepared, rice["file"])
    assert set(np.unique(target["food"])) == {RICE, BACKGROUND}
    assert np.allclose(target["depth"][target["food"] == RICE], 0.32)
    assert (target["readings"] == 1).all()
    assert set(np.unique(target_of(prepared, pie["file"])["food"])) == {UNKNOWN, BACKGROUND}
    with Image.open(prepared / rice["file"]) as photo:
        assert photo.size == (640, 480)
        assert np.ptp(np.asarray(photo)[target["food"] == RICE]) > 50


def test_an_objects_target_plane_is_the_one_its_depth_gives(kitchen):
    kitchen.metafood3d({"Rice/x_1": box(60, 50, 30)})
    prepared = kitchen.prepare("--sources", "metafood3d")
    target = target_of(prepared, lines(prepared)[0]["file"])
    points = prepare.in_space(target["depth"].astype(float), target["lens"].astype(float))
    around = points[target["food"] == BACKGROUND]
    assert target["plane"].tolist() == pytest.approx([0, 0, -1, 0.35])
    assert np.abs(around @ target["plane"][:3] + target["plane"][3]).max() < 1e-6


# The corpus


def test_a_captures_use_decides_its_split(kitchen, capsys):
    kitchen.metafood3d({"Rice/x_1": box(60, 50, 30)})
    kitchen.capture("training-1", "training", 301)
    kitchen.capture("evaluation-1", "evaluation", 302)
    kitchen.capture("old-1", "training", 303, food_list_version="1999-01-01.1")
    derived = kitchen.capture("none-1", None, 304)
    prepared = kitchen.prepare("--sources", "metafood3d", "--corpus-pairs", str(derived))
    corpus = {pair["file"]: pair["object"] for pair in lines(prepared) if pair["source"] == "corpus"}
    assert corpus == {
        "heldout/images/corpus_evaluation-1.jpg": "evaluation-1",
        "train/images/corpus_training-1.jpg": "training-1",
    }
    content = json.loads((prepared / "prepared.json").read_text())
    assert [source["id"] for source in content["sources"]][-1] == "corpus"
    assert "corpus" not in content["mappings"]
    assert skipped(capsys) == {"no use": 1, "labels of another food list": 1}


def test_a_captures_target_is_what_its_sensor_measured(kitchen):
    kitchen.metafood3d({"Rice/x_1": box(60, 50, 30)})
    derived = kitchen.capture("one", "training", 301)
    written = read_tensors(derived / "shape/one/shape.tensors")
    prepared = kitchen.prepare("--sources", "metafood3d", "--corpus-pairs", str(derived), kind="completion")
    target = target_of(prepared, "train/images/corpus_one.jpg")
    assert target["readings"].tolist() == [[0, 0, 1, 1]] * 3
    for name in ("depth", "food", "plane", "lens"):
        assert (target[name] == written[name]).all() and target[name].dtype == written[name].dtype
    # The phone gives the model every distance, whatever its confidence.
    assert (target["coarse"] == written["depth"]).all()

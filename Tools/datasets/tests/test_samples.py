"""What `medata dataset-samples` is given of a dish or an object, as the bytes it reads."""

import io
import json
from zipfile import ZipFile

import numpy as np
import pytest
from PIL import Image

from datasets import datasets, metafood3d, samples
from datasets.datasets import Refused
from datasets.tests.test_metafood3d import box
from shape.tests.test_prepare import Kitchen, dish_depth

MAIN = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"


class Weighed(Kitchen):
    """The small copies of the two datasets, with the workbook of the objects' weights."""

    def weights(self, rows: list[tuple[str, str, str | None]]) -> None:
        texts, body = ["Object_name", "Food_Type"], ""
        for number, (category, name, grams) in enumerate(rows, 2):
            texts += [category, name]
            cells = "".join(
                f'<c r="{c}{number}" t="s"><v>{len(texts) - 2 + i}</v></c>' for i, c in enumerate("AB")
            )
            # An empty cell keeps its place in the sheet and has no value.
            weight = "" if grams is None else f"<v>{grams}</v>"
            body += (
                f'<row r="{number}">{cells}<c r="D{number}">{weight}</c><c r="E{number}"><v>7</v></c></row>'
            )
        heading = '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>'
        with ZipFile(self.data / "weights.xlsx", "w") as workbook:
            strings = "".join(f"<si><t>{text}</t></si>" for text in texts)
            workbook.writestr("xl/sharedStrings.xml", f'<sst xmlns="{MAIN}">{strings}</sst>')
            sheet = f'<worksheet xmlns="{MAIN}"><sheetData>{heading}{body}</sheetData></worksheet>'
            workbook.writestr("xl/worksheets/sheet1.xml", sheet)
        self.describe("metafood3d_nutrition", ["weights.xlsx"], [], {})


@pytest.fixture
def kitchen(tmp_path, monkeypatch) -> Weighed:
    kitchen = Weighed(tmp_path)
    kitchen.data.mkdir()
    monkeypatch.setenv("MEDATA_DATA", str(kitchen.data))
    monkeypatch.setattr(datasets, "DESCRIPTIONS", kitchen.descriptions)
    return kitchen


def given(id: str) -> dict[str, dict]:
    """What is written of each dish by its name, read as `medata` reads it."""
    out = io.BytesIO()
    assert samples.main([id], out) == 0
    out.seek(0)
    found = {}
    while line := out.readline():
        entry = json.loads(line)
        if "skipped" not in entry:
            entry["photo"] = out.read(entry["photo_bytes"])
            width, height = entry["size"]
            entry["depth"] = np.frombuffer(out.read(width * height * 4), "<f4").reshape(height, width)
        found[entry["name"]] = entry
    return found


def test_a_dish_has_its_photo_its_depth_its_lens_and_the_grams_of_each_food(kitchen):
    kitchen.nutrition5k({"dish_1": ({"rice": 80.5, "peas": 3, "salt": 1}, dish_depth())})
    dish = given("nutrition5k")["dish_1"]
    assert dish["grams"] == {"white_rice": 80.5, "peas": 3, "unknown_food": 1}
    assert dish["photo"] == (kitchen.data / "n5k/realsense_overhead/dish_1/rgb.png").read_bytes()
    assert dish["size"] == [160, 120] and dish["lens"] == [154, 154, 80, 60]
    # 20 mm of food on a plate 360 mm away, and no reading of the table beyond 400 mm.
    assert dish["depth"].max() < 400 and dish["depth"][0, 0] == 0
    assert dish["depth"][60, 80] == pytest.approx(dish_depth()[60, 80] / 10)


def test_ingredients_of_one_food_are_added(kitchen):
    kitchen.nutrition5k({"dish_1": ({"rice": 80, "salt": 1}, dish_depth())})
    file = kitchen.descriptions / "nutrition5k/mapping.json"
    mapping = json.loads(file.read_text())
    mapping["map"]["salt"] = "white_rice"
    file.write_text(json.dumps(mapping))
    assert given("nutrition5k")["dish_1"]["grams"] == {"white_rice": 81}


def test_an_ingredient_of_no_mass_is_no_food_of_the_dish(kitchen):
    kitchen.nutrition5k({"dish_1": ({"rice": 80, "peas": 0, "salt": 0}, dish_depth())})
    assert given("nutrition5k")["dish_1"]["grams"] == {"white_rice": 80}


def test_dishes_that_cannot_be_samples_are_named_with_the_reason(kitchen):
    kitchen.nutrition5k(
        {
            "dish_1": ({"rice": 5}, dish_depth()),
            "dish_2": ({"rice": 5, "peas": 1}, dish_depth()),
            "dish_3": ({"salt": 5}, dish_depth()),
            "dish_4": ({"peas": 5}, dish_depth() // 10),
            "dish_5": ({"peas": 7}, dish_depth()),
        },
        held_out=["dish_2"],
    )
    found = given("nutrition5k")
    # Dish 1 is on the plate of dish 2.
    assert {name: dish.get("skipped") for name, dish in found.items()} == {
        "dish_1": "published test split",
        "dish_2": "published test split",
        "dish_3": "no food of the food list",
        "dish_4": "depth out of band",
        "dish_5": None,
    }


def test_an_object_is_seen_from_above_with_its_weight(kitchen):
    kitchen.metafood3d({"Rice/Rice_1": box(60, 50, 30)})
    kitchen.weights([("Rice", "rice_1", "123.5")])
    found = given("metafood3d")["Rice__Rice_1"]
    assert found["grams"] == {"white_rice": 123.5}
    assert found["size"] == [640, 480] and found["lens"] == list(metafood3d.LENS)
    assert found["depth"][240, 320] == pytest.approx(320) and found["depth"][0, 0] == 350
    assert Image.open(io.BytesIO(found["photo"])).size == (640, 480)


def test_objects_that_cannot_be_samples_are_named_with_the_reason(kitchen):
    kitchen.metafood3d({name: box(60, 50, 30) for name in ("Rice/a", "Rice/b", "Pie/c")})
    kitchen.weights([("Rice", "a", None), ("Pie", "c", "5")])
    reasons = {name: found.get("skipped") for name, found in given("metafood3d").items()}
    assert reasons == {"Rice__a": "no weight", "Rice__b": "no weight", "Pie__c": "no food of the food list"}


def test_a_mesh_of_another_unit_is_named_with_the_reason(kitchen):
    kitchen.metafood3d({"Rice/a": box(60, 50, 30)}, scale=1)
    kitchen.weights([("Rice", "a", "5")])
    assert given("metafood3d")["Rice__a"]["skipped"] == "unit check"


def test_a_dataset_without_depth_is_refused(kitchen):
    with pytest.raises(Refused, match="^foodseg103: no depth and weights"):
        samples.main(["foodseg103"], io.BytesIO())


def test_a_dataset_that_is_not_the_one_described_is_refused(kitchen):
    kitchen.nutrition5k({"dish_1": ({"rice": 5}, dish_depth())})
    (kitchen.data / "metadata/dish_metadata_cafe2.csv").write_text("changed")
    file = kitchen.data / "metadata/dish_metadata_cafe1.csv"
    file.write_text(file.read_text() + "\n")
    with pytest.raises(Refused, match="^nutrition5k: not verified"):
        samples.main(["nutrition5k"], io.BytesIO())

"""The Nutrition5k reader: units, the depth band, and which dishes are one plate."""

import numpy as np
import pytest
from PIL import Image

from datasets import nutrition5k
from datasets.skips import Skipped


def depth(value: int, *others: int) -> np.ndarray:
    """A raw depth image of one value, but for its first pixels."""
    raw = np.full((4, 6), value, dtype=np.uint16)
    raw.flat[: len(others)] = others
    return raw


def test_a_unit_is_a_tenth_of_a_millimetre_and_0_is_no_reading():
    found = nutrition5k.millimetres(depth(3500, 0, 3456))
    assert found[0, :3].tolist() == [0, pytest.approx(345.6), 350]


def test_a_value_above_400_mm_is_no_reading():
    found = nutrition5k.millimetres(depth(3500, 4000, 4001, 65535))
    assert found[0, :4].tolist() == [400, 0, 0, 350]


@pytest.mark.parametrize("raw", [2500, 5000])
def test_a_median_at_either_end_of_the_band_is_read(raw):
    nutrition5k.millimetres(depth(raw))


@pytest.mark.parametrize("raw", [2499, 5001, 373, 0])
def test_a_median_outside_250_to_500_mm_is_out_of_band(raw):
    with pytest.raises(Skipped, match="^depth out of band$"):
        nutrition5k.millimetres(depth(raw))


def test_the_median_is_of_the_readings_alone_and_taken_before_the_far_ones_go():
    raw = depth(0, *[3500] * 5)
    assert (nutrition5k.millimetres(raw) > 0).sum() == 5
    raw = depth(5100, *[3500] * 11)
    with pytest.raises(Skipped):
        nutrition5k.millimetres(raw)


def test_a_depth_file_is_read(tmp_path):
    Image.fromarray(depth(3500)).save(tmp_path / "depth_raw.png")
    assert (nutrition5k.read_depth(tmp_path / "depth_raw.png") == 350).all()


ROW = "{dish},100,{total},1,2,3{ingredients}\n"


@pytest.fixture
def dishes(store):
    """Writes the dataset's own files for dishes given as `name: {ingredient: grams}`."""

    def write(cafe1: dict, cafe2: dict | None = None, held_out=()) -> list[nutrition5k.Dish]:
        for number, cafe in enumerate((cafe1, cafe2 or {}), 1):
            rows = []
            for dish, foods in cafe.items():
                ingredients = "".join(f",ingr_1,{food},{grams},9,9,9,9" for food, grams in foods.items())
                rows.append(ROW.format(dish=dish, total=sum(foods.values()), ingredients=ingredients))
                store.write(f"n5k/realsense_overhead/{dish}/rgb.png", "")
            store.write(f"metadata/dish_metadata_cafe{number}.csv", "".join(rows))
        store.write("dish_ids/splits/depth_test_ids.txt", "".join(f"{dish}\n" for dish in held_out))
        return nutrition5k.read_dishes()

    return write


def test_a_dish_has_its_photo_its_depth_and_its_ingredients_masses(dishes, store):
    first, second = dishes({"dish_20": {" pasta ": 80.5, "peas": 3}}, {"dish_100": {"rice": 7}})
    assert first.ingredients == {"pasta": 80.5, "peas": 3}
    assert first.photo == store.data / "n5k/realsense_overhead/dish_20/rgb.png"
    assert first.depth == store.data / "n5k/realsense_overhead/dish_20/depth_raw.png"
    assert second.name == "dish_100" and second.ingredients == {"rice": 7}


def test_a_dish_with_no_overhead_photo_is_left_out(dishes, store):
    dishes({"dish_1": {"rice": 1}})
    with (store.data / "metadata/dish_metadata_cafe1.csv").open("a") as file:
        file.write(ROW.format(dish="dish_2", total=1, ingredients=",ingr_1,rice,1,9,9,9,9"))
    assert [dish.name for dish in nutrition5k.read_dishes()] == ["dish_1"]


def test_a_dish_that_adds_to_the_one_before_it_is_on_the_same_plate(dishes):
    found = dishes(
        {
            "dish_100": {"rice": 50, "peas": 10, "beef": 30},
            "dish_9": {"rice": 50},
            "dish_20": {"peas": 10, "rice": 50},
            "dish_101": {"rice": 50, "peas": 10, "beef": 29},
            "dish_102": {"rice": 50, "peas": 10, "tofu": 29},
        }
    )
    assert {dish.name: dish.plate for dish in found} == {
        "dish_9": "dish_9",
        "dish_20": "dish_9",
        "dish_100": "dish_9",
        "dish_101": "dish_101",
        "dish_102": "dish_102",
    }


def test_a_plate_with_a_dish_of_the_published_test_split_is_held_out_whole(dishes):
    found = dishes(
        {"dish_1": {"rice": 5}, "dish_2": {"rice": 5, "peas": 1}, "dish_3": {"beef": 5}}, held_out=["dish_2"]
    )
    assert [dish.held_out for dish in found] == [True, True, False]

import json
import re

import pytest

from datasets import datasets, mapping
from datasets.datasets import Refused, describe

# Every described dataset whose classes the food list covers.
MAPPED = sorted(file.parent.name for file in datasets.DESCRIPTIONS.glob("*/mapping.json"))


@pytest.fixture
def rice(store):
    store.describe("plates", [store.write("plates.txt", "x")], classes=("rice", "peas", "tart"))

    def write(**members) -> dict:
        content = {
            "version": "1",
            "dataset": "plates",
            "source_classes_sha256": mapping.classes_checksum(["rice", "peas", "tart"]),
            "food_list_version": mapping.food_list()["version"],
            "map": {"rice": "white_rice", "peas": "peas"},
        }
        (store.descriptions / "plates/mapping.json").write_text(json.dumps(content | members))
        return describe("plates")

    return write


def test_a_class_absent_from_the_map_becomes_unknown_food(rice):
    assert mapping.read_mapping(rice())["map"] == {
        "rice": "white_rice",
        "peas": "peas",
        "tart": "unknown_food",
    }


@pytest.mark.parametrize(
    "members, message",
    [
        ({"source_classes_sha256": "0" * 64}, "another class list"),
        ({"food_list_version": "1999-01-01.1"}, "food list 1999-01-01.1"),
        ({"map": {"rice": "white_rise"}}, "white_rise"),
        ({"map": {"ryce": "white_rice"}}, "ryce"),
    ],
)
def test_a_mapping_for_other_lists_is_refused(rice, members, message):
    with pytest.raises(Refused, match=message):
        mapping.read_mapping(rice(**members))


def test_a_dataset_without_a_mapping_is_refused(store):
    store.describe("plates", [store.write("plates.txt", "x")])
    with pytest.raises(Refused, match="no mapping"):
        mapping.read_mapping(describe("plates"))


@pytest.mark.parametrize("id", MAPPED)
def test_every_committed_mapping_is_accepted_and_names_its_dataset(id):
    assert mapping.read_mapping(describe(id))["dataset"] == id


def committed(id: str) -> dict[str, str]:
    return mapping.read_mapping(describe(id))["map"]


@pytest.mark.parametrize(
    "source, food",
    [
        ("background", "background"),
        ("sauce", "background"),
        ("french fries", "chips"),
        ("rice", "white_rice"),
        ("wine", "wine"),
        ("juice", "fruit_juice"),
        ("soup", "soup"),
        # It has no class of its own on the food list.
        ("milkshake", "unsupported_liquid"),
        ("candy", "unknown_food"),
    ],
)
def test_foodseg103(source, food):
    assert committed("foodseg103")[source] == food


@pytest.mark.parametrize(
    "source, food",
    [
        ("porridge-prepared-with-partially-skimmed-milk", "cereal"),
        ("muesli", "cereal"),
        ("corn-flakes", "cereal"),
        ("rice-whole-grain", "brown_rice"),
        ("bread-wholemeal", "wholemeal_bread"),
        ("bread-whole-wheat", "wholemeal_bread"),
        ("mashed-potatoes-prepared-with-full-fat-milk-with-butter", "mashed_potato"),
        ("rice", "white_rice"),
        ("pasta-spaghetti", "pasta"),
        ("bread-white", "white_bread"),
        ("potatoes-steamed", "boiled_potato"),
        ("chips-french-fries", "chips"),
        ("espresso-with-caffeine", "coffee"),
        ("champagne", "wine"),
        ("soup-pumpkin", "soup"),
        ("juice-orange", "fruit_juice"),
        ("coca-cola", "unsupported_liquid"),
        # Their carbohydrate is not that of cow's milk.
        ("oat-milk", "unsupported_liquid"),
        ("soya-drink-soy-milk", "unsupported_liquid"),
        ("bolognaise-sauce", "background"),
        ("mayonnaise", "background"),
        ("tiramisu", "unknown_food"),
    ],
)
def test_foodrec2022(source, food):
    assert committed("foodrec2022")[source] == food


@pytest.mark.parametrize(
    "id, source, food",
    [
        ("nutrition5k", "brown rice", "brown_rice"),
        ("nutrition5k", "wheat bread", "wholemeal_bread"),
        ("nutrition5k", "french fries", "chips"),
        ("nutrition5k", "cod", "white_fish"),
        # Two foods of the list could be meant.
        ("nutrition5k", "rice", "unknown_food"),
        ("nutrition5k", "potatoes", "unknown_food"),
        ("nutrition5k", "bread", "unknown_food"),
        ("metafood3d", "French_Fry", "chips"),
        ("metafood3d", "Mashed_Potato", "mashed_potato"),
        ("metafood3d", "Rice", "unknown_food"),
        ("food101", "french_fries", "chips"),
        ("food101", "spaghetti_bolognese", "pasta"),
        ("food101", "pizza", "unknown_food"),
        ("vlm_food_benchmark", "Wholemeal bread", "wholemeal_bread"),
        ("vlm_food_benchmark", "boiled potatoes", "boiled_potato"),
        ("vlm_food_benchmark", "Pasta with tomato sauce", "pasta"),
        ("vlm_food_benchmark", "Peas and carrots", "mixed_vegetables"),
        # Two foods of the list are in it.
        ("vlm_food_benchmark", "Boiled carrots and potatoes", "unknown_food"),
    ],
)
def test_the_other_datasets(id, source, food):
    assert committed(id)[source] == food


def test_coated_fish_and_green_beans_have_no_class_of_another_carbohydrate():
    """Requirement 2.9."""
    fish = re.compile(r"fish.*(bread|batter|finger)|(bread|batter)\w*[ -](fish|cod)", re.IGNORECASE)
    beans = re.compile(r"(gre+n|french)[ -]bean|snow peas", re.IGNORECASE)
    found = {"fish": 0, "beans": 0}
    for id in MAPPED:
        for source, food in committed(id).items():
            if fish.search(source):
                assert food == "unknown_food", (id, source)
                found["fish"] += 1
            elif beans.search(source):
                assert food != "peas", (id, source)
                found["beans"] += 1
    assert found["fish"] >= 5 and found["beans"] >= 5
    for id, source in [
        ("foodseg103", "snow peas"),
        ("foodseg103", "green beans"),
        ("foodseg103", "French beans"),
        ("foodrec2022", "french-beans"),
        ("foodrec2022", "green-bean-steamed-without-addition-of-salt"),
    ]:
        assert committed(id)[source] == "mixed_vegetables"
    assert committed("foodrec2022")["peas"] == "peas"


def test_every_dataset_of_foods_has_a_mapping():
    foods = {
        "foodseg103",
        "foodrec2022",
        "nutrition5k",
        "metafood3d",
        "food101",
        "food201",
        "vlm_food_benchmark",
    }
    assert set(MAPPED) == foods


def test_a_name_written_two_ways_has_one_food():
    names = committed("vlm_food_benchmark")
    assert len({(name.lower(), food) for name, food in names.items()}) == len(
        {name.lower() for name in names}
    )

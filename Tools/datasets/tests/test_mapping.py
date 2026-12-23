import json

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


@pytest.mark.parametrize(
    "id, source, food",
    [
        ("foodrec2022", "chicken-nuggets", "breaded_chicken"),
        ("foodrec2022", "cordon-bleu-from-pork-schnitzel-fried", "cordon_bleu"),
        ("foodrec2022", "fish-fingers-breaded", "breaded_fish"),
        ("foodrec2022", "fish-crunchies-battered", "breaded_fish"),
        ("foodrec2022", "french-beans", "green_beans"),
        ("foodrec2022", "peas", "peas"),
        ("foodseg103", "green beans", "green_beans"),
        ("foodseg103", "French beans", "green_beans"),
        ("foodseg103", "snow peas", "green_beans"),
    ],
)
def test_a_coated_food_and_green_beans_are_foods_of_their_own(id, source, food):
    """Requirement 2.9."""
    assert committed(id)[source] == food


@pytest.mark.parametrize(
    "source, food",
    [
        # Its nutrients are those of crisps, and "potato chips" is there too.
        ("chips", "crisps"),
        ("french fries", "chips"),
        # The bread alone, and the sausage alone.
        ("wraps", "flatbread"),
        ("hot dogs", "sausages"),
        ("figs", "dried_fruit"),
        ("noodles", "noodles"),
        ("snow peas", "green_beans"),
        ("spinach (raw)", "spinach"),
        ("mixed greens", "salad_leaves"),
        ("cookies", "biscuits"),
        ("biscuits", "unknown_food"),
        # The spice, a third of a gram of it.
        ("pepper", "unknown_food"),
        ("bell peppers", "pepper"),
        # The patty alone.
        ("veggie burgers", "unknown_food"),
        ("burgers", "burger"),
        ("fried chicken", "unknown_food"),
        ("chicken nuggets", "breaded_chicken"),
        ("apple pie", "fruit_pie"),
        ("pecan pie", "unknown_food"),
        ("pies", "unknown_food"),
        ("chocolate cake", "cake"),
        ("cheesecake", "unknown_food"),
        ("chocolate", "chocolate"),
        ("hot chocolate", "unknown_food"),
        ("orange juice", "fruit_juice"),
        ("squash", "unknown_food"),
        ("berries", "unknown_food"),
        ("corn", "sweetcorn"),
        ("corn on the cob", "unknown_food"),
        ("onion rings", "unknown_food"),
        ("english muffins", "unknown_food"),
        ("frozen yogurt", "unknown_food"),
        ("coleslaw", "unknown_food"),
    ],
)
def test_nutrition5k_by_the_nutrients_it_gives_each_name(source, food):
    assert committed("nutrition5k")[source] == food


@pytest.mark.parametrize(
    "source, food",
    [
        # A scone, and what is called a biscuit here.
        ("Biscuits", "unknown_food"),
        ("Cookies", "biscuits"),
        ("Tortilla", "flatbread"),
        ("Tortilla_Chips", "crisps"),
        ("Muffin", "cake"),
        ("Pie", "fruit_pie"),
        ("Chicken_Nugget", "breaded_chicken"),
        # Every thigh is coated. Of the breasts one is grilled and three are coated.
        ("Chicken_thighs", "breaded_chicken"),
        ("Chicken_breast", "unknown_food"),
        # Some of the shrimps and all of the mushrooms are coated.
        ("Shrimp", "unknown_food"),
        ("Fried mushrooms", "unknown_food"),
        # A scan in a bowl or a tub holds the bowl.
        ("Green_Bean", "green_beans"),
        ("Green_beans", "unknown_food"),
        ("Blueberries", "blueberries"),
        ("Blueberry(bowl)", "unknown_food"),
        ("Yogurt", "unknown_food"),
        ("Corn_Stick", "unknown_food"),
        ("Baked_Potato", "unknown_food"),
    ],
)
def test_metafood3d_by_what_its_scans_show(source, food):
    assert committed("metafood3d")[source] == food


@pytest.mark.parametrize(
    "source, food",
    [
        # A patty without a bun.
        ("Hamburger", "unknown_food"),
        ("Veggie burger", "unknown_food"),
        ("Fish cutlet", "breaded_fish"),
        ("Chicken cutlet", "breaded_chicken"),
        ("Pork cutlet", "pork"),
        ("breaded cutlet", "unknown_food"),
        ("Zucchini", "courgette"),
        ("Brussel sprouts", "cabbage"),
        ("Boiled brussel sprouts and carrots", "mixed_vegetables"),
        ("Green beans and carrots", "mixed_vegetables"),
        ("roasted fennels", "mixed_vegetables"),
        ("Apricots", "peach"),
        ("mandarins", "orange"),
        ("Beans", "kidney_beans"),
        ("Beans with tomato sauce", "baked_beans"),
        ("Boiled chickpeas", "chickpeas"),
        ("Chickpea soup", "soup"),
        ("boiled chickpeas and pumpkin", "unknown_food"),
        ("Cherry yogurt", "yoghurt"),
        ("Cous cous with fish", "couscous"),
        ("Mackerel with cous cous", "unknown_food"),
        ("white pizza with broccoli", "pizza"),
        ("Quiche with spinach", "quiche"),
        ("Vegetable pie", "unknown_food"),
        ("Cooked ham", "ham"),
        ("Vegetable meatballs with ham", "unknown_food"),
        ("Pasta with green beans", "pasta"),
        ("breadsticks", "unknown_food"),
    ],
)
def test_vlm_food_benchmark_by_what_its_photos_show(source, food):
    assert committed("vlm_food_benchmark")[source] == food


def test_every_dataset_of_foods_has_a_mapping():
    foods = {
        "foodseg103",
        "foodrec2022",
        "nutrition5k",
        "metafood3d",
        "vlm_food_benchmark",
    }
    assert set(MAPPED) == foods


def test_a_name_written_two_ways_has_one_food():
    names = committed("vlm_food_benchmark")
    assert len({(name.lower(), food) for name, food in names.items()}) == len(
        {name.lower() for name in names}
    )

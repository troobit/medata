"""The licence order and the licence record (requirements 2.4, 2.5)."""

from datasets.licence import rank, record


def test_licences_are_ordered_from_least_to_most_strict():
    ordered = ["Public domain", "Apache 2.0", "OGL v3", "CC BY 4.0", "CC BY-NC 4.0"]
    ranks = [rank(name) for name in ordered]
    assert ranks == sorted(set(ranks))
    assert rank("Public domain") == rank("CC0 1.0")


def test_a_licence_outside_the_order_and_one_not_recorded_rank_above_it():
    assert rank("ODbL 1.0") > rank("CC BY-NC 4.0")
    assert rank("not recorded") > rank("CC BY-NC 4.0")


def test_the_record_holds_every_dataset_and_set_of_weights(store):
    store.describe("plates", [], licence="Apache 2.0", version="2")
    store.describe_weights("net", [], licence="OGL v3")

    assert record(["plates", "net"]) == {
        "sources": [
            {
                "name": "Plates",
                "kind": "dataset",
                "version": "2",
                "licence": "Apache 2.0",
                "attribution": "plates by its authors",
            },
            {
                "name": "Net",
                "kind": "weights",
                "version": "1",
                "licence": "OGL v3",
                "attribution": "net by its authors",
            },
        ],
        "strictest": ["OGL v3"],
    }


def test_strictest_holds_every_name_at_the_highest_rank_present(store):
    store.describe("one", [], licence="CC0 1.0")
    store.describe("two", [], licence="Public domain")
    assert record(["one", "two"])["strictest"] == ["CC0 1.0", "Public domain"]

    store.describe("three", [], licence="ODbL 1.0")
    store.describe("four", [], licence="CC BY-NC 4.0")
    assert record(["one", "three", "four"])["strictest"] == ["ODbL 1.0"]


def test_weights_with_no_description_are_recorded_as_not_recorded(store):
    store.describe("open", [], licence="ODbL 1.0")

    result = record(["open", "found_somewhere"])

    assert result["sources"][1] == {
        "name": "found_somewhere",
        "kind": "weights",
        "version": "",
        "licence": "not recorded",
        "attribution": "",
    }
    assert result["strictest"] == ["ODbL 1.0", "not recorded"]


def test_a_source_named_twice_is_recorded_once(store):
    store.describe("plates", [])
    assert len(record(["plates", "plates"])["sources"]) == 1

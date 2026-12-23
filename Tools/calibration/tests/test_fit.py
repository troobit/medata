"""The calibration fit against cases worked by hand, against its own objective, and on made-up samples."""

import json
import math
import random

import numpy as np
import pytest

from calibration import fit
from datasets.mapping import food_list

DENSITIES = {"white_rice": 0.8, "peas": 0.5, "beef": 1.0}
WORKED = 0.25 + 0.25 + 0.0625
"""The variance of a factor's three effects together before any sample."""


def line(food="white_rice", grams=100.0, capture="a", source="weighed", side="fit", **volumes) -> dict:
    """A line of `calibration-samples.jsonl`. With no volumes, one by `depth` that is the grams' own."""
    volumes = volumes or {"depth": grams / DENSITIES[food]}
    shared = {"use": None, "path": "oneView"}
    return shared | {
        "capture": capture,
        "split": side,
        "source": source,
        "food": food,
        "grams": grams,
        "volumes": volumes,
    }


def together(grams: float, foods: dict[str, dict], capture="t", source="nutrition5k") -> dict:
    """A line of which only the mass of all its foods together is known."""
    parts = [{"food": food, "volumes": volumes} for food, volumes in foods.items()]
    return {"capture": capture, "split": "fit", "source": source, "grams": grams, "foods": parts}


@pytest.fixture
def run(tmp_path, capsys):
    """Fits the files' lines and gives the calibration, and what was printed as `run.said`."""
    densities = tmp_path / "densities.csv"
    rows = "".join(f"{food},{density},,,x,,\n" for food, density in DENSITIES.items())
    densities.write_text("food,density,grams,millilitres,dataset,record,name\n" + rows)

    def run(*files: list[dict]) -> dict:
        paths = []
        for number, lines in enumerate(files):
            paths.append(tmp_path / f"samples-{number}.jsonl")
            paths[-1].write_text("".join(json.dumps(line) + "\n" for line in lines))
        run.out = tmp_path / "calibration.json"
        options = ["--samples", *map(str, paths), "--densities", str(densities), "--out", str(run.out)]
        assert fit.main(options) == 0
        run.said = capsys.readouterr().out
        return json.loads(run.out.read_text())

    return run


def rows(calibration: dict) -> dict[tuple[str, str], dict]:
    return {(row["food"], row["key"]): row for row in calibration["factors"]}


# By hand


def test_one_sample_moves_a_factor_by_its_share_of_the_variance(run):
    """The mass is 1.2 times volume × density, and the three effects share it by their variances."""
    found = rows(run([line(grams=120, depth=125)]))
    move = math.log(1.2) / (WORKED + 0.09)
    rice, peas = found["white_rice", "depth"], found["peas", "depth"]
    assert math.log(rice["factor"]) == pytest.approx(WORKED * move, abs=1e-12)
    assert rice["standard_error"] == pytest.approx(math.sqrt(WORKED * 0.09 / (WORKED + 0.09)), abs=1e-12)
    # A food with no sample has the method's effect, and nothing is known of its own.
    assert math.log(peas["factor"]) == pytest.approx(0.25 * move, abs=1e-12)
    assert peas["standard_error"] == pytest.approx(math.sqrt(WORKED - 0.25**2 / (WORKED + 0.09)), abs=1e-12)
    assert (rice["samples"], peas["samples"]) == (1, 0)


@pytest.mark.parametrize("count, status", [(3, "uncalibrated"), (4, "calibrated")])
def test_a_factor_is_calibrated_from_the_fourth_sample_that_agrees(run, count, status):
    found = rows(run([line(grams=120, depth=125, capture=str(n)) for n in range(count)]))[
        "white_rice", "depth"
    ]
    share = WORKED / (WORKED + 0.09 / count)
    assert math.log(found["factor"]) == pytest.approx(share * math.log(1.2), abs=1e-12)
    assert found["standard_error"] == pytest.approx(math.sqrt(1 / (1 / WORKED + count / 0.09)), abs=1e-12)
    assert found["status"] == status and found["samples"] == count


def test_the_status_is_calibrated_at_a_standard_error_of_0_15():
    assert fit.status(0.15) == "calibrated"
    assert fit.status(math.nextafter(0.15, 1)) == "uncalibrated"


def test_a_datasets_sample_says_something_of_the_food_alone(run):
    """Its own effect has variance 1 beside the food's 0.25."""
    found = rows(run([line(grams=120, depth=125, source="nutrition5k")]))
    move = math.log(1.2) / (0.25 + 1 + 0.09)
    assert math.log(found["white_rice", "depth"]["factor"]) == pytest.approx(0.25 * move, abs=1e-12)
    assert found["peas", "depth"]["factor"] == pytest.approx(1, abs=1e-12)
    error = math.sqrt(WORKED - 0.25**2 / (0.25 + 1 + 0.09))
    assert found["white_rice", "depth"]["standard_error"] == pytest.approx(error, abs=1e-12)
    assert found["white_rice", "depth"]["datasets"] == ["nutrition5k"]


def test_two_foods_weighed_together_share_the_difference_by_mass(run):
    """150 g measured as 60 g of rice and 40 g of beef. To first order each food moves by its share."""
    found = rows(run([together(100 * math.exp(0.001), {"white_rice": {"depth": 75}, "beef": {"depth": 40}})]))
    move = 0.001 / ((0.6**2 + 0.4**2) * 0.25 + 1 + 0.09)
    assert math.log(found["white_rice", "depth"]["factor"]) == pytest.approx(0.6 * 0.25 * move, rel=1e-3)
    assert math.log(found["beef", "depth"]["factor"]) == pytest.approx(0.4 * 0.25 * move, rel=1e-3)
    assert found["peas", "depth"]["factor"] == pytest.approx(1, abs=1e-12)


def test_a_row_has_what_it_was_fitted_from(run):
    found = rows(
        run(
            [
                line(capture="a", depth=90, own=100),
                line(capture="b", depth=95),
                line(capture="dish", source="nutrition5k", depth=80),
                line(capture="mesh", source="metafood3d", own=70),
                together(90, {"white_rice": {"depth": 50}, "peas": {"depth": 90, "own": 3}}),
            ]
        )
    )
    assert len(found) == 6 and {method for _, method in found} == {"depth", "own"}
    depth, own = found["white_rice", "depth"], found["white_rice", "own"]
    # The rice of the food weighed with others has no volume by `own`, so that method has no sample of it.
    assert (depth["samples"], own["samples"], found["peas", "own"]["samples"]) == (4, 2, 0)
    assert depth["datasets"] == own["datasets"] == ["metafood3d", "nutrition5k"]
    assert found["peas", "own"]["datasets"] == ["nutrition5k"] and found["beef", "own"]["datasets"] == []
    assert [found[food, "depth"]["density"] for food in DENSITIES] == list(DENSITIES.values())


def test_a_method_with_no_sample_has_no_factor(run):
    assert run([])["factors"] == []
    assert run([line(depth=0)])["factors"] == [] and "no volume  1" in run.said
    assert {row["key"] for row in run([line(own=100)])["factors"]} == {"own"}


# Against the objective


def objective(samples: list[dict], effects: dict, offsets: dict | None = None) -> float:
    """What a fit minimises, written out from the design."""
    width = {"a": 0.5, "b": 0.5, "c": 0.25, "d": 1.0}
    total = sum((value / width[name[0]]) ** 2 for name, value in effects.items())
    total += sum((value / 20) ** 2 for value in (offsets or {}).values())
    for sample in samples:
        parts = sample.get("foods", [sample])
        for method in set.intersection(*(set(part["volumes"]) for part in parts)):
            mass = 0.0
            for part in parts:
                food, volume = part["food"], part["volumes"][method]
                effect = effects["b", food]
                if sample["source"] == "weighed":
                    effect += effects["a", method] + effects["c", food, method]
                    volume += (offsets or {}).get((food, method), 0)
                else:
                    effect += effects["d", sample["source"], method]
                mass += volume * DENSITIES[food] * math.exp(effect)
            total += math.log(sample["grams"] / mass) ** 2 / 0.09
    return total


MIXED = [
    line(capture="a", grams=130, depth=150, own=120),
    line(capture="b", grams=70, depth=100),
    line("peas", capture="c", grams=60, depth=100, own=140),
    line("beef", capture="d", source="metafood3d", grams=200, depth=150),
    together(180, {"white_rice": {"depth": 100, "own": 80}, "peas": {"depth": 90, "own": 60}}),
    together(300, {"beef": {"depth": 140}, "peas": {"depth": 40}}, capture="u", source="weighed"),
]
KINDS = {"a": "method", "b": "food", "c": "food and method", "d": "dataset and method"}


@pytest.mark.parametrize("with_offsets", [False, True])
def test_no_effect_can_move_and_lower_the_objective(tmp_path, with_offsets):
    file = tmp_path / "samples.jsonl"
    file.write_text("".join(json.dumps(line) + "\n" for line in MIXED))
    model = fit.Model(fit.read_samples([file]), DENSITIES, ["depth", "own"])
    solved = model.solve(fit.WIDTHS)
    if with_offsets:
        solved = model.solve(fit.WIDTHS, start=solved)
    names = [("a", m) for m in ("depth", "own")] + [("b", food) for food in DENSITIES]
    names += [("c", food, method) for food in DENSITIES for method in ("depth", "own")]
    names += [
        ("d", source, method) for source in ("metafood3d", "nutrition5k") for method in ("depth", "own")
    ]
    effects = {name: solved[model.place[KINDS[name[0]], *name[1:]]] for name in names}
    offsets = {(f, m): solved[model.place["offset", f, m]] for f in DENSITIES for m in ("depth", "own")}
    assert any(offsets.values()) == with_offsets
    assert len(effects) + len(offsets) == len(solved)
    if not with_offsets:
        offsets = {}

    def slope(held: dict, name, step: float) -> float:
        value, ends = held[name], []
        for side in (1, -1):
            held[name] = value + side * step
            ends.append(objective(MIXED, effects, offsets))
        held[name] = value
        return (ends[0] - ends[1]) / (2 * step)

    assert max(abs(slope(effects, name, 1e-5)) for name in effects) < 1e-6
    assert max((abs(slope(offsets, name, 1e-3)) for name in offsets), default=0) < 1e-7


# On made-up samples


def made(count: int, seed: int, spread=0.3) -> tuple[list[dict], dict]:
    """Samples of the three foods by two methods, with known effects, and the factors' true logarithms."""
    chance = np.random.default_rng(seed)
    method = {name: chance.normal(0, 0.5) for name in ("depth", "own")}
    food = {name: chance.normal(0, 0.5) for name in DENSITIES}
    both = {(f, m): chance.normal(0, 0.25) for f in food for m in method}
    lines = []
    for number in range(count):
        name, grams = list(DENSITIES)[number % 3], chance.uniform(20, 400)
        volumes = {
            m: grams
            / DENSITIES[name]
            / math.exp(method[m] + food[name] + both[name, m] + chance.normal(0, spread))
            for m in method
        }
        lines.append(line(name, grams, capture=f"{number:04}", **volumes))
    return lines, {(f, m): method[m] + food[f] + both[f, m] for f in food for m in method}


def test_known_effects_are_recovered_within_their_standard_errors(run):
    misses = []
    for seed in range(40):
        lines, truth = made(30, seed)
        for name, row in rows(run(lines)).items():
            misses.append((math.log(row["factor"]) - truth[name]) / row["standard_error"])
    # 240 factors, as many standard errors from the truth as chance gives.
    assert np.mean(np.abs(misses) < 1) == pytest.approx(0.683, abs=0.08)
    assert np.mean(np.abs(misses) < 2) == pytest.approx(0.954, abs=0.04)
    assert abs(np.mean(misses)) < 0.2


def test_a_food_of_two_samples_is_drawn_toward_its_method(run):
    """Forty samples say the method is right; two of peas say it gives half the mass."""
    many = [line("beef", capture=f"b{n}") for n in range(20)] + [line(capture=f"r{n}") for n in range(20)]
    two = [line("peas", grams=100, capture=f"p{n}", depth=100) for n in range(2)]
    found = rows(run(many + two))["peas", "depth"]
    # Between two samples of a method already known exactly, and two with nothing known of the method.
    known, unknown = (variance / (variance + 0.09 / 2) for variance in (WORKED - 0.25, WORKED))
    assert known * math.log(2) < math.log(found["factor"]) < unknown * math.log(2)
    assert found["status"] == "uncalibrated"


# The order, the split and what is read


def test_the_same_samples_in_another_order_give_the_same_bytes(run):
    lines = made(60, 1)[0] + MIXED
    # Two captures of one name differ in the rest of the line alone.
    lines += [line(capture="same", grams=grams, depth=100, own=90) for grams in (50, 60, 70)]
    run(lines)
    first = run.out.read_bytes()
    chance = random.Random(3)
    for _ in range(4):
        chance.shuffle(lines)
        for part in lines:
            for holder in part.get("foods", [part]):
                holder["volumes"] = dict(reversed(holder["volumes"].items()))
            part.get("foods", []).reverse()
        run(lines[:20], lines[20:])
        assert run.out.read_bytes() == first


def test_a_sample_of_the_scoring_side_changes_nothing(run):
    lines = [line(capture="a", depth=90), line(capture="b", depth=95)]
    run(lines)
    first = run.out.read_bytes()
    scored = [line(capture="c", side="score", depth=20), line("beef", capture="d", side="score", other=5)]
    run(lines + scored)
    assert run.out.read_bytes() == first
    # A partial record's lines are on the fit side, and are used.
    run(lines + [line(capture="c", depth=20)])
    assert run.out.read_bytes() != first


def test_nothing_of_nutrition_is_read_from_a_line(run):
    run([line()])
    first = run.out.read_bytes()
    run([line() | {"carbohydrate": 30, "energy_kj": 500, "volumes_note": "x"}])
    assert run.out.read_bytes() == first


def test_a_measures_density_is_its_grams_over_its_millilitres(tmp_path):
    file = tmp_path / "densities.csv"
    file.write_text("food,density,grams,millilitres,dataset\npeas,,100,236.6,x\nbeef,0.97,,,x\n")
    assert fit.read_densities(file) == {"peas": 100 / 236.6, "beef": 0.97}


# Device-verified


@pytest.mark.parametrize(
    "status, captures, difference, error, verified",
    [
        ("calibrated", 5, 0.0, 0.03, True),
        ("uncalibrated", 5, 0.0, 0.03, False),
        ("calibrated", 4, 0.0, 0.03, False),
        # The ends of the interval at each bound, and just past it.
        ("calibrated", 5, math.log(1.10) - 1.645 * 0.03 - 1e-9, 0.03, True),
        ("calibrated", 5, math.log(1.10) - 1.645 * 0.03 + 1e-9, 0.03, False),
        ("calibrated", 5, math.log(0.90) + 1.645 * 0.03 + 1e-9, 0.03, True),
        ("calibrated", 5, math.log(0.90) + 1.645 * 0.03 - 1e-9, 0.03, False),
    ],
)
def test_device_verified_needs_captures_and_a_narrow_agreement(status, captures, difference, error, verified):
    assert fit.is_device_verified(status, captures, difference, error) is verified


def test_a_factor_is_verified_against_the_corpus_alone(run):
    """Thirty captures that agree have an interval of e^±0.0899, up to 1.094. A dataset in which only this
    food weighs a fiftieth draws the full fit away by more than the 0.0054 that is left."""
    corpus = [line(capture=f"{n}") for n in range(30)]
    error = math.sqrt(1 / (1 / WORKED + 30 / 0.09))
    assert math.exp(1.645 * error) == pytest.approx(1.094, abs=5e-4)
    found = rows(run(corpus))
    assert found["white_rice", "depth"]["device_verified"] and not found["peas", "depth"]["device_verified"]

    right = [
        line(food, capture=f"{food}{n}", source="nutrition5k")
        for food in ("peas", "beef")
        for n in range(200)
    ]
    light = [line(capture=f"light{n}", source="nutrition5k", depth=125 * 50) for n in range(200)]
    drawn = rows(run(corpus + right + light))["white_rice", "depth"]
    assert drawn["status"] == "calibrated" and not drawn["device_verified"]
    assert math.log(drawn["factor"]) < math.log(found["white_rice", "depth"]["factor"]) - 0.0054
    assert rows(run(corpus + right))["white_rice", "depth"]["device_verified"]


def test_samples_of_one_capture_are_one_capture(run):
    found = rows(run([line(grams=100 + n / 9) for n in range(40)]))["white_rice", "depth"]
    assert found["samples"] == 40 and found["status"] == "calibrated" and not found["device_verified"]


# The report and the file


def test_the_error_on_the_scoring_side_is_reported_with_and_without_an_offset(run):
    """Every volume is 30 cm³ too small, which a factor cannot say and an offset can."""
    chance = np.random.default_rng(5)
    lines = []
    for number, volume in enumerate(chance.uniform(20, 300, 120)):
        side = "score" if number % 4 == 0 else "fit"
        lines.append(line("beef", grams=volume + 30, capture=str(number), side=side, depth=volume))
    calibration = run(lines)
    table = [text.split() for text in run.said[run.said.index("mean absolute") :].splitlines()]
    factor, offset = (
        next(row for row in table if " ".join(row[:-1]) == name) for name in ("factor", "factor and offset")
    )
    assert float(offset[-1]) < 0.5 * float(factor[-1])
    assert table[1] == ["weighed", "foods", "30"]
    # Each of the five widths halved and doubled.
    assert len([row for row in table if row[0] == "width"]) == 10
    assert "offset" not in run.out.read_text()
    members = "food key factor status samples standard_error datasets device_verified density"
    assert set(calibration["factors"][0]) == set(members.split())


def test_the_reported_error_is_that_of_the_factor_in_the_file(run):
    calibration = run([line(grams=120, depth=125), line(grams=50, depth=100, capture="b", side="score")])
    factor = rows(calibration)["white_rice", "depth"]["factor"]
    assert f"factor  {abs(100 * 0.8 * factor - 50):.1f}" in " ".join(run.said.split()).replace(
        "factor ", "factor  "
    )


def test_the_file_says_what_it_was_made_from(run):
    calibration = run(
        [
            line(),
            line(source="metafood3d", capture="x"),
            line(capture="y", source="nutrition5k", side="score"),
        ]
    )
    assert calibration["format"] == 1 and calibration["food_list_version"] == food_list()["version"]
    lineage = calibration["lineage"]
    # The objects' colours and weights are datasets of their own. One that was only scored is not in the fit.
    assert lineage["datasets"] == ["metafood3d", "metafood3d_textures", "metafood3d_nutrition"]
    assert lineage["split_seed"] == 1 and len(lineage["samples_sha256"]) == 64
    assert len(lineage["code_commit"]) == len(lineage["estimator_commit"]) == 40
    assert len(calibration["licence"]["sources"]) == 3 and calibration["licence"]["strictest"] == [
        "CC BY-NC 4.0"
    ]

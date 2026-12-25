"""The shape models' training run: its loss, the reliability head, and the files and refusals it shares with
the segmenter's (16.1, 16.13; 3.1 to 3.6)."""

import math

import numpy as np
import pytest
import torch

from datasets.datasets import Refused
from segmenter import lineage as segmenter_lineage
from segmenter import train as segmenter_train
from segmenter.evaluate import Leak
from segmenter.lineage import file_sha256, read_lineage
from segmenter.tests.conftest import store
from shape import networks, train
from shape.tests.conftest import BACKGROUND, change, medata, shape_pairs, target_of
from shape.tests.test_export import SIZES, published, saved

__all__ = ["medata", "published", "saved", "store"]

KINDS = ["completion", "reconstruction"]


# The loss


def batch(**changes) -> dict[str, torch.Tensor]:
    """One target of 4 × 4 pixels: a surface 0.4 m away, whose left half is food."""
    target = {
        "depth": torch.full((1, 4, 4), 0.4),
        "reading": torch.ones(1, 4, 4),
        "food": torch.zeros(1, 4, 4),
        "slope": torch.full((1, 4, 4), -0.9),
    }
    target["food"][..., :2] = 1
    return target | changes


def test_the_loss_is_the_error_of_height_over_the_food_that_has_a_reading():
    target = batch()
    depth = target["depth"].clone()
    # 10 mm too far along the lens's axis is 9 mm too low above a plane that the axis meets at this slope.
    depth[..., :2] += 0.01
    assert float(train.loss("completion", depth, None, target)) == pytest.approx(0.009, rel=1e-4)
    # Off the food it adds nothing.
    depth[..., 2:] += 0.05
    assert float(train.loss("completion", depth, None, target)) == pytest.approx(0.009, rel=1e-4)


def test_a_reconstruction_model_adds_the_error_of_log_distance_over_every_reading():
    target = batch()
    depth = target["depth"] * 1.1
    height = 0.04 * 0.9
    assert float(train.loss("completion", depth, None, target)) == pytest.approx(height, rel=1e-4)
    scale = math.log(1.1)
    # A reliability that expects just that error adds nothing more.
    expecting = torch.tensor([math.exp(-scale)])
    assert float(train.loss("reconstruction", depth, expecting, target)) == pytest.approx(
        height + scale, rel=1e-4
    )


def test_a_pixel_with_no_reading_adds_no_loss_and_no_gradient():
    reading = torch.ones(1, 4, 4)
    reading[0, 1] = 0
    # A prepared target holds no distance there.
    target = batch(reading=reading, depth=torch.full((1, 4, 4), 0.4).masked_fill(reading == 0, torch.nan))
    for kind, reliability in (("completion", None), ("reconstruction", torch.ones(1))):
        depth = torch.full((1, 4, 4), 0.41, requires_grad=True)
        wrong = depth + torch.where(reading == 0, 0.2, 0.0)
        one, other = (train.loss(kind, given, reliability, target) for given in (depth, wrong))
        assert float(one) == pytest.approx(float(other))
        other.backward()
        assert torch.all(depth.grad[0, 1] == 0)
        assert torch.all(depth.grad[0, 0, :2] != 0)


def test_a_target_with_no_food_or_no_reading_has_a_finite_loss():
    depth = torch.full((1, 4, 4), 0.41)
    for without in ({"food": torch.zeros(1, 4, 4)}, {"reading": torch.zeros(1, 4, 4)}):
        assert float(train.loss("reconstruction", depth, torch.ones(1), batch(**without))) >= 0


def test_the_reliability_head_is_taught_the_scale_terms_own_error():
    target = batch()
    depth = (target["depth"] * 1.2).requires_grad_()
    scale = math.log(1.2)
    # e^(−predicted): a head that expects no error is out by the whole of it, and one that expects twice
    # the error by as much.
    for expected in (0.0, scale, 2 * scale):
        reliability = torch.tensor([math.exp(-expected)], requires_grad=True)
        loss = train.loss("reconstruction", depth, reliability, target)
        assert float(loss) == pytest.approx(0.08 * 0.9 + scale + abs(expected - scale), rel=1e-4)
    # The head learns from the error; the error is not moved towards what the head expects.
    before = torch.autograd.grad(train.loss("reconstruction", depth, torch.ones(1), target), depth)[0]
    after = torch.autograd.grad(train.loss("reconstruction", depth, torch.full((1,), 0.5), target), depth)[0]
    assert torch.equal(before, after)


def test_a_reconstruction_model_has_a_reliability_head_and_a_completion_model_none(published):
    form = networks.load("reconstruction", "tiny_reconstruction", SIZES["reconstruction"], to_train=True)
    image = torch.rand(2, 3, 48, 64) * 255
    depth, reliability = form(image, torch.tensor([50.0, 60.0]))
    assert depth.shape[0] == 2 and reliability.shape == (2,)
    assert bool(((reliability > 0) & (reliability <= 1)).all())
    expected = form.scale_error(*form.measured(image, torch.tensor([50.0, 60.0])), torch.tensor([50.0, 60.0]))
    torch.testing.assert_close(reliability, torch.exp(-expected))
    # While it trains, its gradient reaches the head alone.
    _, reliability = form.train()(image, torch.tensor([50.0, 60.0]))
    reliability.sum().backward()
    assert all(weight.grad is not None for weight in form.scale_error.parameters())
    assert all(weight.grad is None for weight in form.network.parameters())
    assert set(networks.state_of(form)) == {"model", "reliability"}

    completion = networks.load("completion", "tiny_completion", SIZES["completion"], to_train=True)
    answer = completion(torch.rand(1, 3, 42, 56) * 255, torch.full((1, 1, 192, 256), 0.4))
    assert torch.is_tensor(answer)
    assert set(networks.state_of(completion)) == {"model"}


# What a pair gives the loss


def test_a_target_is_given_at_the_photos_part_of_the_input_with_its_heights_slope():
    target = target_of("reconstruction")
    # The lens looks 0.6 of the way down onto the plane.
    target["plane"] = np.array([0, 0.8, -0.6, 0.4], dtype=np.float32)
    target["readings"][:, :128] = 0
    # A photo that fills 48 × 36 of an input of 56 × 42.
    given = train.on_grid(target, (48, 36), (56, 42), [BACKGROUND])
    assert {name: values.shape for name, values in given.items()} == dict.fromkeys(
        ("depth", "reading", "food", "slope"), (42, 56)
    )
    # Nothing outside the photo, and no reading where the target has none.
    assert (
        given["reading"][36:].sum() == given["reading"][:, 48:].sum() == given["reading"][:, :24].sum() == 0
    )
    assert given["reading"][:36, 24:48].all()
    # The food is 30 of 192 rows and 50 of 256 columns.
    assert given["food"].sum() == pytest.approx(36 * 30 / 192 * 48 * 50 / 256, rel=0.15)
    assert given["depth"][17, 26] == pytest.approx(0.35)
    # The height of a point `depth` along the ray of a pixel is `depth` × slope + the lens's height.
    row, column = 30, 40
    ray = np.array([((column + 0.5) * 256 / 48 - 128) / 240, ((row + 0.5) * 192 / 36 - 96) / 240, 1])
    assert given["slope"][row, column] == pytest.approx(float(target["plane"][:3] @ ray), abs=0.01)


# A whole run


@pytest.fixture
def run(tmp_path):
    return tmp_path / "run"


@pytest.fixture(params=KINDS)
def kind(request) -> str:
    return request.param


@pytest.fixture
def start(published, medata, run, kind):
    """Runs the command on a set of 4 training, 2 validation and 2 held-out pairs, for two epochs unless it
    is told otherwise."""
    data = shape_pairs(published, kind, {"train": 4, "val": 2, "heldout": 2})

    def command(*more: str, run=run) -> int:
        size = "{}x{}".format(*SIZES[kind])
        given = f"--kind {kind} --data {data} --evaluation-set pairs-heldout --run {run} --start tiny_{kind}"
        given += f" --input-size {size} --epochs 2 --batch-size 2 --seed 1 --device cpu --workers 0"
        return train.main([*given.split(), *more])

    command.data = data
    return command


@pytest.fixture
def interrupted(start):
    """A run of two epochs killed after the first was saved."""

    def killed(*given):
        raise KeyboardInterrupt

    with pytest.MonkeyPatch.context() as patched:
        patched.setattr(train, "validation_loss", killed)
        with pytest.raises(KeyboardInterrupt):
            start()


def weights_of(run) -> dict:
    state = torch.load(run / "checkpoint.pt")
    return state["model"] | {
        f"reliability.{name}": value for name, value in state.get("reliability", {}).items()
    }


def same(one: dict, other: dict) -> bool:
    return one.keys() == other.keys() and all(torch.equal(one[name], other[name]) for name in one)


def test_a_run_leaves_a_checkpoint_a_lineage_with_the_figures_and_a_log(start, run, kind):
    assert start() == 0
    assert sorted(file.name for file in run.iterdir()) == ["checkpoint.pt", "lineage.json", "train.log"]

    lineage = read_lineage(run)
    assert lineage["model_version"] == file_sha256(run / "checkpoint.pt")[:12]
    assert lineage["starting_weights"]["id"] == f"tiny_{kind}"
    assert lineage["prepared"]["id"] == "pairs-1"
    assert lineage["resumed_from_epoch"] is None
    assert lineage["evaluation"]["set"] == "pairs-heldout"
    assert lineage["evaluation"]["figures"]["true_scale_mean_absolute_error"]["images"] == 2
    settings = lineage["settings"]
    expected = {
        "kind": kind,
        "start": f"tiny_{kind}",
        "input_size": list(SIZES[kind]),
        "seed": 1,
        "epochs": 2,
    }
    assert expected.items() <= settings.items()
    assert {"data", "run", "resume", "evaluation_set"}.isdisjoint(settings)

    log = (run / "train.log").read_text()
    assert "epoch 1/2 complete" in log and "epoch 2/2 complete" in log
    assert lineage["model_version"] in log


def test_training_changes_the_weights_and_the_checkpoint_loads_as_the_form_the_app_runs(start, run, kind):
    start("--epochs", "1", "--lr", "1e-3")
    size = SIZES[kind]
    trained = networks.load(kind, f"tiny_{kind}", size, run / "checkpoint.pt")
    untrained = networks.load(kind, f"tiny_{kind}", size, to_train=True)
    assert same(networks.state_of(trained)["model"], torch.load(run / "checkpoint.pt")["model"])
    assert not same(networks.state_of(trained)["model"], networks.state_of(untrained)["model"])
    assert ("reliability" in torch.load(run / "checkpoint.pt")) == (kind == "reconstruction")
    assert hasattr(trained, "scale_error") == (kind == "reconstruction")


def test_two_runs_with_one_seed_have_equal_weights_and_another_seed_has_not(start, tmp_path):
    runs = [tmp_path / name for name in ("one", "two", "three")]
    for run, seed in zip(runs, ("7", "7", "8"), strict=True):
        start("--epochs", "1", "--seed", seed, run=run)
    one, two, three = map(weights_of, runs)
    assert same(one, two)
    assert not same(one, three)


def test_a_resumed_run_ends_with_the_weights_of_one_never_stopped(start, run, interrupted, tmp_path, capsys):
    assert sorted(file.name for file in run.iterdir()) == ["resume.pt", "train.log"]
    capsys.readouterr()
    assert start("--resume") == 0
    printed = capsys.readouterr().out
    assert "epoch 2/2 complete" in printed and "epoch 1/2 complete" not in printed
    assert read_lineage(run)["resumed_from_epoch"] == 1
    assert not (run / "resume.pt").exists()
    start(run=tmp_path / "whole")
    assert same(weights_of(run), weights_of(tmp_path / "whole"))


@pytest.mark.parametrize(
    "options, named",
    [
        ("--lr 0.01", "lr 1e-05, not 0.01"),
        ("--batch-size 3", "batch_size 2, not 3"),
        ("--seed 2", "seed 1, not 2"),
        ("--epochs 3", "epochs 2, not 3"),
        ("--input-size 28x28", "input_size"),
    ],
)
def test_resuming_with_another_setting_is_refused_naming_it(
    start, run, interrupted, monkeypatch, options, named
):
    monkeypatch.setattr(train, "Pairs", lambda *given, **more: pytest.fail("training began"))
    before = (run / "resume.pt").read_bytes()
    with pytest.raises(Refused, match=named):
        start("--resume", *options.split())
    assert (run / "resume.pt").read_bytes() == before


def test_resuming_on_other_images_is_refused(start, published, interrupted, kind):
    change(published, start.data, kind, lambda lines: lines[0].update(difference_hash="0" * 16))
    with pytest.raises(Refused, match="prepared set"):
        start("--resume")


def test_a_run_is_not_started_over_another_and_there_must_be_something_to_resume(start, run, tmp_path):
    with pytest.raises(Refused, match="no completed epoch"):
        start("--resume")
    start("--epochs", "1")
    with pytest.raises(Refused, match="finished run: pass --resume"):
        start("--epochs", "1")
    with pytest.raises(Refused, match="is complete"):
        start("--epochs", "1", "--resume")


def test_a_set_of_the_other_kind_is_refused(published, medata, run):
    data = shape_pairs(published, "completion", {"train": 4, "val": 2, "heldout": 2})
    given = f"--kind reconstruction --data {data} --evaluation-set pairs-heldout --run {run}"
    with pytest.raises(Refused, match="completion pairs, not reconstruction"):
        train.main([*given.split(), "--start", "tiny_reconstruction", "--device", "cpu"])


def test_a_loss_that_is_not_finite_stops_the_run_and_keeps_the_last_epoch(
    start, run, interrupted, monkeypatch
):
    before = (run / "resume.pt").read_bytes()
    monkeypatch.setattr(train, "loss", lambda kind, depth, *given: depth.sum() * math.nan)
    with pytest.raises(SystemExit, match="the loss is nan at epoch 2, step 1; .*resume.pt holds epoch 1"):
        start("--resume")
    assert (run / "resume.pt").read_bytes() == before


def test_a_leak_is_recorded_and_the_command_fails_with_the_checkpoint_kept(start, run, published, kind):
    change(
        published,
        start.data,
        kind,
        lambda lines: lines[-1].update(difference_hash=lines[0]["difference_hash"]),
    )
    with pytest.raises(Leak) as raised:
        start()
    assert raised.value.code not in (0, None)
    evaluation = read_lineage(run)["evaluation"]
    assert evaluation["set"] == "pairs-heldout" and len(evaluation["leaks"]) == 1
    assert (run / "checkpoint.pt").is_file()


def test_lineage_resume_and_seeds_are_the_segmenters_code():
    for name in ("only_evaluation_is_left", "seeded", "read_state", "save", "random_state", "restore_random"):
        assert getattr(train, name) is getattr(segmenter_train, name)
    assert train.finish.func is segmenter_train.finish
    for name in ("build_lineage", "write_lineage", "code_commit"):
        assert getattr(train, name) is getattr(segmenter_lineage, name)

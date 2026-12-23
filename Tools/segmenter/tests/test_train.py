"""The training run: its loss, its files, and going on after it was stopped (3.1, 3.3 to 3.6)."""

import json
import math

import pytest

from datasets.datasets import Refused
from datasets.mapping import food_list
from segmenter import archs, loss_config, train
from segmenter.evaluate import Leak
from segmenter.lineage import read_lineage

torch = pytest.importorskip("torch")

CHANNELS = food_list()["channels"]
BACKGROUND, IGNORED = CHANNELS.index("background"), 255


@pytest.fixture
def run(tmp_path):
    return tmp_path / "run"


@pytest.fixture
def start(plates, run):
    """Runs the command on the `plates` set with small settings, two epochs unless it is told otherwise."""

    def command(*more: str, run=run, data=plates) -> int:
        given = f"--data {data} --evaluation-set plates-heldout --run {run} --target-size 64 --epochs 2"
        given += " --batch-size 2 --seed 1 --device cpu --workers 0"
        return train.main([*given.split(), *more])

    return command


@pytest.fixture
def interrupted(start):
    """A run of two epochs killed after the first was saved."""

    def killed(*given):
        raise KeyboardInterrupt

    # Its own patch: undoing the test's would also undo the temporary data folder.
    with pytest.MonkeyPatch.context() as patched:
        patched.setattr(train, "food_overlap", killed)
        with pytest.raises(KeyboardInterrupt):
            start()


def no_training(monkeypatch):
    """Fails the test when the images are read for training, which is before the network is built."""
    monkeypatch.setattr(train, "LabelledImages", lambda *given, **named: pytest.fail("training began"))


def weights_of(run) -> dict:
    return torch.load(run / "checkpoint.pt")["model"]


def same(one: dict, other: dict) -> bool:
    return one.keys() == other.keys() and all(torch.equal(one[name], other[name]) for name in one)


# A whole run


def test_a_run_leaves_a_checkpoint_a_lineage_with_the_figures_and_a_log(start, run, plates):
    assert start("--loss", "combined") == 0
    assert sorted(file.name for file in run.iterdir()) == ["checkpoint.pt", "lineage.json", "train.log"]

    lineage = read_lineage(run)
    assert lineage["prepared"]["id"] == "plates-1"
    assert lineage["resumed_from_epoch"] is None
    assert lineage["evaluation"]["set"] == "plates-heldout"
    assert lineage["evaluation"]["food_iou"]["images"] == 2
    settings = lineage["settings"]
    expected = {"seed": 1, "epochs": 2, "batch_size": 2, "lr": 1e-3, "target_size": 64, "loss": "combined"}
    assert expected.items() <= settings.items()
    assert {"data", "run", "resume", "evaluation_set"}.isdisjoint(settings)

    log = (run / "train.log").read_text()
    assert "epoch 1/2 complete" in log and "epoch 2/2 complete" in log
    assert lineage["model_version"] in log


def test_the_checkpoint_loads_as_the_architecture_it_names(start, run):
    start("--epochs", "1")
    settings = read_lineage(run)["settings"]
    model = archs.get(settings["arch"]).load_checkpoint(len(CHANNELS), run / "checkpoint.pt")
    assert same(model.state_dict(), weights_of(run))


def test_the_learning_rate_falls_by_the_power_of_the_epochs_left(start, run):
    start("--epochs", "3")
    rates = [
        line.rsplit(" ", 1)[1] for line in (run / "train.log").read_text().splitlines() if "/3 c" in line
    ]
    assert rates == [f"{1e-3 * (left / 3) ** 0.9:.2e}" for left in (3, 2, 1)]


def test_two_runs_with_one_seed_have_equal_weights_and_another_seed_has_not(start, tmp_path):
    runs = [tmp_path / name for name in ("one", "two", "three")]
    for run, seed in zip(runs, ("7", "7", "8"), strict=True):
        start("--epochs", "1", "--seed", seed, run=run)
    one, two, three = map(weights_of, runs)
    assert same(one, two)
    assert not same(one, three)


def test_every_option_of_the_loss_trains_and_is_recorded(start, run):
    options = "--epochs 1 --loss combined --class-weighting sqrt_inverse --boundary-weight 3"
    start(*options.split(), "--repeat-factor-threshold", "0.5", "--photometric-augment")
    recorded = {
        "class_weighting": "sqrt_inverse",
        "boundary_weight": 3.0,
        "boundary_band_px": 2,
        "repeat_factor_threshold": 0.5,
        "photometric_augment": True,
        "dice_weight": 0.5,
    }
    assert recorded.items() <= read_lineage(run)["settings"].items()


def test_a_class_in_no_image_is_no_trouble_to_the_loss_or_the_figures(start, run, kitchen, plates):
    """Every pixel is one food and background, so every channel but two is in no split."""

    def mask(split, number):
        labels = kitchen.random.integers(0, 2, (64, 64))
        return labels * (BACKGROUND - 4) + 4

    folder = kitchen.prepare("plain", {"train": 4, "val": 2, "heldout": 2}, mask=mask)
    kitchen.hold_out("plates-heldout", folder)
    options = "--loss combined --class-weighting sqrt_inverse --repeat-factor-threshold 0.5"
    assert start(*options.split(), data=folder) == 0
    evaluation = read_lineage(run)["evaluation"]
    assert math.isfinite(evaluation["mean_iou"]["value"])
    assert len(evaluation["absent"]) == len(CHANNELS) - 2


@pytest.mark.parametrize(
    "options, named",
    [
        ("--loss weighted_ce", "class-weighting"),
        ("--loss combined --class-weighting inverse_frequency", "class-weighting"),
        ("--dice-weight 1.5", "dice-weight"),
        ("--repeat-factor-threshold 0", "repeat-factor-threshold"),
        ("--boundary-weight 0", "boundary-weight"),
        ("--boundary-weight 2 --boundary-band-px 0", "boundary-band-px"),
    ],
)
def test_settings_that_make_no_sense_are_refused(start, run, options, named, capsys):
    with pytest.raises(SystemExit) as raised:
        start(*options.split())
    assert raised.value.code == 2
    assert named in capsys.readouterr().err
    assert not run.exists()


# Stopped and resumed


def test_a_resumed_run_goes_on_from_the_last_completed_epoch(start, run, interrupted, capsys):
    assert sorted(file.name for file in run.iterdir()) == ["resume.pt", "train.log"]
    capsys.readouterr()
    assert start("--resume") == 0
    printed = capsys.readouterr().out
    assert "epoch 2/2 complete" in printed and "epoch 1/2 complete" not in printed
    assert read_lineage(run)["resumed_from_epoch"] == 1
    assert not (run / "resume.pt").exists()


def test_a_resumed_run_ends_with_the_weights_of_one_never_stopped(start, run, interrupted, tmp_path):
    start("--resume")
    start(run=tmp_path / "whole")
    assert same(weights_of(run), weights_of(tmp_path / "whole"))


def test_a_run_stopped_while_saving_keeps_the_last_whole_state(start, run, interrupted, monkeypatch):
    before = (run / "resume.pt").read_bytes()

    def half(content, opened):
        opened.write(b"half")
        raise KeyboardInterrupt

    with monkeypatch.context() as patched:
        patched.setattr(torch, "save", half)
        with pytest.raises(KeyboardInterrupt):
            start("--resume")
    assert (run / "resume.pt").read_bytes() == before
    assert start("--resume") == 0


@pytest.mark.parametrize(
    "options, named",
    [
        ("--target-size 96", "target_size 64, not 96"),
        ("--lr 0.01", "lr 0.001, not 0.01"),
        ("--batch-size 3", "batch_size 2, not 3"),
        ("--seed 2", "seed 1, not 2"),
        ("--epochs 3", "epochs 2, not 3"),
        ("--loss dice", "loss ce, not dice"),
        ("--boundary-weight 3", "boundary_weight None, not 3.0"),
        ("--repeat-factor-threshold 0.1", "repeat_factor_threshold None, not 0.1"),
        ("--photometric-augment", "photometric_augment False, not True"),
        ("--arch deeplabv3plus_mnv3", "arch deeplab_mnv3, not deeplabv3plus_mnv3"),
    ],
)
def test_resuming_with_another_setting_is_refused_naming_it(
    start, run, interrupted, monkeypatch, options, named
):
    no_training(monkeypatch)
    before = (run / "resume.pt").read_bytes()
    with pytest.raises(Refused, match=named):
        start("--resume", *options.split())
    assert (run / "resume.pt").read_bytes() == before


def test_resuming_with_another_class_name_is_refused_naming_it(start, run, interrupted, monkeypatch):
    no_training(monkeypatch)
    state = torch.load(run / "resume.pt")
    state["identity"]["class list"][2] = "porridge"
    torch.save(state, run / "resume.pt")
    with pytest.raises(Refused, match=r"class list \['porridge'\], not \['pasta'\]"):
        start("--resume")


def test_resuming_with_another_mapping_version_is_refused_naming_it(
    start, plates, kitchen, interrupted, monkeypatch
):
    no_training(monkeypatch)
    lines = [json.loads(line) for line in (plates / "images.jsonl").read_text().splitlines()]
    kitchen.describe(plates, lines, mappings={"plates": "4"})
    with pytest.raises(Refused, match="mapping versions {'plates': '3'}, not {'plates': '4'}"):
        start("--resume")


def test_resuming_on_other_images_is_refused(start, plates, kitchen, interrupted, monkeypatch):
    no_training(monkeypatch)
    kitchen.change(plates, lambda lines: lines[0].update(difference_hash="0" * 16))
    with pytest.raises(Refused, match="prepared set"):
        start("--resume")


def test_a_run_is_not_started_over_an_interrupted_or_a_finished_one(start, run, interrupted, monkeypatch):
    with pytest.raises(Refused, match="interrupted run: pass --resume"):
        start()
    start("--resume")
    no_training(monkeypatch)
    with pytest.raises(Refused, match="finished run: pass --resume"):
        start()
    with pytest.raises(Refused, match="is complete"):
        start("--resume")


def test_there_must_be_something_to_resume(start):
    with pytest.raises(Refused, match="no completed epoch"):
        start("--resume")


# What must not cost the night


def test_a_loss_that_is_not_finite_stops_the_run_and_keeps_the_last_epoch(
    start, run, interrupted, monkeypatch
):
    before = (run / "resume.pt").read_bytes()
    monkeypatch.setattr(train, "build_loss", lambda *given: lambda scores, labels: scores.sum() * math.nan)
    with pytest.raises(SystemExit, match="the loss is nan at epoch 2, step 1; .*resume.pt holds epoch 1"):
        start("--resume")
    assert (run / "resume.pt").read_bytes() == before
    assert "the loss is nan" in (run / "train.log").read_text()


def test_a_failed_evaluation_keeps_the_checkpoint_and_resume_does_it_alone(start, run, monkeypatch):
    with monkeypatch.context() as patched:

        def fail(*given, **named):
            raise MemoryError("no room")

        patched.setattr(train, "evaluate", fail)
        with pytest.raises(MemoryError):
            start()
    assert "MemoryError: no room" in (run / "train.log").read_text()
    lineage = read_lineage(run)
    assert lineage["evaluation"] is None

    no_training(monkeypatch)
    assert start("--resume") == 0
    evaluated = read_lineage(run)
    assert evaluated["model_version"] == lineage["model_version"]
    assert evaluated["evaluation"]["food_iou"]["images"] == 2


def test_a_leak_is_recorded_and_the_command_fails_with_the_checkpoint_kept(start, run, plates, kitchen):
    kitchen.change(plates, lambda lines: lines[-1].update(difference_hash=lines[0]["difference_hash"]))
    kitchen.hold_out("plates-heldout", plates)
    with pytest.raises(Leak) as raised:
        start()
    assert raised.value.code not in (0, None)
    evaluation = read_lineage(run)["evaluation"]
    assert evaluation == {
        "set": "plates-heldout",
        "leaks": [{"heldout": "heldout/images/001.png", "training": "train/images/000.png", "distance": 0}],
    }
    assert "1 of them used in training" in (run / "train.log").read_text()


def test_an_evaluation_set_that_is_not_there_stops_the_run_before_training(start, run, monkeypatch):
    no_training(monkeypatch)
    with pytest.raises(Refused, match="no evaluation set"):
        start("--evaluation-set", "absent")
    assert not (run / "resume.pt").exists()


def test_the_log_has_a_line_with_the_step_the_loss_the_speed_and_the_finish(start, run, monkeypatch):
    monkeypatch.setattr(train.Pace, "EVERY", 0.0)
    start("--epochs", "1")
    log = (run / "train.log").read_text()
    assert "epoch 1 step 1/2, loss " in log and " images/s, finish " in log


# The loss

LOSSES = [
    ("ce", "none"),
    ("weighted_ce", "sqrt_inverse"),
    ("dice", "none"),
    ("focal", "none"),
    ("combined", "none"),
    ("combined", "sqrt_inverse"),
]


def loss_of(name: str, weighting: str = "none"):
    spec = loss_config.resolve_loss(name, weighting)
    return train.build_loss(spec, lambda: [10 * (channel + 1) for channel in range(len(CHANNELS))], "cpu")


@pytest.fixture
def batch():
    torch.manual_seed(0)
    return torch.randn(2, len(CHANNELS), 8, 8, requires_grad=True), torch.randint(0, len(CHANNELS), (2, 8, 8))


@pytest.mark.parametrize("name, weighting", LOSSES)
def test_a_pixel_left_out_adds_no_loss_and_no_gradient(batch, name, weighting):
    scores, labels = batch
    loss = loss_of(name, weighting)
    # The same labelled pixels alone, as a batch of half the height.
    alone = loss(scores[:, :, :4], labels[:, :4])
    labels = labels.clone()
    labels[:, 4:] = IGNORED
    found = loss(scores, labels)
    assert found.item() == pytest.approx(alone.item(), rel=1e-5)
    found.backward()
    assert (scores.grad[:, :, 4:] == 0).all() and (scores.grad[:, :, :4] != 0).any()


@pytest.mark.parametrize("name, weighting", LOSSES)
def test_a_batch_with_no_labelled_pixel_has_a_finite_loss(batch, name, weighting):
    scores, labels = batch
    loss = loss_of(name, weighting)(scores, torch.full_like(labels, IGNORED))
    loss.backward()
    assert loss.isfinite() and (scores.grad == 0).all()


def test_the_losses_are_pytorchs_own_and_the_dice_of_the_formula(batch):
    scores, labels = batch
    cross_entropy = torch.nn.functional.cross_entropy(scores, labels)
    assert loss_of("ce")(scores, labels).item() == pytest.approx(cross_entropy.item(), rel=1e-5)
    weights = torch.tensor(
        loss_config.class_weights([10 * (channel + 1) for channel in range(len(CHANNELS))])
    )
    weighted = torch.nn.functional.cross_entropy(scores, labels, weight=weights)
    found = loss_of("weighted_ce", "sqrt_inverse")(scores, labels)
    assert found.item() == pytest.approx(weighted.item(), rel=1e-5)

    shares = scores.softmax(dim=1).detach()
    overlaps = []
    for channel in range(len(CHANNELS)):
        share, truth = shares[:, channel], (labels == channel).float()
        smooth = loss_config.DICE_SMOOTH
        common = (share * truth).sum()
        overlaps.append((2 * common + smooth) / (share.sum() + truth.sum() + smooth))
    dice = 1 - sum(overlaps) / len(CHANNELS)
    assert loss_of("dice")(scores, labels).item() == pytest.approx(dice.item(), rel=1e-5)
    combined = 0.5 * dice + 0.5 * cross_entropy
    assert loss_of("combined")(scores, labels).item() == pytest.approx(combined.item(), rel=1e-5)


@pytest.mark.parametrize("name, weighting", [case for case in LOSSES if case[0] != "dice"])
def test_boundary_weights_of_one_change_nothing_and_others_do(batch, name, weighting):
    scores, labels = batch
    loss = loss_of(name, weighting)
    plain = loss(scores, labels).item()
    weights = torch.ones(2, 8, 8)
    assert loss(scores, labels, weights).item() == pytest.approx(plain, rel=1e-5)
    weights[:, :4] = 3.0
    assert loss(scores, labels, weights).item() != pytest.approx(plain, rel=1e-5)

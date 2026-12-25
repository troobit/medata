"""Trains the segmenter on a prepared set and scores it on held-out images (requirements, section 3).

    uv run --project Tools Tools/segmenter/train.py --data <prepared set> --evaluation-set <id> --run <dir> \\
        [--resume] [settings]

The run directory gets `train.log`, a line a minute; `resume.pt`, after every completed epoch and until
training is done; then `checkpoint.pt` and `lineage.json`, and in the lineage the figures of the evaluation.
A run stopped at any moment goes on with `--resume` and the same settings: from the last completed epoch, or
with the evaluation where only that is left.

The learning rate of epoch e of n is `--lr` × (1 − (e − 1) / n) ^ 0.9.
"""

import argparse
import math
import os
import random
import sys
import traceback
from collections.abc import Callable, Sequence
from datetime import datetime
from functools import partial
from pathlib import Path

import numpy as np

from datasets.datasets import Refused, describe, locate, require
from segmenter import archs, loss_config
from segmenter.evaluate import Leak, class_overlaps, count_pixels, evaluate, find_leaks, food_classes
from segmenter.lineage import build_lineage, code_commit, read_lineage, write_lineage
from segmenter.loading import Pace, loader, pick_device
from segmenter.prepared import (
    IGNORED,
    LabelledImages,
    folder_of,
    read_evaluation_set,
    read_prepared,
)

NOT_SETTINGS = ("data", "evaluation_set", "run", "resume")
"""Arguments that are not training settings: the lineage holds the data and the evaluation by themselves."""

MAY_CHANGE = ("device", "workers")
"""Settings an interrupted run may be resumed without."""


def train(options: argparse.Namespace, log: Callable[[str], None]) -> int:
    import torch

    run = options.run
    interrupted, checkpoint = run / "resume.pt", run / "checkpoint.pt"
    if only_evaluation_is_left(run, options.resume):
        return finish(options, log)

    # All that the end of the run needs is read now, so that what is wrong with it stops the run here.
    settings = {name: value for name, value in vars(options).items() if name not in NOT_SETTINGS}
    prepared = read_prepared(options.data)
    channels = prepared.description["channels"]
    weights = weights_file(options.weights)
    lineage_of = partial(
        build_lineage,
        prepared=prepared.description,
        weights=options.weights,
        settings=settings,
        code_commit=code_commit(),
    )
    lineage_of(weights)
    check_evaluation(options.evaluation_set, prepared, log)
    identity = {
        "class list": channels,
        "mapping versions": prepared.description["mappings"],
        "prepared set": {name: prepared.description[name] for name in ("id", "images_sha256")},
    } | {name: value for name, value in settings.items() if name not in MAY_CHANGE}
    state = read_state(interrupted, identity) if options.resume else None

    device = pick_device(options.device)
    order = seeded(options.seed)

    images = LabelledImages(
        prepared,
        prepared.split("train"),
        options.target_size,
        augment=True,
        photometric=options.photometric_augment,
        boundary_weight=options.boundary_weight,
        boundary_band_px=options.boundary_band_px,
    )
    validation = LabelledImages(prepared, prepared.split("val"), options.target_size)
    if len(images) < options.batch_size:
        raise Refused(f"{prepared.folder}: {len(images)} training images do not fill one batch")
    # A last batch of one image has no variance for batch normalisation to use.
    batches = loader(
        images,
        options.batch_size,
        options.workers,
        order=sampler(images, options.repeat_factor_threshold, order),
        generator=order,
        drop_last=True,
    )
    validation_batches = loader(validation, options.batch_size, options.workers)

    arch = archs.get(options.arch)
    model = arch.build(len(channels), None if state else weights)
    if state:
        model.load_state_dict(state["model"])
    model.to(device)
    optimiser = torch.optim.AdamW(model.parameters(), lr=options.lr)
    if state:
        optimiser.load_state_dict(state["optimizer"])
        restore_random(state["random"], order)
    loss_of = build_loss(
        loss_config.resolve_loss(options.loss, options.class_weighting, options.dice_weight),
        partial(pixel_counts, images, len(channels)),
        device,
    )
    completed = state["epoch"] if state else 0
    log(
        f"training {options.arch} on {device}: {len(images)} images, {len(validation)} for validation, "
        f"epochs {completed + 1} to {options.epochs}, PyTorch {torch.__version__}, "
        f"commit {lineage_of.keywords['code_commit'][:12]}"
    )

    epoch_images = len(batches) * options.batch_size + len(validation)
    pace = Pace((options.epochs - completed) * epoch_images)
    for epoch in range(completed + 1, options.epochs + 1):
        rate = options.lr * (1.0 - (epoch - 1) / options.epochs) ** 0.9
        for group in optimiser.param_groups:
            group["lr"] = rate
        model.train()
        before = (epoch - completed - 1) * epoch_images
        total = 0.0
        for step, (batch, labels, *pixel_weights) in enumerate(batches, start=1):
            optimiser.zero_grad()
            scores = arch.forward_logits(model, batch.to(device))
            loss = loss_of(scores, labels.to(device), *(part.to(device) for part in pixel_weights))
            loss.backward()
            optimiser.step()
            value = loss.item()
            if not math.isfinite(value):
                kept = f"{interrupted} holds epoch {epoch - 1}" if epoch > 1 else "no epoch was completed"
                raise SystemExit(f"stopped: the loss is {value} at epoch {epoch}, step {step}; {kept}")
            total += value
            if pace.due():
                done = before + step * options.batch_size
                log(f"epoch {epoch} step {step}/{len(batches)}, loss {total / step:.4f}, {pace.report(done)}")
        save(
            {
                "model": to_cpu(model.state_dict()),
                "optimizer": to_cpu(optimiser.state_dict()),
                "epoch": epoch,
                "identity": identity,
                "random": random_state(order),
            },
            interrupted,
        )
        overlap = food_overlap(arch, model, validation_batches, channels, device)
        log(
            f"epoch {epoch}/{options.epochs} complete, loss {total / len(batches):.4f}, "
            f"validation food-class overlap {overlap:.4f}, learning rate {rate:.2e}"
        )

    save(
        {"model": to_cpu(model.state_dict()), "settings": settings, "channels": channels},
        checkpoint,
    )
    lineage = lineage_of(checkpoint, resumed_from_epoch=completed or None)
    write_lineage(run, lineage)
    interrupted.unlink()
    log(f"saved {checkpoint}, version {lineage['model_version']}")
    return finish(options, log)


def only_evaluation_is_left(run: Path, resume: bool) -> bool:
    """Whether a resumed run has its checkpoint already. A run that may not be started, or has nothing to go
    on with, is `Refused`."""
    interrupted, checkpoint = run / "resume.pt", run / "checkpoint.pt"
    if not resume and (interrupted.exists() or checkpoint.exists()):
        found = "an interrupted" if interrupted.exists() else "a finished"
        raise Refused(f"{run} holds {found} run: pass --resume to go on with it, or name another directory")
    if resume and not interrupted.exists():
        if not checkpoint.exists():
            raise Refused(f"{run} holds no completed epoch to resume from")
        return True
    return False


def seeded(seed: int | None):
    """The generator that orders the images, and with a seed every other random number of the run."""
    import torch

    order = torch.Generator()
    if seed is None:
        order.seed()
    else:
        order.manual_seed(seed)
        torch.manual_seed(seed)
        random.seed(seed)
    return order


def finish(options: argparse.Namespace, log: Callable[[str], None], evaluation=None, summary=None) -> int:
    """Scores the saved checkpoint and writes the figures, or the leak, into its lineage. The checkpoint is
    only read, so nothing that goes wrong here can cost it. `evaluation` and `summary`, which gives the log's
    line from the figures, are the segmenter's unless a shape model's are given."""
    lineage = read_lineage(options.run)
    if lineage["evaluation"] is not None:
        raise Refused(f"{options.run} is complete: version {lineage['model_version']}, evaluated")
    id = options.evaluation_set
    try:
        lineage["evaluation"] = (evaluation or evaluate)(
            options.run, id, device=options.device, workers=options.workers, log=log
        )
    except Leak as leak:
        write_lineage(options.run, lineage | {"evaluation": {"set": id, "leaks": leak.leaks}})
        raise
    write_lineage(options.run, lineage)
    log(f"evaluated on {id}: {(summary or overlaps)(lineage['evaluation'])}")
    return 0


def overlaps(figures: dict) -> str:
    food, mean = (figures[name] for name in ("food_iou", "mean_iou"))
    return f"food {food['value']:.4f}, classes {mean['value']:.4f}, {food['images']} images"


# What a run starts from


def weights_file(id: str) -> Path:
    """The file of the starting weights: as described and verified or, where `id` has no description, the
    file it is the path of."""
    try:
        describe(id)
    except Refused:
        if locate(id).is_file():
            return locate(id)
        raise
    return locate(require(id)["files"][0]["path"])


def check_evaluation(id: str, prepared, log: Callable[[str], None]) -> None:
    """Refuses a run whose evaluation could not be read at its end, and logs a leak it would find."""
    chosen = read_evaluation_set(id, "heldout")
    kept = read_prepared(folder_of(prepared.description["id"]))
    if kept.description["images_sha256"] != prepared.description["images_sha256"]:
        raise Refused(f"{prepared.folder} is not the prepared set at {kept.folder}")
    leaks = find_leaks(chosen.images, prepared.split("train"))
    log(f"evaluation set {id}: {len(chosen.images)} images, {len(leaks)} of them used in training")


def sampler(images: LabelledImages, repeat_threshold: float | None, order):
    from torch.utils.data import RandomSampler, WeightedRandomSampler

    if repeat_threshold is None:
        return RandomSampler(images, generator=order)
    present = [np.unique(images.mask(index)).tolist() for index in range(len(images))]
    factors = loss_config.repeat_factors(present, repeat_threshold, exclude=(images.background, IGNORED))
    return WeightedRandomSampler(factors, num_samples=len(images), generator=order)


def pixel_counts(images: LabelledImages, classes: int) -> list[int]:
    counts = (np.bincount(images.mask(index).ravel(), minlength=256) for index in range(len(images)))
    return sum(counts)[:classes].tolist()


# The loss


def build_loss(spec: dict, count_pixels: Callable[[], Sequence[int]], device: str):
    """The loss of a `loss_config.resolve_loss` spec, as `loss(scores, labels, pixel_weights=None)`. A pixel
    labelled `IGNORED` adds nothing to any part of it. `pixel_weights` weigh the cross-entropy alone.
    """
    import torch
    from torch.nn import functional

    class_weight = None
    if loss_config.uses_class_weights(spec):
        class_weight = torch.tensor(loss_config.class_weights(count_pixels()), device=device)

    def pixel_loss(scores, labels, valid, pixel_weights):
        """The weighted mean over the labelled pixels of the cross-entropy, or of the focal loss."""
        each = functional.cross_entropy(scores, labels, weight=class_weight, reduction="none")
        if spec["loss"] == "focal":
            each = (1.0 - torch.exp(-each)) ** spec["focal_gamma"] * each
        weights = valid if pixel_weights is None else valid * pixel_weights
        shares = weights if class_weight is None else weights * class_weight[labels]
        return (each * weights).sum() / shares.sum().clamp(min=1.0)

    def dice(scores, labels, valid):
        """Summed by label, not over a mask for each class: with a hundred classes those masks take more
        memory and time than the network."""
        shares = torch.softmax(scores, dim=1) * valid[:, None]
        none, label = shares.new_zeros(scores.shape[1]), labels.flatten()
        common = none.index_add(0, label, shares.gather(1, labels[:, None]).flatten())
        truth = none.index_add(0, label, valid.flatten())
        smooth = loss_config.DICE_SMOOTH
        return 1.0 - ((2.0 * common + smooth) / (shares.sum((0, 2, 3)) + truth + smooth)).mean()

    def loss(scores, labels, pixel_weights=None):
        labelled = labels != IGNORED
        # The value put in place of the label is never used: every term is multiplied by `valid`.
        labels, valid = torch.where(labelled, labels, 0), labelled.to(scores.dtype)
        if spec["loss"] == "dice":
            return dice(scores, labels, valid)
        by_pixel = pixel_loss(scores, labels, valid, pixel_weights)
        if spec["loss"] != "combined":
            return by_pixel
        share = spec["dice_weight"]
        return share * dice(scores, labels, valid) + (1.0 - share) * by_pixel

    return loss


def food_overlap(arch, model, batches, channels: Sequence[str], device: str) -> float:
    """The mean overlap over the foods labelled or predicted in the validation images, for the log."""
    import torch

    confusion = np.zeros((len(channels), len(channels)), dtype=np.int64)
    model.eval()
    with torch.no_grad():
        for batch, labels in batches:
            predicted = arch.forward_logits(model, batch.to(device)).argmax(dim=1)
            count_pixels(confusion, labels.numpy(), predicted.cpu().numpy())
    foods = [channels.index(name) for name in food_classes(channels)]
    overlaps = class_overlaps(confusion)[foods]
    return float(np.nanmean(overlaps)) if np.isfinite(overlaps).any() else 0.0


# The state of an interrupted run


def save(content: dict, file: Path) -> None:
    """Writes a PyTorch file under another name and renames it, so that `file` is always a whole one."""
    import torch

    temporary = file.with_name(f"{file.name}.tmp")
    with temporary.open("wb") as opened:
        torch.save(content, opened)
        opened.flush()
        os.fsync(opened.fileno())
    os.replace(temporary, file)


def read_state(file: Path, identity: dict) -> dict:
    """The state of the interrupted run, unless it was started with something else than `identity`."""
    import torch

    state = torch.load(file, map_location="cpu")
    for name, now in identity.items():
        then = state["identity"][name]
        if then == now:
            continue
        if name == "class list":
            then, now = (
                sorted(set(one) - set(other)) or "another order" for one, other in ((then, now), (now, then))
            )
        raise Refused(f"cannot resume {file.parent}: it was started with {name} {then}, not {now}")
    return state


def to_cpu(value):
    import torch

    if torch.is_tensor(value):
        return value.cpu()
    if isinstance(value, dict):
        return {name: to_cpu(member) for name, member in value.items()}
    if isinstance(value, list):
        return [to_cpu(member) for member in value]
    return value


def random_state(order) -> dict:
    """Where the random numbers stand: the order of the images, the network's dropout, and the augmentation
    where no worker does it."""
    import torch

    state = {"order": order.get_state(), "torch": torch.get_rng_state(), "python": random.getstate()}
    if torch.backends.mps.is_available():
        state["mps"] = torch.mps.get_rng_state()
    return state


def restore_random(state: dict, order) -> None:
    import torch

    order.set_state(state["order"])
    torch.set_rng_state(state["torch"])
    random.setstate(state["python"])
    if "mps" in state and torch.backends.mps.is_available():
        torch.mps.set_rng_state(state["mps"])


# The command


def parse(arguments: Sequence[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(prog="train.py", description="Trains the segmenter on a prepared set.")
    parser.add_argument("--data", type=Path, required=True, help="the folder of a prepared set")
    parser.add_argument("--evaluation-set", required=True, metavar="ID", help="a held-out evaluation set")
    parser.add_argument("--run", type=Path, required=True, help="the run directory")
    parser.add_argument("--resume", action="store_true", help="go on with the run in the run directory")
    parser.add_argument("--arch", default=archs.DEFAULT_ARCH, choices=archs.ARCHS)
    parser.add_argument("--target-size", type=int, default=641, help="the side of the network's input")
    parser.add_argument("--epochs", type=int, default=12)
    parser.add_argument("--batch-size", type=int, default=16)
    parser.add_argument("--lr", type=float, default=1e-3)
    parser.add_argument("--loss", default=loss_config.DEFAULT_LOSS, choices=loss_config.LOSSES)
    parser.add_argument(
        "--dice-weight",
        type=float,
        default=loss_config.DEFAULT_DICE_WEIGHT,
        help="the share of dice in --loss combined, cross-entropy being the rest",
    )
    parser.add_argument(
        "--class-weighting", default=loss_config.DEFAULT_WEIGHTING, choices=loss_config.WEIGHTINGS
    )
    parser.add_argument(
        "--photometric-augment", action="store_true", help="vary brightness, contrast and colour"
    )
    parser.add_argument(
        "--repeat-factor-threshold",
        type=float,
        help="draw an image more often where a class in it is in less than this share of the images",
    )
    parser.add_argument(
        "--boundary-weight", type=float, help="the weight of a pixel near a change of label in cross-entropy"
    )
    parser.add_argument(
        "--boundary-band-px",
        type=int,
        default=loss_config.DEFAULT_BOUNDARY_BAND_PX,
        help="how near, for --boundary-weight",
    )
    parser.add_argument("--seed", type=int)
    parser.add_argument(
        "--weights",
        default="deeplabv3_mobilenet_v3_large",
        metavar="ID",
        help="the starting weights: a description's identifier, or a file with none",
    )
    parser.add_argument("--device", default="auto", help="auto, mps or cpu")
    parser.add_argument("--workers", type=int, default=4, help="processes that read images")
    options = parser.parse_args(arguments)

    try:
        loss_config.resolve_loss(options.loss, options.class_weighting, options.dice_weight)
    except ValueError as error:
        parser.error(str(error))
    if not 0.0 <= options.dice_weight <= 1.0:
        parser.error("--dice-weight must be from 0 to 1")
    if options.repeat_factor_threshold is not None and not 0.0 < options.repeat_factor_threshold <= 1.0:
        parser.error("--repeat-factor-threshold must be above 0 and at most 1")
    if options.boundary_weight is not None and options.boundary_weight <= 0.0:
        parser.error("--boundary-weight must be positive")
    if options.boundary_band_px < 1:
        parser.error("--boundary-band-px must be at least 1")
    return options


def main(arguments: Sequence[str] | None = None) -> int:
    return logged(parse(arguments), train)


def logged(options: argparse.Namespace, train: Callable) -> int:
    """Runs `train` with a log that writes each line to the run's `train.log` and to the terminal."""
    options.run.mkdir(parents=True, exist_ok=True)
    with (options.run / "train.log").open("a") as file:

        def log(message: str) -> None:
            line = f"{datetime.now():%Y-%m-%d %H:%M:%S} {message}"
            for output in (file, sys.stdout):
                print(line, file=output, flush=True)

        try:
            return train(options, log)
        except SystemExit as error:
            log(str(error))
            raise
        except BaseException:
            log(traceback.format_exc())
            raise


if __name__ == "__main__":
    sys.exit(main())

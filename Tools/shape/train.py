"""Fine-tunes a shape model on a prepared set of shape pairs and scores it on held-out pairs (requirements
16.1 and 16.13).

    uv run --project Tools Tools/shape/train.py --kind reconstruction|completion --data <prepared set> \\
        --evaluation-set <id> --run <dir> --start <weights id> [--resume] [settings]

The loss is the absolute error of height above the target's plane, in metres, over the food pixels with a
reading. A reconstruction model adds the absolute error of log distance over every pixel with a reading, which
teaches scale, and its reliability head is taught that error of each image.

The run directory, its lineage, its version, `--resume` and `--seed` are the segmenter's
(`segmenter/train.py`), and so is the learning rate of an epoch.
"""

import argparse
import math
import sys
from collections.abc import Callable, Sequence
from functools import partial
from pathlib import Path

import numpy as np
import torch
from PIL import Image
from torch.nn.functional import interpolate

from datasets.datasets import Refused, require
from segmenter.lineage import build_lineage, code_commit, write_lineage
from segmenter.loading import Pace, loader, pick_device
from segmenter.prepared import BACKGROUND, UNSUPPORTED_LIQUID, PreparedSet, read_prepared
from segmenter.train import (
    MAY_CHANGE,
    NOT_SETTINGS,
    check_evaluation,
    logged,
    only_evaluation_is_left,
    random_state,
    read_state,
    restore_random,
    save,
    seeded,
    to_cpu,
)
from segmenter.train import finish as finish_run
from shape import evaluate, export, networks
from shape.tensors import read_tensors

finish = partial(finish_run, evaluation=evaluate.evaluate, summary=evaluate.summary)


def train(options: argparse.Namespace, log: Callable[[str], None]) -> int:
    run = options.run
    interrupted, checkpoint = run / "resume.pt", run / "checkpoint.pt"
    if only_evaluation_is_left(run, options.resume):
        return finish(options, log)

    # All that the end of the run needs is read now, so that what is wrong with it stops the run here.
    kind, size = options.kind, options.input_size or networks.SIZE[options.kind]
    settings = {name: value for name, value in vars(options).items() if name not in NOT_SETTINGS}
    settings["input_size"] = list(size)
    prepared = read_prepared(options.data)
    if prepared.description["kind"] != kind:
        raise Refused(f"{prepared.folder} holds {prepared.description['kind']} pairs, not {kind}")
    channels = prepared.description["channels"]
    lineage_of = partial(
        build_lineage,
        prepared=prepared.description,
        weights=options.start,
        settings=settings,
        code_commit=code_commit(),
    )
    require(options.start)
    check_evaluation(options.evaluation_set, prepared, log)
    identity = {
        "class list": channels,
        "mapping versions": prepared.description["mappings"],
        "prepared set": {name: prepared.description[name] for name in ("id", "images_sha256")},
    } | {name: value for name, value in settings.items() if name not in MAY_CHANGE}
    state = read_state(interrupted, identity) if options.resume else None

    device = pick_device(options.device)
    order = seeded(options.seed)
    pairs = Pairs(prepared, prepared.split("train"), kind, size)
    validation = Pairs(prepared, prepared.split("val"), kind, size)
    if len(pairs) < options.batch_size:
        raise Refused(f"{prepared.folder}: {len(pairs)} training pairs do not fill one batch")
    sampler = torch.utils.data.RandomSampler(pairs, generator=order)
    batches = loader(
        pairs, options.batch_size, options.workers, order=sampler, generator=order, drop_last=True
    )
    validation_batches = loader(validation, options.batch_size, options.workers)

    model = networks.load(kind, options.start, size, to_train=True)
    if state:
        networks.restore(model, state["model"])
    model.to(device).train()
    optimiser = torch.optim.AdamW(model.parameters(), lr=options.lr)
    if state:
        optimiser.load_state_dict(state["optimizer"])
        restore_random(state["random"], order)
    completed = state["epoch"] if state else 0
    log(
        f"training {options.start} as a {kind} model at {size[0]}x{size[1]} on {device}: {len(pairs)} pairs, "
        f"{len(validation)} for validation, epochs {completed + 1} to {options.epochs}, "
        f"PyTorch {torch.__version__}, commit {lineage_of.keywords['code_commit'][:12]}"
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
        for step, batch in enumerate(batches, start=1):
            optimiser.zero_grad()
            error = loss_of(kind, model, batch, device)
            error.backward()
            optimiser.step()
            value = error.item()
            if not math.isfinite(value):
                kept = f"{interrupted} holds epoch {epoch - 1}" if epoch > 1 else "no epoch was completed"
                raise SystemExit(f"stopped: the loss is {value} at epoch {epoch}, step {step}; {kept}")
            total += value
            if pace.due():
                done = before + step * options.batch_size
                log(f"epoch {epoch} step {step}/{len(batches)}, loss {total / step:.4f}, {pace.report(done)}")
        save(
            {
                "model": to_cpu(networks.state_of(model)),
                "optimizer": to_cpu(optimiser.state_dict()),
                "epoch": epoch,
                "identity": identity,
                "random": random_state(order),
            },
            interrupted,
        )
        held = validation_loss(kind, model, validation_batches, device)
        log(
            f"epoch {epoch}/{options.epochs} complete, loss {total / len(batches):.4f}, "
            f"validation loss {held:.4f}, learning rate {rate:.2e}"
        )

    save(to_cpu(networks.state_of(model)) | {"settings": settings, "channels": channels}, checkpoint)
    lineage = lineage_of(checkpoint, resumed_from_epoch=completed or None)
    write_lineage(run, lineage)
    interrupted.unlink()
    log(f"saved {checkpoint}, version {lineage['model_version']}")
    del model, optimiser
    return finish(options, log)


# The pairs


class Pairs(torch.utils.data.Dataset):
    """The pairs of one split as `(image, other, target)`: what the app gives the model for the photo, by
    `export.inputs`, and the target on the pixels of `image`, by `on_grid`."""

    def __init__(self, prepared: PreparedSet, images: list[dict], kind: str, size: tuple[int, int]):
        self.folder, self.images, self.kind, self.size = prepared.folder, images, kind, size
        channels = prepared.description["channels"]
        self.not_food = [channels.index(name) for name in (BACKGROUND, UNSUPPORTED_LIQUID)]

    def __len__(self) -> int:
        return len(self.images)

    def __getitem__(self, index: int):
        photo = self.folder / self.images[index]["file"]
        target = read_tensors(photo.parents[1] / "targets" / f"{photo.stem}.tensors")
        with Image.open(photo) as image:
            given, content = export.inputs(self.kind, image, target, self.size)
        picture, other = given.values()
        other = other[0] if self.kind == "completion" else other.reshape(())
        on = on_grid(target, content, self.size, self.not_food)
        on = {name: torch.from_numpy(values) for name, values in on.items()}
        return (
            torch.from_numpy(picture).permute(2, 0, 1).float(),
            torch.from_numpy(other.astype(np.float32)),
            on,
        )


def on_grid(
    target: dict, content: tuple[int, int], size: tuple[int, int], not_food: Sequence[int]
) -> dict[str, np.ndarray]:
    """A target on the pixels of the model's input, of which the photo covers `content` at the top-left, both
    width first. Each pixel takes the nearest of the target's: `depth` in metres, 1 where there is none;
    `reading` and `food`, 1 or 0, and 0 outside the photo,
    food being every channel but those of `not_food`; and `slope`, which times a distance along the
    pixel's ray is its height above the plane less the lens's."""
    width, height = content
    rows, columns = target["depth"].shape
    row = ((np.arange(height) + 0.5) * rows / height).astype(int)
    column = ((np.arange(width) + 0.5) * columns / width).astype(int)
    depth = target["depth"][row][:, column]
    reading = (target["readings"][row][:, column] > 0) & np.isfinite(depth) & (depth > 0)
    food = ~np.isin(target["food"], not_food)
    food = food[((np.arange(height) + 0.5) * food.shape[0] / height).astype(int)]
    food = food[:, ((np.arange(width) + 0.5) * food.shape[1] / width).astype(int)]

    fx, fy, cx, cy = (float(value) for value in target["lens"])
    normal = target["plane"][:3].astype(np.float32)
    slope = normal[0] * ((column + 0.5 - cx) / fx)[None, :] + normal[1] * ((row + 0.5 - cy) / fy)[:, None]

    def placed(values: np.ndarray, elsewhere: float) -> np.ndarray:
        whole = np.full((size[1], size[0]), elsewhere, dtype=np.float32)
        whole[:height, :width] = values
        return whole

    return {
        "depth": placed(np.where(reading, depth, 1), 1),
        "reading": placed(reading, 0),
        "food": placed(food, 0),
        "slope": placed(slope + normal[2], 0),
    }


# The loss


def loss_of(kind: str, model: torch.nn.Module, batch, device: str) -> torch.Tensor:
    """The loss of a batch of `Pairs`, with the model's depth brought to the size of its input."""
    image, other, target = batch
    answer = model(image.to(device), other.to(device))
    depth, reliability = answer if isinstance(answer, tuple) else (answer, None)
    size = image.shape[-2:]
    if depth.shape[-2:] != size:
        depth = interpolate(depth[:, None], size, mode="bilinear", align_corners=False)[:, 0]
    return loss(kind, depth, reliability, {name: values.to(device) for name, values in target.items()})


def loss(kind: str, depth: torch.Tensor, reliability: torch.Tensor | None, target: dict) -> torch.Tensor:
    """The absolute error of height over the food that has a reading. For a reconstruction model, also the
    absolute error of log distance over every reading, and how far the head's expectation of that error,
    −ln(reliability), is from it for each image. The depth learns nothing from the head's part."""
    reading = target["reading"]
    measured = torch.where(reading > 0, target["depth"], torch.ones_like(depth))
    given = torch.where(reading > 0, depth, measured)
    food = target["food"] * reading
    height = ((given - measured).abs() * target["slope"].abs() * food).sum() / food.sum().clamp(min=1)
    if kind != "reconstruction":
        return height
    apart = (given.clamp(min=1e-4).log() - measured.log()).abs() * reading
    scale = apart.sum((1, 2)) / reading.sum((1, 2)).clamp(min=1)
    expected = -reliability.clamp(min=1e-6).log()
    return height + scale.mean() + (expected - scale.detach()).abs().mean()


def validation_loss(kind: str, model: torch.nn.Module, batches, device: str) -> float:
    """The mean loss of the validation pairs' batches, for the log."""
    model.eval()
    with torch.no_grad():
        losses = [loss_of(kind, model, batch, device).item() for batch in batches]
    return float(np.mean(losses)) if losses else math.nan


# The command


def parse(arguments: Sequence[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(prog="train.py", description="Fine-tunes a shape model on shape pairs.")
    parser.add_argument("--kind", choices=networks.NETWORKS, required=True)
    parser.add_argument(
        "--data", type=Path, required=True, help="the folder of a prepared set of shape pairs"
    )
    parser.add_argument("--evaluation-set", required=True, metavar="ID", help="a held-out evaluation set")
    parser.add_argument("--run", type=Path, required=True, help="the run directory")
    parser.add_argument("--resume", action="store_true", help="go on with the run in the run directory")
    parser.add_argument("--start", required=True, metavar="ID", help="the starting weights' description")
    parser.add_argument(
        "--input-size", type=export.input_size, metavar="WxH", help="in place of the network's own"
    )
    parser.add_argument("--epochs", type=int, default=5)
    parser.add_argument("--batch-size", type=int, default=2)
    parser.add_argument("--lr", type=float, default=1e-5)
    parser.add_argument("--seed", type=int)
    parser.add_argument("--device", default="auto", help="auto, mps or cpu")
    parser.add_argument("--workers", type=int, default=4, help="processes that read pairs")
    return parser.parse_args(arguments)


def main(arguments: Sequence[str] | None = None) -> int:
    return logged(parse(arguments), train)


if __name__ == "__main__":
    sys.exit(main())

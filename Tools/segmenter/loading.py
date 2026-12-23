"""What training and evaluation share when they run images through a network."""

import time
from datetime import datetime, timedelta


def pick_device(name: str) -> str:
    """`auto` is the Mac's GPU where PyTorch can use it."""
    import torch

    if name != "auto":
        return name
    return "mps" if torch.backends.mps.is_available() else "cpu"


def loader(images, batch_size: int, workers: int, *, order=None, generator=None, drop_last: bool = False):
    """Batches of a dataset, in its own order or as the sampler `order` gives. `generator` seeds the workers;
    without one, nothing is drawn from PyTorch's own, on which the training's random numbers depend.

    The workers live as long as the loader: one started later would import this code as it then is on disk,
    which is not the code the run began with if the checkout has moved.
    """
    import torch
    from torch.utils.data import DataLoader

    return DataLoader(
        images,
        batch_size=batch_size,
        sampler=order,
        num_workers=workers,
        persistent_workers=workers > 0,
        generator=generator or torch.Generator(),
        drop_last=drop_last,
    )


class Pace:
    """The speed of a long job over `total` images, for a line in its log every `EVERY` seconds."""

    EVERY = 60.0

    def __init__(self, total: int):
        self.total = total
        self.started = self.reported = time.monotonic()
        self.done = 0

    def due(self) -> bool:
        return time.monotonic() - self.reported >= self.EVERY

    def report(self, done: int) -> str:
        """The speed since the last report, and the finish at the average speed since the start."""
        now = time.monotonic()
        speed = (done - self.done) / max(now - self.reported, 1e-9)
        left = (self.total - done) * (now - self.started) / max(done, 1)
        self.reported, self.done = now, done
        finish = datetime.now() + timedelta(seconds=left)
        return f"{speed:.1f} images/s, finish {finish:%Y-%m-%d %H:%M}"

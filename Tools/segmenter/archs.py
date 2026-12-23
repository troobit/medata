"""The segmenter's network architectures: training, evaluation and export build and run each through `get`.

`get(name).build(num_classes, weights)` gives a network to train, `.load_checkpoint(num_classes, path)` a
trained one, and `.forward_logits(model, images)` its class scores, [B, C, H, W] at the input's size.
PyTorch is imported when a network is built.
"""

from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from datasets.datasets import Refused

DEFAULT_ARCH = "deeplab_mnv3"


@dataclass(frozen=True)
class Arch:
    name: str
    build: Callable[[int, Path | None], Any]
    """`(num_classes, weights)`: a network with a new head, its other layers from the starting weights in
    that file, or untrained where it is None."""
    forward_logits: Callable[[Any, Any], Any]

    def load_checkpoint(self, num_classes: int, path: Path):
        """The network `train.py` saved at `path`, ready to run. A file that is missing, or that holds one
        tensor more or fewer than this network, is `Refused`."""
        import torch

        if not Path(path).is_file():
            raise Refused(f"no checkpoint at {path}")
        model = self.build(num_classes, None)
        try:
            state = torch.load(path, map_location="cpu")["model"]
            # load_state_dict lets tensors of a part the network has set to None pass, as aux_classifier is.
            if differing := state.keys() ^ model.state_dict().keys():
                raise KeyError(f"tensors on one side only: {', '.join(sorted(differing))}")
            model.load_state_dict(state)
        except (KeyError, RuntimeError) as error:
            raise Refused(
                f"{path} is not a {self.name} checkpoint of {num_classes} classes: {error}"
            ) from error
        return model.eval()


def get(name: str) -> Arch:
    if name not in ARCHS:
        raise Refused(f"unknown architecture {name!r}: choose one of {', '.join(ARCHS)}")
    return ARCHS[name]


def _out(model, images):
    """torchvision's segmentation networks give their scores at the input's size under `out`."""
    return model(images)["out"]


def _deeplab(num_classes: int, weights: Path | None):
    """DeepLabV3 on MobileNetV3-Large, from torchvision, with a head for `num_classes`.

    `weights` is a state of the whole torchvision network, or of a MobileNetV3-Large classifier, which gives
    the backbone alone. The head is always new.
    """
    import torch
    from torchvision.models.segmentation import deeplabv3_mobilenet_v3_large
    from torchvision.models.segmentation.deeplabv3 import DeepLabHead

    # Without weights_backbone=None torchvision downloads a backbone.
    model = deeplabv3_mobilenet_v3_large(weights=None, weights_backbone=None, num_classes=21, aux_loss=True)
    if weights is not None:
        state = torch.load(weights, map_location="cpu")
        backbone = {
            name.removeprefix("features."): value for name, value in state.items() if "features." in name
        }
        try:
            if backbone:
                model.backbone.load_state_dict(backbone)
            else:
                model.load_state_dict(state)
        except RuntimeError as error:
            raise Refused(f"{weights} does not fit DeepLabV3 MobileNetV3-Large: {error}") from error
    model.aux_classifier = None
    model.classifier = DeepLabHead(model.classifier[0].convs[0][0].in_channels, num_classes)
    return model


def _deeplab_plus(num_classes: int, weights: Path | None):
    """DeepLabV3+: the same backbone and starting weights as `_deeplab`, with a decoder that joins the ASPP's
    output, at a sixteenth of the input, to the backbone's features at a quarter of it. The widths, 48 for
    the joined features and 256 elsewhere, are the DeepLabV3+ paper's.
    """
    import torch
    from torch import nn
    from torch.nn import functional
    from torchvision.models._utils import IntermediateLayerGetter
    from torchvision.models.segmentation.deeplabv3 import ASPP

    base = _deeplab(num_classes, weights)
    quarter_channels = 24  # the output of layer 3, the last at a quarter of the input

    def convolution(channels_in: int, channels_out: int, side: int) -> list:
        return [
            nn.Conv2d(channels_in, channels_out, side, padding=side // 2, bias=False),
            nn.BatchNorm2d(channels_out),
            nn.ReLU(),
        ]

    class DeepLabV3Plus(nn.Module):
        def __init__(self):
            super().__init__()
            self.backbone = IntermediateLayerGetter(base.backbone, return_layers={"3": "low", "16": "out"})
            self.aspp = ASPP(base.classifier[0].convs[0][0].in_channels, [12, 24, 36], out_channels=256)
            self.low_proj = nn.Sequential(*convolution(quarter_channels, 48, 1))
            self.decoder = nn.Sequential(
                *convolution(256 + 48, 256, 3), *convolution(256, 256, 3), nn.Conv2d(256, num_classes, 1)
            )

        def forward(self, images):
            features = self.backbone(images)
            low = self.low_proj(features["low"])
            high = _resize(self.aspp(features["out"]), low)
            return {"out": _resize(self.decoder(torch.cat([high, low], dim=1)), images)}

    def _resize(values, like):
        return functional.interpolate(values, size=like.shape[-2:], mode="bilinear", align_corners=False)

    return DeepLabV3Plus()


ARCHS = {
    arch.name: arch
    for arch in (
        Arch("deeplab_mnv3", _deeplab, _out),
        Arch("deeplabv3plus_mnv3", _deeplab_plus, _out),
    )
}

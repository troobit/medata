"""The shape models' networks in the form the app runs them (specs/estimation/design.md, Shape models):
`image` is RGB from 0 to 255, distances are in metres, and everything the publisher does to a photo is inside.

`load(kind, weights)` gives a published network, or with `checkpoint` the one a run trained from it.
"""

import json
import math
from pathlib import Path

import torch
from torch.nn.functional import avg_pool2d, interpolate
from transformers import DepthProForDepthEstimation, PromptDepthAnythingForDepthEstimation

from datasets.datasets import Refused, locate, require

SIZE = {"completion": (1008, 756), "reconstruction": (1536, 1152)}
"""Each network's own input for the phone's 4:3 photo, width first. For Prompt Depth Anything it is what its
publisher's preparation makes of one: 756 high, in whole patches of 14. Depth Pro takes a photo of any shape
stretched to a square of 1536."""


def load(kind: str, weights: str, size: tuple[int, int], checkpoint: Path | None = None) -> torch.nn.Module:
    """The network these starting weights describe, for an image of this width and height, ready to run."""
    files = {Path(file["path"]).name: locate(file["path"]) for file in require(weights)["files"]}
    published, form = NETWORKS[kind]
    network, found = published.from_pretrained(
        files["config.json"].parent, dtype=torch.float32, local_files_only=True, output_loading_info=True
    )
    # transformers fills what a file lacks with random numbers.
    if absent := found["missing_keys"]:
        raise Refused(f"{weights} is not a {kind} model: {len(absent)} tensors are missing")
    if checkpoint:
        network.load_state_dict(torch.load(checkpoint, map_location="cpu")["model"])
    preparation = json.loads(files["preprocessor_config.json"].read_text())
    return form(network, preparation, size).eval()


class _Form(torch.nn.Module):
    def __init__(self, network: torch.nn.Module, preparation: dict):
        super().__init__()
        self.network = network
        for name in ("image_mean", "image_std"):
            values = torch.tensor(preparation[name], dtype=torch.float32).expand(3)
            self.register_buffer(name, values.reshape(1, 3, 1, 1).clone())

    def prepared(self, image):
        return (image / 255 - self.image_mean) / self.image_std


def fix_positions(vit: torch.nn.Module, width: int, height: int) -> None:
    """Resamples the position of each patch of a vision transformer to an image of this size, once: Core ML
    has no bicubic resampling."""
    embeddings, patch = vit.embeddings, vit.config.patch_size
    with torch.no_grad():
        sequence = torch.zeros(1, (width // patch) * (height // patch) + 1, vit.config.hidden_size)
        positions = embeddings.interpolate_pos_encoding(sequence, height, width).clone()
    embeddings.register_buffer("fixed_positions", positions)
    embeddings.interpolate_pos_encoding = lambda *_: embeddings.fixed_positions


def filled(prompt):
    """A depth map with every pixel that has no distance filled in from the readings nearest to it, and the
    readings kept as they are. Prompt Depth Anything takes every pixel as a reading, 0 as the nearest."""
    known = torch.logical_and(prompt > 0, prompt < math.inf).to(prompt.dtype)
    return _filled(torch.where(known > 0, prompt, torch.zeros_like(prompt)), known)


def _filled(values, known):
    """Each pixel that is not `known` takes the mean of the known ones in the smallest area that has any: of
    2 × 2 pixels, 4 × 4 and so on, up to the whole map."""
    height, width = values.shape[-2:]
    halves = height % 2 == width % 2 == 0
    area = (2, 2) if halves else (height, width)
    share = avg_pool2d(known, area)
    # No area's share is under 1 in 12 but one that has none, whose mean is then 0.
    means = avg_pool2d(values, area) / share.clamp(min=0.01)
    if halves:
        means = _filled(means, (share > 0).to(known.dtype))
    around = interpolate(means, (height, width), mode="bilinear", align_corners=False)
    return torch.where(known > 0, values, around)


class Completion(_Form):
    """Prompt Depth Anything: `image` and `prompt`, the sensor's depth, 0 where it gave none. With no reading
    at all the depth is infinite at every pixel, no distance to the app. The Neural Engine has no NaN."""

    def __init__(self, network, preparation: dict, size: tuple[int, int]):
        super().__init__(network, preparation)
        patch = network.config.patch_size
        if size[0] % patch or size[1] % patch:
            raise Refused(f"{size[0]}x{size[1]}: each side must be a multiple of {patch}")
        fix_positions(network.backbone, *size)

    def forward(self, image, prompt):
        prompt = filled(prompt.float())
        depth = self.network(pixel_values=self.prepared(image), prompt_depth=prompt).predicted_depth
        # One value for each map, not a tensor of no dimensions, which does not load on the Neural Engine.
        read = prompt[:, 0].amax((1, 2), keepdim=True) > 0
        return torch.where(read, depth, torch.full_like(depth, math.inf))


class Reconstruction(_Form):
    """Depth Pro: `image` and `focal`, the phone's focal length in pixels of `image`. Gives the depth at that
    focal length, and the reliability: how near the model's own estimate of it is.

    The network works on a square as wide as the image. In one narrower than its own, it is given patches as
    much smaller, so it does less work."""

    def __init__(self, network, preparation: dict, size: tuple[int, int]):
        super().__init__(network, preparation)
        self.side, config = size[0], network.config
        share = self.side / preparation["size"]["width"]
        # What it cuts off where two patches meet, in whole tokens.
        margin = config.merge_padding_value * share
        if not margin.is_integer():
            whole = preparation["size"]["width"] // config.merge_padding_value
            raise Refused(f"{size[0]}x{size[1]}: the width must be a multiple of {whole}")
        config.patch_size = patch = int(config.patch_size * share)
        encoder = network.depth_pro.encoder
        encoder.patch_encoder.merge_padding_value = int(margin)
        for part, vit in (
            (encoder.patch_encoder, config.patch_model_config),
            (encoder.image_encoder, config.image_model_config),
            (network.fov_model.fov_encoder, config.fov_model_config),
        ):
            vit.image_size, part.out_size = patch, patch // vit.patch_size
            fix_positions(part.model, patch, patch)

    def forward(self, image, focal):
        width = image.shape[-1]
        # Stretched after the normalisation, as its publisher does.
        square = interpolate(
            self.prepared(image), (self.side, self.side), mode="bilinear", align_corners=False
        )
        answer = self.network(pixel_values=square)
        # The network gives the inverse distance for a focal length as long as the image is wide.
        inverse = answer.predicted_depth * (width / focal)
        # The field of view is across the width, in degrees.
        estimate = 0.5 * width / torch.tan(answer.field_of_view * (math.pi / 360))
        return 1 / inverse.clamp(1e-4, 1e4), reliability(estimate, focal)


def reliability(estimate, focal):
    """1 − |f_model − f_phone| ÷ f_phone, floored at 0."""
    return (1 - (estimate - focal).abs() / focal).clamp(min=0)


NETWORKS = {
    "completion": (PromptDepthAnythingForDepthEstimation, Completion),
    "reconstruction": (DepthProForDepthEstimation, Reconstruction),
}
"""The publisher's class and its form for the app, for each kind of model."""

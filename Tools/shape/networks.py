"""The shape models' networks in the form the app runs them (specs/estimation/design.md, Shape models):
`image` is RGB from 0 to 255, distances are in metres, and everything the publisher does to a photo is inside.

`load(kind, weights, size)` gives a published network, or with `checkpoint` the one a run trained from it.
`state_of` gives what a run saves of one.
"""

import json
import math
from pathlib import Path

import torch
from depth_pro_2 import DepthPro2
from depth_pro_2.model import IMAGENET_MEAN, IMAGENET_STD, INPUT_MULTIPLE
from torch.nn.functional import avg_pool2d, interpolate
from transformers import DepthProForDepthEstimation, PromptDepthAnythingForDepthEstimation
from transformers.models.depth_pro import modeling_depth_pro

from datasets.datasets import Refused, locate, require

SIZE = {"completion": (1008, 756), "reconstruction": (1536, 1152)}
"""Each network's own input for the phone's 4:3 photo, width first. For Prompt Depth Anything it is what its
publisher's preparation makes of one: 756 high, in whole patches of 14. Depth Pro takes a photo of any shape
stretched to a square of 1536."""
SIZE_2 = (1024, 768)
"""Depth Pro 2's, which takes a photo at any size of whole patches."""


def input_size(kind: str, weights: str) -> tuple[int, int]:
    """The input of the network these starting weights describe, where no other is named."""
    return SIZE_2 if _is_depth_pro_2(_files(weights)) else SIZE[kind]


def _files(weights: str) -> dict[str, Path]:
    return {Path(file["path"]).name: locate(file["path"]) for file in require(weights)["files"]}


def _is_depth_pro_2(files: dict[str, Path]) -> bool:
    """Its configuration names a backbone, and has no preparation beside it."""
    return "backbone_preset" in json.loads(files["config.json"].read_text())


def load(
    kind: str, weights: str, size: tuple[int, int], checkpoint: Path | None = None, to_train: bool = False
) -> torch.nn.Module:
    """The network these starting weights describe, for an image of this width and height, ready to run: as
    published, as a run's `checkpoint` has it, or `to_train`, in the form a run trains."""
    files = _files(weights)
    if _is_depth_pro_2(files):
        if checkpoint or to_train:
            raise Refused(f"{weights}: Depth Pro 2 is exported as published, and not trained here")
        network = DepthPro2.from_pretrained(files["config.json"].parent, strict=True)
        return Reconstruction2(network, size).eval()
    published, form = NETWORKS[kind]
    if checkpoint or to_train:
        form = TRAINED.get(kind, form)
    network, found = published.from_pretrained(
        files["config.json"].parent, dtype=torch.float32, local_files_only=True, output_loading_info=True
    )
    # transformers fills what a file lacks with random numbers.
    if absent := found["missing_keys"]:
        raise Refused(f"{weights} is not a {kind} model: {len(absent)} tensors are missing")
    state = torch.load(checkpoint, map_location="cpu") if checkpoint else {}
    if checkpoint:
        network.load_state_dict(state["model"])
    preparation = json.loads(files["preprocessor_config.json"].read_text())
    form = form(network, preparation, size)
    if "reliability" in state:
        form.scale_error.load_state_dict(state["reliability"])
    return form.eval()


def restore(form: torch.nn.Module, state: dict) -> None:
    """Gives a network in its form the weights `state_of` gave of another."""
    form.network.load_state_dict(state["model"], strict=False)
    if "reliability" in state:
        form.scale_error.load_state_dict(state["reliability"])


def state_of(form: torch.nn.Module) -> dict:
    """What a checkpoint holds of a trained network: `model`, the publisher's network, and for a
    reconstruction model `reliability`, its head. The positions `fix_positions` worked out are left out:
    `load` works them out again."""
    weights = form.network.state_dict()
    state = {"model": {name: value for name, value in weights.items() if not name.endswith(FIXED)}}
    if isinstance(form, TrainedReconstruction):
        state["reliability"] = form.scale_error.state_dict()
    return state


class _Form(torch.nn.Module):
    in_16_bits = False
    """Whether its package's weights and arithmetic are in 16 bits, or in 32."""

    def __init__(self, network: torch.nn.Module, preparation: dict):
        super().__init__()
        self.network = network
        for name in ("image_mean", "image_std"):
            values = torch.tensor(preparation[name], dtype=torch.float32).expand(3)
            self.register_buffer(name, values.reshape(1, 3, 1, 1).clone())

    def prepared(self, image):
        return (image / 255 - self.image_mean) / self.image_std


FIXED = "fixed_positions"


def fix_positions(vit: torch.nn.Module, width: int, height: int) -> None:
    """Resamples the position of each patch of a vision transformer to an image of this size, once: Core ML
    has no bicubic resampling. A run that trains the network leaves them as they are."""
    embeddings, patch = vit.embeddings, vit.config.patch_size
    with torch.no_grad():
        sequence = torch.zeros(1, (width // patch) * (height // patch) + 1, vit.config.hidden_size)
        positions = embeddings.interpolate_pos_encoding(sequence, height, width).clone()
    embeddings.register_buffer(FIXED, positions)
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


def split_to_patches(pixel_values, patch_size: int, overlap_ratio: float):
    """The patches Depth Pro cuts an image into, in its publisher's order, cut out one by one. The publisher
    unfolds the image, which coremltools converts to a convolution with a weight for every pixel of a patch
    squared: 780 GB for patches 384 wide."""
    height, width = pixel_values.shape[-2:]
    if height == width == patch_size:
        return pixel_values
    stride = int(patch_size * (1 - overlap_ratio))
    return torch.cat(
        [
            pixel_values[:, :, top : top + patch_size, left : left + patch_size]
            for top in range(0, height - patch_size + 1, stride)
            for left in range(0, width - patch_size + 1, stride)
        ]
    )


modeling_depth_pro.split_to_patches = split_to_patches


class Reconstruction(_Form):
    """Depth Pro: `image` and `focal`, the phone's focal length in pixels of `image`. Gives the depth at that
    focal length, and the reliability: how near the model's own estimate of it is.

    The network works on a square as wide as the image. In one narrower than its own, it is given patches as
    much smaller, so it does less work."""

    in_16_bits = True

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
        depth, estimate = self.measured(image, focal)
        return depth, reliability(estimate, focal)

    def measured(self, image, focal):
        """The depth at the phone's focal length, and the focal length the network estimates."""
        width = image.shape[-1]
        # Stretched after the normalisation, as its publisher does.
        square = interpolate(
            self.prepared(image), (self.side, self.side), mode="bilinear", align_corners=False
        )
        answer = self.network(pixel_values=square)
        # The network gives the inverse distance for a focal length as long as the image is wide.
        inverse = answer.predicted_depth * (width / focal.reshape(-1, 1, 1))
        # The field of view is across the width, in degrees.
        estimate = 0.5 * width / torch.tan(answer.field_of_view * (math.pi / 360))
        return 1 / inverse.clamp(1e-4, 1e4), estimate


class Reconstruction2(_Form):
    """Depth Pro 2, for one photo: `image` and `focal` as `Reconstruction` takes them. Another network, with
    weights of its own, estimates its focal length, so there is none to compare and the reliability is 0. Its
    values pass the largest that 16 bits hold."""

    def __init__(self, network, size: tuple[int, int]):
        super().__init__(network, {"image_mean": IMAGENET_MEAN, "image_std": IMAGENET_STD})
        if size[0] % INPUT_MULTIPLE or size[1] % INPUT_MULTIPLE:
            raise Refused(f"{size[0]}x{size[1]}: each side must be a multiple of {INPUT_MULTIPLE}")

    def forward(self, image, focal):
        # The network gives the inverse distance for a focal length as long as the image is wide.
        inverse = self.network(self.prepared(image))[:, 0]
        return (focal / image.shape[-1])[:, None, None] / inverse.clamp(1e-4, 1e4), focal * 0


def reliability(estimate, focal):
    """1 − |f_model − f_phone| ÷ f_phone, floored at 0."""
    return (1 - (estimate - focal).abs() / focal).clamp(min=0)


class ScaleError(torch.nn.Module):
    """The head of a trained reconstruction model: what it expects |ln(scale error)| of its own depth to be,
    from the depth's mean in each of 8 × 8 areas and from how far its focal length is from the phone's. Depth
    Pro's depth is a square whose side is a multiple of 8."""

    AREAS = 8

    def __init__(self):
        super().__init__()
        self.layers = torch.nn.Sequential(
            torch.nn.Linear(self.AREAS**2 + 1, 64),
            torch.nn.ReLU(),
            torch.nn.Linear(64, 1),
            torch.nn.Softplus(),
        )

    def forward(self, depth, estimate, focal):
        height, width = depth.shape[-2:]
        areas = avg_pool2d(depth.log()[:, None], (height // self.AREAS, width // self.AREAS))
        lens = (estimate / focal).log().abs().reshape(-1, 1)
        return self.layers(torch.cat([areas.flatten(1), lens], dim=1))[:, 0]


class TrainedReconstruction(Reconstruction):
    """Depth Pro as a run trains it: its reliability is e^(−the scale error its head expects), and the head
    learns from the depth without changing it (Q44)."""

    in_16_bits = False

    def __init__(self, network, preparation: dict, size: tuple[int, int]):
        super().__init__(network, preparation, size)
        self.scale_error = ScaleError()

    def forward(self, image, focal):
        depth, estimate = self.measured(image, focal)
        # Cut off while it trains. coremltools converts no `detach`, and a package has no gradient.
        given = (depth.detach(), estimate.detach()) if self.training else (depth, estimate)
        return depth, torch.exp(-self.scale_error(*given, focal))


NETWORKS = {
    "completion": (PromptDepthAnythingForDepthEstimation, Completion),
    "reconstruction": (DepthProForDepthEstimation, Reconstruction),
}
"""The publisher's class and its form for the app, for each kind of model."""
TRAINED = {"reconstruction": TrainedReconstruction}
"""The form of a network that a run trains or trained, where it is not the published one's."""

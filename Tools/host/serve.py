"""Runs shape models, and a segmenter, for the phone over the local network (requirements, section 17;
specs/estimation/design.md, Host request and Host answer).

    uv run --project Tools Tools/host/serve.py --reconstruction <run dir or weights id> \\
        [--completion <run dir or weights id>] [--segmenter <run dir>] [--port 8791]

One route, `POST /v1/shape`. A request is held in memory until it is answered, and nothing of it is written
anywhere. The access log is a line for each answer: the time, the two sizes and the duration.
"""

import argparse
import io
import ipaddress
import json
import re
import subprocess
import sys
import time
import uuid
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Lock, Thread

import numpy as np
import pillow_heif
import torch
from PIL import Image

from datasets.datasets import data_dir, require
from datasets.licence import NOT_RECORDED, record
from segmenter.export import letterbox, load_network, network_scores
from segmenter.lineage import model_version, read_lineage
from segmenter.loading import pick_device
from shape import export, networks
from shape.tensors import decode_tensors, encode_tensors

pillow_heif.register_heif_opener()

ROUTE = "/v1/shape"
ROLES = {"reconstruction": "reconstruction", "completion": "completion", "segmenter": "segmentation"}
"""The role each option's model has in an answer."""


@dataclass
class Served:
    """A model the host runs: its role, the name and version an answer gives, and its licence record."""

    role: str
    name: str
    version: str
    licence: dict
    network: torch.nn.Module
    size: tuple[int, int]
    """The width and height of the network's input; a segmenter's side twice."""
    scale_threshold: float | None = None


def load(reconstruction: str, completion: str | None = None, segmenter: str | None = None) -> list[Served]:
    """Each named model, ready to run. A shape model is a run directory or the identifier of published
    weights; a segmenter is a run directory."""
    models = [shape_model("reconstruction", reconstruction)]
    if completion:
        models.append(shape_model("completion", completion))
    if segmenter:
        lineage = read_lineage(Path(segmenter))
        settings = lineage["settings"]
        network = load_network(Path(segmenter) / "checkpoint.pt", settings["arch"])
        side = settings["target_size"]
        models.append(
            Served(
                "segmentation",
                Path(segmenter).name,
                lineage["model_version"],
                lineage["licence"],
                network,
                (side, side),
            )
        )
    return models


def shape_model(kind: str, named: str) -> Served:
    """A run's model with its lineage's version, or published weights with the first 12 digits of their
    file's SHA-256. The scale threshold is the one its export stamped, or 2, which no capture reaches."""
    run = Path(named)
    if (run / "lineage.json").is_file():
        lineage = read_lineage(run)
        size = tuple(lineage["settings"].get("input_size") or networks.SIZE[kind])
        network = networks.load(kind, lineage["starting_weights"]["id"], size, run / "checkpoint.pt")
        name, version, licence = run.name, lineage["model_version"], lineage["licence"]
    else:
        files = require(named)["files"]
        size = networks.input_size(kind, named)
        network = networks.load(kind, named, size)
        version = model_version(next(f["sha256"] for f in files if f["path"].endswith(".safetensors")))
        run, name, licence = data_dir() / named, named, record([named])
    served = Served(kind, name, version, licence, network.to(pick_device("auto")), size)
    if kind == "reconstruction":
        report = run / "export/export.json"
        stamped = json.loads(report.read_text()) if report.is_file() else {}
        served.scale_threshold = stamped.get("scale_threshold", export.UNREACHED)
    return served


def print_licences(models: Sequence[Served]) -> None:
    """Each model's strictest licence, or that none is recorded (17.3)."""
    for model in models:
        names = [name for name in model.licence.get("strictest", []) if name and name != NOT_RECORDED]
        print(f"{model.name}: {', '.join(names) or 'licence not recorded'}", flush=True)


# A request and its answer


def answer(models: Sequence[Served], content_type: str, body: bytes) -> tuple[str, bytes]:
    """The answer to a request's body, with its content type: the part `models`, then a tensor file for each
    model that ran, in a part named by its role. A body that is no request raises `ValueError`."""
    parts = parts_of(content_type, body)
    if "top" not in parts or "lens" not in parts:
        raise ValueError("no top-down photo with its lens parameters")
    lens = json.loads(parts["lens"])
    top = photo_of(parts["top"])
    listed, files = [], []
    for model in models:
        entry = {"role": model.role, "name": model.name, "version": model.version}
        if model.role == "segmentation":
            photos = {"top": top} | ({"oblique": photo_of(parts["oblique"])} if "oblique" in parts else {})
            tensors = {name: scores_of(model, photo) for name, photo in photos.items()}
        elif model.role == "completion":
            if "depth" not in parts:
                continue
            sensed = decode_tensors(parts["depth"])["depth"]
            tensors = {"depth": depth_of(model, top, {"coarse": sensed})[0]}
        else:
            depth, reliability = depth_of(model, top, view(lens["top"]))
            tensors = {"depth": depth}
            entry |= {"reliability": reliability, "scaleThreshold": model.scale_threshold}
        listed.append(entry)
        files.append((model.role, "application/octet-stream", encode_tensors(tensors)))
    models_part = ("models", "application/json", json.dumps({"models": listed}).encode())
    return multipart([models_part, *files])


def photo_of(content: bytes) -> Image.Image:
    """A photo's pixels as its file stores them, which is how the app's models are given them. The reader
    turns a photo by the orientation its file states, so that is undone."""
    with Image.open(io.BytesIO(content)) as photo:
        back = TURNED_BACK.get(photo.info.get("original_orientation"))
        return (photo.transpose(back) if back is not None else photo).convert("RGB")


TURNED_BACK = {
    2: Image.Transpose.FLIP_LEFT_RIGHT,
    3: Image.Transpose.ROTATE_180,
    4: Image.Transpose.FLIP_TOP_BOTTOM,
    5: Image.Transpose.TRANSPOSE,
    6: Image.Transpose.ROTATE_90,
    7: Image.Transpose.TRANSVERSE,
    8: Image.Transpose.ROTATE_270,
}
"""What undoes each EXIF orientation the reader applied."""


def view(lens: dict) -> dict:
    """A photo's lens parameters as `export.inputs` reads them of a shape target."""
    size = lens["size"]
    return {
        "lens": np.array([lens[name] for name in ("fx", "fy", "cx", "cy")], dtype=np.float32),
        "depth": np.empty((size["height"], size["width"]), dtype=np.float32),
    }


def depth_of(model: Served, photo: Image.Image, target: dict) -> tuple[np.ndarray, float | None]:
    """A shape model's depth over the photo, in metres at its output size, and a reconstruction model's
    reliability: what the exported package gives the app."""
    given, content = export.inputs(model.role, photo, target, model.size)
    device = next(model.network.parameters()).device
    image, other = (torch.from_numpy(values.astype(np.float32)).to(device) for values in given.values())
    with torch.no_grad():
        found = model.network(image.permute(2, 0, 1)[None], other)
    depth, reliability = found if isinstance(found, tuple) else (found, None)
    depth = export.covered(depth.cpu().numpy(), content, model.size)
    return depth, None if reliability is None else min(1.0, max(0.0, float(reliability.reshape(-1)[0])))


def scores_of(model: Served, photo: Image.Image) -> np.ndarray:
    """The segmenter's whole output for a photo: a score for each class over its square."""
    return network_scores(model.network, letterbox(photo, model.size[0]))[0].astype(np.float16)


def parts_of(content_type: str, body: bytes) -> dict[str, bytes]:
    """The parts of a `multipart/form-data` body by name."""
    boundary = re.search(r'boundary="?([^";]+)', content_type)
    if not boundary:
        raise ValueError("no multipart body")
    parts = {}
    for chunk in body.split(b"--" + boundary[1].encode())[1:-1]:
        head, _, content = chunk.partition(b"\r\n\r\n")
        name = re.search(rb'name="([^"]*)"', head)
        if name:
            parts[name[1].decode()] = content.removesuffix(b"\r\n")
    return parts


def multipart(parts: Sequence[tuple[str, str, bytes]]) -> tuple[str, bytes]:
    """A body as the app's `Multipart` reads it, with its content type."""
    boundary = f"medata-{uuid.uuid4().hex}"
    body = b""
    for name, type, content in parts:
        body += (
            f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"; filename="{name}"\r\n'.encode()
        )
        body += f"Content-Type: {type}\r\n\r\n".encode() + content + b"\r\n"
    return f"multipart/form-data; boundary={boundary}", body + f"--{boundary}--\r\n".encode()


# The server


def handler(models: Sequence[Served]) -> type[BaseHTTPRequestHandler]:
    # A model runs one request at a time.
    one = Lock()

    class Handler(BaseHTTPRequestHandler):
        def do_POST(self) -> None:
            if self.path != ROUTE:
                return self.send_error(404)
            started = time.monotonic()
            body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
            try:
                with one:
                    content_type, content = answer(models, self.headers.get("Content-Type") or "", body)
            except Exception:
                return self.send_error(400)
            self.send_response(200)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(content)))
            self.end_headers()
            self.wfile.write(content)
            took = time.monotonic() - started
            print(
                f"{datetime.now():%Y-%m-%d %H:%M:%S} request {len(body)} bytes, answer {len(content)} bytes, "
                f"{took:.3f} s",
                flush=True,
            )

        def do_GET(self) -> None:
            self.send_error(404)

        def log_message(self, *given) -> None:
            """Nothing: the access log is the line an answer prints."""

    return Handler


def addresses() -> list[str]:
    """The IPv4 addresses of this Mac's network interfaces."""
    listed = subprocess.run(["ifconfig"], capture_output=True, text=True, check=True).stdout
    return re.findall(r"^\s*inet (\d+\.\d+\.\d+\.\d+)", listed, flags=re.MULTILINE)


def private(found: Sequence[str]) -> list[str]:
    """Those on a local network, as the phone takes one to be: 10/8, 172.16/12, 192.168/16 and link-local."""
    networks = [
        ipaddress.ip_network(name)
        for name in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16")
    ]
    return [
        address for address in found if any(ipaddress.ip_address(address) in network for network in networks)
    ]


def listen(models: Sequence[Served], port: int, at: Sequence[str]) -> list[ThreadingHTTPServer]:
    return [ThreadingHTTPServer((address, port), handler(models)) for address in at]


def main(arguments: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="serve.py", description="Runs models for the phone on the local network."
    )
    parser.add_argument("--reconstruction", required=True, metavar="RUN_OR_ID")
    parser.add_argument("--completion", metavar="RUN_OR_ID")
    parser.add_argument("--segmenter", metavar="RUN")
    parser.add_argument("--port", type=int, default=8791)
    options = parser.parse_args(arguments)

    at = private(addresses())
    if not at:
        raise SystemExit("this Mac has no address on a local network")
    models = load(options.reconstruction, options.completion, options.segmenter)
    print_licences(models)
    servers = listen(models, options.port, at)
    for address in at:
        print(f"Model host on the phone: {address}:{options.port}", flush=True)
    threads = [Thread(target=server.serve_forever, daemon=True) for server in servers]
    for thread in threads:
        thread.start()
    try:
        for thread in threads:
            thread.join()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())

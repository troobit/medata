"""The model host: the request it answers, what the answer holds, and what it keeps and prints (requirements
17.1 to 17.4; specs/estimation/design.md, Host request and Host answer)."""

import builtins
import io
import json
import re
import threading
import urllib.request
from pathlib import Path

import numpy as np
import pytest
import torch
from PIL import Image

from datasets.licence import record
from host import serve
from segmenter import archs, lineage
from segmenter.tests.conftest import CHANNELS, Kitchen, store
from shape import networks
from shape.tensors import decode_tensors, encode_tensors
from shape.tests.test_export import SIZES, published, saved

__all__ = ["published", "saved", "store"]

BOUNDARY = "medata-4F6C"
RICE = CHANNELS.index("white_rice")


def heic(seed: int, size: tuple[int, int] = (64, 48)) -> bytes:
    pixels = np.random.default_rng(seed).integers(0, 256, (size[1], size[0], 3), dtype=np.uint8)
    file = io.BytesIO()
    Image.fromarray(pixels).save(file, format="HEIF")
    return file.getvalue()


def lens(width: int, height: int) -> dict:
    return {
        "fx": 50.0,
        "fy": 50.0,
        "cx": width / 2,
        "cy": height / 2,
        "size": {"width": width, "height": height},
    }


def request(depth: bool = True, oblique: bool = False) -> tuple[str, bytes]:
    """A request as the app's `HostClient` writes it."""
    lenses = {"top": lens(64, 48)}
    parts = [("top", "image/heic", heic(0))]
    if oblique:
        lenses["oblique"] = lens(64, 48)
        parts.append(("oblique", "image/heic", heic(1)))
    if depth:
        lenses["depth"] = lens(256, 192)
        metres = np.full((192, 256), 0.4, dtype=np.float32)
        metres[80:110, 100:150] = 0.35
        metres[0, :5] = np.nan
        confidence = np.full((192, 256), 2, dtype=np.uint8)
        parts.append(
            ("depth", "application/octet-stream", encode_tensors({"depth": metres, "confidence": confidence}))
        )
    parts.append(("lens", "application/json", json.dumps(lenses, sort_keys=True).encode()))
    body = b""
    for name, type, content in parts:
        body += (
            f'--{BOUNDARY}\r\nContent-Disposition: form-data; name="{name}"; filename="{name}"\r\n'.encode()
        )
        body += f"Content-Type: {type}\r\n\r\n".encode() + content + b"\r\n"
    return f"multipart/form-data; boundary={BOUNDARY}", body + f"--{BOUNDARY}--\r\n".encode()


def answered(models, *given, **named) -> tuple[dict, dict[str, dict[str, np.ndarray]]]:
    """The answer to a request: its JSON part's models by role, and each other part's tensors."""
    content_type, body = serve.answer(models, *request(*given, **named))
    assert content_type.startswith("multipart/form-data; boundary=")
    parts = serve.parts_of(content_type, body)
    listed = json.loads(parts.pop("models"))["models"]
    return {model["role"]: model for model in listed}, {
        name: decode_tensors(part) for name, part in parts.items()
    }


@pytest.fixture
def segmenter_run(published, tmp_path, monkeypatch) -> Path:
    """A run whose segmenter scores white rice 5 where the photo is light, at a side of 32."""

    class Light(torch.nn.Module):
        def __init__(self):
            super().__init__()
            self.bias = torch.nn.Parameter(torch.zeros(1))

        def forward(self, images):
            scores = torch.zeros(images.shape[0], len(CHANNELS), *images.shape[2:])
            scores[:, RICE] = torch.where(images.mean(1) > 0, 5.0, -5.0) + self.bias
            return scores

    arch = archs.Arch("light", lambda classes, weights: Light(), lambda model, images: model(images))
    monkeypatch.setitem(archs.ARCHS, "light", arch)
    published.describe("plates", [], licence="Apache 2.0", version="2")
    published.describe_weights("net", [published.write("net.pth", "weights")], licence="BSD 3-Clause")
    prepared = Kitchen(published).prepare("plates-1", {"train": 1})
    run = tmp_path / "rice-run"
    run.mkdir()
    torch.save({"model": Light().state_dict(), "channels": CHANNELS}, run / "checkpoint.pt")
    built = lineage.build_lineage(
        run / "checkpoint.pt",
        prepared=json.loads((prepared / "prepared.json").read_text()),
        weights="net",
        settings={"arch": "light", "target_size": 32},
        code_commit="abc",
    )
    lineage.write_lineage(run, built)
    return run


@pytest.fixture
def shape_run(published, tmp_path) -> Path:
    """A run that trained the tiny completion network, with its lineage."""
    published.describe("plates", [], licence="CC BY 4.0", version="2")
    prepared = Kitchen(published).prepare("pairs-1", {"train": 1}, kind="completion")
    run = tmp_path / "completion-run"
    run.mkdir()
    form = networks.load("completion", "tiny_completion", SIZES["completion"], to_train=True)
    torch.save(networks.state_of(form), run / "checkpoint.pt")
    settings = {"kind": "completion", "start": "tiny_completion", "input_size": list(SIZES["completion"])}
    built = lineage.build_lineage(
        run / "checkpoint.pt",
        prepared=json.loads((prepared / "prepared.json").read_text()),
        weights="tiny_completion",
        settings=settings,
        code_commit="abc",
    )
    lineage.write_lineage(run, built)
    return run


# The answer


def test_the_reconstruction_alone_is_answered_with_its_depth_reliability_and_threshold(published):
    models = serve.load(reconstruction="tiny_reconstruction")
    listed, tensors = answered(models)
    assert list(listed) == ["reconstruction"] and list(tensors) == ["reconstruction"]
    weights = lineage.file_sha256(published.data / "reconstruction/model.safetensors")
    served = listed["reconstruction"]
    assert (served["name"], served["version"]) == ("tiny_reconstruction", weights[:12])
    # No capture reaches 2: the weights have no export with a measured threshold.
    assert served["scaleThreshold"] == 2
    # What the exported package gives: the network in the app's form, for the photo as the app prepares it.
    form = networks.load("reconstruction", "tiny_reconstruction", SIZES["reconstruction"])
    photo = serve.photo_of(heic(0))
    given, content = serve.export.inputs(
        "reconstruction", photo, serve.view(lens(64, 48)), SIZES["reconstruction"]
    )
    assert given["focal"].tolist() == [50.0]
    with torch.no_grad():
        depth, reliability = form(
            torch.from_numpy(given["image"]).permute(2, 0, 1)[None].float(), torch.from_numpy(given["focal"])
        )
    assert served["reliability"] == pytest.approx(float(reliability[0]))
    assert 0 <= served["reliability"] <= 1
    found = tensors["reconstruction"]
    assert list(found) == ["depth"] and found["depth"].dtype == np.float32
    # Metres at the model's output size, the whole of it: the photo fills the input.
    assert found["depth"].shape == tuple(depth.shape[-2:])
    np.testing.assert_allclose(found["depth"], depth[0].numpy(), rtol=1e-5)


def test_a_photo_is_read_as_its_file_stores_it_whatever_orientation_it_states():
    # ImageIO wrote both from the same pixels, 64 × 48, as the app's `PhotoDecoder.heic` does: one states no
    # orientation, the other that it is shown turned a quarter (6). The models are given the pixels as stored.
    upright, turned = (
        serve.photo_of((Path(__file__).parent / f"stored-{name}.heic").read_bytes())
        for name in ("upright", "turned")
    )
    assert upright.size == turned.size == (64, 48)
    np.testing.assert_allclose(np.asarray(turned, dtype=int), np.asarray(upright, dtype=int), atol=3)


def test_the_part_of_the_output_that_the_photo_covers_is_answered(published):
    models = serve.load(reconstruction="tiny_reconstruction", completion="tiny_completion")
    content_type, body = request()
    square = body.replace(heic(0), heic(0, (48, 48)))
    parts = serve.parts_of(*serve.answer(models, content_type, square))
    # A square photo covers 42 of the completion model's 56 columns.
    assert decode_tensors(parts["completion"])["depth"].shape == (42, 42)


def test_with_a_completion_model_and_a_segmenter_the_answer_holds_those_roles_too(
    published, shape_run, segmenter_run
):
    models = serve.load(
        reconstruction="tiny_reconstruction", completion=str(shape_run), segmenter=str(segmenter_run)
    )
    listed, tensors = answered(models, oblique=True)
    assert set(listed) == set(tensors) == {"reconstruction", "completion", "segmentation"}
    # A run directory's name and its lineage's version.
    for role, run in (("completion", shape_run), ("segmentation", segmenter_run)):
        assert listed[role]["name"] == run.name
        assert listed[role]["version"] == lineage.read_lineage(run)["model_version"]
        assert "reliability" not in listed[role] and "scaleThreshold" not in listed[role]

    depth = tensors["completion"]["depth"]
    assert depth.shape == (42, 56) and depth.dtype == np.float32
    assert 0.3 < float(depth.mean()) < 0.45
    scores = tensors["segmentation"]
    assert list(scores) == ["top", "oblique"]
    for name in scores:
        assert scores[name].shape == (len(CHANNELS), 32, 32) and scores[name].dtype == np.float16
    # The photo is at the top-left of the square as `Letterbox` places it, and the rest is black.
    assert (scores["top"][RICE, 24:] == -5).all()
    assert not np.array_equal(scores["top"], scores["oblique"])


def test_with_no_depth_nothing_is_completed_and_with_one_photo_one_is_segmented(published, segmenter_run):
    models = serve.load(
        reconstruction="tiny_reconstruction", completion="tiny_completion", segmenter=str(segmenter_run)
    )
    listed, tensors = answered(models, depth=False)
    assert set(listed) == set(tensors) == {"reconstruction", "segmentation"}
    assert list(tensors["segmentation"]) == ["top"]


def test_a_reconstruction_run_serves_its_trained_reliability_and_its_exports_threshold(published, tmp_path):
    published.describe("plates", [], licence="CC BY 4.0", version="2")
    prepared = Kitchen(published).prepare("pairs-1", {"train": 1}, kind="reconstruction")
    run = tmp_path / "run"
    (run / "export").mkdir(parents=True)
    form = networks.load("reconstruction", "tiny_reconstruction", SIZES["reconstruction"], to_train=True)
    torch.save(networks.state_of(form), run / "checkpoint.pt")
    settings = {"kind": "reconstruction", "input_size": list(SIZES["reconstruction"])}
    built = lineage.build_lineage(
        run / "checkpoint.pt",
        prepared=json.loads((prepared / "prepared.json").read_text()),
        weights="tiny_reconstruction",
        settings=settings,
        code_commit="abc",
    )
    lineage.write_lineage(run, built)
    (run / "export/export.json").write_text(json.dumps({"scale_threshold": 0.8125}))
    listed, _ = answered(serve.load(reconstruction=str(run)))
    assert listed["reconstruction"]["scaleThreshold"] == 0.8125
    assert 0 < listed["reconstruction"]["reliability"] <= 1


def test_a_request_is_answered_as_the_apps_client_reads_it(published):
    content_type, body = serve.answer(serve.load(reconstruction="tiny_reconstruction"), *request())
    boundary = content_type.split("boundary=")[1]
    # `Multipart` in the app: each part between `--boundary` lines, a blank line after its headers.
    assert body.startswith(f'--{boundary}\r\nContent-Disposition: form-data; name="models"'.encode())
    assert body.endswith(f"\r\n--{boundary}--\r\n".encode())
    head = body.split(b"\r\n\r\n")[0].decode()
    assert "Content-Type: application/json" in head


# What it keeps and prints


def test_nothing_is_written_to_disk_during_a_request(published, monkeypatch, tmp_path):
    models = serve.load(reconstruction="tiny_reconstruction", completion="tiny_completion")
    before = sorted(path for path in tmp_path.rglob("*"))
    opened = builtins.open

    def read_only(file, mode="r", *given, **named):
        assert not set(mode) & set("wax+"), f"{file} was opened to write"
        return opened(file, mode, *given, **named)

    monkeypatch.setattr(builtins, "open", read_only)
    monkeypatch.setattr(io, "open", read_only)
    answered(models)
    monkeypatch.undo()
    assert sorted(path for path in tmp_path.rglob("*")) == before


@pytest.fixture
def running(published, capsys):
    """The host serving the tiny reconstruction model on this machine's own address."""
    models = serve.load(reconstruction="tiny_reconstruction")
    servers = serve.listen(models, 0, ["127.0.0.1"])
    threading.Thread(target=servers[0].serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{servers[0].server_address[1]}"
    servers[0].shutdown()
    servers[0].server_close()


def test_the_access_log_holds_the_time_the_sizes_and_the_duration_only(running, capsys):
    content_type, body = request()
    asked = urllib.request.Request(f"{running}/v1/shape", data=body, headers={"Content-Type": content_type})
    with urllib.request.urlopen(asked) as response:
        assert response.status == 200
        answer = response.read()
        parts = serve.parts_of(response.headers["Content-Type"], answer)
    assert set(parts) == {"models", "reconstruction"}
    (line,) = capsys.readouterr().out.splitlines()
    pattern = r"\d{4}-\d\d-\d\d \d\d:\d\d:\d\d request (\d+) bytes, answer (\d+) bytes, \d+\.\d{3} s"
    sizes = re.fullmatch(pattern, line)
    assert sizes and (int(sizes[1]), int(sizes[2])) == (len(body), len(answer))


def test_only_the_one_route_is_served(running, capsys):
    for method, path in (("GET", "/v1/shape"), ("POST", "/v1/other"), ("GET", "/")):
        asked = urllib.request.Request(
            f"{running}{path}", data=b"x" if method == "POST" else None, method=method
        )
        with pytest.raises(urllib.error.HTTPError) as refused:
            urllib.request.urlopen(asked)
        assert refused.value.code == 404


def test_a_request_that_cannot_be_read_is_refused_and_the_host_goes_on(running, capsys):
    asked = urllib.request.Request(
        f"{running}/v1/shape", data=b"no parts", headers={"Content-Type": "text/plain"}
    )
    with pytest.raises(urllib.error.HTTPError) as refused:
        urllib.request.urlopen(asked)
    assert refused.value.code == 400
    content_type, body = request()
    again = urllib.request.Request(f"{running}/v1/shape", data=body, headers={"Content-Type": content_type})
    with urllib.request.urlopen(again) as response:
        assert response.status == 200


def test_each_models_strictest_licence_is_printed_or_that_none_is_recorded(published, segmenter_run, capsys):
    (published.descriptions / "weights/tiny_completion.json").write_text(
        json.dumps(
            json.loads((published.descriptions / "weights/tiny_completion.json").read_text())
            | {"licence": "not recorded"}
        )
    )
    models = serve.load(
        reconstruction="tiny_reconstruction", completion="tiny_completion", segmenter=str(segmenter_run)
    )
    serve.print_licences(models)
    assert capsys.readouterr().out.splitlines() == [
        f"tiny_reconstruction: {', '.join(record(['tiny_reconstruction'])['strictest'])}",
        "tiny_completion: licence not recorded",
        f"rice-run: {', '.join(lineage.read_lineage(segmenter_run)['licence']['strictest'])}",
    ]
    # It is served all the same.
    assert "completion" in answered(models)[0]


def test_it_binds_to_private_addresses_only_and_prints_what_to_type_into_the_phone(
    published, monkeypatch, capsys
):
    found = ["127.0.0.1", "192.168.1.20", "17.5.7.8", "10.0.0.3", "172.20.1.1", "172.32.0.1", "169.254.7.7"]
    assert serve.private(found) == ["192.168.1.20", "10.0.0.3", "172.20.1.1", "169.254.7.7"]
    # This Mac's own, as `ifconfig` lists them.
    assert "127.0.0.1" in serve.addresses()

    bound = []

    class Server:
        def __init__(self, address, handler):
            bound.append(address)

        def serve_forever(self):
            pass

    monkeypatch.setattr(serve, "addresses", lambda: found)
    monkeypatch.setattr(serve, "ThreadingHTTPServer", Server)
    assert serve.main(["--reconstruction", "tiny_reconstruction", "--port", "8791"]) == 0
    assert bound == [(address, 8791) for address in serve.private(found)]
    printed = capsys.readouterr().out.splitlines()
    assert printed[0].startswith("tiny_reconstruction: ")
    assert printed[1:] == [f"Model host on the phone: {address}:8791" for address in serve.private(found)]


def test_with_no_private_address_it_does_not_serve(published, monkeypatch):
    monkeypatch.setattr(serve, "addresses", lambda: ["127.0.0.1", "17.5.7.8"])
    with pytest.raises(SystemExit, match="no address on a local network"):
        serve.main(["--reconstruction", "tiny_reconstruction"])

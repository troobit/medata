# Training: the model host

`Tools/host/serve.py` runs the shape models, and a segmenter if named, on the Mac for the phone to use over the local network. A published model or a checkpoint can so be tried on real meals before it is exported. The rules are [training 17](../../specs/training/requirements.md#17-model-host) and the design's [Model host](../../specs/training/design.md#model-host); the request and the answer are in the [estimation design](../../specs/estimation/design.md#model-sources-section-15). The phone's side is `HostModels.swift`, `HostAnswer.swift` and `Multipart.swift` in `RemoteEstimation` ([estimation-remote.md](estimation-remote.md#model-host)).

## Running it

```sh
uv run --project Tools Tools/host/serve.py --reconstruction depth_pro \
  --completion prompt_depth_anything_small --segmenter $MEDATA_DATA/runs/r16_size641_foods101_seed1 --port 8791
```

It prints each model's strictest licence, then `Model host on the phone: <address>:8791` for each address it serves on. Ctrl-C ends it.

## How it works

- `load` makes a `Served` for each model. A name with a `lineage.json` in it is a run; any other is the identifier of described weights.
- A shape model runs as its PyTorch network in the form of `shape/networks.py`, on the Mac's GPU where PyTorch has it. That form is what the export converts, so the reliability and the depth are the package's but for the reconstruction package's 16 bits.
- `answer(models, content_type, body)` is the whole of a request, with no socket: the tests call it.
- The photo is prepared by `export.inputs`, as for the export's check, and the depth is cut to the photo's part by `export.covered`.
- The completion model's prompt is the request's `depth` tensor as it is. The network's form fills what is not a distance.
- A lock lets one request run at a time.

## Not obvious

- Pillow reads no HEIC. `pillow-heif` does, from memory. It turns a photo by the orientation its file states and keeps that as `original_orientation`. The app's models are given the pixels as stored, which the file's orientation does not change, so `photo_of` turns the photo back. `host/tests/stored-*.heic` are two files ImageIO wrote from the same pixels.
- `http.server` logs each request with the caller's address. `log_message` is emptied, and the access log is the one line `do_POST` prints.
- The addresses are read from `ifconfig`. 127.0.0.1 is left out: the phone cannot reach it.
- One server is made for each address, each on a thread.
- The prompt has to be 192 × 256, the size `export.inputs` reshapes it to.
- The Python tensor writer gives the bytes of the app's `TensorFile`: the header's keys sorted, with no spaces. `test_tensors.py` and `TensorFileTests.swift` hold the same file.

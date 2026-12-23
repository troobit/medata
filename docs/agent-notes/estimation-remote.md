# Estimation: remote models and the model host

How `specs/estimation/tasks.md` tasks 25–28 are built, and what is not obvious from the code. Sources: `Packages/MedataKit/Sources/Estimation/Remote/`, `Sources/RemoteEstimation/`, `Sources/Platform/Deadline.swift`; the app's side is `CaptureModel.startRemote`, `Medata/Pages/Settings/RemoteEstimation/` and `Medata/Resources/remote-models.json`.

## One request

- `CaptureModel` reads the settings and the host's address at the shutter tap, and the key when the request starts. `RemoteRunner.due` decides whether a request follows the outcome; the runner sends once and never retries.
- `Deadline.value` ends the wait at the limit even where the work ignores cancellation. The runner, the model host and the shape models all use it.
- `RequestImage` draws the outlines with the review's `Outlines` paths and stays in sensor orientation, so an outline the model gives is in the mask's frame. ImageIO writes Exif and Photoshop segments of its own, so `withoutMetadata` removes APP1 to APP15 and comments after encoding.
- The food names in the request are the whole food list in the instructions; nothing says what the phone found. A change to the instructions needs a new `RemoteRequest.currentWording`, which is recorded with the meal.
- After a refusal the request has numbers only, and a valid answer makes an estimate from the refused capture's masks (`Estimate.madeWithoutMeasurements`).
- `RemoteApplication.decide` compares places in the estimate order; no precedence is written in code. The answer is one correction, so nothing on-device changes except the tier, which takes the remote entry's bound.

## Provider clients

- Neither client follows a redirect: each request is sent with `NoRedirects` as its task delegate, so the photo and the key reach only the address the request was made for (12.1, 15.4). A 3xx is then the response: `network_error` from a provider, `host.failed code=status` from the model host. The tests' `StubProtocol` sends a redirect for a 3xx with a `Location` header.
- `ProviderClient` speaks both APIs over `URLSession`: Anthropic Messages with `anthropic-version: 2026-10-21`, which rejects `temperature`, `top_p` and `top_k`, and OpenAI Responses with `store: false`.
- The reply's model must be the one asked for. OpenAI names the dated snapshot behind an undated identifier, and `isSameModel` accepts that suffix only.
- Any 4xx is `refused` with the provider's message, shown in Settings until a later request is answered. 429 is `rate_limited`, except OpenAI's `insufficient_quota`, which is a payment and so `refused`. A model's own refusal (Anthropic's `stop_reason`, OpenAI's `refusal` content) is also `refused`.
- No request has been sent to a real provider; the tests use a `URLProtocol` double.

## The model host

- `HostModels.ask` sends one request before the estimator runs, and gives a `ModelProvider` where each served model replaces the bundled one. `Estimator.using` makes the capture's estimator; the next capture starts again from the bundled models.
- The address is resolved within the 10 s limit, and every address must be private or link-local, or the name must end in `.local`. Otherwise `host.refused` has `code=not_local` and nothing is sent.
- The host's segmentation is used in 1-view only: it covers the top-down photo, and both photos of a pair need the same segmenter.
- The parts and the tensor file are described in the design under Model sources. `Info.plist` has `NSAllowsLocalNetworking`, so plain HTTP works to local addresses only.

## Tests

- `MEDATA_REMOTE` (Debug only) is JSON with `keys`, `wait` and `replies`; it replaces the providers and keeps keys in memory. Each send adds a line to `remote-sends` in `MEDATA_DIRECTORY`. `MEDATA_ESTIMATE_ORDER` is an estimate order as JSON, used in place of the build's.
- Package tests run in parallel and heavily loaded, so a test that measures a wait needs wide bounds: 5 s of slack has been exceeded.

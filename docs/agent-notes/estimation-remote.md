# Estimation: the remote request and the model host

Two ways an estimate can use a machine other than the phone, both off unless the user sets them up. *Remote estimation* sends the photo, and the volumes measured on the phone, to a provider's model (Anthropic or OpenAI) with the user's own key, and applies its answer to the estimate or holds it for the user to choose. The *model host* is a Mac on the local network that runs the shape models for the phone, in developer mode. The rules are [estimation 12](../../specs/estimation/requirements.md#12-remote-estimation) and [15](../../specs/estimation/requirements.md#15-model-sources), and the design's [Remote estimation](../../specs/estimation/design.md#remote-estimation) and [Model sources](../../specs/estimation/design.md#model-sources-section-15).

- Package sources: `Estimation/Remote/`, `Estimation/Meal/MealDraft+Remote.swift`, `RemoteEstimation/` and `Platform/Deadline.swift` in `Packages/MedataKit/Sources/`.
- App: `Medata/Pages/Settings/RemoteEstimation/`, `Medata/Pages/Capture/CaptureModel.swift`, `Medata/Resources/remote-models.json`.
- Tests: `RemoteAnswerTests`, `RemoteRunnerTests`, `ProviderClientTests` and `HostModelsTests` in the package, `MedataTests/RemoteCaptureTests` and `MedataUITests/RemoteEstimationTests` in the app.

Numbers such as 13.5 are criteria of the [estimation requirements](../../specs/estimation/requirements.md).

## Request

- The photo is sent upright, although it is kept in sensor orientation. `Orientation.upright` and `photo` (`Geometry.swift`) turn points each way; `OutlinedPhoto` uses the same two. The model's outlines are in the unit square of the image it saw, and `RemoteAnswer.turned` brings them back to the photo as it is kept, which is what the correction stores and the page draws.
- The image's longest side is at most 1,568 px, and `scaleAtSurface` is divided by the same factor, so it is millimetres per pixel of the image sent.
- Only a food with a measured volume is outlined, numbered and sent. A food without one stays as it is under a whole answer.
- `scaleAtSurface` reaches the request through `AttemptRecord`; the estimate and the meal do not hold it.
- `RemoteRequest.wording` is raised whenever the instructions, `message` or `RemoteAnswer.schema` change. The instructions name the whole food list, so they are the same for every capture. The list is not part of the wording: a change to it is told by `food_list_version`, recorded with the meal.

## Answer

- `RemoteAnswer.schema` keeps to what both providers accept: every property required, `additionalProperties` false, null as a type, and no ranges. `validate` checks the rest and accepts an answer without `added`.
- An answer that names no food at all is invalid. After a refusal or a failure every food has to be in `added`, since no number was sent.
- A failure is followed by a request where its outcome has a `partial`, which `EstimateOutcome.allowsRemote` reads. It has none for a photo that cannot be read, nor where the page has no estimator.
- After a refusal or a failure the estimate's rows have origin `remote`, and the draft also holds one whole `remote` correction with the same foods numbered 1 to n. The correction is what carries the tag and the outlines. A row of origin `remote` has no `estimated` values, so there is no `Keep`.
- The tier is the bound of the remote entry × the total of the estimate with the answer alone, so it does not depend on corrections made before `Use <model tag>`. A meal made without measurements has none.
- The unknown-region signal goes once an `Unknown food` row has an amount, whether the user or a model gave it.

## Runner and providers

- `Deadline.value` returns at the deadline even where the work ignores its cancellation, and ends at once when the caller is cancelled. `withTaskGroup` would wait for the work.
- The timeout runs from the start of the `remote` stage, so drawing the image is inside it.
- `ProviderClient.body(_:for:)` is the body `send` posts, with sorted keys and no key: training's `remote-score` names a kept answer by its checksum.
- `ProviderClient.ask` carries the food lookup's text request ([lookup.md](lookup.md)). It shares the endpoint, headers and reading of a reply with the photo's; each `ProviderFormat` has a second `body` for it. The answer is in the last text block or message, after the web search's own.
- `ProviderClient` writes no log line. Errors: 400, 401, 402, 403, 404 and other 4xx are `refused` with the provider's message; a 429 is `rate_limited` unless its code says credit or a spending limit, which is `refused`; 5xx and a failed connection are `network_error`. A model that declines (HTTP 200) is `refused`; an answer cut short is `invalid`.
- The model identifiers are the providers' pinned ones without a date. `RemoteModel.isNamed(by:)` takes a reply whose `model` is that identifier, alone or followed by `-` and a date (`YYYY-MM-DD`); one that names anything else is `invalid`. A new entry has to be an identifier of that kind, not an alias. The meal records the entry's identifier, not the dated one.
- `RemoteModelList.init(_: Data)` throws unless one entry is marked `isDefault`. The app then has an empty list and sends nothing; `RemoteAnswerTests` reads the bundled file, so such a file fails the tests.
- `NoRedirects` is the session delegate of `ProviderClient` and `HostClient`. A redirect is not followed and comes back as the response itself, with its 3xx status: `network_error` for a provider, `status` for the host.
- `StubProtocol` reports a 3xx answer with a `Location` through `wasRedirectedTo`, as the system does. Without that call no session follows a redirect, and a test of it passes whatever the client does.
- Anthropic's `anthropic-version` is `2026-10-21`; the request sends no sampling setting, no forced tool and no server-side fallback, which would put another model in place of the one selected (13.5).

## Capture page and settings

- `CaptureModel.shutterTapped` reads the remote settings, the key and the model host's address at a capture's first tap and keeps them for that capture. With no key for the selected provider there is no `remoteTag`, so the flow never asks for a request.
- Attempt observers are told after the remote answer, with the `RemoteRecord` in the attempt. A capture closed while it waits is told to no one, like one closed during the estimate.
- `RemoteEstimationStore` is the one reader and writer of the settings and keys. `AppModels.remote` is the app's. It is `Sendable` and not bound to the main actor, since the food lookup reads `atTap` at each of its calls. The keys are read and kept by `typedKey` and `setTypedKey` in `Shared/Components/KeyField.swift`, with the store `AppModels.credentials`.
- `MealReviewPage` keeps the draft in state. `Use <model tag>` puts the editor's corrections in the draft, applies the answer after them and gives the draft back to the editor (`MealEditor.take`).
- A key field commits on return, on losing focus and on leaving the page; an empty field deletes the key.

## Model host

- `HostModels.asked` sends the capture's one request before the estimate starts and gives a provider for that capture alone. `CaptureServices.hostEstimator` builds the estimator over it.
- The Mac's side is in [training-host.md](training-host.md). The wire format is in the design's [Model sources](../../specs/estimation/design.md#model-sources-section-15). `TensorFile` reads and writes the `MDT1` format. It is in `Estimation` and public, because training's `CaptureBundle`, which may not depend on `RemoteEstimation`, and `Tools/medata` ([the tool](training-medata-tool.md)) use it too.
- `HostSegmenter` tells the oblique photo from the top-down one by comparing the letterboxed image, because `SegmenterModel.scores` is not told which it is given.
- A name that is not `.local` is resolved, every address is checked, and the request goes to the IPv4 address that was checked, so a second lookup cannot lead elsewhere. Loopback is not a local-network address, so a host on the Mac cannot be reached from the simulator by `127.0.0.1`.
- `host.refused` carries `code=not_local`. `host.failed` carries a reason: `late`, `unreachable`, `status`, `invalid` or `absent`, the last two also per model with `model=`. A host that does not segment is not a failure, nor is a missing completion where the capture had no depth.

## Debug options

- `MEDATA_CAPTURE=remote-on` turns the switch on and stores a key in memory; `remote-first` places the default model's whole answer above every method; `remote-refuse`, `remote-invalid`, `remote-fail` and `remote-late` change what the provider does. With `fail`, `fail-memory` or `refuse-<reason>` beside `remote-on`, the answer makes the meal without measurements. `DebugCapture.Remote` answers inside the app and adds a line to `remote-sent` in the data directory for each request. Under `MEDATA_CAPTURE` nothing is sent and keys never reach the Keychain.

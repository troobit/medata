# Training: `medata remote-score` and `medata outside-check`

`medata remote-score` asks a remote model, such as Claude, about the weighed captures with the phone's own request, and scores its answers beside the app's. `medata outside-check` tests the food model, and a remote model if named, on a public set of photos with weighed foods. Sources: `Tools/medata/Sources/MedataTools/Remote/`; tests: `RemoteScoreTests` and `OutsideCheckTests`. The rules are [training 8](../../specs/training/requirements.md#8-replay-and-the-benchmark-on-the-mac).

No test sends anything: a paid call is only ever made by a person running the command with a key.

`Q` numbers are rows of the training [decision log](../../specs/training/decision_log.md).

## `remote-score`

- `RemoteScore(model:client:order:)` is what tests call, with `TestRemote` as the client. With no client it is `--offline`. The command gives it `ProviderClient` and the build's order.
- The request is built twice for a capture that is called: once here, for the body and its checksum, and once by `RemoteRunner`, which sends it and validates the answer. `theRequestIsThePhonesWithTheVolumesOfTheMethodTheOrderChooses` fails if the two differ.
- `ProviderClient.body(_:for:)` gives the body without a key and with sorted keys. `send` posts the same bytes.
- The kept file is `KeptAnswer`: the body as text, the method, the `RemoteRecord` and the validated `RemoteAnswer`. The answer is kept because `RemoteAnswer.validate` is internal to `Estimation`.
- The method is nothing for a refusal, which is sent with no volumes. Such a capture is in no figure.
- `EstimateOutcome.isSent` is the phone's `allowsRemote` without an error. An error here is the Mac's own, so `remote-score` and `outside-check` send nothing for it and tally `nothing to send`. A capture that failed on the phone has no recorded output and is `not replayable`.
- One row of `remote_scores` for a capture and a model (Q78). An online run deletes the others and their files after the new file and row are written.
- A kept file found by the checksum under another method has its method set and `rescore` cleared: the bytes are the same, so nothing is asked again.
- Offline, with no file for the request's checksum, the answer whose method is the one now chosen is reported.
- The replay uses the outputs the bundle recorded, so the foods' numbers are the phone's and the corrections fit them.
- `naming` counts a region the user set by a change of food, not by `Keep`. The phone's share is of those the user changed back to what it had named.
- `cost` is always null and the latency is the runner's `durationMs`.
- The 60 s limit is the one `ProviderClient` sets on its session.

## `outside-check`

- `OutsideCheck(datasets:models:foodDatabase:remote:)` is what tests call. The command takes the models of `Medata/Resources`, as `parity` does.
- The description's file ending in `.csv` is the labels and the one ending in `/` the photos. The labels' checksum is compared; the photos are not hashed. Either missing is `absent`, with status 0.
- `labels_flat.csv` has `image`, `food` and `portion` in grams; a food's name can hold a comma, so it is read with `TabularData`.
- A photo has no depth, so with no shape model in the build every one is refused, and the request has no outline and no volume.
- The lens is made up: nothing is measured with it where there is no shape model.
- `remote.weighed` counts a food of the list once for a photo; two weighed foods mapped to it are one sum of grams.
- Nothing is kept, so `--model` pays for every photo on every run (Q79).

# Training: the phone runner

`medata phone-run` runs one model file on the phone, in an app of its own, on the photo and depth of one corpus capture, and compares the output with the Mac's. The rules are [training 18](../../specs/training/requirements.md#18-phone-runner) and the design's [Phone runner](../../specs/training/design.md#phone-runner); the commands are in [MODEL_TRAINING.md](../MODEL_TRAINING.md#try-a-model-on-the-phone). `Q` numbers are rows of the [decision log](../../specs/training/decision_log.md).

| Part | Where | Tests |
| --- | --- | --- |
| The run: load, predict, record | `Packages/MedataKit/Sources/PhoneRun/` | `PhoneRunTests` of the package |
| The app, a shell over it | `Tools/PhoneRunner/`; its build is in [platform build](platform-build.md#the-phone-runner) | `Config/scripts/tests/phone_runner_test.sh` |
| The command: send, launch, collect, compare, keep | `Tools/medata/Sources/MedataTools/PhoneRun/` | `PhoneRunTests` and `PhoneRunSmokeTests` of the tool |

## The run

- `Documents/` holds each model as `<checksum>.mlmodelc`, its `.ready` and `.loaded-<units>` marks, and a folder for the run, named by its UUID. Any folder with a UUID for a name is a run's, and a run deletes every other. `clear` deletes the `.ready` marks first, so a model left half deleted is sent again.
- `RunRecord` is the one writer of `lines.jsonl`. The first of `done`, `failed` and `limit` closes it, so a model that goes on past its limit adds nothing.
- A line of the same stage again is a fall of 50 MB in the least memory left, not a second start.
- The time of a prediction is Core ML's alone (`TimedModel`). The wrapper's decoding and scaling of a photo of 12 megapixels takes longer than the segmenter does.
- `.loaded-<units>` says what this runner has loaded, not what iOS still holds: iOS can drop what it prepared.
- The app ends with `_exit`, as a model past its limit still runs on other threads.
- On the Mac `os_proc_available_memory` does not exist, so a run there has no memory left in its lines.

## `devicectl`, Xcode 27.3 and iOS 27.3.1

- `copy to` makes the folders of a path that are not there and copies a folder whole. The compiled depth-completion model, 100 MB, takes 6 s by cable.
- `process launch --console` gives exit code 0 for an app that aborted, and says `The app terminated with the exit code 0`. For one ended with signal 9 it gives 1, and with `--quiet` says nothing, which `Devicectl.launch` throws as `AppEnded`: no failure for `--run`, an error for `--clear`. Only the lines say how a run went. With `--quiet` it prints what the app prints and nothing else.
- `--json-output -` puts JSON on standard output and errors on standard error, so `Devicectl` reads the two apart.
- An app that is not installed shows as `ContainerLookupErrorDomain error -1` from `info files`.
- An abort leaves `PhoneRunner-<time>.ips` in `systemCrashLogs` in under five seconds. A process ended through `devicectl`, such as by a second launch, leaves no report.
- A report is a line of JSON about it, then the report in JSON. In a Jetsam report `reason` is there only for processes that were ended, and `pageSize` is in `memoryStatus`.
- A simulator is a device to `devicectl`, but has no lock state, so `phone-run` cannot use one. To run the app there, put a model, `request.json` and `capture.medatabundle` in its container by hand and start it with `simctl launch --console`.

- A report can be listed before it is whole. `systemReport` reads one again until it parses or the wait is over.
- Depth Pro was ended at `predicting 1` with 84 MB of 3,530 MB left, and the phone wrote no report that names the runner, only a Jetsam report of other processes. So the least memory left is in the line that says the reason is unknown.

## The report on the Mac

- `report.json` is written before the Mac's own run and again after it, so a comparison that throws or ends `medata` leaves the phone's figures.
- `SentModel` takes only the folder of an `.mlpackage` or `.mlmodelc`, as the checksum is over the files in a folder.

## Memory

- An iPhone 16 Pro leaves the runner 3.53 GB at the start, and 6.44 GB with `INCREASED_MEMORY=1`.
- `most_held_mb` leaves out a model's weights where Core ML maps them from the file, as iOS does not count those against the limit.

## Tests

- `StandInPhone` is a script in place of `xcrun` over a folder. It logs each call; a launch leaves the lines, the output and the reports the test gave it.
- `MEDATA_PHONE=<name> swift test --package-path Tools/medata --filter PhoneRunSmoke` does a whole run with a tiny model on a real phone that has the runner.
- `TestModelFile` makes the tiny models. It is in the package's `PhoneRunTests/Support/` and linked from the tool's tests.

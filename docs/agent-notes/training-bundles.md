# Training: capture bundles

A capture bundle is one file with everything an estimate was made from and what came of it: photos, depth, lens, model outputs and result. With it the Mac can run the same estimate again. `CaptureBundle` is the format, an Apple Archive, and `BundleStore` keeps the files and their rows. Sources: `Packages/MedataKit/Sources/Training/Bundles/`, and `TensorFile` in `Packages/MedataKit/Sources/Estimation/Pipeline/TensorFile.swift`; tests: `CaptureBundleTests`, `BundleStoreTests` and `TensorFileTests`. The rules are [training 11](../../specs/training/requirements.md#11-capture-bundles) and the design's [Phone: files](../../specs/training/design.md#phone-files).

## The file

- `CaptureBundle.write` works from an `AttemptRecord` alone. Every `Data` member of `CaptureInput` and `ModelOutputs` becomes an entry through `JSONEncoder`'s data strategy, named after its coding path (`blobs/top.depth.millimetres`), so a binary member added to either type is in the bundle with no change here.
- `CaptureBundle.write(_:context:to:)` makes a bundle of an input alone: no `outputs.json` and no `outputs/`, and a result of the error `interrupted`. `context` of a bundle read back is the `AttemptContext` it was written with. A kept input ([training-attempts.md](training-attempts.md)) has this form, and the phone runner is sent a capture in it.
- `result.json` is `EstimateOutcome` with the default strategies, so the estimate's own masks are base64 text in it.
- The attempt's remote record, its stage durations and `choosable` are not in a bundle. The first two are in the log entry.
- Tensors go to the archive from the attempt's own buffers: the tensor file's `header()`, then the bytes.
- `write` looks for cancellation before each entry, so a cancelled task ends it with `CancellationError` and leaves a partial file. `BundleStore` removes it.
- An attempt of phone size (two photos of 2.5 MB, scores of 36 × 481 × 641 for each, where the food list has 104 classes; made-up values) is 50 MB of entries and a 33 MB file. On the Mac the write took 0.07 s and raised the peak footprint by about 47 MB. It has not been measured on a phone.
- `aa list -i <file>` and `aa extract -i <file>` read a bundle in Terminal.

## Apple Archive

- A truncated file makes the reader throw, except an empty one, which reads as an archive with no entries. The reader refuses it because the manifest has to be first.
- The `with…Stream` calls throw where the file cannot grow, the last block written on close included, so a full disk never gives a file that looks whole.

## BundleStore

- `write` is synchronous on the actor, so two writes never overlap. It throws; the caller sets the log row to `failed`.
- An attempt with no log row gets no bundle and no error: its meal was deleted meanwhile. The log row must therefore be inserted before `write` is called.
- The file is put in `bundles/` by a hard link, last in the database write. A crash between the link and the commit leaves a file with no row, which `cleanUp` removes at the next launch.
- `write` says whether the bundle is kept.
- `cleanUp` is called in `AppData.init`, before any bundle can be written. It also turns each log row still `pending` into `failed`. Where the rows cannot be read it removes no bundle and logs `bundle.cleanup_failed`.
- Deleting a meal removes the bundle's row by cascade, and `delete(meal:)` its file. A file missed there has no row, so `cleanUp` removes it. Both `delete(meal:)` and `deleteAll` remove kept inputs too. `cleanUp` leaves `inputs/` alone: `AttemptRecorder.recover` goes through it.
- `AttemptRecorder` is the one caller of `write` ([training-attempts.md](training-attempts.md)).

# Training: `medata order build`

The *estimate order* ranks the ways of making an estimate; the app shows the first the capture allows. An *entry* is one method, a blend of two, or a remote model. `medata order build` makes an order from the weighed captures, moving an entry up only when it beats the one above it. Sources: `Tools/medata/Sources/MedataTools/Order/`; tests: `OrderBuildTests` and `OrderBuildCorpusTests`. The rules are [training 16](../../specs/training/requirements.md#16-shape-models-and-the-estimate-order) and the design's [The estimate order](../../specs/training/design.md#the-estimate-order). The app's side is in [estimation-volume.md](estimation-volume.md#estimate-order-and-calibration).

## Two parts

- `OrderFit` reads no corpus. `OrderFit.path(start:evidence:carried:)` takes, for one capture path, each capture's weighed carbohydrate and what each entry estimated for it, and gives the order, the figures and the pairs tested. Tests give it made-up estimates; a rule of the order is tested there.
- `OrderBuild.build(in:)` replays the corpus into that evidence and writes the report and the file. An entry's key is `OrderEntry.boundKey`: a method's name, or `remote:<model identifier>:<way>`.

## Which captures

- Those `Corpus.weighedCaptures()` gives with no `standing`: a complete weighed record, on the scoring side, not used for training, no stub. A refusal on replay is in nothing and is not tallied.
- A capture made with a model host is used, unlike in the phone's Benchmark.
- The replay is `Replay(order: previous ?? .default)`, so a user's own order is set aside and the chosen method is the previous order's. A kept answer is used where its row is not marked `rescore` and its method is that chosen method. `remote-score` marks rows against the build's file, and `--previous` can be another file.
- Every model with a row in `remote_scores` gives two entries on both paths, with or without a usable answer.

## The order

- An entry stops at the first entry above it that it does not beat, and fewer than 30 shared captures is not beating. So an entry no capture has scored (`card` on a phone with a depth sensor) holds every entry below it in place, however good.
- An entry of the previous order that is no longer an entry (a model with no kept answer) is dropped.
- `SignFlip.p` compares sums, not means. All the flips of one pair come from one generator.
- The mean error and its interval are absent with fewer than two captures, as on the phone.
- The file's `version` is from its content. The report is printed and not written: `--out` is the order file.

## Blends and bounds

- A blend's total on a capture at each of the 21 weights comes from `Estimate.total(by:)` with the blend as the estimate's only order entry, so it is the phone's arithmetic. It is not the weighted mean of the two methods' totals where a food has a volume by one method only: such a food is in neither.
- `OrderFit.fit` gives the entry with the weight fitted on every shared capture, and for each capture the estimate at the weight fitted on the others. The blend's figures, its pair tests and its bound are all of those left-out estimates.
- On a level the first lowest step wins: the least weight for the first method.
- The bound's place is worked out in whole numbers, `(9 × (n + 1) + 9) ÷ 10`, because 0.9 is not a binary fraction. `n` counts only the captures whose estimate is above 0 g, so `captures` and `bound_captures` can differ.
- An entry with no bound has no key in `bounds`, and a path with none has no `bounds` member in the file.
- The test with 30 captures, which fits six pairs, takes about 2 s in a debug build.

## Bundling

- `bundle.py order <file>` copies the bytes and writes `order` in `Config/bundled.json` with `version` and `sha256`. It reads no report and refuses nothing.
- `Config/print-bundled.sh` prints the order's lines from the file in `Medata/Resources/`, after its `bundled order <version>` line, and warns as for the other kinds when the file is not the one recorded. `jq` lists the paths by name.
- No order file is in the build: the corpus has no weighed captures to fit one from. The app then takes the default order (`AppModels.estimateOrder`).

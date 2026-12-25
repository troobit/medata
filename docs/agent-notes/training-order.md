# Training: `medata order build`

How `specs/training/tasks.md` tasks 30 and 31 are built, and what is not obvious from the code. Sources: `Tools/medata/Sources/MedataTools/Order/`. Tests: `OrderBuildTests` and `OrderBuildCorpusTests` in `Tools/medata/Tests/MedataToolsTests/`. The app's side is in `estimation-volume.md` (Estimate order and calibration).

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

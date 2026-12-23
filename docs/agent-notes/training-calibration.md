# Training: the calibration fit

`Tools/calibration/fit.py` fits a factor for each food and method to weighed food (`specs/training/tasks.md` task 27). The model, the widths and the file's form are in `specs/training/design.md` (Calibration, Calibration file). Tests: `Tools/calibration/tests/test_fit.py`, and `CalibrationFitTests` in `Tools/medata`, which reads the file as the food database does.

    uv run --project Tools Tools/calibration/fit.py --samples <calibration-samples.jsonl>… \
        --densities Tools/food_db/sources/densities.csv --out <calibration.json>

## The fit

- A food that no sample holds still has a row for every method some sample has: the method's effect, with 0 samples and `uncalibrated`. A method nothing was measured by has no row.
- One corpus sample whose mass is e^y times volume × density gives a factor of e^(0.862 y) with a standard error of 0.279; two that agree 0.926 y and 0.204, three 0.169, four 0.147. So the fourth sample of a food makes it `calibrated`.
- Device-verified takes more than its five captures. The interval has to fit within 0.90 to 1.10, so the corpus's own standard error has to be under about 0.058, which at a variance of 0.09 is about 27 captures of the food.
- A dataset's sample moves the food's effect alone, and little: its own effect has a variance of 1 beside the food's 0.25. A dataset by itself never gives a `calibrated` factor, since the method's effect stays unknown.
- A line with no volume above 0 is tallied `no volume`.
- The scoring side is read for the report and is in no part of the file, its checksum included.

## Repeatable

- Samples are sorted by source, capture, mass and volumes, and every sum runs in that order (`np.bincount`), so the order of the lines, of the files and of the members of a line does not matter.
- The file holds the commit checked out, so it changes with a commit though the factors do not.
- 101 foods, eight methods and 1,800 samples take 17 seconds: two fits for the file and 14 for the report, of 1,700 unknowns and 20 steps each. The file is 250 KB.

## The densities

- `densities.csv` is read as `food-db build` reads it. A factor whose density differs from the database's in the last bit is set to 1, so a measure's density has to be worked out in the same order: grams ÷ millilitres.

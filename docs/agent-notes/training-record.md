# Training: tables, estimation log and weighed records

What training keeps in the database: a row for each attempt (one capture and what the estimator made of it) in the estimation log, the *weighed record* of a meal, which holds the grams the user weighed, and a row for each capture bundle. This note also covers the Estimation log pages and the sheet where the grams are entered. The rules are [training 12](../../specs/training/requirements.md#12-estimation-log) and [13](../../specs/training/requirements.md#13-weighed-mass), and the design's [Phone: tables](../../specs/training/design.md#phone-tables).

- Sources: `Packages/MedataKit/Sources/Training/Schema.swift`, `Log/` and `Weighed/`; `Medata/Pages/Settings/EstimationLog/` and `Medata/Pages/WeighedMass/`.
- Tests: `TrainingSchemaTests`, `EstimationLogTests`, `EntryRowTests` and `WeighedRecordTests` in the package, and `MedataUITests/EstimationLogTests`. `Support/TestAttempt.swift` has an `AttemptRecord` with every field set, and `Support/TrainingDatabase.swift` a database with the app's whole schema.

`Q` numbers are rows of the training [decision log](../../specs/training/decision_log.md).

## Tables

- `estimation_log`, `weighed_record`, `bundle` and `training_meta` are `developer` tables in `SchemaCatalogue`, so the export leaves them out.
- Deletion needs no code here: a meal's event takes its log and weighed rows by cascade, and the log row takes the bundle's row. An attempt never recorded has a null `meal`, and no deletion of a meal reaches it.
- An attempt's identity is its meal's event identity, so `setMeal` sets `meal = attempt`.
- `training_meta.database_id` is inserted where the table is created. A Debug build that erases the database after a schema change has a new identity.

## Estimation log

- `recorded` and `bundle` are both a column (`recorded` as a non-null `meal`) and a member of the `entry` JSON. `setMeal` and `setBundle` change the two in one statement with `json_set`; nothing else may write either.
- `insert` is an upsert. `INSERT OR REPLACE` would delete the old row and take its bundle's row by the cascade.
- `insert` looks for the attempt's event and sets `recorded` itself, so a caller's value has no effect.
- Every figure in an entry is the on-device estimate's. After a refusal `carbohydrate` is nil, and the foods, surface and scales are those of the partial estimate; after an error only the capture and the build are known, whatever a remote model then answered.
- `RemoteSummary(record)` works out `suppliedEstimate` as a refusal or an error with an `answered` outcome: `applied` of the record handed to observers is always nil. `cost` is nil, because no provider client reads one.
- `modelsBundled` is true for an attempt with no known model, which is one whose model stage threw. It counts in the completion rate as not completed.

## The Estimation log pages

- `EstimationLogPage` follows `EstimationLogStore.observe()`. Its rows are nothing until the first read, so `No estimates` does not flash up.
- `EstimationLogEntryPage` lists `EstimationLogEntry.rows()`, which walks the decoded entry with `Mirror`: a member added to the entry has its row with no change there, labelled with its name in words. An absent member and an empty list read `none`. The page alone puts the three values of each of `shapeModels` in one row, as `Reconstruction`, `Ran out of time, 30000 ms`.
- Numbers show to six significant digits, and the time with its seconds.
- `EntryRowTests` takes the expected rows from the stored JSON, not from the type, so a member that is stored and not shown fails it.
- The entry is pushed with a `NavigationLink` that holds its destination. `SettingsPage`'s path is an array of its own rows, so a pushed value of another type would not fit it; the entry is not in that path.
- An entry stored by a build with another shape cannot be read: the page says `Couldn't read this entry` and logs `log_entry.unreadable`. The list reads only the columns and still shows it.
- Rows are found in UI tests by `EstimationLogRow` and `EntryRow.<path>`, as `EntryRow.foods.0.mass`.

## Recording

- `MealServices.training` is the `MealExtras`; `MealReviewPage.record()` passes `writing(attempt:entry:weighed:)` as `recordMeal`'s `extras`. `CaptureModel.logEntry` is the entry, with the bundle `pending`, made in `finished` while developer mode is on.
- `weighed` is the page's own `WeighedRecord?`, which the weighed-mass sheet gives it. The page is remade for each attempt, so `Retake` and `Discard` drop it.
- `MealExtras` never writes over a row that is there, so a bundle state set before `Record` was tapped is kept.
- A weighed record that cannot be saved throws and nothing of the meal is stored. A log row that cannot be written is rolled back to a savepoint and logged as `log_entry.failed`, and the meal is stored.

## The weighed-mass sheet

`WeighedMassModel` and `WeighedMassSheet`. Tests: `MedataTests/WeighedMassTests` and `MedataUITests/WeighedMassTests`.

- The sheet gives its page a `WeighedRecord`. The review keeps it and shows it when the sheet is opened again; meal detail stores it with `MealServices.save(_:)` and reads it back with `weighedRecord(_:)`.
- With a record, the sheet lists the record's foods and not the meal's. A food added to the meal after it was weighed is added in the sheet by hand.
- With none, it lists `MealState.foods`, so a food on several rows has one field, merged or split. Two foods a remote model gave whole with different names and one closest food are two foods there, and so two fields of that closest food.
- A food is weighed as its rows' `weighedAs`: its key in the database, shown by that food's name (Q65), or its shown name where it was typed (`Not in the database`) or has no key. A typed name has grams and no carbohydrate, and its meal is complete with no score ([training-benchmark.md](training-benchmark.md)).
- Saving works every carbohydrate out again by the build's database, the untouched foods' as well, so one record never holds two editions.
- A field never holds 0: `NumberEntry` has a maximum and no minimum, so `WeighedFood.grams` empties itself at 0.
- `AddFoodSheet(kind: nil)` lists drinks as well. On the meal page it lists solid foods only (estimation 10.12).
- The fields' identifiers are `WeighedFood.<key>`, by the food and not by the row, so a food listed twice has two of the same.

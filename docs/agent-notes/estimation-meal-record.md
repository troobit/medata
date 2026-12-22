# Estimation: the meal record

How `specs/estimation/tasks.md` tasks 13–14 (phase `Meal record`) are built, and what is not obvious from the code. Sources: `Packages/MedataKit/Sources/Estimation/Meal/` (`EstimationSchema`, `MealRows`, `MealStore`, `MealDraft`, `MealArtefacts`, `MealEditor`, `Shortlist`), `Remote/RemoteRecord.swift` and `Sources/MedataKit/MealRecorder.swift`. Tests: `EstimationTests/MealStoreTests.swift` and `ShortlistTests.swift` (support `Support/Meals.swift`) and `MedataKitTests/MealRecorderTests.swift` (support `MealCapture.swift`).

## Tables

- Every table's `event` references `event(id)`, which is `UNIQUE` and not `event`'s key, with `ON DELETE CASCADE`, and is first in the table's primary key. The key's automatic index serves the cascade.
- Keys: `meal (event)`, `meal_model (event, role)`, `meal_factor (event, name)`, `meal_food (event, number)`, `meal_food_method (event, number, method)`, `meal_food_other (event, number, rank)` with rank from 1, `meal_correction (event, sequence)` with sequence from 0 and `id` `UNIQUE`, `meal_remote (event)`.
- They are rowid tables, not `WITHOUT ROWID`. Rows with no column that orders them (models, factors, methods) are read back `ORDER BY rowid`, which is the order written because every table is insert-only. Methods must keep the volume step's order, which no column holds.
- `meal_factor` holds `ConfidenceFactors.named`, `geometry` included. `confidence` is read back from the six factors by name; a missing one throws `MealStoreError.unreadable`. `segmentation_factor` and `geometry_factor` in `meal` repeat two of them.
- `meal_food_method.factor` is the factor used (`FoodMethod.factor`). `status` and `device_verified` are NULL where the food has no calibration entry for the method. The calibration read back is the factor used with that status, so a liquid's entry, whose factor is never used, reads back with factor 1.
- `meal_food_other.food` is the food-list key; a key the build's list lacks is left out on reading.
- `meal_correction`: `author` is `user` or the model's identifier; `kind` is snake case (`keep_estimate`); `row` is NULL for `portion` and `remote`; `payload` is the `Change`'s synthesised JSON with sorted keys.
- `at` and `sent_at` are whole milliseconds (`Date.milliseconds`). A `Date` with a fraction of a millisecond reads back as a different `Date`.
- `meal.display_orientation` is the top-down frame's `displayOrientation` (decision Q49): meal detail needs it to draw the photo upright, as the review does from the capture input.
- The masks are not rows. `RecordedMeal.estimate` has `topMask` and `obliqueMask` nil; the masks are the `*.mask.png` files.
- `MealRows.insert` names each column beside its value and builds the `INSERT`. `theModuleHasNoStatementThatChangesTheEstimateOrACorrection` reads every source file under `Sources/Estimation` for `UPDATE` of a meal table, `DELETE FROM meal_correction`, `REPLACE INTO`, `OR REPLACE` and `DO UPDATE`.
- `Schema.all` ends with `EstimationSchema.create`, after `EventLog.schema`, whose `event` table the keys name. `SchemaCatalogue` lists the eight as `records`, so the export archive holds them and `Delete All` empties them. `ExportArchiveTests` lists the archive's tables by name and must list any new `records` table.

## MealStore

- `insert(_:event:_:)` inserts the meal's event itself, through `EventLog.insert`, at the top-down photo's `takenAt`; `recordMeal` inserts no event of its own.
- The summary: `value` is `MealState.totals.carbohydrate`; `detail` keys `plate_g`, `foods` (current names of the rows not removed, in row order), `corrected`, `tag` and `tier` (`Confidence.Tier`'s raw value: `high`, `moderate`, `low`, `veryLow`). A key with no value is removed. `append` changes only these keys and `value` on the stored event, so keys other modules write are kept.
- The tier in the summary is the estimate's as recorded. `MealDraft.apply` (task 25) sets the draft estimate's tier for a remote answer before `Record`.
- `append` and `meal` are `async`: they run on GRDB's writer and on a pool reader, off the main actor, as Records' reads do. `insert` runs on the caller's `Database`, inside `recordMeal`'s transaction.
- `append` reads the whole meal to fold the summary; the new correction's sequence is the stored corrections' count.
- `meal` and `observe` read the event first and then the meal's rows: `RecordedMeal` carries the `Event` (time, zone offset, `seq` for deletion, the summary) and `displayOrientation`. An event with no `meal` row (the Debug seeds' meals) reads as nil.
- `observe` wraps a `ValueObservation` with `removeDuplicates` in an `AsyncStream`; ending the stream cancels the task. The tracking closure captures only the meal's identifier and the `EventLog`. Reading `event` by `id` (not its rowid) tracks the whole `event` table, so any event write re-reads the meal; `removeDuplicates` drops the unchanged results.
- `recentChoices(for:)` joins `meal_correction` (kind `food`, author `user`) to `meal_food` on the event and row number, matching the estimated food by `food IS ?` and `kind`, so every `Unknown food` row shares its choices. Newest first by `at`, then `sequence`; only `.listed` choices, each once; a payload that does not decode is passed over. Added rows have no `meal_food` row, so their choices never count.

## MealEditor

- The review's editor is made from an estimate; meal detail's from a `RecordedMeal`, its identifier and the `MealStore`.
- `apply(_:)` is the review's and is synchronous: a `Portion eaten` picker in a menu must change the state in the same turn. `append(_:)` is meal detail's: it writes through `MealStore.append` and changes the state only when the write returns. Each traps on the other kind of editor.

## Recording

- `MealRecorder(storage:store:artefacts:log:).recordMeal(_:extras:)` is the write behind `Record`. It writes every file before the write transaction begins, then runs `MealStore.insert` and `extras` in one `database.write`. A throw from either removes the meal's folder with `ArtefactStore.deleteAll` and is rethrown.
- A file that cannot be made or written is logged as `artefact.failed` at error level in category `Capture`, with the meal's `id` and the file's name as `code`, and the meal is recorded without it.
- `MealDraft.artefacts`, in order: `top.heic`, `top.depth` where the frame has depth, `top.mask.png` where the estimate has a mask, the same three for the oblique frame, then `card.json` (`CardCorners` as JSON with sorted keys) where there are card corners. Each file's bytes are made when it is written, so one that cannot be encoded fails alone.
- `FoodMask(png:photoWidth:)` reads a `.mask.png` back from the image's `dataProvider` bytes, row by row with `bytesPerRow`, so no colour conversion can change a class index; drawing it into a grey context would. Its `scale` is the photo's width over the mask's.
- `.depth`: four little-endian `UInt32` (width, height, 0, 0), the `Float32` bit patterns little-endian, then one confidence byte a pixel. `.mask.png`: device grey, 8 bits, no alpha, rows of exactly the width.
- `RemoteRecord` has the shape of 12.9 and of `meal_remote`: `provider` is a string, `duration` is milliseconds, `applied` is `AppliedBy` (`order`, `user`). Task 25 makes it.

## Tests

- `MealDatabase` (EstimationTests support) is a `Storage` holding `EventLog.schema` and `EstimationSchema.create`. `MealDrafts.estimate()` sets a value in every field of 8.2.
- MedataKitTests reads the food database fixture from `../EstimationTests/Fixtures/FoodDatabase.json` by `#filePath`. `MealCapture.shared` runs the stub models once for the whole target (about 2.5 s in Debug); `MealCapture.draft()` runs them again. Its depth has a NaN pixel with confidence 0 and a pixel at confidence 1.
- A file that cannot be written is made by giving the meal's folder mode `0o555` before `recordMeal`; the suite's `deinit` restores the mode before it removes the directory.

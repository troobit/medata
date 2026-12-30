# Estimation: the meal record

How a meal is stored when the user taps `Record`: an event in the event log, eight tables holding the estimate and its corrections, and a folder of files (photos, depth, masks). Sources: `Packages/MedataKit/Sources/Estimation/Meal/` (`EstimationSchema`, `MealStore`, `MealDraft`, `MealArtefacts`), `Remote/RemoteRecord.swift` and `Sources/MedataKit/MealRecorder.swift`; tests in `Tests/EstimationTests/MealStoreTests.swift`, `MealArtefactsTests.swift` and `Tests/MedataKitTests/MealRecorderTests.swift`. The rules are [estimation, Meal record and artefacts](../../specs/estimation/requirements.md#8-meal-record-and-artefacts).

Numbers such as 5.7 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/estimation/decision_log.md).

## Schema

- `EstimationSchema.create` makes the eight tables; it is in `Schema.all`, and each table is `records` in `SchemaCatalogue`, so the export archive carries them and a deletion empties them through the cascade from `event(id)`.
- Every table keeps its rowid and has `event` first in its primary key. The cascade then searches the primary key's automatic index; a `WITHOUT ROWID` table would report `PRIMARY KEY` and not an index in `EXPLAIN QUERY PLAN`.
- Models, factors, foods, methods and other foods are read back `ORDER BY rowid`, which is the order they were written. The estimate's equality after a read depends on it.
- `meal_food_other.food` holds the class's name from `FoodList.channelNames`; it is mapped back to the index on reading.
- `meal_correction.author` is `user` or the model's exact identifier, with no prefix. `kind` is the `Change` case's name and `payload` its JSON.
- `at` and `sent_at` are whole milliseconds, as an event's time is. A `Correction` made with `Date()` reads back up to a millisecond earlier.
- `estimate_order` is the whole `PathOrder` as JSON, bounds included.

## MealStore

- It is made with the `Storage`, the app's one `EventLog`, the `ArtefactStore` and the `FoodDatabase`. The food database is needed because the summary is worked out from `MealState`.
- `insert(_:event:_:)` writes the meal event itself, through `EventLog.insert`, timed at the top-down photo, and then the eight tables. `MealRecorder` does not insert the event separately.
- Plate mass is summed over the rows the carbohydrate total counts (5.7), so a row with an amount and no carbohydrate per gram (a food a model made at 0 g) is in neither.
- `MealState.whole` is the one rounding to whole grams and `MealState.sum` the one sum of unrounded figures. Both are public: `MealText.whole` calls the first, and a looked-up food rounds and sums by them (lookup 2.5).
- The event's summary: `value` is the displayed carbohydrate total and `plate_g` the plate mass, both rounded to whole grams, because `EventText.valueLine` cuts the fraction off and the row would otherwise show a gram less than the review. `foods` is `MealState.foodNames`: the foods of the rows not removed, each once and in row order, whether its rows are merged or split. `corrected` is always written, true or false. `tag` and `tier` are absent where the meal has none. `tier` is the estimate's.
- `append` takes the corrections of one action. It reads the stored meal, writes them with the next `sequence` numbers, folds, and updates the event with `EventLog.update`, all in one write. It sets only its own `detail` keys, so another module's keys stay.
- The masks are not in the database. `meal(_:)` reads `top.mask.png` and `oblique.mask.png` from the meal's files and sets them on the estimate. With no file, or one that does not decode, `estimate.top` is a mask of size 0 × 0 with the recorded photo size, and `estimate.oblique` is nil. `FoodMask.scale` divides by the mask's width, so a caller checks for the empty mask before using it.
- `estimate(_:in:)` is the estimate alone as the database holds it, for a reader that takes it inside a read of its own ([training-benchmark.md](training-benchmark.md)). `stored`, which `meal(_:)` and `append` use, adds the corrections and the remote record to it.
- `observe` subscribes to `EventLog.changes()` before its first read, sends the meal after every change to the `meal` stream, whichever meal changed, and sends nil once the meal is deleted. A read that throws sends nothing.
- `try? meal(id)` flattens "not stored" and "the read threw" into one nil; `observe` uses `do`/`catch` to tell them apart.
- The module's SQL has no `UPDATE`, `DELETE`, `REPLACE` or `INSERT OR …` at all; a test scans `Sources/Estimation` for them.

## Rows of one food

- The fold of `MealState` knows single rows only. `shown` groups them, `foods` groups them as if none were split, and neither is stored. `shown(holding:)` finds the shown row by the number of any part: a part's number stays good through a merge or a split, a shown row's does not.
- `Values.sameFood` decides what merges: the name and the database food, or a typed name alone. A food a remote model gave whole has the model's name over the closest food of the list, so the food alone does not decide.
- `Row.current` clears `isSplit` in its `didSet` when `sameFood` changes, so every path that changes a food does it, a remote answer included. `isTyped` is in `Values`, so whatever sets the name replaces it.
- `isSplit` keeps rows apart only while two or more rows of the group have it. One left alone merges with the next row of its food.
- `amounts(_:of:)` gives one `amount` change for each part that has an amount, unrounded. After a split the rows' rounded grams can add up to 1 g more or less than the merged row showed.
- `split` and `merge` are stored with a NULL `row`, and leave `setBy` alone, so neither makes a meal `corrected`.

## MealEditor

- `apply` throws. The editor made with `init(meal:store:database:)` calls `MealStore.append` first, once for all the corrections of an action, and changes its state only when the write returns. The editor made from an estimate writes nothing.
- `MealStore.append` is synchronous and the editor is on the main actor, so the write runs there.

## Artefacts

- `MealDraft.artefacts` lists each file by name with a closure that makes its bytes, so one that fails to encode is skipped like one that fails to write.
- The mask PNG is written from a `CGImage` in device grey with no alpha. It is read back from the decoded image's own bytes (`dataProvider.data`), row by row through `bytesPerRow`, and not by drawing, so no colour conversion touches a class index. A test checks the file's header for bit depth 8 and colour type 0 and the round trip of every class.
- `card.json` is the array of the four `PixelPoint`s.
- The oblique mask is given the top-down photo's size when read, since `meal` records one photo size.

## Recording

- `MealRecorder.recordMeal(_:extras:)` is in the `MedataKit` module. `extras` receives the `Database` of the one transaction.
- `ArtefactStore.write` throws when the name exists, which is how the test makes one artefact fail.
- When the transaction throws and the files cannot then be removed, `meal_files_not_removed` is logged and `FileSweep` removes them at a launch, since no event has that identifier.
- The log lines are `artefact.failed` with the meal's id and the file's name as `code`, in the `Capture` category.

## Tests

- `MealDatabase` (`Support/MealDatabase.swift`) is a temporary database with Records' and Estimation's schemas and a `MealStore`. `TestMeal.fullEstimate` fills every table; `TestMeal.withoutMasks` is that estimate as the database alone holds it.
- `EstimationTests` depends on `Records` and GRDB for these.
- A failing correction write is made with a temporary trigger that refuses any `UPDATE` of `event`; it is created on the writer connection with `writeWithoutTransaction`.
- `MealRecorderTests` builds its estimate by hand with `@testable import Estimation`, because `TestMeal` and the food database fixture belong to `EstimationTests`.

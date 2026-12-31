# Prerequisites for the food lookup

What only the user can do. No task in [tasks.md](tasks.md) waits for any of these.

- [ ] Put the 20 foods of [5.1](requirements.md#5.1) in `Packages/MedataKit/Tests/FoodLookupTests/Fixtures/label_check.json`, each with the words said for it and the carbohydrate on its label, and set `complete` to true.
- [ ] Get a FoodData Central key at <https://fdc.nal.usda.gov/api-key-signup> and type it into Settings > Food lookup.
- [ ] Run the online label check with keys in the environment, as the [notes](../../docs/agent-notes/lookup.md#tests) say, and read the count and each source's seconds.
- [ ] Make the phone checks listed at the end of the [design](design.md#testing-strategy).

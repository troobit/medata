# About

**Inherits:** `MASTER.md` and `components.md`. This page holds only the copy and state lists the requirements point to. Layout — position, size, grouping and order of elements — is the builder's choice, using the tokens and the kit components those two files name.

**Requirements:** [platform](../../requirements.md) section 8.

**Brief:** Where the numbers come from and what the app is not. The only legal and attribution surface; licence attributions are exempt from the minimal-wording rule and are never shortened.

## Copy

**Data sources**, each shown only while a shipped model or food database derives from it:

- `CoFID — McCance & Widdowson, Food Standards Agency. Crown Copyright, Open Government Licence v3.`
- `AFCD — Australian Food Composition Database, Food Standards Australia New Zealand, CC BY 4.0.`
- `USDA FoodData Central — U.S. Department of Agriculture, Agricultural Research Service. Public domain (CC0 1.0).`
- `Open Food Facts — © Open Food Facts contributors, Open Database License 1.0.`
- `Nutrition5k — Google Research, CC BY 4.0. Values adapted: the reconstruction model and portion-volume calibration factors are derived from the dataset.` (CC BY requires indicating changes.)
- `Food Recognition Benchmark 2022 — MyFoodRepo, CC BY 4.0.`
- `MetaFood3D — CC BY-NC 4.0.`

A source under a licence outside this list is shown by its name and its licence's name, as its record gives them. A model or food database with no licence record shows `Model — licence not recorded` or `Food database — licence not recorded`.

**Method:** one paragraph. The phone outlines the foods and measures each one's volume in several ways: from the depth sensor, from the photo with the depth sensor, from the photo alone with its scale set by the depth sensor, a card beside the plate, the second photo or the model itself. A ranking measured on weighed meals picks which volume is used, and the phone multiplies it by density and composition values from the bundled food database. With remote estimation on, the paragraph adds that the named remote model names each food, or names and weighs it, from the photo and the phone's measurements, and that its figures carry the model's tag.

**Legal:** `Not a medical device`, then the processing line. With remote estimation off: `All processing is on-device where possible.` With it on: `Meal photos are sent to <provider> (<model tag>) when estimating.`

# Graph

**Inherits:** `MASTER.md` and `components.md`. This page holds only the copy and state lists the requirements point to. Layout — position, size, grouping and order of elements — is the builder's choice, using the tokens and the kit components those two files name.

**Requirements:** [records](../../../records/requirements.md) section 11. The Graph works in portrait and landscape ([platform 6.13](../../requirements.md#6.13)).

**Brief:** Carbohydrate charted against glucose, with insulin and activity, so the user can see how meals move their levels. The chart gets the space.

## Copy

| Element | Copy |
|---|---|
| Range menu, opened from the title | `3 hours`, `6 hours`, `12 hours`, `Day`, `Week`, `Month` |
| Title | `30 Dec 2026, 15:35 – 18:35`; `29 – 30 Dec 2026, 21:10 – 03:10`; `31 Dec 2026 – 1 Jan 2027, 21:10 – 03:10`; `30 Dec 2026`; `28 Dec 2026 – 3 Jan 2027`; `December 2026` |
| Return to the current period | `Now` |
| Series buttons | `Carbs`, `Glucose`, `Insulin` |
| No glucose in the period | `no glucose data` |
| Day list button | `Records` |
| Marked reading | `6.4 · 14:05`; in the Week and Month ranges `6.4 · 12 Jan at 14:05`; at the top of a fixed axis `≥ 10.0 · 14:05` |
| Options sheet | `Options`; `Target band` with the range as set (`3.9–10.0 mmol/L`); `Auto` and `Fixed`; `Max` |

## Tokens

| Element | Token |
|---|---|
| `cgm` line | `seriesGlucose` |
| `bgl` markers and their dashed line | `seriesGlucoseBgl` |
| Carbohydrate bars | `seriesCarbs` |
| Insulin markers | `seriesInsulinBolus`, `seriesInsulinBasal` |
| Insulin on board | `areaInsulinBolus`, `areaInsulinBasal`: the markers' colours at low opacity |
| Activity span and marker | `bandActivity`, `seriesActivity` |
| Target range | `bandTarget` |

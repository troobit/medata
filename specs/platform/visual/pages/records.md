# Records

**Inherits:** `MASTER.md` and `components.md`. This page holds only the copy and state lists the requirements point to. Layout — position, size, grouping and order of elements — is the builder's choice, using the tokens and the kit components those two files name.

**Requirements:** [records](../../../records/requirements.md) sections 9 and 10.

**Brief:** One timeline of everything recorded, newest first. It is also the main deletion surface.

## Copy

Value lines are in the table of [records section 9](../../../records/requirements.md#9.1). Dates and times are `en_IE`, medium date and short time (`25 Aug 2026, 14:32`).

| Element | Copy |
|---|---|
| Collapsed `cgm` run | `cgm · 31 readings`, with the first and last times (`11:10 – 13:35`) |
| Filter items | `Meals`, `Carbs`, `Insulin`, `bgl`, `cgm`, `Activity` |
| Selection | `Select`, `Select All`, `Deselect All`, `Delete (n)` |
| Menu | `Delete by Date…`, `Delete All Records…` |
| Empty | `No records` |

## Tokens

| Element | Token |
|---|---|
| Insulin symbol | `seriesInsulinBolus` or `seriesInsulinBasal` by kind |
| Glucose symbol | `seriesGlucose` for `cgm`, `seriesGlucoseBgl` for `bgl` |
| Glucose value | `glucoseLow`, `glucoseInRange` or `glucoseHigh` by status ([records 9.9](../../../records/requirements.md#9.9)); a collapsed run has none |
| Activity symbol | `seriesActivity` |

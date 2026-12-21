# Home

**Inherits:** `MASTER.md` and `components.md`. This page holds only the copy and state lists the requirements point to. Layout — position, size, grouping and order of elements — is the builder's choice, using the tokens and the kit components those two files name.

**Requirements:** [glucose](../../../glucose/requirements.md) section 10; what dosing adds is in [dosing](../../../dosing/requirements.md).

**Brief:** The current glucose and the four things recorded by hand. A glance, or one tap.

## Copy

| Element | Copy |
|---|---|
| Current glucose | The value to one decimal place, with no unit (`6.4`) |
| Provenance | `cgm` or `bgl`, as stored |
| Age | The system's relative text for the reading's time, one unit, no sign (`5 minutes`, `2 hours`, `1 day`); it shortens where space is tight |
| Trend | An arrow with no words. VoiceOver reads the state's name: `Falling fast`, `Falling`, `Falling slowly`, `Steady`, `Rising slowly`, `Rising`, `Rising fast` |
| No reading | `—`, alone |
| Quick entry | `Carbs`, `Insulin`, `Glucose`, `Activity` |

## States

| State | Shown |
|---|---|
| A reading is stored | Value, arrow when a trend exists, provenance, age; however old the reading is |
| No reading is stored | `—` and the four buttons |

## Tokens

| Element | Token |
|---|---|
| Current glucose | `largeNumber`; `glucoseLow`, `glucoseInRange` or `glucoseHigh` by status; `textPrimary` for `—` |
| Trend arrow | `textPrimary`; one SF Symbol a state: `arrow.down.to.line`, `arrow.down`, `arrow.down.right`, `arrow.right`, `arrow.up.right`, `arrow.up`, `arrow.up.to.line` |
| Provenance and age | `secondaryValue`, `textSecondary` |

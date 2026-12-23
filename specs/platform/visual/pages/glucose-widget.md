# Glucose widget

**Inherits:** `MASTER.md` and `components.md`. This page holds the copy and state lists the requirements point to, and what Layout fixes. Other layout — position, size, grouping and order of elements — is the builder's choice, using the tokens and the kit components those two files name.

**Requirements:** [glucose](../../../glucose/requirements.md) section 11, and 9.4 and 9.5 for colour.

**Brief:** The current glucose on the Lock Screen, the Home Screen and StandBy, shown as Home shows it.

## Copy

| Element | Copy |
|---|---|
| Widget names in the gallery | `Glucose`, `Glucose chart` |
| Current glucose, provenance, age, trend, no reading | As on [Home](home.md) |
| Refresh control | The `arrow.clockwise` symbol alone |
| Small layout buttons | 🍔, 💉 and 📷, with no words; VoiceOver reads `Carbs`, `Insulin` and `Capture` |

## Layouts

| Layout | Refresh control | Adds |
|---|---|---|
| Lock Screen, circular | The whole widget | — |
| Lock Screen, rectangular | Button | — |
| Lock Screen, rectangular with chart | Button | The `cgm` readings of the last 3 hours as a line |
| Home Screen, small (also StandBy) | Button | The three buttons |

## Layout

| Element | Fixed |
|---|---|
| Small layout buttons | Each is a capsule whose whole area is the tap target, with its emoji as large as the capsule allows |

## Tokens

| Element | Token |
|---|---|
| Current glucose, full colour | `glucoseLow`, `glucoseInRange` or `glucoseHigh` by status |
| Current glucose, any other rendering mode | No colour set; nothing stands in for the status |
| Small layout background | `surfaceElevated`; its buttons `surfacePrimary` |

# Capture error

**Inherits:** `MASTER.md` and `components.md`. This page holds only the copy and state lists the requirements point to. Layout — position, size, grouping and order of elements — is the builder's choice, using the tokens and the kit components those two files name.

**Requirements:** [estimation 7.1 to 7.3](../../../estimation/requirements.md#7.1).

**Brief:** A terse status, a one-clause fix and the ways out. The chip is at most three words and the hint one clause, and the `error` case's hint leads with a symbol; the chip carries a warning symbol as well as its colour.

## Chip and hint per refusal

| Refused when | Chip | Hint |
|---|---|---|
| The oblique photo's tilt is more than 30° from 25° | `too tilted` | `Target 25°` |
| Position tracking was lost between the two photos | `tracking lost` | `Retake second photo` |
| The photo shows no food | `no food` | `Show the meal clearly` |
| No resting surface can be found | `no surface` | `Use a flat surface` |
| With usable depth, the resting-surface fit's residual exceeds 20 mm | `uneven surface` | `Use a flat surface` |
| No method may be chosen, in 1-view | `no scale` | `Use two-view mode` |
| No method may be chosen, in 2-view | `no card` | `Lay a card by the plate` |
| No food has a volume above zero | `no volume` | `Retake the photo` |
| Any other failure | `error` | the `figure.arms.open` symbol, a shrug, then the kind of error in at most three words (`out of memory`), or `no reason given` where the failure names none |

## Actions

`Retry`, `2-view` (1-view captures only) and `Cancel`.

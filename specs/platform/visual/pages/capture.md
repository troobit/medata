# Capture

**Inherits:** `MASTER.md` and `components.md`. This page holds the copy and state lists the requirements point to, and what Layout fixes. Other layout — position, size, grouping and order of elements — is the builder's choice, using the tokens and the kit components those two files name.

**Requirements:** [estimation](../../../estimation/requirements.md) sections 1, 2 and 7. Capture works in portrait and landscape ([platform 6.13](../../requirements.md#6.13)).

**Brief:** The camera preview is the content. Chrome over it carries data only: no instructions and no titles.

## Copy

| Element | Copy |
|---|---|
| Close | `Close` |
| Path control | `1-VIEW` and `2-VIEW` |
| Photo being waited for | `1-VIEW`, `2-VIEW · NADIR` (top-down), `2-VIEW · OBLIQUE` with `Target 25°` |
| Telemetry line | `tilt 1.8° · dist 34 cm` |
| Torch | The `flashlight.off.fill` symbol, `flashlight.on.fill` while on, with no word; VoiceOver reads `Torch` |
| Top-down thumbnail in 2-view | `Nadir` |
| Estimating | `Estimating`, with the step in progress beneath it: `Finding food`, then `Measuring`, then `Working out`, then the selected model's tag while a remote answer is awaited ([estimation 2.5](../../../estimation/requirements.md#2.5)) |
| Camera access denied | `Camera access denied`, with `Open Settings` |

## Layout

In portrait and landscape alike, inside the safe areas.

| Element | Fixed |
|---|---|
| Top | The path control and the torch side by side in one glass container; below them the photo being waited for in 2-view, then the status |
| Shutter | 76 pt across: a `captureChromeText` ring with a 4 pt stroke around a `captureChromeText` disc inset 8 pt. At 40 % opacity while a shutter condition fails; scaled to 0.92 while pressed, with the `Shutter pulse` motion. Centred at the bottom edge, alone on its row |
| Above the shutter | The level, then the telemetry line, both centred; in 2-view the top-down thumbnail (`Nadir`) above them at the leading edge |
| Level | A ring 64 pt across, 2 pt stroke, holding a bubble 16 pt across. The bubble sits at the centre on target and moves away from it in the direction the phone tilts from the target, in both axes and any mix of them, as the bubble of a spirit level lying on the screen does: toward the raised edge. Its distance from the centre grows with the tilt from the target and reaches the ring at 15°. Ring and bubble are `indicatorGood` on target and `captureChromeText` off it ([estimation 1.3](../../../estimation/requirements.md#1.3)) |

## Status

One status shows at a time ([estimation 1.6](../../../estimation/requirements.md#1.6)). Where more than one applies, the one higher in this table shows.

| State | Copy |
|---|---|
| Position tracking not yet established | `Initialising` |
| Position tracking lost | `hold steady` |
| A photo is being taken | `Capturing` |
| Disabled shutter tapped, for 1.5 seconds | the chip of the first failing condition, below |
| Oblique photo, tilt off target | `Target 25°` |

## Blocked-shutter chips

The chip shown when the disabled shutter is tapped ([estimation 2.2](../../../estimation/requirements.md#2.2)), by the condition that fails.

| Condition | Chip |
|---|---|
| Position tracking is established | `hold steady` |
| No photo is being taken and no estimate is running | `wait` |
| The food is 25 to 50 cm from the camera | `too close` when it is nearer than 25 cm, `too far` when it is beyond 50 cm |
| Food was seen in the live view within the last 750 ms | `No food in view` |
| Tilt is within ±15° of 25° | `Target 25°` |
| A card was seen in the live view within the last 750 ms | `No card in view` |

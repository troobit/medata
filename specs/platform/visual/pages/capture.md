# Capture

**Inherits:** `MASTER.md`. Presented full-screen from the Capture tab, with the tab bar hidden.

**Brief:** The camera preview is the content. Chrome floats over it in Liquid Glass, carries data only, and is grouped so nothing distracts from framing the plate. No instructions, no titles: the screen reads like an instrument. The layout follows the system Camera app: the path control where Camera's modes sit, `Photos` where Camera shows the last photo, and the torch where Camera keeps its flip button.

---

## Layout zones (portrait)

```
┌─────────────────────────────────────┐
│  ✕       1-VIEW · LiDAR   ▭    ┌──┐ │  Top bar
│  Close                         │◉ │ │  • Close — glass circle, leading
│                                └──┘ │  • Mode capsule — glass, top-centre, monospaced
│                                      │  • Bubble level — 76×76, top-right
│       CAMERA PREVIEW (full-bleed)    │
│                                      │
│           hold steady                │  Status capsule (above telemetry)
│      ┌───────────────────────┐       │  Telemetry capsule — always visible
│      │ tilt 1.8° · dist 34 cm │       │  tilt° · dist cm (or 30–40 cm band)
│      │        · LiDAR ●       │       │  · LiDAR dot ● filled / ○ hollow
│      └───────────────────────┘       │
│        ┌ 1-VIEW │ 2-VIEW ┐           │  Path control — glass segmented
│        (▣)    ╭───╮    (◐)           │  Photos · Shutter · Torch
│               ╰───╯                  │
└─────────────────────────────────────┘
```

`Close` returns to the tab that was showing.

## Landscape

Like the system Camera app: the shutter sits centred against the trailing edge with the path control, `Photos` and torch beside it, the top-bar items run down the leading edge, and the telemetry and status capsules stay centred near the bottom. Landscape exists so a wide plate fits in one frame.

---

## Specifics

### Top bar

| Element | Position | Spec |
|---|---|---|
| Close | Leading, 16 pt gutter | `xmark` in a 40 pt glass circle (`.buttonStyle(.glass)`), label `Close`. Stays usable while permission is denied. |
| Mode capsule | Top-centre | Monospaced `Caption 1`, white, in a glass capsule. Reads `1-VIEW · LiDAR`, `2-VIEW · NADIR` or `2-VIEW · OBLIQUE` by stage; in 2-view it is the stage prompt, with `Target 25°`. Status only. |
| Bubble level | Top-right | 76×76; see below. |

The four share one `GlassEffectContainer`.

### Bubble level

A 76×76 attitude level. The target is stage-relative: 0° for the nadir, 25° for the oblique. The puck drifts continuously with device tilt; its **position** (distance from centre = tilt magnitude, direction = on-screen azimuth) is the non-colour cue. It is `indicatorGood` within ±5° of the stage target and `indicatorWarn` beyond. The nadir stage shows a centre disc target; the oblique shows a ring at the 25° radius. It gates nothing.

### Telemetry capsule

Always visible above the path control. Monospaced `Caption 1`, white, in a glass capsule, fields separated by `·`:

1. `tilt` + live degrees (one decimal).
2. `dist` + live cm on iPhones with LiDAR; the static band `30–40 cm` without LiDAR (guidance only).
3. `LiDAR` + a dot pairing colour with shape: filled `●` (`circle.fill`, `indicatorGood`) when depth is available, grey hollow `○` (`circle`) otherwise.

### Status capsule

Above the telemetry capsule, in a glass capsule. One at a time; the most urgent wins.

| State | Copy | Symbol |
|---|---|---|
| Initialising | `Initialising` | `hourglass` |
| Tracking lost | `hold steady` | `arrow.triangle.2.circlepath` |
| Capturing | `Capturing` | `camera` |
| Blocked-shutter tap (1.5 s) | the failing gate: `too far`, `hold steady`, `wait` or `No food in view` | `exclamationmark.circle` |
| Oblique stage, tilt off target | `Target 25°` | `rotate.3d` |
| Nadir confirmation thumbnail | label `Nadir` | `checkmark.circle.fill` |

A blocked tap also plays the warning haptic.

### Bottom controls

| Element | Position | Spec |
|---|---|---|
| Path control | Above the shutter, centred | Glass segmented control `1-VIEW | 2-VIEW`. `1-VIEW` is disabled on iPhones without LiDAR, where `2-VIEW` is selected. The choice persists. Disabled while permission is denied or an estimate is running. |
| Shutter | Centre | 76 pt, 24 pt above the bottom safe area. |
| Photos | Beside the shutter, leading | A 44 pt glass button with `photo.on.rectangle`, label `Photos`, opening the system photo picker for one or two photos ([estimation](../../../estimation/)). It shows a symbol rather than Camera's last-photo thumbnail, because the thumbnail would need photo-library access. Stays usable while permission is denied. |
| Torch | Beside the shutter, trailing | A 44 pt glass toggle button with `flashlight.off.fill`, or `flashlight.on.fill` when on, label `Torch`. Neutral glass when on — never the accent. Disabled while camera permission is denied. |

### Torch

The light is a torch that stays on while set, not a flash. The photo is a frame of the live AR video, and every shutter check reads that video ([estimation](../../../estimation/)). A flash fires only for a still photo, so in a dark room the shutter would never enable and the frame would stay dark.

The torch is off whenever Capture opens and comes on only when tapped. The button is always in view, so a dark scene gets no extra hint. It stays as set through both 2-view stages, so the nadir and oblique are lit alike. Starting an AR session switches the torch off, so it is re-applied after every session run. It sits where Camera keeps its flip button, which Medata doesn't need because it measures with the rear camera.

### Estimating state

The frozen frame(s) or picked photo(s), blurred and dimmed, with the brand loading mark looping at centre. Shutter, path control, `Photos`, torch button and telemetry are hidden. With remote estimation on, this state also covers the wait for its answer ([estimation](../../../estimation/)) and names the selected model by its tag beneath the mark.

### Permission denied

Not a takeover. The top bar, `Close` and `Photos` stay usable; the shutter, path control and torch are disabled. Centred copy: `Camera access denied` or `Motion access denied`, with an `Open Settings` button.

---

## Anti-patterns

- Do NOT show the tab bar over the camera.
- Do NOT swap the torch for a shutter-time flash; the shutter's checks and the photo come from the live video.
- Do NOT hide the capture path behind a gesture or a separate sheet.
- Do NOT auto-hide the telemetry capsule.
- Do NOT let the bubble level or the telemetry dot rely on colour alone — pair it with position, shape or text.
- Do NOT gate the shutter on nadir tilt; only the oblique stage arms within ±15° of 25°.
- Do NOT use the accent on any capture control.

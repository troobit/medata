# Capture error

**Inherits:** `MASTER.md`. The failure overlay shown over the frozen viewfinder when a capture or an estimate fails.

**Brief:** A terse status, a one-clause fix, and three ways out — never a dead end. The overlay sits over the frozen viewfinder so the phone can stay where it is for a retry.

---

## Layout

```
┌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌┐   Amber ghost outline (dashed, systemOrange 0.6)
╎                                     ╎   over a 0.72 captureBackground scrim
╎                                     ╎
╎          ⚠ too far                  ╎   Status chip — amber capsule, ≤ 3 words, title3 bold
╎                                     ╎
╎           30–40 cm                  ╎   Fix hint — one clause, callout, white 0.85
╎                                     ╎
╎         ┌─────────────┐             ╎
╎         │    Retry    │             ╎   Retry — .glassProminent, neutral
╎         └─────────────┘             ╎
╎         ┌─────────────┐             ╎
╎         │   2-view    │             ╎   2-view — .glass
╎         └─────────────┘             ╎
╎            Cancel                   ╎   Cancel — plain text
╎                                     ╎
└╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌┘
```

---

## Specifics

- **Ghost outline:** a `RoundedRectangle` (28 pt corners) stroked in `systemOrange` at 0.6 opacity, `StrokeStyle(lineWidth: 3, dash: [10, 8])`, inset 16 pt.
- **Status chip:** an amber (`systemOrange` 0.85) capsule holding `exclamationmark.triangle.fill` and white text of at most three words. The glyph carries the meaning with the colour.
- **Fix hint:** one clause, `callout`, centred, white at 0.85.
- **Before the overlay:** with remote estimation on, a refusal for missing geometry first tries a remote estimate ([estimation](../../../estimation/)); the overlay shows only if that fails.
- **Actions:** `Retry` resumes at the failed stage with the AR session live. `2-view` switches to 2-view, clears the frozen attempt and returns to a live ready state. `Cancel` returns to the live ready state. Each is a real state transition.

### Chip and hint per failure

| Failure | Chip | Hint |
|---|---|---|
| `obliqueTiltOutOfRange` | `too tilted` | `Target 25°` |
| `arWorldTrackingLost`, `lidarUnavailableMidCapture` | `tracking lost` | `Retake second photo` |
| `noLidarDevice` | `no LiDAR` | `2-view still works` |
| `lidarCoverageTooLow` | `low depth` | `Use two-view mode` |
| `lidarFitDegenerate` | `no surface` | `Use a flat surface` |
| `lidarFitResidualTooHigh` | `uneven surface` | `Use a flat surface` |
| `noFoodPixels` | `no food` | `Show the meal clearly` |
| `noFoodVolumeRecovered` | `no volume` | `Retake the photo` |
| `photoOnly` | `photo only` | `Turn on remote estimation` |
| `mealsDbCorrupt` | `history reset` | `Capture still works` |
| `internalError` and any untyped error | `error` | `robot shrugging emoji` |

Distance (`too far`) blocks the shutter before capture, so it appears as the capture screen's blocked-shutter chip (`capture.md`), not here.

---

## Anti-patterns

- Do NOT use a bottom sheet or a swipe-to-dismiss gesture — `Cancel` is the explicit way out.
- Do NOT show more than three words in the chip or more than one clause in the hint.
- Do NOT rely on the amber colour alone — the warning glyph carries the meaning too.
- Do NOT tint `Retry` with the accent — it saves nothing.

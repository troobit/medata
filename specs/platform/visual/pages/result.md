# Meal detail

**Inherits:** `MASTER.md`. One detail for a recorded meal, pushed from a Records meal row or the Graph's day list in that tab's navigation stack.

**Brief:** One number the user can act on, with the evidence beneath it. The carb total dominates; the photo, rows and dose make it checkable without leaving the screen.

---

## Layout

```
┌─────────────────────────────────────┐
│  ‹ Records                      ⋯   │  Back · ⋯ (Delete)
│  ┌───────────────────────────────┐  │  Photo with outlines and badges
│  │    photo + outlines + ①②③     │  │
│  └───────────────────────────────┘  │
│              47 g carbs              │  Hero total + marker or model tag
│            estimated 52 g            │  Original estimate, when they differ
│      ( 4 U ) suggested · given 5 U   │  Dose pill
│           ≈ 214 g on plate           │  Mass line
│      ╭─ Placeholder estimate ─╮      │  Stub meals only
│  ① Basmati rice  sonnet5.5   28 g   │  Rows — list rows with steppers
│     ≈ 2 scoops · 70 g      [− +]    │
│  ② Chicken                    0 g   │
│  ③ Unknown food · 90 cm³          › │  Unknown row — nameable, removable
│  ④ Naan  added                32 g  │  Added foods appear as rows
│  Protein                      soon  │  Disabled placeholder rows
│  Fat                          soon  │
│  1-VIEW · 25 Aug 2026, 14:32         │  Capture metadata
└─────────────────────────────────────┘
```

---

## Specifics

- **Background:** `captureBackground`.
- **Toolbar:** the system back button, and a `⋯` menu holding `Delete`. No `Done`.
- **Photo:** outlines and numbered badges as in `meal-review.md`. Without a photo asset, a `fork.knife` glyph on a glass tile.
- **Hero:** the carb total rounded to 1 g in Large Title, bold, `monospacedDigit`, white, with a `g carbs` suffix in Title 3 at 0.7 opacity, baseline-aligned, and a `.numericText()` transition. It shows a live preview while adjusting, else the corrected total where one exists, with the `corrected` marker for user corrections or the model tag where a remote model set the figures. The original estimate sits on the line beneath (`estimated 52 g`) whenever they differ. Relabelled foods are named by their corrected class.
- **Dose pill:** the same tinted glass button as the review, labelled `suggested`, with `given N U` when a bolus falls within ±45 min. Tapping opens the working. Without a dose, the named confidence pill shows instead.
- **Mass line:** `≈ N g on plate`.
- **Rows:** list rows, one per food, sorted by carbs descending, added foods included (captioned `added`): badge, corrected name, the model tag where a remote model set or added the food, the amount serving first with a `Stepper`, and carbs. Tapping the amount opens the gram editor. Each change appends a correction, and an adjustment followed by its inverse leaves the total unchanged. The `Unknown food` row shows its volume in cm³; tapping it names it, and a swipe removes it. Named foods are relabelled or removed only in the review.
- **Accessory signals:** the calibration banner (full or softened), liquid over-estimate flag, degraded-estimate line and placeholder chip, as list rows in the grammar of `meal-review.md`. The very-low retake surface belongs to the review only.
- **Macro placeholders:** two disabled rows, `Protein` and `Fat`, each with the value `soon`.
- **Capture metadata:** one Footnote line with capture path, `from Photos` for picked photos, and time.

---

## Anti-patterns

- Do NOT hide the original estimate once a corrected total leads the hero.
- Do NOT show per-food confidence.
- Do NOT render protein or fat as numbers — placeholders only.
- Do NOT add a `Done` button; the back button returns.
- Do NOT offer relabel or removal for named foods here.

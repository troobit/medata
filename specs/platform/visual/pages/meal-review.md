# Meal review

**Inherits:** `MASTER.md`. The single post-capture review surface, pushed the moment estimation completes (including any wait for remote estimation). No interaction sits between the estimate finishing and this surface appearing.

**Brief:** One screen that shows what was detected and lets you fix it: the photo with its foods outlined, the live total with its dose pill, one row per food, and a single-tap Record. Corrections must be cheap enough that they happen. An unmodified estimate records in one tap, and every correction is saved the moment it is made, so Record only confirms and dismisses.

---

## Layout zones (portrait)

```
┌─────────────────────────────────────┐
│  ‹ back                        ⋯    │  ⋯ = Save as quick-add, Retake, Delete
│  ┌───────────────────────────────┐  │      (+ Weighed mass in developer mode)
│  │    photo + outlines + ①②③   │  │  ~40% height, fixed. 4:3 fit, 16 pt corners
│  └───────────────────────────────┘  │
│  47 g carbs  corrected   ( 4 U )    │  Total + marker + dose pill (tinted glass button)
│  ≈ 214 g on plate · 12 g fat        │  Mass line
│  ┌ All │ ¾ │ ½ │ ¼ ┐                │  Whole-meal scale — segmented control
│  ┌───────────────────────────────┐  │
│  │          Record 47 g          │  │  Primary action — records as displayed
│  └───────────────────────────────┘  │
│  ───────── scroll boundary ──────── │
│  ⚠ Uncalibrated estimate            │  Accessory signals — list rows
│  ① Basmati rice  sonnet5.5   28 g › │  Food rows — list rows. Tap: change food.
│    ≈ 2 scoops · 70 g        [− +]   │  Stepper: servings. Swipe: Remove.
│  ② R̶i̶c̶e̶ → Couscous          24 g › │  User relabel: prediction struck through
│    180 g                    [− +]   │
│  ③ P̶l̶a̶t̶e̶ ̶r̶i̶m̶              Restore │  Removed — de-emphasised, reversible
│  + Add a food                       │
└─────────────────────────────────────┘
```

**The above-the-fold rule.** In portrait, photo, total, dose pill, mass line, scale and Record never scroll, in the worst case too (every accessory signal, four foods). Accessory rows and food rows scroll below the boundary.

**Landscape.** The photo takes the leading half; total, pill, mass line, scale, Record and the rows scroll in the trailing half.

**The σ < 0.20 exception.** When meal confidence is very low, the very-low surface takes the scale control's place: `low confidence`, the capture-angle line, and two buttons, `Retake` and `Keep as-is` (both `.glass`). `Keep as-is` restores the scale control for the rest of the session.

---

## Photo, outlines and badges

- **Outline, not fill.** Each detected food's areas are stroked at 2 pt in the class colour from a deterministic id → colour table; the pixels inside stay unobscured. Classes with no volume or macros are not outlined; the unknown-region and unsupported-liquid rows key off the raster instead.
- **Numbered badge.** A 22 pt circle at the largest contour's centroid: `Caption 2` bold monospaced digit on `captureScrim`, ringed in the class colour, matching the number on the food's row. The badge, not the stroke colour, keeps adjacent foods apart.
- **Selection.** Tapping a marked area selects the food and scrolls to its row. Tapping a row opens the change-food sheet with the food's areas selected. Selection dims everything outside the selected class with `captureScrim` (even-odd path). A tap elsewhere deselects.
- **Removed.** The stroke drops to 1 pt at 0.5 opacity, the badge is struck through, and the row becomes a de-emphasised remnant with the predicted name struck through and `Restore`.
- **Relabelled by the user.** The row shows the prediction struck through → the corrected name in Headline.
- **Set by a remote model.** The row shows the model's name followed by the model tag; no strike-through. `Keep <predicted>` in the change-food sheet restores the on-device food and amount.
- **Added by a remote model.** A food the outlines missed is outlined from the model's polygon, with its own badge number, and its row carries the model tag.
- **Fallbacks.** No photo → `fork.knife` glyph on a glass tile; no mask → photo without outlines. Neither blocks recording.

---

## Specifics

- **Background:** `captureBackground`. Colours from tokens only.
- **Total row:** the total in Large Title, bold, `monospacedDigit`, with a `g carbs` suffix in Title 3 at 0.7 opacity and a `.numericText()` transition. A small `corrected` capsule appears once the user has made a correction; the model tag appears when a remote model set the figures. Trailing on the same line, the **dose pill**: a small glass prominent button tinted by confidence tier, with the `syringe` symbol and whole units; tapping it opens the working ([dosing](../../../dosing/)). Without a dose, the named confidence pill shows instead.
- **Mass line:** `≈ N g on plate` in Subheadline, followed by ` · N g fat` when the meal has a fat total.
- **Whole-meal scale:** a segmented control `All | ¾ | ½ | ¼`, with no label — fractions at or below one, so the leftovers case is one tap. Each segment scales every row's current amount and never compounds; a row with a user-set mass scales from that mass. Correcting upward goes through the per-food steppers, which are not capped at the measured volume.
- **Primary action:** one large glass prominent button tinted `medataAccent`, `Record N g`, where N tracks every correction live. No confirmation, log pill or second action between it and the meal being recorded.
- **Accessory signals:** the calibration banner, liquid over-estimate flag, `Unknown region · counted as unknown carbs`, `Liquid · not estimated` and the degraded-estimate line, which names what the estimate was made without (`Made without depth`, `Made without measurements`). Each is a list row below the fold — a tinted symbol and readable text — in its own section.
- **Food rows:** list rows on the capture palette. Line one: badge, name in Headline, the model tag where a remote model set the food, and trailing `N g carbs`. Line two: the amount, serving first (`≈ 2 scoops · 70 g`; tapping it opens the gram editor), and a system `Stepper` stepping by the serving. Tapping elsewhere on the row opens the change-food sheet. A trailing swipe offers `Remove`. A row whose amount has diverged keeps `estimated N g`. Row order is fixed and never re-sorts.
- **`Unknown food` row:** shows its volume in cm³ and no stepper until named; tapping it opens the change-food sheet, and it can be removed.
- **Model tag:** `Caption 1`, `textSecondary`, lowercase and verbatim (`sonnet5.5`, `sol6`, `qwen3.5`), with no fill, icon or accent. Not a control.
- **Change-food sheet:** a system grouped sheet with sections in order. First the shortlist, at most five, headed `Recent` when every entry comes from recency and `Suggested` otherwise, with no scores. Then `All foods`, searchable with a pinned search field. Then `Not in the database`, which keeps the typed search text. Last, a destructive `Remove`. Once a food is relabelled or set by a remote model, `Keep <predicted>` sits at the top. Candidates are foods with a density and a coefficient, in the same phase (no solid ↔ liquid). With no usable volume, one line above disabled candidates says so. It closes with ✕.
- **`Add a food`:** follows the rows. A searchable list of solids that can be derived; the chosen food enters at one serving (or 100 g) with its gram editor open, captioned `added`.
- **⋯ menu:** `Save as quick-add` (asks only for a name, prefilled from the first two foods), `Retake`, `Delete` (destructive), and `Weighed mass` while developer mode is on. `Retake` and `Delete` discard the meal and mark every correction record `capture_abandoned` first.

---

## Anti-patterns

- Do NOT fill detected areas with a tinted raster — outline only; the pixels are the evidence.
- Do NOT show per-food confidence, scores or percentages anywhere, the shortlist included.
- Do NOT add a confirmation, log pill or satisfaction prompt between Record and the meal being recorded.
- Do NOT show the placeholder chip here — the stub would show it in every Debug build, and the segmenter source is already on each correction record.
- Do NOT offer boundary editing (brush, lasso, expand or contract); boundary error is absorbed by amount correction.
- Do NOT re-sort rows on relabel, removal or amount change.
- Do NOT show the model tag where a remote answer changed nothing, or style it as a control.
- Do NOT use the accent on anything but `Record`.
- Do NOT add reassurance, disclaimer or data-preservation copy.

---

## Pre-delivery checklist

- [ ] Scale control and Record visible without scrolling in portrait on a meal with every accessory signal and four foods
- [ ] Unmodified estimate records in one tap
- [ ] Model tag shown only on rows a remote answer set or added
- [ ] Push transition shows no dropped frames with the contour decode running

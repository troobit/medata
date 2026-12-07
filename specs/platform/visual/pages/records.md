# Records

**Inherits:** `MASTER.md`. The Records tab.

**Brief:** One chronological timeline of everything recorded — meals, insulin doses, glucose readings, intakes, activity — newest first, filtered by record type, with runs of `cgm` readings collapsed. It is also the main deletion surface.

---

## Layout

```
┌─────────────────────────────────────┐
│               Filter  Select    ⋯   │  Filter · Select · menu; untitled, inline
│  🍴 47 g carbs · ≈ 214 g  corrected │  Meal row → meal detail
│     25 Aug 2026, 14:32              │
│  🍴 52 g carbs · ≈ 230 g  sonnet5.5 │  Meal with a remote-set class
│     25 Aug 2026, 08:10              │
│  💉 12 U  Bolus                     │  Insulin row
│     25 Aug 2026, 13:58              │
│  💧 6.2 mmol/L  bgl                 │  Glucose row
│     25 Aug 2026, 13:40              │
│  💧 cgm · 31 readings             › │  Collapsed cgm run; tap to open
│     25 Aug 2026, 11:10 – 13:35      │
│  🥕 30 g  quick add                 │  Intake row → its editor
│     25 Aug 2026, 11:05              │
│  🏃 Walk  45 min                    │  Activity row
│     25 Aug 2026, 09:20              │
└─────────────────────────────────────┘
```

(Glyphs are emoji only in this sketch; the rows use SF Symbols.)

---

## Specifics

- **Container:** a grouped `List` in its own `NavigationStack`, untitled, inline display mode, so no large-title band is reserved. It resolves dark from the root: black base, `#1C1C1E` cards. Toolbar controls are standard and take Liquid Glass.
- **Row grammar:** a leading 20 pt-frame SF Symbol, a headline value line, and a caption timestamp (`en_IE`, medium date and short time).
  - **Meal** — `fork.knife` in `textSecondary`. The corrected carb total and the estimated plate mass: `47 g carbs · ≈ 214 g` (carbs headline monospaced, mass subheadline in `textSecondary`). A `corrected` capsule trails when the user made a correction; the model tag trails when a remote model set any of the meal's foods.
  - **Insulin** — `syringe` tinted `seriesInsulinBolus` or `seriesInsulinBasal` by kind. `12 U` and `Bolus` or `Basal`.
  - **Glucose** — `drop.fill` in `seriesGlucose` for `cgm` and `seriesGlucoseBgl` for `bgl`. `6.2 mmol/L` (one decimal) in its status colour (`glucoseLow`, `glucoseInRange` or `glucoseHigh`) and its provenance, `cgm` or `bgl`.
  - **Collapsed `cgm` run** — `drop.fill` in `seriesGlucose`. `cgm · 31 readings`, the first and last times in the caption, and a disclosure chevron that turns when open; no status colour. Opened, its readings list beneath it as ordinary glucose rows.
  - **Intake** — `carrot` in `textSecondary`. The value and `manual` or `quick add`.
  - **Activity** — the kind's own symbol in `seriesActivity`. The kind and duration (`45 min`); an unrecorded duration shows nothing.
- **Filter:** a toolbar `Menu` (`line.3.horizontal.decrease`) of checkable items `Meals`, `Carbs`, `Insulin`, `bgl`, `cgm`, `Activity`; the symbol is filled while any item is off. A run of `cgm` readings never crosses midnight.
- **Navigation:** a meal row opens the meal detail (`result.md`); a hand-entered intake, insulin, glucose or activity row opens the entry sheet filled with its values. `cgm` rows do not navigate.
- **Deletion:**
  - Swipe-to-delete on every row for a single record; the revealed Delete button is the confirmation, and a full swipe does not delete. A collapsed run has no swipe action.
  - `Select` mode: checkmarks, a bottom bar with `Select All` / `Deselect All`, and a destructive `Delete (n)` behind a confirmation naming the count. Marking a collapsed run marks every reading in it; `n` counts records, not rows.
  - `⋯` → `Delete by Date…`: a From/To picker sheet with a live in-range count and a confirmed delete.
  - `⋯` → `Delete All Records…`: behind a confirmation naming the total count.
  - Confirmations carry only the action and the count, pluralised correctly.
- **Live:** changes made anywhere appear without a refresh.
- **Empty:** the system empty state titled `No records`, with no description or action.

---

## Anti-patterns

- Do NOT navigate from `cgm` rows.
- Do NOT add a confirmation dialogue to swipe-delete — the revealed button is the confirmation.
- Do NOT render `0 min` for an activity with no recorded duration.
- Do NOT give the list a navigation title or a large-title band.

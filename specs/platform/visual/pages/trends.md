# Graph

**Inherits:** `MASTER.md`. The Graph tab, also selected by tapping the current glucose on Home or the glucose widget.

**Brief:** Carbohydrate charted against glucose, with insulin and activity, so a user can see how meals move their levels. Day, Week and Month plot the same raw data — every reading, meal and dose — over one day, one week (Monday to Sunday) or one calendar month, the days joined end to end, so every rise and fall stays visible. Nothing is totalled or averaged, and there are no summary cards; the chart gets the space.

---

## Layout (portrait)

```
┌─────────────────────────────────────┐
│  ‹  Today  ›                     ⇅  │  Previous · Today · next · options
│  ┌ Day │ Week │ Month ┐             │  Range segmented control
│  ┌─────────────────────────────────┐ │
│ mmol/L        ░░ target band ░░   g │  Leading axis mmol/L · trailing axis grams
│  │  ╱╲   ▮   ╱╲    ▒▒ activity ▒▒  │ │  Glucose line + carb bars + activity span
│  │  ◆ 4 U bolus      ◇ 15 U basal  │ │  Insulin markers, clear of the trace
│  └─────────────────────────────────┘ │
│  (Carbs) (Glucose) (Insulin)         │  Metric toggles — small glass buttons
│  Meals                              │  Day list → meal detail
│  14:32                       47 g  › │
└─────────────────────────────────────┘
```

**Landscape:** the chart fills the width and most of the height, with the range control and metric toggles in one row above it; the Day list scrolls below.

---

## Specifics

- **Container:** a `ScrollView` on `surfacePrimary` in the tab's own `NavigationStack`, with no title.
- **Toolbar:** `chevron.left` (previous period), `Today` (disabled while the current period shows), `chevron.right` (next period, disabled while the current period shows) and Options (`slider.horizontal.3`, opens the options sheet). The period follows the selected range: a day, a week or a month.
- **Range:** segmented `Day` / `Week` / `Month`.
- **Chart:** Swift Charts with one shared y-scale. The **leading** axis is glucose in mmol/L to one decimal (`seriesGlucose` line, `catmullRom`). Carb bars (`seriesCarbs`) map onto the shared scale and the **trailing** axis is labelled in grams; `carbAxisMax = max(80, ceil(maxCarbs / 20) × 20)`, so the tallest bar never clips. A `bandTarget` rectangle marks 3.9–10.0 mmol/L. Every range draws per-meal and per-intake bars at their times and the raw glucose line; Week and Month are consecutive days joined end to end, with gaps where no readings exist. Bars use corrected values.
- **Insulin:** markers at each dose in a band clear of the glucose trace, bolus (`seriesInsulinBolus`) and basal (`seriesInsulinBasal`) distinct. In the Day range each marker is labelled with its units.
- **`bgl` readings:** distinct markers in `seriesGlucoseBgl`, joined by their own dashed line when there are two or more, never joined to the `cgm` line. The `cgm` line breaks only where readings are more than 15 minutes apart; a reading alone between two breaks is a point.
- **Activity:** a `bandActivity` span ending at the activity's time, behind the series, never hiding them. An activity with no duration is a `seriesActivity` marker at its time.
- **No glucose:** a quiet `no glucose data` label at the chart's top-trailing corner; carbs still render. Never an error.
- **Metric toggles:** small glass buttons `Carbs`, `Glucose` and `Insulin`, prominent when on, each with a dot in its series colour. They wrap. No accent.
- **Day list:** the day's meals, intakes and doses, newest first. Meal rows `HH:mm · N g` (with the model tag where it applies) open the meal detail; intake and dose rows open nothing. With none, the system empty state titled `No records`. Day range only.
- **Glucose source:** glucose events only, mmol/L, one decimal.

---

## Options sheet

Title `Options`; ✕ closes it. Settings persist, so the sheet and the chart share one state.

- **Metrics:** `Carbs` (caption `bars · meals`), `Glucose` (caption `line · glucose import`) and `Insulin` (caption `markers · doses`) toggles.
- **Target band:** a `Target band` toggle with the subtitle `3.9–10.0 mmol/L`.
- **Scale:** an `Auto` / `Fixed` segmented control; when Fixed, a `Max` stepper (8–25 mmol/L) sets the glucose axis maximum; a reading above it is drawn at the top edge.

---

## Anti-patterns

- Do NOT add summary cards, or total or average anything — every range shows the raw data.
- Do NOT clip carbs at a fixed maximum — the carb axis is dynamic.
- Do NOT show an error when glucose is absent — render carbs with `no glucose data`.
- Do NOT add a footer or any disclaimer copy.
- Do NOT delete records from the Graph or draw a current-time rule.
- Do NOT show mg/dL — glucose is mmol/L only.

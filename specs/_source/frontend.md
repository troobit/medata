# Frontend (UI)

Every surface through which the user records and reads: navigation, Home, the capture surface, the meal review and detail, Records, Graph, entry sheets, the dose readout, launchers and widgets, Settings and About, and the visual and accessibility rules they share. What a surface stores is `data.md`; what the estimate computes is `estimation.md`. Visual values live in [design/](design/MASTER.md); UI-14 lists the pages.

**Seamlessness principle.** Recording is the product (PRD-1.3). Every surface SHALL open in the state its entry point implies, commit with one clearly labelled action that names what it writes, confirm success only after the write succeeds, and return the user where they came from. Where this conflicts with visual polish, recording wins.

## 1. Navigation

- **UI-1.1** The app SHALL use the system tab bar (UI-14.9) with tabs Home, Graph, Records and Settings, and Capture as the kit's prominent tab, set apart from the others. The app launches to Home.
- **UI-1.2** Selecting Capture SHALL present the camera full-screen with the tab bar hidden; `Close` returns to the tab that was showing. Intake, Dose, BSL (blood glucose entry), Activity and carbohydrate entry SHALL present as sheets (UI-9). Graph, Records and Settings need no close control.
- **UI-1.3** One coordinator SHALL own all presentation state: the selected tab, the capture cover and every sheet.
- **UI-1.4** The app SHALL handle links for capture, insulin entry, glucose entry, activity entry and the Graph (`medata://capture`, `medata://insulin/add`, `medata://glucose/add`, `medata://graph`, an activity link) from any state, opening the destination within one transition; `medata://graph` selects the Graph tab. A link arriving while a conflicting surface is open SHALL be honoured when it closes. A link opens its sheet directly in its own mode. Widgets and notification actions use these links; launchers reach the same destinations through App Intents (UI-11.1).
- **UI-1.5** Capture and the Graph SHALL work in portrait and landscape, so a wide plate and the card fit in one frame and the chart can use the full width. Other surfaces follow the device orientation with the system's standard layouts. Interaction budgets and the review's fold rule are judged in portrait.

## 2. Home

- **UI-2.1** Home's topmost, most prominent content SHALL be the current glucose (DATA-9.1) in mmol/L with its age and provenance, a trend arrow only when a trend exists, and band colour only while fresh (≤ 15 min); with no reading, `—` and no copy. It updates live and its age ticks. Tapping it selects the Graph tab; it is not an entry point.
- **UI-2.2** WHILE a scheduled dose is outstanding (DATA-14), Home SHALL show its card with one-tap `Log`, `Adjust` (dose sheet seeded with the nominal amount, caption `scheduled basal`) and a gear opening that schedule's settings.
- **UI-2.3** Home SHALL show no other summaries (no daily totals, IOB or chart). Below the glucose, four quick-entry buttons in a 2 × 2 grid open their sheets: Intake, Dose, BSL and Activity.

## 3. Capture surface

- **UI-3.1** A glass segmented control `1-VIEW | 2-VIEW` above the shutter SHALL choose the capture path; 1-VIEW is disabled on iPhones without LiDAR. An `Include card` glass toggle in the top bar, seeded from the Settings default, applies to this capture only. The path is persisted under one declared key, read at shutter time and locked while estimating.
- **UI-3.2** WHEN 2-view is active or `Include card` is on, a one-line card reminder SHALL show.
- **UI-3.3** There SHALL be exactly one shutter, enabled only when: tracking is normal; no estimate is in flight; with depth, camera-to-food distance is 25–50 cm (without depth, `30–40 cm` is guidance only); on the nadir stage, a usable pre-shutter mask with food-like pixels exists (EST-2.5); on the oblique stage, tilt is within ±15° of 25°; without depth, a card is detected live. Nadir tilt does not gate. The capture command enforces the same guard, not only the button.
- **UI-3.4** WHEN the disabled shutter is tapped, the system SHALL play a warning haptic, show the failing gate's chip for 1.5 s (`too far`, `hold steady`, `wait`, `No food in view`), log one `blocked` line, and change nothing. Taps during a capture are ignored; a double tap captures at most one frame per stage. VoiceOver announces `Ready` / `Disabled` / `Capturing`.
- **UI-3.5** In 2-view the capsule (`2-VIEW · NADIR`, `2-VIEW · OBLIQUE`) is the stage prompt with `Target 25°`; the stage advances only after a successful capture; an oblique refusal retakes only the oblique.
- **UI-3.6** The bubble level is the only tilt guide: it drifts relative to the stage target, green within ±5°, amber beyond, always paired with a position cue, and gates nothing.
- **UI-3.7** WHILE tracking is not normal the surface SHALL show `Initialising`. Denied camera or motion permission SHALL show `Camera access denied` / `Motion access denied` with `Open Settings`, `Close` and `Photos` still usable. The camera preview takes no touches; every control over it does.
- **UI-3.8** WHEN the shutter fires or photos are picked, the frozen frame(s) or picked photo(s) SHALL show blurred and dimmed with the loading mark and `Estimating`, shutter, path control, `Photos`, torch button and telemetry hidden. Success SHALL push the review with no interaction. Backgrounding returns to a fresh capture state.
- **UI-3.9** WHEN estimation fails, the failure overlay SHALL show over the frozen viewfinder: dashed amber outline, a chip of at most three words with a warning glyph, a one-clause hint (pairs from `design/pages/capture-error.md`; untyped errors `error` / `Try again`), and `Retry` (resume at the failed stage), `2-view` (switch and retry) and `Cancel` (live ready state). There is no dead end; every exit is a real state transition.
- **UI-3.10** Developer switches `Capture without depth` and `Oblique tilt unlocked` SHALL exist only in field builds, default off.
- **UI-3.11** A `Torch` glass toggle beside the shutter SHALL light the scene for as long as it is on. There is no shutter-time flash: the photo is a frame of the live AR video (EST-2.2) and the shutter's gates read that video (UI-3.3). The torch is off whenever Capture opens, comes on only when tapped, stays as set through both 2-view stages, and is re-applied after every AR session run, which switches it off. It is disabled while camera permission is denied.
- **UI-3.12** A `Photos` glass button at the leading end of the shutter row, where the Camera app shows the last photo, SHALL open the system photo picker for one or two photos (EST-1.3, EST-1.4). It needs no photo-library permission and stays usable while camera or motion permission is denied.

## 4. Meal review: surface

Its job is to reach the correct recorded figure faster than typing one, keeping prediction and correction together (DATA-4). A correction **is** the error report.

- **UI-4.1** WHEN estimation succeeds, one surface SHALL show: the photo with detected areas outlined; the meal total with its dose pill (UI-10); the mass line `≈ N g on plate`; the whole-meal scale; the primary `Record N g`; then one row per detected food.
- **UI-4.2** Total, pill, mass line, scale and Record SHALL be visible without scrolling in the worst case (all accessory signals, four foods) on the reference device in portrait. Every later addition is held to this.
- **UI-4.3** Accessory signals — calibration banner, liquid flag, `Unknown region · counted as unknown carbs`, `Liquid · not estimated`, degraded-estimate line (EST-12.8) — SHALL sit below the fold as list rows (UI-14.6).
- **UI-4.4** WHEN σ_meal < 0.20, the very-low surface SHALL take the scale control's place: `low confidence`, a capture-angle line, `retake` and `keep` (which restores the scale control).
- **UI-4.5** Areas SHALL be outlined (not filled), with separating strokes and numbered badges as well as colour. Tapping an area selects its row, de-emphasising the rest; tapping a row opens the change-food sheet (UI-5.2) with its areas selected. VoiceOver exposes one element per food. A class without volume or macros is unmarked.
- **UI-4.6** A missing photo shows rows and total only; a missing mask leaves the photo unmarked; neither blocks recording. Record, Retake and Delete SHALL work regardless of capture-session state (locking the phone mid-review included).

## 5. Meal review: corrections

- **UI-5.1** One primary action SHALL record the meal as displayed and dismiss, labelled with the total (`Record 60 g`), available immediately, with no prompt.
- **UI-5.2** Tapping a food row SHALL open the change-food sheet: a shortlist of ≤ 5, then `All foods` (searchable, pinned search), then `Not in the database`, then `Remove`. Every eligible food is reachable; the sheet opens populated.
- **UI-5.3** Shortlist order: (1) foods the user recently chose for that predicted class; (2) candidate evidence (EST-7) filling remaining slots by magnitude; (3) top-up. Recency is never demoted; the header reads `Recent` only when all entries are from recency, else `Suggested`; no scores are shown; the ordering source is recorded. Eligible foods have a density and coefficient and the same phase (no solid ↔ liquid). A relabel re-derives mass and macros from the stored pre-β volume (EST-13.4); a user-set amount survives a relabel.
- **UI-5.4** Row and outline SHALL show the prediction beside the correction; once relabelled, `Keep <predicted>` at the top of the sheet reverts it. Every change is reversible within the session. With no usable volume, the sheet says so in one line above disabled candidates. `Not in the database` keeps the typed search text and the food's contribution. A food set by a remote model (EST-19.4) behaves the same way: the row shows the model's name and the model tag (UI-14.8), and `Keep <predicted>` restores the on-device food and amount.
- **UI-5.5** Removing a food (swipe, or `Remove` in the change-food sheet) SHALL remove its carbohydrate, leaving its areas marked and de-emphasised and its row at reduced opacity with `Restore`; reversible. Removing every food leaves a recordable 0 g.
- **UI-5.6** The `Unknown food` row SHALL show its volume in cm³ and no amount controls until named; it is selectable, relabellable to any eligible food and rejectable; recorded unnamed it counts 0 g with the unknown-region line.
- **UI-5.7** `Add a food` SHALL follow the rows: a searchable list of derivable solids; the chosen food enters at one serving (or 100 g) with its gram editor open, captioned `added`.
- **UI-5.8** Each row SHALL show the amount serving-first (`≈ 2 potatoes`, nearest half unit), grams second, and its carbohydrate, with a system stepper stepping by the class's serving step (10 g without a serving row), floored at zero. Tapping the amount opens a whole-gram editor. A model-set food steps its grams and carbohydrate in proportion (EST-19.4). Rows stay in order; values persist at the moment of change; a diverged row keeps `estimated N g`.
- **UI-5.9** The whole-meal scale, a segmented control `All | ¾ | ½ | ¼`, SHALL scale every row's current amount, non-compounding, immediately. Increases are per food and not capped by measured volume.
- **UI-5.10** The overflow menu SHALL hold `Save as quick-add`, `Retake`, `Delete` and, in field builds, `Weighed mass` (TRN-8.1). `Save as quick-add` asks only for a name, prefilled from the first two foods (` + `, then ` +N`, each trimmed at its first comma), and creates the preset of DATA-5.4.
- **UI-5.11** The stepper is named `Amount` and speaks the serving amount; the scale control exposes its selected segment.

## 6. Meal detail

- **UI-6.1** Tapping a meal in Records or the Graph day list SHALL push one detail in that tab's navigation stack: photo with outlines, one row per food (added foods included), corrected total with its `corrected` marker or model tag, mass line, dose readout with `suggested` and `given N U` (bolus within ±45 min), capture metadata, and `Delete` in the `⋯` menu. The back button returns.
- **UI-6.2** The detail SHALL offer amount adjustment (serving and gram) and naming or rejecting of `Unknown food`; relabel and reject of named foods are offered only during review. Each change appends a correction (DATA-3). An adjustment and its inverse leave the total unchanged; scaling never applies twice.
- **UI-6.3** A relabelled food SHALL be named as corrected, in its own serving unit, on every surface.

## 7. Records

- **UI-7.1** Records SHALL list every meal, intake, dose, glucose reading (both provenances, labelled) and activity in one all-time timeline, newest first with a stable tie-break, no filters or sections, each row a type glyph, key value and time in one shared row grammar: meal `47 g carbs · ≈ 214 g` (+ `corrected`); intake with `manual` / `quick add`; `12 U Bolus`; `6.2 mmol/L`; activity kind and duration (absent shows nothing).
- **UI-7.2** A meal row opens the meal detail; a manual or quick-add row opens its editor; other rows do not navigate.
- **UI-7.3** Every row SHALL support swipe-to-delete. `Select` mode offers checkmarks, `Select All` / `Deselect All` and `Delete (n)` behind a confirmation naming the count. A `⋯` menu offers `Delete by Date…` (live in-range count) and `Delete All Records…`. Confirmations carry only action and count, pluralised correctly.
- **UI-7.4** Changes anywhere SHALL appear without refresh. An empty timeline shows the system empty state titled `No records`, with no description or action.

## 8. Graph

- **UI-8.1** Day, Week and Month ranges SHALL chart the same raw data over their span — Week and Month are consecutive days joined end to end: the glucose line (leading axis, mmol/L) with every rise and fall, and carbohydrate bars at meal and intake times (trailing axis, sized to the data, never clipped), over a translucent 3.9–10.0 target band. Nothing is totalled or averaged.
- **UI-8.2** Bars use corrected totals. Insulin shows as labelled markers at each dose in a band clear of the glucose trace, bolus and basal distinct. Activity shows as a shaded span without obscuring other series.
- **UI-8.3** Blood readings SHALL show as distinct markers, joined (two or more) by a separate dashed line that never joins the sensor trace; the sensor trace stays unbroken.
- **UI-8.4** Small glass buttons toggle Carbs, Glucose and Insulin, prominent when on, each marked with its series colour; Protein · Fat is a disabled button. An options sheet, closed with ✕, offers per-metric toggles, the target band, and the glucose y-scale (Auto, or Fixed 8–25 mmol/L max), persisted.
- **UI-8.5** With no glucose in range the chart still shows carbohydrate with `no glucose data`; with no meals the Day list shows the system empty state titled `No meals`. The Day view lists meals (opening the detail) and doses. No deletion and no current-time rule in the Graph.
- **UI-8.6** Chart series SHALL be computed once per data or range change with stable identity, never per render.
- **UI-8.7** Toolbar buttons SHALL step to the previous and next period of the selected range and return to `Today`, which is disabled while the current period shows. The Graph SHALL show no summary cards; the chart takes the space.

## 9. Entry sheets

One sheet hosts carbohydrate, insulin, glucose and activity entry.

- **UI-9.1** Every entry point SHALL open the sheet directly in its mode; the mode menu only recovers from a wrong turn. All modes share one detent, scrollable at large text sizes, one back-dating row and one labelled commit button at the bottom of the sheet; the sheet's top bar holds only ✕ Close.
- **UI-9.2** Numbers SHALL be entered with the system number pad: digits shift in from the right against fixed decimals (glucose one, insulin none, carbohydrate none); a keystroke leaving the valid range is discarded. No stepper or relative control coexists with it; named values (an armed suggestion, last basal) MAY be small glass buttons that set the value absolutely.
- **UI-9.3** Glucose: any value 1.0–30.0 within **four** interactions of the sheet appearing (keyboard up without a tap; `121` reads 12.1).
- **UI-9.4** Insulin: opening value and named source per DATA-13; bolus/basal selector; compact back-dating; the button names what it writes (`Save 12 U bolus`), no confirmation.
- **UI-9.5** Carbohydrate: whole grams 1–999, optional protein/fat/fibre behind a disclosure; `Save 62 g`; a secondary `Log & save quick-add` saves the entry and creates a preset, saying both.
- **UI-9.6** Activity: the kind is a pop-up menu with the most recent kind preselected (repeat = two taps); duration optional.
- **UI-9.7** Intake: presets as list rows (one tap writes, no confirmation), `Enter amount`, and recent manual entries editable inline; presets are edited from the row's context menu.
- **UI-9.8** Success feedback (haptic, dismissal) SHALL fire only after the write succeeds; a failed write keeps the entered values and shows the error.

## 10. Dose readout and working

- **UI-10.1** WHERE a subject has a carbohydrate total, every surface showing it (review, detail, carbohydrate entry) SHALL show the dose as a zero-tap value — `0 U` included — adding no height above the review fold.
- **UI-10.2** On capture surfaces the readout is the meal's pill: a small glass prominent button tinted by confidence tier, with the `syringe` symbol and whole units, at the confidence pill's exact metrics; the tier name appears in the working. Without a dose, the named confidence pill shows instead.
- **UI-10.3** Tapping the readout SHALL open the working (DATA-12.12): each term on its own line, the glucose reading's time and provenance, the activity events behind a reduction, any assumption labelled as assumed, each missing input named, the model tag when a remote model set the carbohydrate, `degraded` for a degraded estimate (EST-12.8), the unrounded value and the rounding step. The readout writes nothing. VoiceOver speaks quantities as words and offers "Show working".
- **UI-10.4** The readout SHALL carry no verbs (take, give, inject, should, recommended), no range and no advisory copy; it is never accent-filled as a control, and never larger than the carbohydrate figure. History surfaces MAY label it `suggested` beside `given N U`.
- **UI-10.5** At large text sizes the adjacent line sheds words before numbers (`on plate`, then `≈`, then the mass) and never wraps.
- **UI-10.6** Reserved slots: a later dose segment by time (`4 U at +90 min`); a dose log comparing suggested and given per meal.

## 11. Launchers and widgets

- **UI-11.1** The launchers — Capture, Log dose, Log glucose — SHALL be App Intents, offered as Control Center and Lock Screen controls (and so the Action button), as app-icon quick actions, and to Siri, Spotlight and Shortcuts. Each opens its destination (UI-1.4) in one action.
- **UI-11.2** A glucose widget SHALL render only from the display snapshot (DATA-9.6), in mmol/L to one decimal, in three Lock Screen layouts — circular (value and trend), rectangular (value, status, trend and relative age) and rectangular with a 3-hour chart — and Home Screen small (StandBy).
- **UI-11.3** Status (low / in range / high) SHALL be a glyph that survives monochrome rendering; colour only where the system renders it. Staleness: full ≤ 15 min; de-emphasised without status or arrow > 15–30 min; `last reading · Xh ago` without the value > 30 min; a distinct never-recorded placeholder. Transitions are pre-computed so they appear without new data.
- **UI-11.4** Tapping the glucose widget opens the Graph. Widgets carry no privacy, consent or disclaimer copy.
- **UI-11.5** The widget reload interval (≈ 20 min) is accepted; the 15-minute freshness threshold SHALL NOT be raised to hide it. A widget MAY fetch the follower itself under the shared budget (INT-4.4).

## 12. Settings and About

- **UI-12.1** Settings' top level SHALL hold only rows that open a screen or perform one action: Glucose, Capture, Insulin, Remote estimation, Estimation log, Benchmark, Export, About, and Developer in field builds only. Estimation log and Benchmark work in release builds.
- **UI-12.2** Glucose: sources with connection state, last reading, last fetch and discrepancy count; Health writer classification (INT-2.4); hold window; screenshot import; Bluetooth heartbeat (developer).
- **UI-12.3** Capture: default path; always include card.
- **UI-12.4** Insulin: product name per kind; per-band ratios with reciprocals and hours, and their provenance; glucose target and sensitivity; per-kind activity reductions and lookback; the usual-breakfast assumption; Apple Health workout connection; schedules with repeat interval and follow-up count.
- **UI-12.5** Remote estimation: one switch, off by default (PLT-2.4). With it on: the API key for each provider used (INT-10.2), the model chosen from the bundled list (INT-10.1), and any key or payment error (INT-10.4). The selected model's name shows on the Settings row, and the estimating state names it by its tag while waiting (EST-19.6).
- **UI-12.6** Developer (field builds): developer switches, demo and worst-case meals, demo glucose seed and data clear (debug only).
- **UI-12.7** About carries what PRD-6.4 requires.

## 13. Shared components

- **UI-13.1** An element on several surfaces SHALL be implemented once: serving editor, carbohydrate-amount form, total block, `corrected` marker, dose readout, timeline row, entry chrome, formatters. Each surface keeps its own container and persistence through callbacks; accessibility identifiers stay per surface. The Graph decoders and the corrections overlay loop are deliberately not shared.

## 14. Design system and visual rules

- **UI-14.1** Every colour, type size, spacing and motion value SHALL come from design tokens (`design/MASTER.md`, mirrored in code); views introduce no inline values; a check rejects inline system colours (PLT-14.3).
- **UI-14.2** The whole app SHALL render dark via one root declaration, keeping adaptive tokens so a light theme stays a small revert. Capture surfaces are pure black; grouped surfaces black with `#1C1C1E` elevation.
- **UI-14.3** Style: current iOS design — system Liquid Glass for floating chrome and controls, over the camera preview and photos included; OLED black surfaces. The accent `#63FF00` SHALL appear only on the control that saves a record, and in the brand mark (UI-14.4). Every other control is neutral glass, the app's global tint is not the accent, and indicators use system colours.
- **UI-14.4** Brand: the Medata mark is the three-stroke glyph in `design/brand/icon.svg` (128-unit canvas, 24-unit round stroke, `#63FF00`); app icons derive from it. The estimating state SHALL show the brand loading mark, which draws the same strokes in order (bowl, bar, dot), looping 1.3 s or once-and-hold, static under reduced motion, labelled for screen readers. Every other wait uses the system progress indicator.
- **UI-14.5** Confidence tiers (EST-15.4): High green, Moderate orange, Low red, Very Low grey, all system colours; always icon plus text; dark text on High/Moderate/Low, light on Very Low, meeting 4.5:1.
- **UI-14.6** Functional accuracy signals (PRD-6.3) SHALL share one row grammar — a list row with a tinted symbol and readable text — at 4.5:1.
- **UI-14.7** A button's size, background and hit shape SHALL live inside its label so the whole visible control is tappable.
- **UI-14.8** **Model tag.** Wherever a remote model's answer determined what is shown (EST-19.4), the surface SHALL show a small tag naming the model in lowercase: family and version with no space (`sonnet5.5`, `sol6`, `qwen3.5`), taken verbatim from the provider entry (INT-10.1). It sits after the food's name on review and meal-detail rows, and after the value on Records and Graph meal rows when any of the meal's foods carries it. It uses the `Caption1` text style in `textSecondary`, with no fill, icon or accent; it is not a control, meets 4.5:1 and is spoken "estimated by <tag>". Nothing computed on device is tagged, and an answer that changed nothing shows no tag.
- **UI-14.9** Every UI element SHALL be built from a component of Apple's UI Kit for the targeted iOS release ([iOS 27 UI Kit](https://www.sketch.com/s/04c24d8b-38fb-4afb-8836-36617e022f02/components) on 2026-12-03), using the native SwiftUI control that component depicts. An element with no kit equivalent MAY be custom only with its reason recorded in [design/components.md](design/components.md), which maps every element to its kit component.

**Design pages.** Where a page disagrees with a requirement, the requirement governs.

| Page | Governs |
|---|---|
| [MASTER.md](design/MASTER.md) | Tokens, type, spacing, motion, anti-patterns |
| [components.md](design/components.md) | Each UI element's kit component and SwiftUI control; custom elements and their reasons |
| [capture.md](design/pages/capture.md) | Viewfinder, path control, bubble level, telemetry, estimating state, landscape |
| [capture-error.md](design/pages/capture-error.md) | Failure overlay; chip and hint copy |
| [meal-review.md](design/pages/meal-review.md) | Review zones, outlines, badges, rows, change-food sheet, very-low surface |
| [result.md](design/pages/result.md) | Meal detail |
| [records.md](design/pages/records.md) | Records timeline |
| [trends.md](design/pages/trends.md) | Graph chart, period navigation, options, landscape |
| [about.md](design/pages/about.md) | About |

## 15. Accessibility

- **UI-15.1** Every control SHALL have a ≥ 44 × 44 pt hit region, 48 pt preferred, with press feedback within 100 ms.
- **UI-15.2** Text SHALL meet 4.5:1 against its actual composited background, including text over photos at the worst case (a white plate).
- **UI-15.3** Large text SHALL be honoured to AX5, big numerals clamped, fixed frames replaced by minimums, sheets scrollable; numbers survive by shedding words first.
- **UI-15.4** Reduced motion replaces springs and rolls with crossfades; reduced transparency renders chrome opaque; every signal survives without colour.
- **UI-15.5** Screen readers SHALL name every control and state and speak quantities as words.

## 16. Interaction budgets

Counted from the named entry point; each digit, tap or held-stepper repeat counts one. A change that breaks a budget on the reference device is a regression.

| Job | Budget |
|---|---|
| Repeated intake (Home → Intake → preset) | 2 |
| Insulin at the opening value | 2 |
| Glucose, any value, from the sheet | 4 |
| Repeat activity | 2 |
| Scheduled dose from the notification | 1 (`Log`) |
| Capture and record an unmodified estimate (shutter → Record) | 2 |
| Review: scale the meal and record | ≤ 2 |
| Review, three foods: adjust one serving and record | ≤ 6 |
| Review, three foods: relabel from the shortlist and record | ≤ 6 |
| Quick-add from a meal | name confirm only |

## 17. Device acceptance

- **UI-17.1** A UI change SHALL be accepted by a person looking at the built app on the reference device against the design pages, with the launched build stamp matched; a passing build does not close a look-check. Simulator and stub passes do not close anything that needs a live camera, real model, sensor or notification.
- **UI-17.2** Where taste decides, a change SHOULD ship as two or more tagged attempts (`<design>-attempt-N`) compared on device, with the verdict recorded.

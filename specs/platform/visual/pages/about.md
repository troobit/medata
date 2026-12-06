# About

**Inherits:** `MASTER.md`. Reached from Settings.

**Brief:** Where the numbers come from and what the app is not. The only legal and attribution surface. Licence attributions are exempt from the minimal-wording rule.

---

## Layout

```
┌─────────────────────────────────────┐
│  About                              │
│  DATA SOURCES                       │
│  CoFID — Crown Copyright, OGL v3    │
│  AFCD — FSANZ, CC BY 4.0            │
│  Nutrition5k — Google, CC BY 4.0    │
│  Food Recognition 2022 — CC BY 4.0  │
│  MetaFood3D — CC BY-NC 4.0          │  While any shipped artefact derives from it
│                                     │
│  METHOD                             │
│  Medata estimates carbohydrate …    │  One-paragraph method summary
│                                     │
│  LEGAL                              │
│  Not a medical device               │
└─────────────────────────────────────┘
```

---

## Specifics

- **Container:** system `List`, title `About`, inline.
- **Data sources:**
  - `CoFID — McCance & Widdowson, Food Standards Agency. Crown Copyright, Open Government Licence v3.`
  - `AFCD — Australian Food Composition Database, Food Standards Australia New Zealand, CC BY 4.0.`
  - `Nutrition5k — Google Research, CC BY 4.0. Values adapted: portion-volume calibration factors are derived from the dataset.` (CC BY requires indicating changes.)
  - `Food Recognition Benchmark 2022 — MyFoodRepo, CC BY 4.0.`
  - `MetaFood3D — CC BY-NC 4.0.`, shown only while a shipped artefact derives from it.
- **Method:** one paragraph. On-device computer vision recovers the meal's three-dimensional shape (LiDAR depth or two-view geometry), segments the foods, and multiplies portion volume by density and composition values from the bundled CoFID and AFCD databases. With remote estimation on, the paragraph adds that a named remote model estimates each food from the photo and the phone's measurements, and that its figures carry the model's tag.
- **Legal:** a `Not a medical device` heading, then the processing line. With remote estimation off: `All processing is on-device. Nothing leaves the phone.` With it on: `Meal photos are sent to <provider> (<model tag>) when estimating.`

---

## Anti-patterns

- Do NOT shorten the licence attributions.
- Do NOT drop the Nutrition5k "values adapted" line.
- Do NOT soften `Not a medical device`, or add that figures are "not for dosing".

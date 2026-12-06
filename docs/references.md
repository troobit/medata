# References

Sources the specs rest on, each tied to the requirement it supports. Every entry says what was read and when, so a later audit knows what was checked against the source and what was not.

- **Read**: the source itself was read and the requirement checked against it on the date given.
- **Abstract only**: the abstract was read; the full text was not. Nothing in the specs may be attributed to the body of such a paper until someone reads it.

References for estimation, datasets, libraries and prior art are in `docs/references.md` on the `research` branch (`git show research:docs/references.md`). They are carried into this file when the rewrite closes; until then this file holds dosing only.

## Dosing

### D1. LoopKit exponential insulin model

LoopKit Authors, `ExponentialInsulinModel.swift`, LoopKit, MIT licence. Model by Dragan Maksimovic, described in Loop issue 388.

- Source at the commit read: <https://github.com/LoopKit/LoopKit/blob/a7b43f4d8e3cfcafe287c96303be13aff23492cd/LoopKit/InsulinKit/ExponentialInsulinModel.swift>
- Derivation: <https://github.com/LoopKit/Loop/issues/388#issuecomment-317938473> (linked from the source; not read)
- Presets: <https://github.com/LoopKit/LoopKit/blob/a7b43f4d8e3cfcafe287c96303be13aff23492cd/LoopKit/Insulin/ExponentialInsulinModelPreset.swift>
- **Read** 2026-12-06, both files.

| Requirement | What the source gives |
| --- | --- |
| [dosing 5.1](../specs/dosing/requirements.md#5.1) | The fraction remaining is `percentEffectRemaining`, term for term: `τ = p(1 − p ÷ d) ÷ (1 − 2p ÷ d)`, `a = 2τ ÷ d`, `S = 1 ÷ (1 − a + (1 + a)e^(−d ÷ τ))`, result `1 − S(1 − a)((t² ÷ (τ · d · (1 − a)) − t ÷ τ − 1)e^(−t ÷ τ) + 1)`, 1 at or before 0 and 0 at or after `d`. |
| [dosing 5.1](../specs/dosing/requirements.md#5.1), peak 75 and duration 360 minutes | The `rapidActingAdult` preset: peak 75 minutes, duration 360 minutes. |
| [dosing 5.2](../specs/dosing/requirements.md#5.2) | The six check values were recomputed from the formula on 2026-12-06: 0.9295, 0.6943, 0.4498, 0.2082, 0.0727, 0.0139 at 30, 75, 120, 180, 240 and 300 minutes (`τ` = 101.786, `a` = 0.5655, `S` = 2.0830). |

**Where Medata differs:** Loop delays every dose's effect by 10 minutes; Medata applies no delay. This is Medata's choice, not the source's.

### D2. LoopDocs, bolus recommendation and glucose prediction

LoopKit, LoopDocs, "Bolus Recommendations" and "Glucose Prediction".

- <https://loopkit.github.io/loopdocs/operation/algorithm/bolus/>
- <https://loopkit.github.io/loopdocs/operation/algorithm/prediction/>
- **Read** 2026-12-06.

| Requirement | What the source gives |
| --- | --- |
| [dosing 1.1, 1.2](../specs/dosing/requirements.md#1.1), [5.5](../specs/dosing/requirements.md#5.5), [dosing decision 2](../specs/dosing/decision_log.md) | A bolus is recommended from the eventual glucose predicted from the insulin and the carbohydrate still to act, compared with the correction target. This is the precedent for netting carbohydrate not yet absorbed against insulin on board. |
| [dosing 5.8](../specs/dosing/requirements.md#5.8), negative net insulin on board | Carbohydrate entered and not yet covered raises the prediction and so the recommendation. |

**Where Medata differs:** Loop gives carbohydrate its own absorption model, started 10 minutes after entry and adjusted from observed glucose. Medata absorbs carbohydrate on the insulin curve of D1. Decision 2 records this as a simplification to be refitted from recorded data.

### D3. OpenAPS, determine-basal

OpenAPS, "Understanding the determine-basal logic".

- <https://openaps.readthedocs.io/en/latest/docs/While%20You%20Wait%20For%20Gear/Understand-determine-basal.html>
- **Read in part** 2026-12-06 (the eventual-glucose and insulin-on-board sections).

| Requirement | What the source gives |
| --- | --- |
| [dosing 4.2](../specs/dosing/requirements.md#4.2), [5.5](../specs/dosing/requirements.md#5.5) | Dosing is driven by an eventual glucose: current glucose less insulin on board multiplied by sensitivity, adjusted for carbohydrate impact. A second, independent system using the same structure as D2. |

### D4. Walsh, Roberts and Bailey 2011

Walsh J, Roberts R, Bailey T. Guidelines for optimal bolus calculator settings in adults. *Journal of Diabetes Science and Technology*. 2011;5(1):129–135.

- DOI: [10.1177/193229681100500118](https://doi.org/10.1177/193229681100500118)
- PMID: 21303635. PMCID: [PMC3045234](https://pmc.ncbi.nlm.nih.gov/articles/PMC3045234/) (free full text)
- **Abstract only**, read 2026-12-06 from the Europe PMC and PubMed Central records. The publisher does not allow the full text to be fetched by machine.

| Requirement | What the abstract gives |
| --- | --- |
| [dosing 1.1](../specs/dosing/requirements.md#1.1) | A bolus calculator gives doses for carbohydrate intake and for correcting elevated glucose. |
| [dosing section 5](../specs/dosing/requirements.md#5.5), subtracting insulin on board | It "should also provide the logic necessary to track residual bolus insulin and reduce bolus recommendations to minimize insulin stacking". |
| [dosing 2.4, 4.3, 5.1, 10.1](../specs/dosing/requirements.md#10.1), the settings | It "requires accurate settings for the carbohydrate factor or insulin:carbohydrate ratio, glucose correction factor, duration of insulin action, and correction target". |

**Not supported by the abstract:** any formula. The paper derives settings from total daily dose; Medata does not use those formulas, and its settings are typed by the user.

### D5. Schmidt and Nørgaard 2014

Schmidt S, Nørgaard K. Bolus calculators. *Journal of Diabetes Science and Technology*. 2014;8(5):1035–1041.

- DOI: [10.1177/1932296814532906](https://doi.org/10.1177/1932296814532906)
- PMID: 24876436. PMCID: [PMC4455388](https://pmc.ncbi.nlm.nih.gov/articles/PMC4455388/) (free full text)
- **Abstract only**, read 2026-12-06 from the Europe PMC and PubMed Central records. The publisher does not allow the full text to be fetched by machine.

| Requirement | What the abstract gives |
| --- | --- |
| [dosing 1.1](../specs/dosing/requirements.md#1.1), [section 3](../specs/dosing/requirements.md#3.2), [section 4](../specs/dosing/requirements.md#4.2) | "Matching meal insulin to carbohydrate intake, blood glucose, and activity level is recommended in type 1 diabetes management." |
| The app offering a suggested dose at all | A review finding "increasing evidence that bolus calculators may improve glycemic control and treatment satisfaction in patients who use the devices actively and as intended", with the caution that the studies are few and heterogeneous. |

**Not supported by the abstract:** any formula, or any size for an activity adjustment.

### Dosing rules with no published source

These are Medata's own. They are stated here so that no reference above is read as covering them.

| Rule | Status |
| --- | --- |
| Earlier meals and intakes are subtracted from insulin on board on the insulin curve itself ([5.5](../specs/dosing/requirements.md#5.5)) | Medata's simplification of D2 and D3. It makes a meal dosed in full and on time cancel exactly. Not validated against data. |
| The activity reduction is a user-set percentage per activity kind, the greatest one within a lookback of 36 hours by default ([3.1 to 3.4](../specs/dosing/requirements.md#3.1)) | User-set. D5's abstract supports adjusting for activity; nothing cited gives the percentages or the lookback. |
| The bands and their default ratios ([2.1, 2.4](../specs/dosing/requirements.md#2.1)) | User-set defaults. |
| A reading counts for 30 minutes ([4.1](../specs/dosing/requirements.md#4.1)) | Medata's choice. |
| No 10-minute delay before insulin acts ([5.1](../specs/dosing/requirements.md#5.1)) | Medata's choice; D1 uses 10 minutes. |
| The assumed usual meal ([section 14](../specs/dosing/requirements.md#14.1)) | Medata's own. |

### Open audit items

- Read the full text of D4 and D5 (both free at PubMed Central in a browser) and change their status here, or correct the tables.
- Read the derivation linked from D1.
- Find a peer-reviewed source for the exponential insulin curve's fit to rapid-acting insulin; D1 is source code, not a paper.

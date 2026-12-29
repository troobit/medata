# References

Sources the specs rest on, each tied to the requirement it supports. Every entry says what was read and when, so a later audit knows what was checked against the source and what was not.

- **Read**: the source itself was read and the requirement checked against it on the date given.
- **Abstract only**: the abstract was read; the full text was not. Nothing in the specs may be attributed to the body of such a paper until someone reads it.

Other references for estimation, datasets, libraries and prior art are in `docs/references.md` on the `archive/research` tag (`git show archive/research:docs/references.md`). They are carried into this file when the rewrite closes; until then this file holds dosing and the estimation and training entries below. What is to be fitted from the user's own data, and which entry here bears on each item, is in [dosing-fit-targets.md](dosing-fit-targets.md).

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
| [dosing 1.1, 1.2](../specs/dosing/requirements.md#1.1), [5.4](../specs/dosing/requirements.md#5.4), [dosing decision 2](../specs/dosing/decision_log.md) | A bolus is recommended from the eventual glucose predicted from the insulin and the carbohydrate still to act, compared with the correction target. This is the precedent for netting carbohydrate not yet absorbed against insulin on board. |
| [dosing 5.6](../specs/dosing/requirements.md#5.6), negative net insulin on board | Carbohydrate entered and not yet covered raises the prediction and so the recommendation. |

**Where Medata differs:** Loop gives carbohydrate its own absorption model, started 10 minutes after entry and adjusted from observed glucose. Medata absorbs carbohydrate on the insulin curve of D1. Decision 2 records this as a simplification to be refitted from recorded data.

### D3. OpenAPS, determine-basal

OpenAPS, "Understanding the determine-basal logic".

- <https://openaps.readthedocs.io/en/latest/docs/While%20You%20Wait%20For%20Gear/Understand-determine-basal.html>
- **Read in part** 2026-12-06 (the eventual-glucose and insulin-on-board sections).

| Requirement | What the source gives |
| --- | --- |
| [dosing 4.2](../specs/dosing/requirements.md#4.2), [5.4](../specs/dosing/requirements.md#5.4) | Dosing is driven by an eventual glucose: current glucose less insulin on board multiplied by sensitivity, adjusted for carbohydrate impact. A second, independent system using the same structure as D2. |

### D4. Walsh, Roberts and Bailey 2011

Walsh J, Roberts R, Bailey T. Guidelines for optimal bolus calculator settings in adults. *Journal of Diabetes Science and Technology*. 2011;5(1):129–135.

- DOI: [10.1177/193229681100500118](https://doi.org/10.1177/193229681100500118)
- PMID: 21303635. PMCID: [PMC3045234](https://pmc.ncbi.nlm.nih.gov/articles/PMC3045234/) (free full text)
- **Abstract only**, read 2026-12-06 from the Europe PMC and PubMed Central records. The publisher does not allow the full text to be fetched by machine.

| Requirement | What the abstract gives |
| --- | --- |
| [dosing 1.1](../specs/dosing/requirements.md#1.1) | A bolus calculator gives doses for carbohydrate intake and for correcting elevated glucose. |
| [dosing section 5](../specs/dosing/requirements.md#5.4), subtracting insulin on board | It "should also provide the logic necessary to track residual bolus insulin and reduce bolus recommendations to minimize insulin stacking". |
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

### Is a unit of insulin worth the same whatever else is going on?

The calculation assumes it is ([dosing decision log](../specs/dosing/decision_log.md) Q38). The sources below were searched for on 2026-12-07 to test that. The search was short: one web search engine and Europe PMC, abstracts only. No source was found that tested whether insulin already on board makes a further dose stronger or weaker; that question is open, not answered.

#### D6. Nosek and others 2013: effect rises in proportion to dose

Nosek L, Roggen K, Heinemann L, Gottschalk C, Kaiser M, Arnolds S, Heise T. Insulin aspart has a shorter duration of action than human insulin over a wide dose-range. *Diabetes, Obesity and Metabolism*. 2013;15(1):77–83. DOI: [10.1111/j.1463-1326.2012.01677.x](https://doi.org/10.1111/j.1463-1326.2012.01677.x). PMID 22882249.

- **Abstract only**, read 2026-12-07. Glucose clamp, 16 healthy subjects, 6, 12 and 24 U under the skin.
- Gives: "With increasing doses of both insulins, metabolic activity, insulin exposure, maximum metabolic effect and maximum serum insulin concentration increased linearly."
- Supports: adding doses together ([5.4](../specs/dosing/requirements.md#5.4), Q38), over 6 to 24 U.
- Limits: healthy subjects, glucose held steady, single doses; it does not test a second dose on top of a first.

#### D7. Heise and others 2017: dose range in type 1 diabetes

Heise T, Stender-Petersen K, Hövelmann U, Jacobsen JB, Nosek L, Zijlstra E, Haahr H. Pharmacokinetic and pharmacodynamic properties of faster-acting insulin aspart versus insulin aspart across a clinically relevant dose range in subjects with type 1 diabetes mellitus. *Clinical Pharmacokinetics*. 2017;56(6):649–660. DOI: [10.1007/s40262-016-0473-5](https://doi.org/10.1007/s40262-016-0473-5). PMID 27878566. PMCID [PMC5425492](https://europepmc.org/articles/PMC5425492) (open access).

- **Abstract only**, read 2026-12-07. Clamp, 46 subjects with type 1 diabetes, 0.1, 0.2 and 0.4 U/kg.
- Gives: within one person the glucose-lowering effect of the same dose varied by about 20 per cent from day to day (coefficient of variation).
- Supports: nothing in the calculation directly. It sets a floor on how exact any dose rule can be, and is the yardstick for a later fit: an adjustment smaller than day-to-day variation cannot be shown from a few events.
- The abstract says dose-response was "comparable" between the two insulins; whether it was linear is in the full text, which is open access and unread.

#### D8. Yki-Järvinen, Helve and Koivisto 1987: insulin is weaker after sustained high glucose

Yki-Järvinen H, Helve E, Koivisto VA. Hyperglycemia decreases glucose uptake in type I diabetes. *Diabetes*. 1987;36(8):892–896. DOI: [10.2337/diab.36.8.892](https://doi.org/10.2337/diab.36.8.892). PMID 3297883.

- **Abstract only**, read 2026-12-07. Ten people with type 1 diabetes; 24 hours at about 15.6 mmol/L against 24 hours at about 5.5 mmol/L, then the same insulin infusion.
- Gives: glucose uptake under insulin was 8.3 after the high day against 10.1 mg/kg/min after the normal day, about 18 per cent lower.
- Bears on: the sensitivity ([4.2](../specs/dosing/requirements.md#4.2)). After a long high, a unit lowers glucose less than the setting says. This is the opposite direction to insulin being amplified.
- Limits: 24 hours of high glucose, not a short spike; ten subjects.

#### D9. AndroidAPS Dynamic ISF: sensitivity that falls as glucose rises

AndroidAPS documentation, "Dynamic ISF (DynISF)". <https://wiki.aaps.app/en/latest/Usage/DynamicISF.html>

- **Read in part** 2026-12-07. Documentation of an open-source system, not a peer-reviewed study.
- Gives: "when at a high BG level, the user will need more insulin to bring their BG down 50 mg/dL / 3 mmol/L than they would at a lower BG". Its formula is `ISF = 1800 ÷ (TDD × factor × ln(BG ÷ divisor + 1))`, with BG in mg/dL, TDD the total daily dose, and a divisor of 55 for ordinary rapid insulin. The page calls it for advanced users and its authors elsewhere call it experimental.
- Bears on: the same point as D8, as practised. A candidate form for a fitted sensitivity; not adopted.
- A conference abstract reports the same from 11,201 users of a commercial closed-loop system ("920-P: The Relationship between Glycemia and Insulin Sensitivity Factor", *Diabetes* 2025;74(Supplement 1)). **Located only**: the page refused automated access and nothing but its search-result summary was seen.

#### D10. Hegab 2022: sensitivity changes through the day

Hegab AM. Diurnal variation of real-life insulin sensitivity factor among children and adolescents with type 1 diabetes using ultra-long-acting basal insulin analogs. *Frontiers in Pediatrics*. 2022;10:854972. DOI: [10.3389/fped.2022.854972](https://doi.org/10.3389/fped.2022.854972). PMID 35350271. PMCID [PMC8957904](https://europepmc.org/articles/PMC8957904) (open access).

- **Abstract only**, read 2026-12-07. 93 participants aged 6 to 18 on injections.
- Gives: "higher correction dose requirements for the morning than for the rest of the day (p < 0.001)"; sensitivity at any time of day was close to 5.14 times the carbohydrate ratio for that time (mg/dL; R² = 0.95).
- Supports: one sensitivity per band ([4.3](../specs/dosing/requirements.md#4.3)).
- Limits: children and adolescents; the user is an adult.

#### D11. Aronson and others 2019: a high after hard exercise takes a full correction

Aronson R, Brown RE, Li A, Riddell MC. Optimal insulin correction factor in post-high-intensity exercise hyperglycemia in adults with type 1 diabetes: the FIT study. *Diabetes Care*. 2019;42(1):10–16. DOI: [10.2337/dc18-1475](https://doi.org/10.2337/dc18-1475). PMID 30455336.

- **Abstract only**, read 2026-12-07. Randomised crossover, 17 adults on injections, 71 sessions of 25 minutes of high-intensity intervals.
- Gives: 90 per cent of sessions ended in a high; a correction at 100 or 150 per cent of the usual factor worked better than 50 per cent, and "Hypoglycemia was rare".
- Bears on: [3.4](../specs/dosing/requirements.md#3.4), which reduces a correction after any recent activity. For a high straight after high-intensity exercise this study points the other way. The reduction is user-set per activity kind, so a kind can be set to 0 per cent; the rule itself is unchanged.

### Dosing rules with no published source

These are Medata's own. They are stated here so that no reference above is read as covering them.

| Rule | Status |
| --- | --- |
| Earlier meals and intakes are subtracted from insulin on board on the insulin curve itself ([5.4](../specs/dosing/requirements.md#5.4)) | Medata's simplification of D2 and D3. It makes a meal dosed in full and on time cancel exactly. Not validated against data. |
| The activity reduction is a user-set percentage per activity kind, the greatest one within a lookback of 36 hours by default ([3.1 to 3.4](../specs/dosing/requirements.md#3.1)) | User-set. D5's abstract supports adjusting for activity; nothing cited gives the percentages or the lookback. |
| The bands and their default ratios ([2.1, 2.4](../specs/dosing/requirements.md#2.1)) | User-set defaults. |
| A reading counts for 30 minutes ([4.1](../specs/dosing/requirements.md#4.1)) | Medata's choice. |
| No 10-minute delay before insulin acts ([5.1](../specs/dosing/requirements.md#5.1)) | Medata's choice; D1 uses 10 minutes. |
| The assumed usual meal ([section 14](../specs/dosing/requirements.md#14.1)) | Medata's own. |

### Open audit items

- Food201's published address (E2) refused a download on 2026-12-08 and on 2026-12-24; whether it is obtainable elsewhere is the first question of the spike in [training decision Q53](../specs/training/decision_log.md).
- Read the Nutrition5k repository's description of its files and depth format before the ingestion is specified; only its licence section was read for E3.
- Read the full text of E5 and E6 to confirm that no leading method used voxels; only their abstracts have been read here.
- Read E10's text for the split-conformal quantile rule, and E11 in full (the publisher refuses machine fetches).

- Read the full text of D4 and D5 (both free at PubMed Central in a browser) and change their status here, or correct the tables.
- Read the derivation linked from D1.
- Find a peer-reviewed source for the exponential insulin curve's fit to rapid-acting insulin; D1 is source code, not a paper.
- Read the full text of D6, D7, D8, D10 and D11 (D7 and D10 are open access), and the conference abstract named under D9.
- Search properly for a study of a second dose given while a first is still acting; the 2026-12-07 search found none either way.

## Estimation and training

### E1. Shao, Vinod, He and Zhu 2023, shape reconstruction from a monocular image

Zeman Shao, Gautham Vinod, Jiangpeng He and Fengqing Zhu (Purdue University), "An End-to-end Food Portion Estimation Framework Based on Shape Reconstruction from Monocular Image", arXiv:2308.01810v1, 3 August 2023.

- <https://arxiv.org/abs/2308.01810>, DOI <https://doi.org/10.48550/arXiv.2308.01810>
- **Read** 2026-12-08, full text of the preprint (v1) in its HTML rendering. Figures and equations were read as text; the diagrams were not viewed.

| Requirement | What the source gives |
| --- | --- |
| [estimation decision 4](../specs/estimation/decision_log.md), the voxel generator rejected | A conditional GAN (pix2pix) whose generator is a 3D U-Net turns one top-down RGB photo into a voxel grid of the food; volume is the count of occupied cells. RGB is the only input at inference. |
| [training 16.1](../specs/training/requirements.md#16.1), [training 2.8](../specs/training/requirements.md#2.8), overhead depth as shape truth | The training voxels are made from Nutrition5k's overhead depth maps, after filling holes and masking out everything but food: a cell is occupied when it lies behind the visible surface. 3,259 top-view images have depth; the split is 2,753 to train and 506 to test. |
| [estimation decision 5](../specs/estimation/decision_log.md), [training 16.9](../specs/training/requirements.md#16.9) | A classification network with added linear layers regresses energy density (energy per volume) from the photo. Of VGG-16, ResNet-50, DenseNet-201 and Swin Transformer-base, all pre-trained on ImageNet, Swin gave the lowest error. Energy is that density multiplied by a volume refined by a linear layer over the class probabilities and the voxel volume. |

**What it reports:** energy error on the 506 test images of 40.05 kcal mean absolute, 15.8 % of the mean dish, against 41.30 and 47.6 kcal for Nutrition5k's two methods that take depth at inference.

**What it does not support, and where Medata differs:**

- The voxel volume used directly made the result worse than the classifier alone: 76.74 kcal with the voxel volume and regressed density, 51.26 kcal with the classifier regressing energy directly, 40.05 kcal only once the volume was refined by the learnt layer. This is one reason Medata trains no voxel generator (estimation decision 4). Medata uses a reconstruction's volume directly, with a per-food calibration factor ([estimation 4.8](../specs/estimation/requirements.md#4.8)), and nothing here shows that is enough.
- It says nothing about real-world scale. Every image comes from one fixed rig, the depth map is normalised, and the paper names a physical reference as future work. Medata's scale rules ([estimation 4.10 to 4.15](../specs/estimation/requirements.md#4.10)) are its own.
- It estimates energy for a whole dish, not carbohydrate and not per food.
- The abstract gives a mean absolute percentage error of 11.47 %; the paper's tables give 22.0 % for the same method. The tables are taken as the figure.
- It reports no model size, no running time and nothing measured on a phone.

### E2. Im2Calories, 2015

Austin Myers, Nick Johnston, Vivek Rathod, Anoop Korattikara, Alex Gorban, Nathan Silberman, Sergio Guadarrama, George Papandreou, Jonathan Huang and Kevin Murphy (Google), "Im2Calories: towards an automated mobile vision food diary", Proceedings of the IEEE International Conference on Computer Vision (ICCV) 2015, pages 1233 to 1241. The first author is "Myers" on the paper and "Meyers" in the proceedings index.

- <https://openaccess.thecvf.com/content_iccv_2015/papers/Meyers_Im2Calories_Towards_an_ICCV_2015_paper.pdf>
- **Read** 2026-12-08, full text of the proceedings PDF as extracted text. The figures were not viewed, and the volume result is given only in a figure.

| Requirement | What the source gives |
| --- | --- |
| [estimation 4.1, 4.2](../specs/estimation/requirements.md#4.1), [estimation decision 4](../specs/estimation/decision_log.md) | A network predicts the distance of every pixel from one RGB image. The table surface is found with RANSAC, each pixel is projected into space with the camera's known lens parameters, the surface is tiled with cells of 2 mm × 2 mm, and each cell becomes a column of the average height above it. A food's volume is the columns under its segmentation mask. |
| [training 16.1](../specs/training/requirements.md#16.1) | The depth network was trained on NYU v2 indoor scenes and fine-tuned on about 150,000 RGB-D frames of 50 cafeteria meals taken with an Intel RealSense F200; the depth frames are the only labels. Its output is 75 × 55 pixels. |
| [training decision Q53](../specs/training/decision_log.md) | Food201 is the authors' extension of Food-101: Food201-MultiLabel has 201 labels over 35,242 training and 15,132 test images; Food201-Segmented has a label per pixel over 10,100 training and 2,525 test images, drawn by one rater an image, with some foods left unsegmented. |
| [estimation 5.4](../specs/estimation/requirements.md#5.4) | The USDA standard reference lists mostly raw foods and "does not help us estimate the calorie content of a cooked burger"; the authors found calorie figures up to 35 % apart between it and their replicas' data sheets. This supports requiring composition for the food as served. |

**What it reports:** the pipeline is described as "promising preliminary results". Segmentation on Food201-Segmented reached an overlap of 0.25. The restaurant and tagging classifiers ran on an Android phone in under a second with a model under 40 MB.

**What it does not support, and where Medata differs:**

- Volume was tested only on 11 meals made of rubber food replicas, 100 images each, and the error is shown in a figure with no number in the text. The segmenter did not work on the replicas, so hand-drawn masks were used.
- No estimate of calories from volume was tested: "we have not yet been able to conduct an end-to-end test of our system outside of the restaurant setting".
- The segmentation and depth networks were not run on the phone.
- Scale came from the depth network having been trained on one sensor and from that sensor's lens parameters. Nothing is said about another camera. Medata's scale rules ([estimation 4.10 to 4.15](../specs/estimation/requirements.md#4.10)) are its own.
- Height is measured from the table; Medata measures from the plate ([estimation 4.2](../specs/estimation/requirements.md#4.2)).
- It estimates calories, and mentions carbohydrate only as a goal.

### E3. Nutrition5k, 2021

Quin Thames, Arjun Karpur, Wade Norris, Fangting Xia, Liviu Panait, Tobias Weyand and Jack Sim (Google Research), "Nutrition5k: Towards Automatic Nutritional Understanding of Generic Food", Proceedings of the IEEE/CVF Conference on Computer Vision and Pattern Recognition (CVPR) 2021, pages 8903 to 8911; arXiv:2103.03375v2.

- <https://arxiv.org/abs/2103.03375>; dataset at <https://github.com/google-research-datasets/Nutrition5k>
- **Read** 2026-12-08, full text of the arXiv version (v2). The figures were not viewed. Of the dataset repository only the licence section of the README was read. The page numbers are as E1 cites them and were not checked.

| Requirement | What the source gives |
| --- | --- |
| [training 2.8](../specs/training/requirements.md#2.8) | About 5,000 dishes from more than 250 ingredients, scanned in cafeterias as each item was added to the plate; each addition is a dish. Per dish: four side videos at about 30° and 60° above the horizon, and the weight of every ingredient from a scale under the plate, to ± 1 g. About 3,500 dishes also have an overhead RGB-D image from an Intel RealSense D435, averaged over 8 seconds. The README releases the data under CC BY 4.0. |
| [training 16.1](../specs/training/requirements.md#16.1) | The overhead camera is 35.9 cm above the capture plane, and one pixel covers 5.957 × 10⁻³ cm² at that distance. The authors compute food volume by summing depth over food pixels. |
| [training 16.5](../specs/training/requirements.md#16.5), [training 7.6](../specs/training/requirements.md#7.6) | The published split keeps every scan of one plate on the same side, with 10 % of dishes as the test set. |
| [estimation decision 5](../specs/estimation/decision_log.md), [training 16.9](../specs/training/requirements.md#16.9) | Regressing carbohydrate directly from one RGB image gave a mean absolute error of 6.1 g, 31.9 % of the mean dish; with depth as a fourth channel 4.6 g (23.8 %); with a volume figure from depth 4.5 g (22.0 %). Always guessing the mean gives 12.5 g. Per gram of food the image alone predicts carbohydrate to 13.9 %, so most of the error is in the portion. |
| [estimation decision 4](../specs/estimation/decision_log.md) | A volume figure from depth cut mass error from 38.1 g to 29.4 g against the image alone. On ten simple plates, nutritionists were 41 % out on mass and others 53 %. |

**What it does not support, and where Medata differs:**

- Its carbohydrate labels are computed from the USDA database, which states carbohydrate by difference, fibre included. Medata's composition is available carbohydrate in monosaccharide equivalents ([estimation 5.4](../specs/estimation/requirements.md#5.4)), so a calibration factor fitted from these labels as [training 7.3](../specs/training/requirements.md#7.3) is written would carry the difference between the two conventions.
- A dish holds 19.4 g of carbohydrate on average, with a standard deviation of 21.6 g; the dishes are small and low in carbohydrate beside a meal dosed for.
- All images come from one rig at one distance, and the authors say the fixed distance and the rig in the background "could potentially be used by an algorithm to assist in portion size estimation". A model trained on it has learnt nothing about scale from another camera or height.
- It gives no volume truth: volume is derived from depth, and the weights are the measured truth.
- The paper gives two percentages for mass error from the image alone, 18.8 % in one table and 29.5 % in another.

### E4. Prompt Depth Anything, 2025

Haotong Lin, Sida Peng, Jingxiao Chen, Songyou Peng, Jiaming Sun, Minghuan Liu, Hujun Bao, Jiashi Feng, Xiaowei Zhou and Bingyi Kang, "Prompting Depth Anything for 4K Resolution Accurate Metric Depth Estimation", CVPR 2025 (as the repository's header gives it; its BibTeX entry gives arXiv, 2024).

- <https://github.com/DepthAnything/PromptDA>
- **Read** 2026-12-11, the repository README only, by the review synthesis and again for this entry. The paper and code were read 2026-12-24 for training Q61.

| Requirement | What the source gives |
| --- | --- |
| [estimation 4.20](../specs/estimation/requirements.md#4.20), [estimation decision 4](../specs/estimation/decision_log.md), estimation Q36 | The model takes an RGB image and ARKit LiDAR depth at 192 × 256 in metres as a prompt and returns depth in metres at the image's size: "depth = model.predict(image, prompt_depth) # HxW, depth in meters". The Small variant has 25.1 M parameters. |
| [training 16.13](../specs/training/requirements.md#16.13), training Q62 | Read 2026-12-24 from the published files of `depth-anything/prompt-depth-anything-vits-hf` and the network's code in Hugging Face `transformers` 5.27.1. A photo larger than 756 on both sides is scaled with its aspect kept to 756 on the shorter one, each side a multiple of 14, and normalised by the ImageNet mean and deviation. The network takes the prompt's least and greatest value over the whole map as 0 and 1, so a pixel with no distance, given as 0, is the least. |
| training Q61 | Read 2026-12-24: the [paper](https://arxiv.org/abs/2412.14015), and `promptda.py` and `io_wrapper.py` in the repository. The prompt in training is made by lowering a whole depth map to "192×256, exactly the depth resolution of iPhone ARKit Depth", so it has no gaps, and it is scaled to 0 to 1 "based on its minimum and maximum values". The paper gives no rule for a missing reading, and `load_depth` divides a PNG by 1000 and leaves a 0 as it is. |

**What it does not support:** "Only Prompt-Depth-Anything-Large is used to benchmark in our paper", so the Small variant's accuracy is not reported. Nothing is said about food, distances of 25 to 50 cm, or running time on a phone.

### E5. MetaFood CVPR 2024 challenge report

Jiangpeng He, Yuhao Chen, Gautham Vinod, Talha Ibn Mahmud, Fengqing Zhu, Edward Delp, Alexander Wong, Pengcheng Xi, Ahmad AlMughrabi, Umair Haroon, Ricardo Marques, Petia Radeva, Jiadong Tang, Dianyi Yang, Yu Gao, Zhaoxiang Liang, Yawei Jueluo, Chengyu Shi and Pengyu Wang, "MetaFood CVPR 2024 Challenge on Physically Informed 3D Food Reconstruction: Methods and Results", arXiv:2407.09285v1, 12 July 2024.

- <https://arxiv.org/abs/2407.09285>
- **Abstract only**, 2026-12-11. The review synthesis opened the paper during the estimation review and reported that no leading method used voxels; that was not re-read.

| Requirement | What the source gives |
| --- | --- |
| [estimation decision 4](../specs/estimation/decision_log.md), the voxel generator rejected | The challenge asked for volume-accurate 3D models of food from 2D images, with a visible checkerboard as the size reference; 16 teams submitted in the final phase. |

### E6. Chen and others 2026, the MetaFood 2025 benchmark

Yuhao Chen, Gautham Vinod, Siddeshwar Raghavan, Talha Ibn Mahmud, Bruce Coburn, Jinge Ma, Fengqing Zhu and Jiangpeng He, "Implicit-Scale 3D Reconstruction for Multi-Food Volume Estimation from Monocular Images", arXiv:2602.13041v1, 13 February 2026; accepted to the 2026 IEEE Southwest Symposium on Image Analysis and Interpretation.

- <https://arxiv.org/abs/2602.13041>
- **Abstract only**, 2026-12-11. As for E5, the voxel finding rests on the review synthesis.

| Requirement | What the source gives |
| --- | --- |
| [estimation decision 4](../specs/estimation/decision_log.md), the voxel generator rejected | "The benchmark was adopted as a challenge at the MetaFood 2025 Workshop, where multiple teams proposed reconstruction-based solutions", the best reaching a mean absolute percentage error of 0.21 in volume. |

### E7. Lian 2026, single-photo mass models and scale

Yongsheng Lian, "Single-Image Food Mass Estimators Do Not Transfer Their Gram Scale Across Datasets", arXiv:2610.29025v1, 21 October 2026.

- <https://arxiv.org/abs/2610.29025>
- **Abstract only**, 2026-12-11.

| Requirement | What the source gives |
| --- | --- |
| [training 16.6](../specs/training/requirements.md#16.6), [estimation decision 4](../specs/estimation/decision_log.md) | A model fine-tuned "on 2,253 weighed Nutrition5k dishes to predict mass from one RGB photograph" did not carry its gram scale to other datasets: "Single-image mass estimators therefore need labeled photographs from the setting where they are used." This supports setting the scale threshold on the user's own captures. |

**What it does not support:** it predicts mass directly, not volume from a reconstruction, so it bears on scale from one photo in general, not on Medata's model.

### E8. Mu, Sun and He 2025, foundation models given the weight

Yongcheng Mu, Jiangwen Sun and Jing He, "Benchmarking and Improving Foundation Model Dietary Estimates from Meal Images", BCB '25: Proceedings of the 16th ACM International Conference on Bioinformatics, Computational Biology, and Health Informatics, article 65, 2025. DOI <https://doi.org/10.1145/3765612.3767255>.

- <https://digitalcommons.odu.edu/computerscience_fac_pubs/417>
- **Abstract only**, 2026-12-11, from the repository page.

| Requirement | What the source gives |
| --- | --- |
| [estimation 12.12](../specs/estimation/requirements.md#12.12), estimation Q38 | On 78 test cases, Gemini 2.5 Flash's mean absolute percentage error in carbohydrate was 56.6 % from the photo alone, 39.5 % when given a predicted weight, and 20.2 % when given the true weight (GPT-4.1: 26.8 % with the true weight). |

### E9. vlm-food-benchmark (GT_Mensa_2025)

Metabolic Intelligence Lab, `vlm-food-benchmark` repository, dataset `GT_Mensa_2025`. The paper it accompanies, "Benchmarking Open-Source Vision–Language Models for Food Image Recognition and Portion Size Estimation", Nutrients 18(21):3582, was not read.

- <https://github.com/Metabolic-Intelligence-Lab/vlm-food-benchmark>
- **Read** 2026-12-11, the README and the data licence file.

| Requirement | What the source gives |
| --- | --- |
| [training 2.8](../specs/training/requirements.md#2.8) | 200 photos of canteen dishes, "mostly top-down", taken by six people on their own phones, with 870 foods (1 to 7 a photo). "Every item was weighed with a kitchen scale at collection time (tare of the empty plate subtracted)"; each label is "item name + portion weight in grams". Images are at most 748 px on the longest side, with no EXIF. |

**What it does not support:** it has no carbohydrate, no depth and no camera data, and the scale's precision is not stated. It can check naming and grams, not either capture path.

### E10. Angelopoulos and Bates 2021, conformal prediction

Anastasios N. Angelopoulos and Stephen Bates, "A Gentle Introduction to Conformal Prediction and Distribution-Free Uncertainty Quantification", arXiv:2107.07511v6, revised 7 December 2022.

- <https://arxiv.org/abs/2107.07511>
- **Abstract only**, 2026-12-11. The review synthesis reported opening it.

| Requirement | What the source gives |
| --- | --- |
| [training 16.15](../specs/training/requirements.md#16.15), [estimation 6.3](../specs/estimation/requirements.md#6.3) | The split-conformal method that the measured bound uses. |

**What it does not support:** the abstract does not state the quantile rule. The ⌈0.9 × (n + 1)⌉-th smallest score is the standard form and has not been checked against the paper's text.

### E11. Smart and others 2009, ±10 g and glucose after meals

Smart and others, Diabetic Medicine, 2009, DOI <https://doi.org/10.1111/j.1464-5491.2009.02669.x>. Authors and title not checked.

- **Not read.** The publisher refused the page (403) and Europe PMC returned 503 on 2026-12-11. The review synthesis reported it as checked.

| Requirement | What the source is reported to give |
| --- | --- |
| estimation Q32, the High tier at 10 g | A variation of ±10 g around a 60 g meal made no difference to glucose after the meal in 31 children with type 1 diabetes. |

### E12. Gelman 2006, partial pooling

Andrew Gelman, "Prior distributions for variance parameters in hierarchical models", Bayesian Analysis, 2006. Citation from the reviewer's link and not checked.

- <https://sites.stat.columbia.edu/gelman/surveys.course/Gelman2006.pdf>
- **Not read here**; a reviewer cited it.

| Requirement | What the source is reported to give |
| --- | --- |
| [training 7.3](../specs/training/requirements.md#7.3), training Q32 | Effects for groups with few samples drawn toward the common value in one hierarchical fit. |

### E13. Lakens 2017, equivalence tests

Daniël Lakens, "Equivalence Tests: A Practical Primer for t Tests, Correlations, and Meta-Analyses", Social Psychological and Personality Science, 2017. Citation from the reviewer's link and not checked.

- <https://pure.tue.nl/ws/files/80918653/lakeequi2017.pdf>
- **Not read here**; a reviewer cited it.

| Requirement | What the source is reported to give |
| --- | --- |
| [training 7.7](../specs/training/requirements.md#7.7), training Q12 | Showing that two values agree takes a test that the difference lies within set bounds; failing to find a difference does not show agreement. |

### E14. Depth Pro, 2024

Aleksei Bochkovskii and others (Apple), "Depth Pro: Sharp Monocular Metric Depth in Less Than a Second", arXiv 2410.02073.

- <https://arxiv.org/abs/2410.02073>; checkpoint `apple/DepthPro-hf` on Hugging Face
- **Not read.** The checkpoint was run on the Mac on 2026-12-17 ([estimation Q42](../specs/estimation/decision_log.md)).

| Requirement | What the source gives |
| --- | --- |
| [estimation 4.1](../specs/estimation/requirements.md#4.1), [4.14](../specs/estimation/requirements.md#4.14), estimation Q42 | A depth map in metres from one photo, and its own estimate of the focal length. Run on 17 depth captures of the `research` corpus it read the food 1.7 times too far away (median), and 1.3 times with the phone's true focal length put in place of its own. |
| [training 16.13](../specs/training/requirements.md#16.13), training Q62 | Read 2026-12-24 from the published files of `apple/DepthPro-hf` and the network's code in Hugging Face `transformers` 5.27.1. A photo is normalised to −1 to 1 and stretched to 1536 × 1536 whatever its shape. The network gives the inverse distance for a focal length equal to the photo's width, and a field of view in degrees; the distance is focal length ÷ (width × that inverse). It runs on patches of 384 pixels at three scales. |

**What it does not support:** nothing about food or distances of 25 to 50 cm was read in the paper.

### E15. Depth Anything V2, metric indoor checkpoints, 2024

Lihe Yang and others, "Depth Anything V2", NeurIPS 2024.

- <https://github.com/DepthAnything/Depth-Anything-V2>; checkpoints `depth-anything/Depth-Anything-V2-Metric-Indoor-Small-hf` and `-Large-hf`
- **Not read.** Both checkpoints were run on the Mac on 2026-12-17 (estimation Q42).

| Requirement | What the source gives |
| --- | --- |
| estimation Q42 | Rejected as the first reconstruction model: on the same captures both read the food more than twice too far away and gave the least accurate shape of the three models tried. |

### E16. MoGe-2, 2025

Ruicheng Wang and others (Microsoft), "MoGe-2: Accurate Monocular Geometry with Metric Scale and Sharp Details", arXiv 2507.02546.

- <https://arxiv.org/abs/2507.02546>; <https://github.com/microsoft/MoGe>
- **Not read, and not run.** On 2026-12-17 the Hugging Face repositories `Ruicheng/moge-2-vitl-normal` and `Ruicheng/moge-2-vits-normal` held no weights file.

| Requirement | What the source gives |
| --- | --- |
| estimation Q42 | Nothing yet. A 2026 benchmark on other hardware ("Which Depth Estimator for Jetson AGX Orin?", arXiv 2610.27199, search summary only) reports it as the most accurate in shape once the true scale is applied, which is the use `scaled`, `card` and `stereo` make of a reconstruction. It is the next candidate to run. |

### E17. Depth Pro 2, 2026

Peiyun Hu and others (Apple), "Depth Pro 2: Sharp and Temporally Consistent Metric Monocular Depth", arXiv 2611.26603.

- <https://arxiv.org/abs/2611.26603>; code <https://github.com/apple-aiml-research/ml-depth-pro-2>; checkpoint `apple/DepthPro2-L` on Hugging Face
- **The paper was not read.** Read 2026-12-30: the network's code and exporter at commit `aa389cb`, and the checkpoint's page.

| Requirement | What the source gives |
| --- | --- |
| [training 16.2](../specs/training/requirements.md#16.2), training Q91, [estimation Q72](../specs/estimation/decision_log.md) | The network gives the inverse distance normalised by the focal length: distance = focal length ÷ (width × output). A photo is normalised with ImageNet's mean and deviation, at any size in steps of 32. The focal length is estimated by a separate network with weights of its own. The exporter divides the residual stream by a power of two so that it fits 16 bits. |

### Estimation and training rules with no published source

| Rule | Status |
| --- | --- |
| Tier bounds of 10, 20 and 40 g on a measured bound ([estimation 6.3](../specs/estimation/requirements.md#6.3)) | 10 g leans on E11, which was not read; 20 and 40 g are Medata's choice. Accepted by the user as provisional (2026-12-17). |
| Confidence scale factors for `stereo` (0.70), a blend (lowest of its methods) and any other method (0.35) ([estimation 6.2](../specs/estimation/requirements.md#6.2)) | Medata's choice. Accepted by the user as provisional (2026-12-17). |
| `stereo` needs 20 placed points ([estimation 4.21](../specs/estimation/requirements.md#4.21)) | Medata's choice. Accepted by the user as provisional (2026-12-17). |
| The places of `fused`, `card` and `stereo` in the default order ([estimation 4.18](../specs/estimation/requirements.md#4.18)) | Medata's choice, accepted by the user (2026-12-17), who may rearrange it on the phone ([estimation 13.12](../specs/estimation/requirements.md#13.12)). |
| 30 seconds for each shape model ([estimation 14.6](../specs/estimation/requirements.md#14.6)) | The user's (2026-12-17). |
| 30 shared captures and p < 0.05 to move up the order ([training 16.10](../specs/training/requirements.md#16.10)) | The reviewers' figures; the spread of paired differences they rest on is not measured. |
| 20 % volume error, 10 % share and 90 % confidence for the scale threshold ([training 16.6](../specs/training/requirements.md#16.6)) | The reviewers' figures. |
| Device verification within 0.90 to 1.10 at 90 % ([training 7.7](../specs/training/requirements.md#7.7)) | The reviewers' figures. |

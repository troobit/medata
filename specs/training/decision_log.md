# Decision Log: Training

## Quick Decisions

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| Q1 | 2026-12-04 | Training is one `requirements.md`; the field loop has no sub-folder | The phone's collectors and the Mac tools that read them are specified together so their identities and joins agree |
| Q2 | 2026-12-04 | The estimation log is written only while developer mode is on | Platform 4.6: with developer mode off nothing the developer tools record is recorded |
| Q3 | 2026-12-04 | The only developer setting training defines is the `Capture bundles` switch | Bundles are hundreds of megabytes each; notes, the log and weighed records are small and always wanted |
| Q4 | 2026-12-06 | A bundle is skipped, not slimmed, when the phone has under 1 GB free | One rule with one recorded reason; a slimmed bundle cannot be replayed in full |
| Q5 | 2026-12-04 | Weighed truth is scale grams only; there is no `package` fidelity | The glossary defines weighed truth as grams from a kitchen scale |
| Q6 | 2026-12-04 | The weighed sheet's food list is what was on the plate: detected foods can be removed and database foods added. Weighing every food is optional; a record with every listed food weighed is complete, any other is partial | Truth must not depend on what the estimator happened to detect, and a rule that every food be weighed would mean most meals are not weighed at all |
| Q7 | 2026-12-04 | The benchmark scores the original on-device estimate, never a corrected or remote figure | It measures the baseline; remote models are scored by their own command on the Mac |
| Q8 | 2026-12-08 | Figures are reported per capture path and method and never pooled; a weighed meal is scored once for every method worked out for it | A weighed capture is evidence only for the path it was made on, and the methods fail in different ways. Scoring them all on the same meals is what lets the estimate order be set from evidence |
| Q9 | 2026-12-04 | Comparing a candidate with the incumbent is a report (`worse`, `not worse`, `not measured`) and gates nothing; the developer decides what is bundled | Models change rarely and plates can be weighed only at home; a flag on what the evidence cannot yet substantiate is enough, and a gate with a bootstrap and verdict records is code the first build does not need |
| Q10 | 2026-12-04 | Held-out segmentation figures are reported for candidate and incumbent and gate nothing | Segmentation overlap does not measure carbohydrate error; the weighed benchmark does |
| Q11 | 2026-12-04 | A remote-scoring result is a report (`eligible`, `not eligible`, `not measured`); it does not fail a build | The provider list belongs to estimation, and remote estimation must be usable before a weighed corpus exists |
| Q12 | 2026-12-11 | A `calibrated` factor is device-verified when five or more weighed corpus captures contain its class and method, and the 90 % interval of the ratio of the corpus-only factor to the full fit's lies within 0.90 to 1.10 | User decision (T4). An equivalence test shows that the phone agrees with the full fit, where a test of difference, such as "within two standard errors", passes almost anything at five captures (`docs/references.md` E13, reviewer only). The 10 % bound is the reviewers'; the five captures keep a class with none of its own from passing on its method's effect alone |
| Q13 | 2026-12-11 | Calibration statuses are `calibrated` and `uncalibrated` only. An `uncalibrated` factor keeps its fitted value; every factor of a class whose fitted density no longer matches the database is set to 1 | With one pooled fit every class gets a factor from its method and from other foods, so the status says only whether its own evidence is precise enough (standard error of the logarithm 0.15 or less). A factor fitted with another density would scale the wrong mass |
| Q14 | 2026-12-08 | Licence strictness order: public domain or CC0 1.0, Apache 2.0, OGL v3, CC BY 4.0, CC BY-NC 4.0. A dataset or weights under any other licence is accepted, recorded by name and ranked strictest. A model or food database with no licence record is bundled with a record saying `licence not recorded`, which About shows | User decision: the working product is the aim and attribution is best effort; the tooling records and flags, it does not refuse. About still states truthfully what the build knows |
| Q15 | 2026-12-04 | The pull refuses when developer mode is off on the phone | The privacy table gives the wired pull the condition "developer mode on" |
| Q16 | 2026-12-04 | Removing pulled bundles from the phone is an option of the pull, and touches bundles only | Space is reclaimed without losing notes, the log or weighed records that the phone's Benchmark reads |
| Q17 | 2026-12-04 | Notes, bundles, log entries and weighed records linked to a meal are deleted with it; those of an attempt with no meal stay until the developer deletes collected data | Product rule 15 for the former; the latter belong to no record |
| Q18 | 2026-12-04 | Automatic food-database fixes, gap classification, alignment reports and the cycle ledger are not specified | They describe how field data is worked through, not what the tooling must produce |
| Q19 | 2026-12-04 | Weights entered on the meal review are held with the estimate and written by `Record`; `Retake` and `Discard` drop them | Nothing about an estimate is stored before `Record`, and a weighed record belongs to a meal |
| Q20 | 2026-12-04 | Only complete weighed records are scored by the benchmark and the comparison; a partial record gives calibration samples for the foods it weighs and is counted on the Benchmark screen | A meal total can be judged only when the whole plate was weighed; a single weighed food is still evidence for that food |
| Q21 | 2026-12-04 | A calibration is checked against the food database by density only; a change to how the estimator finds the resting surface is handled by refitting | Every food is measured from the same surface, so there is nothing per food to record |
| Q22 | 2026-12-04 | The estimation log's geometry values are those the meal already holds (estimation 8.2); no further internals are logged | Nothing extra is computed for the log |
| Q23 | 2026-12-07 | A capture the phone refused and a remote model then estimated keeps both: its bundle and log entry with the refusal's reason, and the remote answer. Once its meal is recorded it enters the corpus with that reason and yields training labels marked with it. It is not scored on the benchmark and counts as not completed | User decision: the phone's failures are the most useful training cases. The benchmark measures the on-device estimate, and this meal has none |
| Q24 | 2026-12-11 | The datasets the tooling reads are those of 2.8, each for one named use; one that cannot be obtained is reported and stops nothing. vlm-food-benchmark is an outside check only | They are the sets the external reviews name plus those already ingested on `research` (Nutrition5k, MetaFood3D, Food Recognition Benchmark 2022). FoodSeg154's added subset has no download on its project page or repository, so only FoodSeg103 is listed. vlm-food-benchmark has 200 canteen photos from six phones with each food weighed in grams, and no depth, camera data or carbohydrate (`docs/references.md` E9), so it checks naming and grams, not the capture paths. Licences are recorded as found (2.4, 2.7) |
| Q25 | 2026-12-11 | No exported model has a size limit; every export reports its size. The reconstruction model must give volumes within 2 % of its checkpoint | User decision (E6): no size limit where it affects neither the build nor good practice; time on the phone ([estimation 14.6](../estimation/requirements.md#14.6)) and memory ([estimation 14.4](../estimation/requirements.md#14.4)) bound a model. The segmenter is covered as every other model is (user decision S1). The 2 % figure is provisional until a model has been measured on the reference device |
| Q26 | 2026-12-11 | The scale threshold is the lowest reliability value at which, over corpus captures with usable depth that the model was not trained on, the exact one-sided 90 % upper bound on the share of captures more than 20 % out in volume is 10 % or less. Until one qualifies the threshold is unreachable, and `own` is never chosen | User decision (E8), in the form that costs the user least: depth gives scale truth on every ordinary capture, so the evidence comes from captures with bundles on and needs no weighing. With no capture out it can qualify at 22 captures, with one at 38, with three at 65 and with five at 91. A 10 % scale error is a 33 % volume error, so the bound is on volume, and on the worst cases rather than the median. The phone's own captures are used because a single-photo model did not carry its gram scale from one dataset to another (`docs/references.md` E7, abstract only) |
| Q27 | 2026-12-08 | A host command on the Mac serves a checkpoint or open-weight model to the phone over the local network; it keeps nothing and flags a missing licence record without refusing | A model can be tried on real meals before export, and the phone's capture bundle already keeps the attempt. Consistent with Q14: tooling records and flags |
| Q28 | 2026-12-08 | Attempts made with a host model stay in the corpus and are left out of the phone's Benchmark and completion rate | The Benchmark measures the build's own models; replay on the Mac scores any model on the same captures |
| Q29 | 2026-12-08 | A model that predicts nutrient density or carbohydrate directly may be trained and is scored against the incumbent, and is never bundled | It is useful evidence of what the photo alone carries; the app's figure stays traceable ([estimation](../estimation/decision_log.md) Decision 5) |
| Q30 | 2026-12-08 | Every corpus capture with usable depth yields a reconstruction training pair, and the benchmark reports how far the model's own scale was from depth | Daily use of the reference device measures and improves the path that phones without depth rely on |
| Q31 | 2026-12-11 | One estimate order per capture path. An entry moves above another only when a one-sided paired sign-flip permutation test (10,000 flips, seed 0) over 30 or more weighed captures that both were scored on and that were kept out of calibration gives p < 0.05, with no margin; otherwise the pair is `unresolved` and keeps its place. A build starts from the previous build's order, and the developer bundles the order like a model | User decision (T1); why is [estimation](../estimation/decision_log.md) Decision 6. 30 is the reviewers' figure: about 25 to 100 pairs resolve a 3 g difference, depending on the spread of paired differences, which is not yet measured. The test is deterministic, so the same corpus gives the same order |
| Q32 | 2026-12-11 | Calibration factors are fitted for every food class and method together: a method effect, a class effect and a class-and-method effect, each drawn toward zero the fewer samples it rests on. A sample from outside the corpus informs the class effect only | User decision (T4). A method's bias is largely the same across foods and a food's density error the same across methods, so a food weighed twice gets most of its method's correction instead of none, where a fit of each cell alone would leave most cells at 1 (`docs/references.md` E12, reviewer only). The class-and-method effect keeps a method's bias on one food apart from the others. Depth from another sensor would carry that sensor's bias into the iPhone's methods. Whether an offset beside the factor helps is reported on the Mac (7.13) before anything ships with one |
| Q33 | 2026-12-08 | Factors are fitted on weighed mass, `M ÷ (V × ρ)`, never on a nutrient label | User decision. The factor corrects volume, and grams mean the same in every dataset. Nutrition5k's carbohydrate is USDA's, by difference with fibre included (`docs/references.md` E3), so a fit on it would shift every dose; its ingredient weights are to ± 1 g |
| Q34 | 2026-12-08 | The first build's segmenter is the one trained on the `research` branch, with its training, export and lineage tooling; newer architectures and promptable models are candidates compared against it on weighed meals (section 6) | User decision. It exists, fits the phone's limits and matches the food list. Segmentation overlap is not carbohydrate error, so a replacement earns its place on the benchmark |
| Q35 | 2026-12-11 | A bundle holds each model's full output for every capture: about 30 MB of segmenter scores a photo, so about 3 GB for 100 1-view captures and 6 GB for 100 2-view ones | User decision (D3), against both reviewers: while developing, the storage is a small cost for training data that lets a later idea be tried on old meals. The phone holds bundles only until the next wired pull. To slim bundles, change 11.2, and in `specs/training/design.md` the "Bundles (section 11)" table and the capture-bundle entries under Data Models; bundles already written keep the full form |
| Q36 | 2026-12-11 | Benchmark truth is the carbohydrate the weighed record stores, never worked out again from another edition of the food database. Replaying a bundle gives the recorded total to within 0.01 g, and a separate parity report gives the difference between running the models on the Mac and on the phone | User decision (T6). Truth worked out with the database in use would move with the candidate, so a composition change could not show as an error. Replay repeats the phone's arithmetic on its recorded model outputs, so any difference beyond rounding is a defect; how far the models themselves differ between Mac and phone is measured apart (8.11) |
| Q37 | 2026-12-11 | A capture used to fit calibration is never scored: not in an accuracy figure, the order or a measured bound. A corpus capture with a complete weighed record takes its side by a fixed seed and keeps it; one with a partial record is used to fit only. A remote answer is scored again when the method the order chooses for its capture changes | User decision (T6). A capture scored by a fit that used it flatters that fit. A partial record cannot be scored, so using it to fit costs the benchmark nothing. A remote request carries the chosen method's volumes ([estimation 12.2](../estimation/requirements.md#12.2)), so its score belongs to that method |
| Q38 | 2026-12-11 | A measured bound is shipped for each path and entry scored on 9 or more weighed captures kept out of calibration: of the n ratios of absolute carbohydrate error to estimated total, the ⌈0.9 × (n + 1)⌉-th smallest. The phone's tier comes from it where it exists ([estimation 6.3](../estimation/requirements.md#6.3)) | User decision (E7): the range the true carbohydrate falls in 9 times out of 10 (split-conformal, `docs/references.md` E10, abstract only). 9 is the least n for which that quantile is one of the ratios seen; at 9 it is the largest. A ratio lets one bound serve small and large meals; captures estimated at 0 g are left out. It assumes the meals to come are like those weighed, which one kitchen roughly gives and a new one does not |
| Q39 | 2026-12-11 | A blend of methods may be an entry; its weights are fitted on the Mac, and its score on each capture uses weights fitted without that capture | User decision (T2). The weights and each method's volume are recorded on the meal, so its figure stays traceable; weights fitted on the capture being scored would flatter it |
| Q40 | 2026-12-11 | The depth-completion model is trained, exported and evaluated as the reconstruction model is, and a published checkpoint may be bundled without further training | User decision (E1): where it succeeds and the others fail it is used, and its time on the phone is allowed. The order decides whether its figure is shown |
| Q41 | 2026-12-17 | Calibration is not cross-fitted to make a weighed capture serve both fitting and scoring. The split of 7.6 stands, and what waits on weighed captures (the order, the measured bounds, device verification) is reported as best effort for as long as it waits | User decision (P1): the work is meant to improve by iteration, each weighed meal being used whenever it arrives; needing fewer of them is not a problem to engineer around |
| Q42 | 2026-12-17 | The order command, blends and measured bounds (16.10, 16.11, 16.14, 16.15) are built after the first working build; until then the phone uses the default order or the user's own ([estimation 13.12](../estimation/requirements.md#13.12)) | User decision (N4): the order is the user's to set first, and promotion by scoring follows once the app works |
| Q43 | 2026-12-17 | The calibration fit is least squares with fixed quadratic penalties: widths of 0.5 on the method and class effects, 0.25 on the class-and-method effect, 1 on a dataset's, and 20 cm³ on the reported offset. A weighed capture's side of the split is the parity of the first byte of a hash of its attempt identity | A penalty is the simplest form of "drawn toward zero the fewer samples it rests on" (7.3) that is exact, repeatable and has no sampler to tune. The widths are starting values with no measurement behind them. A hash keeps a capture on one side in every build with nothing stored (7.6), and lets the phone score the same meals as the Mac |
| Q44 | 2026-12-17 | A trained reconstruction model's reliability comes from a head trained on its own scale error; for a published model served by the host it is one minus the relative difference between the focal length the model estimates and the phone's | The threshold of 16.6 is found by measurement against depth, so a reliability that predicts nothing gives a threshold no capture reaches. Depth Pro's focal estimate was 13 to 53 % above the phone's on the 17 `research` captures, and its own scale was more than 30 % out on every one |
| Q45 | 2026-12-17 | In `order build` an entry climbs one place at a time while it beats the entry directly above, entries taken in starting order; the sign flips come from SplitMix64 seeded with 0; blends are pairs of methods with a weight in steps of 0.05 | 16.10 fixes the test and not the procedure around it. One fixed procedure and generator make the same corpus give the same file on any machine. Pairs on a coarse grid keep a blend explainable and hard to overfit on 30 captures |
| Q46 | 2026-12-17 | Volumes for calibration and for evaluating a shape model are always computed by the estimator's own code, through `medata dataset-samples` and `medata shape-volumes`; no Python code integrates a volume | 7.2 requires it for calibration, and one integrator means a model is judged on the number the phone would show |
| Q47 | 2026-12-17 | The first build's segmenter is trained again with the `research` R16 recipe (`research:tools/segmenter/queue/90-r16_size641_seed1.sh`); no checkpoint is carried and the tooling has no command to adopt one | User decision. The `research` checkpoint `88d34e27e8bf` and its lineage file are not on the developer's machine. The recipe and its tooling are on `research`, and R16 was the only run of that series above the identical-recipe band |
| Q48 | 2026-12-24 | `medata` reads its arguments with Apple's `swift-argument-parser` | Eighteen commands, some of them nested, share two options and take lists, flags and files of their own; the parser gives each its help and its errors from the declaration. Considered: reading `CommandLine.arguments` by hand, which saves the dependency and puts the same work in this repository |
| Q49 | 2026-12-24 | A dataset's description names files where they already are under `$MEDATA_DATA`, or in the home folder for weights a library has cached, and names a folder by one checksum over the sorted checksums of its files. It lists what the tools read, not the archives those came in | The files a checksum covers are then the ones a tool opens. Considered: listing every file, which puts tens of thousands of entries under version control for one dataset; and listing the archives, which says nothing about the extracted files and cannot be checked where an archive was not kept |
| Q50 | 2026-12-24 | The first prepared set pools FoodSeg103 and splits it by seed 20260715 as the `research` R16 corpus was: 12 % held out with a quota for each staple, 10 % `val`, the rest for training. Food Recognition 2022 trains on its published training photos and holds out its published validation photos. A held-out image within the leak check's rule of a training image is left out of the set | The training images are R16's, one for one. Six classes with held-out images (brown rice, wholemeal bread, mashed potato, cereal, water, beer) have them in Food Recognition 2022 only. Dropping the held-out copy leaves the training images as they are. Considered: its validation photos in `val`, as R16 had them, which leaves those classes with no held-out figure; moving copies between splits, which changes what is trained on |
| Q51 | 2026-12-24 | `medata shape-volumes` measures a depth image from the plane fitted through that image's own distances, at the pixels where `RestingSurface.find` finds the resting surface in the target's depth. The figure at the true scale multiplies the image and its plane by the estimator's `scaledFactor`. In the export check, a checkpoint volume that rounds to 0 cm³ agrees with nothing | Q46: a model is judged on the number the phone would show, and the phone fits the plane in the model's own depth. Measured from the target's plane, an error of scale becomes height: of a box of 120 cm³ at 350 mm, a depth 1 % too far leaves 117 cm³, 10 % too far leaves 0 and 10 % too near makes it 232, where the phone shows 124, 160 and 87. Two images that show no food would otherwise pass 16.3 together. Considered: taking every pixel within some distance of the target's plane as the surface, which needs a tolerance of its own and includes surfaces the phone does not use; and a tensor of surface pixels in the target, which writes down what the target's depth and mask already give |
| Q52 | 2026-12-24 | Breaded and battered fish is labelled unknown food, and green beans, French beans and snow peas are labelled `mixed_vegetables` (2.9) | User decision. The food list gives `white_fish` 0 g of carbohydrate per 100 g where CoFID has fish fingers at 19.9 to 22.0 g; an `Unknown food` row shows no carbohydrate until a food is chosen. It gives `peas` 10.0 g where CoFID has boiled green beans at 4.0 g and mange-tout at 4.2 g; `mixed_vegetables` has 6.6 g. 815 of the 922 training photos of these foods and garden peas together show no garden peas. Considered: the `research` mappings, which label all of them `white_fish` and `peas` and so teach the segmenter that green beans are what peas look like. The cost: `peas` is left with 107 training photos |
| Q53 | 2026-12-24 | Food-101 and Food201 are not read. A later spike tests whether adding them makes the segmenter better: the same recipe, seed and held-out set with and without them, compared by `evaluate.py --candidate … --incumbent …` | User decision. The recipe of Q47 uses neither. Food-101 and Food201-MultiLabel name the foods of a whole photo and have no label per pixel, which is all the trainer learns from, so the spike has to settle how such a photo teaches a class. Food201-Segmented has a label per pixel on 12,625 photos and could be mapped as FoodSeg103 is, but its published address answers 403, so the spike starts with whether it can be obtained (`docs/references.md` E2). Considered: reading both as evidence for a class in the first build, with no measurement that it helps |
| Q54 | 2026-12-24 | The architectures carried from `research` are `deeplab_mnv3` and `deeplabv3plus_mnv3` | The recipe of Q47 trains the first, and the second takes the same starting weights. Considered: SegFormer as well, which needs the `transformers` package and starting weights of its own, for a network that no recipe here trains |
| Q55 | 2026-12-24 | The first sets of shape pairs, one for each kind, pool Nutrition5k and MetaFood3D by seed 20260715. Nutrition5k holds out its published depth test split with every other dish photographed on the same plate, and MetaFood3D is split as the segmenter's photos are: 12 % of its objects held out, 10 % of the rest `val`. The leak rule is the segmenter's | A plate was photographed again as each food was added, so two of its dishes share most of their food (16.5). The published split keeps a plate together for all but six plates; those are held out whole. Both kinds have the same pairs in the same splits, so their figures are of the same photos. The leak rule leaves out 194 of the 594 held-out pairs: 148 dishes, which one fixed rig photographed from one place, and 46 renders, most of them unlike the training render they are matched with, because most of both is the same plain grey. Considered: a split by dish, which puts one plate on both sides; and a leak rule of its own for renders, which would be a second rule for one check |
| Q56 | 2026-12-24 | The plane fitted to a Nutrition5k plate is the one that most of its readings lie within 3 mm of, refitted to those readings by least squares | The table is beyond 400 mm and has no reading, so what most readings lie on is the plate. Of 349 dishes measured by `medata shape-volumes`, 74.5 % have between 0.2 and 1.3 g for each cm³. The plates are dished, so the rule labels the rim food along more than half of the outline of 51 % of dishes, and food below the plane is missed; the heights are right either way. Considered: the lowest plane that enough readings lie on, which puts 76.6 % in that range by moving the errors to one side, with 21.4 % under 0.2 g/cm³ in place of 14.3 %; and a plane from the table, which has no reading |
| Q57 | 2026-12-24 | MetaFood3D's meshes are read as metres, rendered in the pose they were scanned in, by a ray-caster of our own in `numpy` that takes a face of any number of corners and leaves out specks far from the food. Their colour images are a described dataset of their own, `metafood3d_textures` | Read as metres, 637 meshes of 637 pass the unit check and 95 % of the 523 with a volume in the dataset's own workbook come within 5 % of it. The scans stand on the ground with z up. Ten have specks of under 1 mm² up to 240 mm from the food, which would move it from the middle of the picture and lift one of them off the plane. The described `metafood3d` holds the meshes alone, and its description and checksum stay as they are. Considered: `trimesh` with `rtree` and `scipy`, as on `research`, three packages for a calculation of forty lines; its most probable resting pose, which turns a bowl over; and skipping the ten scans, which are whole apart from the specks |
| Q58 | 2026-12-24 | The coarse depth of a `completion` pair is, for a dataset, the mean of the readings in each pixel of a 192 × 256 image, 0 where there is none, and for a corpus capture the sensor's own depth, every distance whatever its confidence | 192 × 256 is the size of the phone's depth map, and the estimation design gives the model every distance the sensor has. Considered: adding noise shaped like the phone's sensor's, for which there is no measurement; and one value taken from each area, which gives the model a single pixel's noise |

## Decision 1: Deleting a meal on the phone removes its corpus copy at the next pull

**Date**: 2026-12-07
**Status**: accepted

### Context

Deleting a meal removes its bundle, notes, log entry and weighed record from the phone (product rule 15). By then the developer may have pulled them to the Mac corpus, where they are training, calibration and benchmark evidence. The corpus is outside the app; nothing on the phone reaches it until the next pull.

### Decision

The next pull removes from the corpus the capture of every meal that has since been deleted on the phone, with everything joined to it, and reports each one. Captures whose meal still exists, and captures of attempts that never had a meal, are untouched. A corpus command also removes a named capture.

### Rationale

A meal is deleted because it was wrong, so its capture is not evidence worth training or scoring on. One meaning of delete, on the phone and on the Mac, is simpler than a mark the developer must remember to act on.

### Alternatives Considered

- **Keep the corpus copy and mark it deleted**: weighed evidence is never lost by an action on the phone - Rejected because an erroneous meal would stay in training and benchmark sets unless the developer removed it by hand.
- **Keep the copy but exclude it from every output**: Rejected because it stores data nothing uses.

### Consequences

**Positive:**

- Deleted means gone on the Mac as well, one pull later.
- A wrong capture cannot stay in a training or benchmark set by oversight.

**Negative:**

- Deleting a meal on the phone to tidy up destroys its weighed capture on the Mac at the next pull; a meal worth keeping as evidence must not be deleted.
- A model or calibration already built from a removed capture keeps what it learnt, and its lineage then names a capture the corpus no longer holds.

---

## Decision 2: Completion rate is counted from the estimation log

**Date**: 2026-12-04
**Status**: accepted

### Context

An error figure over completed meals alone hides refusals: an estimator that refuses hard plates looks more accurate. The completion rate must sit beside every error figure. A refused capture has no meal, so a weighed record, which belongs to a meal, cannot mark it as an attempt at a weighed meal.

### Decision

The completion rate for a capture path and method is the share of all attempts in the estimation log on that path, made with every model `bundled`, in which the method was worked out and could be chosen. It is not limited to attempts at weighed meals.

### Rationale

Every attempt is already logged with its result, so nothing more is entered or stored. Everyday captures give a larger and less selected sample of refusals than weighed sittings do.

### Alternatives Considered

- **Weighed entry on the refusal screen, grouping attempts into one weighed meal**: completion measured on exactly the weighed meals - Rejected because it adds an entry surface and a grouping rule for a figure the log already gives.
- **No completion rate**: Rejected because the error figure would then reward refusing.

### Consequences

**Positive:**

- No extra work at the table; the figure appears as soon as there are attempts.

**Negative:**

- The error figures and the completion rate are over different sets of captures.
- Deleting collected data resets the rate, and attempts whose meal was deleted are not counted.

---

## Decision 3: Meals are weighed when convenient

**Date**: 2026-12-11
**Status**: accepted

### Context

Every figure the estimate rests on is set from weighed meals: the estimate order needs 30 weighed captures shared by a pair on a path (16.10), a measured bound 9 for each path and entry (16.15), and a calibration factor its own samples to be `calibrated` (section 7). Meals weighed when it is convenient are the easy ones: at home, simple plates. The reviewers advised weighing days fixed in advance, every meal on them weighed, results split by week so that a repeated recipe is never on both sides of a test, and a stated target of 6 g mean carbohydrate error with at least 80 % of meals within ±10 g on 100 or more such meals. The best published figures they found are 5.5 to 5.9 g in controlled settings and 13.1 g with patients (their readings, not checked).

### Decision

The developer weighs a meal when it suits. No weighing days are fixed and no accuracy target is set. Every accuracy report states that its meals were weighed at the developer's choice, not on days fixed in advance (1.6).

### Rationale

User decision: weighing every meal on set days is a cost the user will not carry day to day. Stating the selection on every report keeps the figures from being read as more than they are.

### Alternatives Considered

- **Fixed weighing days, every meal on them weighed, target 6 g and 80 % within ±10 g**: the reviewers' advice; an unselected sample and a stated bar for best in class - Rejected by the user for its daily cost.
- **Fixed weighing days with no target**: Rejected for the same cost.

### Consequences

**Positive:**

- No weighing burden beyond what the developer chooses, and every weighed meal still counts.

**Negative:**

- The default estimate order, the provisional confidence constants and factors resting on few samples govern for a long time, because each needs weighed captures that will come slowly.
- The benchmark, the order and the bounds describe the meals that were convenient to weigh, which lean toward simple plates at home; how far that flatters them is unknown.
- A recipe weighed often can sit on both sides of a comparison.
- Evidence that needs no weighing carries more of the load: depth as scale truth on every capture (16.6, 16.7), partial weighed records as calibration samples (7.6), and vlm-food-benchmark as an outside check of naming and grams (2.8).

---

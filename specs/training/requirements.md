# Training — Requirements

## Introduction

Training is everything that produces or judges what the estimator ships: the datasets and their licences, training and export of the segmenter, the reconstruction model and the depth-completion model, calibration, the food-database build, the weighed benchmark, the model host that serves a model from the Mac to the phone, the runner that tries a model file on the phone, and the developer field loop that turns everyday use of the phone into evidence. It runs on the developer's Mac and, on the phone, in the app only while developer mode is on and in the phone runner (section 18). It exists so that every model and database in a build can be traced to its sources and can be compared against weighed meals with what it would replace.

## Non-Goals

- Training or fitting anything on the phone.
- A network path for bundles, notes or the database; they leave the phone by cable only.
- Viewing, editing or deleting a single note, bundle or log entry on the phone.
- Sharing or exporting the estimation log or the benchmark from the phone.
- Truth from anything but a scale: package labels, stated amounts and corrections are never weighed truth.
- Changes to the food database or to code made automatically from field notes.
- Reports that track agreement between estimates and notes across pulls; accuracy is judged by the weighed benchmark only.
- Slimming or pruning bundles in the Mac corpus, and keeping a second copy of the corpus.
- Demo meals, demo glucose and other seeded test data.
- The estimate itself, the meal record, corrections, the capture inputs, the food list and the remote request ([estimation](../estimation/)).
- Reading Food-101 or Food201. A later spike tests whether adding them makes the segmenter better ([decision Q53](decision_log.md)).
- How training runs, reviews and sign-offs are carried out; that is `AGENTS.md`.

## Requirements

An **attempt** is one run of the estimator on one capture, whether it ends in an estimate, a refusal or an error. It is **interrupted** where the app itself ended while it ran. The **incumbent** is the model, calibration or food database in the current build. A weighed record is **complete** when every food it lists has a mass and **partial** otherwise (section 13); a **weighed capture** is one whose meal has a complete weighed record. Sections 1 to 8 and 16 to 18 are tooling on the Mac, section 18 with an app of its own on the phone; sections 9 to 15 are the phone in developer mode and the path from it to the Mac. A **method** is one of the ways the phone works out volume; every method a capture allows is recorded with it, and one is the **chosen method** ([estimation 4.10](../estimation/requirements.md#4.10), [4.17](../estimation/requirements.md#4.17)). An **entry** is a method or a remote entry ([estimation 12.12](../estimation/requirements.md#12.12)) in an estimate order ([estimation 4.18](../estimation/requirements.md#4.18)). A capture is **kept out of calibration** when no calibration fit used it (7.6).

### 1. Measurement rules

**User Story:** As the developer, I want every accuracy figure to rest on measured truth only, so that a figure means the same thing wherever it is reported.

**Acceptance Criteria:**

1. <a name="1.1"></a>Accuracy SHALL be computed only against weighed truth (section 13). An amount stated in a note, a correction or a dataset's label SHALL NOT be reported as accuracy.  
2. <a name="1.2"></a>A sample without truth SHALL be left out of every metric; its error SHALL be absent, not zero.  
3. <a name="1.3"></a>Every reported metric SHALL state the number of samples it was computed from, and a verdict SHALL be given only from two or more scored samples; with fewer it is `not measured`.  
4. <a name="1.4"></a>A tool that processes many inputs SHALL skip an input it cannot use, continue with the rest, and report the count of skips for each reason, including reasons with a count of zero.  
5. <a name="1.5"></a>An attempt in which any model's source was `stub` ([platform 4.2](../platform/requirements.md#4.2), [estimation 15.1](../estimation/requirements.md#15.1)) SHALL be left out of every accuracy figure, calibration fit and training output, on the phone and on the Mac.  
6. <a name="1.6"></a>Every accuracy report, on the phone and on the Mac, SHALL state that its meals were weighed when the developer chose to, not on days fixed in advance.  

### 2. Datasets and licence records

**User Story:** As the developer, I want every dataset's origin and licence recorded and carried into what is built from it, so that About can attribute exactly what the build contains.

**Acceptance Criteria:**

1. <a name="2.1"></a>Each dataset the tooling reads SHALL have a description stating its source address, checksum, licence, attribution text, sample count and class list; a tool SHALL refuse a dataset with no description or with a checksum that does not match.  
2. <a name="2.2"></a>A tool that reads a dataset SHALL refuse it when its class list differs from the one the tool was asked to use.  
3. <a name="2.3"></a>Classes of a source dataset SHALL be mapped to the estimator's food list ([estimation](../estimation/)) by a versioned mapping; a source class with no mapping SHALL become the unknown-food class.  
4. <a name="2.4"></a>Licences SHALL be ordered from least to most strict: public domain or CC0 1.0, Apache 2.0, Open Government Licence v3, CC BY 4.0, CC BY-NC 4.0. A dataset or starting weights under any other licence SHALL be accepted, recorded under the licence's own name, and treated as stricter than every licence in the order.  
5. <a name="2.5"></a>Every trained model, calibration and food database SHALL record each dataset and set of starting weights it derives from, with its licence and attribution text, and the strictest licence among them.  
6. <a name="2.6"></a>The model and the food database in a build SHALL each carry the record of 2.5 in a form the app reads ([platform 8.4](../platform/requirements.md#8.4)); a food database's record SHALL include that of the calibration built into it.  
7. <a name="2.7"></a>IF a model or food database has no licence record, THEN the bundling command SHALL bundle it, SHALL print that it has none, and SHALL give it a record that says only `licence not recorded`.  
8. <a name="2.8"></a>The tooling SHALL be able to read each dataset in the table below for the use the table names; a dataset that cannot be obtained SHALL be reported as absent and SHALL stop no other work.  
9. <a name="2.9"></a>A mapping SHALL send a breaded or battered food to the food list's breaded food and never to the plain one: chicken nuggets to `breaded_chicken`, cordon bleu to `cordon_bleu`, and fish fingers and battered fish to `breaded_fish`. It SHALL send green beans, French beans and snow peas to `green_beans` and never to `peas`.  

| Dataset | Use |
| --- | --- |
| Nutrition5k (overhead RGB-D images, side-angle videos, per-ingredient masses, macronutrient totals) | Reconstruction training and evaluation from its overhead depth (16.1); calibration samples (section 7) |
| MetaFood3D (scanned meshes) | Reconstruction training and evaluation, rendered from above with the mesh as truth (16.1) |
| FoodSeg103 (pixel-annotated ingredients) | Segmenter training and evaluation (sections 3, 5) |
| Food Recognition Benchmark 2022 | Segmenter training and evaluation (sections 3, 5) |
| CoFID, AFCD, USDA FoodData Central (Foundation Foods, SR Legacy), Open Food Facts | Composition, in the order [estimation 5.4](../estimation/requirements.md#5.4) gives (7.9) |
| USDA FoodData Central, USDA Home and Garden Bulletin 72 | Density from measure weights ([estimation 5.5](../estimation/requirements.md#5.5)) |
| vlm-food-benchmark (200 canteen meal photos from six phones, each food weighed in grams; no depth, no carbohydrate) | Outside check, reported apart from the corpus: food naming by the segmenter (section 5) and by the remote entries, and grams by the remote entries (8.6) |

### 3. Segmenter training

**User Story:** As the developer, I want a training run that survives interruption and records what produced it, so that a model can be reproduced and compared.

**Acceptance Criteria:**

1. <a name="3.1"></a>The training command SHALL produce a checkpoint and a lineage record holding the checkpoint's checksum, each dataset's version and licence, the mapping version, the split seed, the training settings, the code commit and the evaluation figures of section 5.  
2. <a name="3.2"></a>The model version SHALL be the first 12 hexadecimal digits of the checkpoint's SHA-256.  
3. <a name="3.3"></a>WHEN an interrupted run is resumed, training SHALL continue from the last completed epoch, and the lineage SHALL record the epoch it resumed from.  
4. <a name="3.4"></a>IF a resume is asked for with a class list, mapping version, input size, learning rate or batch size different from the interrupted run's, THEN the command SHALL exit with an error naming the difference and SHALL train nothing.  
5. <a name="3.5"></a>IF an interrupted run's state exists and resume was not asked for, THEN the command SHALL refuse to start.  
6. <a name="3.6"></a>Two runs with the same lineage inputs SHALL give evaluation figures that differ by no more than the run-to-run tolerance stated in the evaluation set's description.  

### 4. Export and bundling

**User Story:** As the developer, I want a model refused before it reaches a build when it no longer agrees with what was trained, so that the phone runs the model that was evaluated.

**Acceptance Criteria:**

1. <a name="4.1"></a>The export command SHALL turn a checkpoint into the model file the app bundles, carrying the model version, the food-list version and the licence record (2.5).  
2. <a name="4.2"></a>The export SHALL report the size of the exported model's weights.  
3. <a name="4.3"></a>IF the exported model's number of output classes differs from the estimator's food list, THEN the export SHALL fail.  
4. <a name="4.4"></a>The export SHALL run a fixed reference image set through the exported model and through the checkpoint, and SHALL fail unless the two agree on the class of more than 99 % of pixels with a maximum absolute difference in class score below 0.5.  
5. <a name="4.5"></a>The export SHALL write a report of the figures of 4.2 to 4.4, whether it passed or failed.  
6. <a name="4.6"></a>One bundling command SHALL place a named exported model in the build; it SHALL refuse a model with no passing export report.  
7. <a name="4.7"></a>A build SHALL print the version of the model it bundles.  
8. <a name="4.8"></a>No model file SHALL be kept in the repository. For each bundled model the repository SHALL record its version, its weights' checksum and its run directory in the data folder, and `make debug`, `make release` and `make dev` SHALL put the recorded models in the build from there; they SHALL fail where the export found there is not the recorded one.  

### 5. Segmenter evaluation

**User Story:** As the developer, I want segmentation quality read on images the model has never seen, so that the figures are not flattered by leakage.

**Acceptance Criteria:**

1. <a name="5.1"></a>The evaluation command SHALL score a model on a held-out image set and report the food-versus-background mask overlap (intersection over union), the mean overlap across classes, and the overlap for each class with 20 or more held-out images.  
2. <a name="5.2"></a>IF a held-out image is identical or near-identical to an image used in training, THEN the evaluation SHALL fail naming the image.  
3. <a name="5.3"></a>A capture from the corpus used as training data SHALL NOT appear in any held-out or benchmark set; the corpus index records which use each capture has (15.3).  
4. <a name="5.4"></a>WHEN given a candidate and the incumbent, the evaluation SHALL report every figure of 5.1 for both, with the difference, and SHALL mark each difference smaller than the set's run-to-run tolerance as within tolerance.  

### 6. Comparison with the incumbent

**User Story:** As the developer, I want a candidate compared with what it would replace on weighed meals, and told plainly when there is too little evidence to say, so that I decide what ships knowing what is and is not substantiated.

**Acceptance Criteria:**

1. <a name="6.1"></a>The comparison command SHALL replay the same weighed captures (8.1) with a candidate model, calibration or food database and with the incumbent, and SHALL report the figures of 8.4 for both with the difference.  
2. <a name="6.2"></a>The report SHALL state `worse` when the candidate's mean absolute carbohydrate error is greater than the incumbent's on those captures, `not worse` when it is not, and `not measured` under 1.3.  
3. <a name="6.3"></a>The comparison SHALL NOT gate bundling: a candidate that is `worse` or `not measured` MAY be bundled.  

### 7. Calibration and the food database

**User Story:** As the developer, I want each food class's volume correction fitted for each method from weighed portions, borrowing from other foods and methods where its own samples are few, and labelled with how far it can be trusted, so that the app can say which estimates are calibrated.

**Acceptance Criteria:**

1. <a name="7.1"></a>The calibration command SHALL produce, for each food class and each method other than a blend, a calibration factor with a status of `calibrated` or `uncalibrated`, the number of samples, the standard error of the factor's logarithm, the datasets that contributed and whether it is device-verified (7.7); a method with no samples SHALL have no factors.  
2. <a name="7.2"></a>Every volume used in a fit SHALL come from the estimator the phone runs, applied to the sample's capture data, with the densities of the food database being built; a dataset's own stated volume SHALL NOT be used.  
3. <a name="7.3"></a>Factors SHALL be fitted on mass, every class and method in one fit: for each weighed food, `ln(M ÷ (V × ρ))` SHALL be the sum of an effect of the method, an effect of the class and an effect of the class and method together, each drawn toward zero the fewer samples it rests on, where `M` is the food's weighed mass in g, `V` the volume the method estimated for it in cm³ and `ρ` the class density in g/cm³. A factor SHALL be e raised to the sum of its three effects. No carbohydrate, energy or other nutrient label SHALL enter a fit.  
4. <a name="7.4"></a>A sample in which only the total mass of several classes is known SHALL enter the same fit through that total: the sum over the classes present of `V × ρ` multiplied by each class's factor.  
5. <a name="7.5"></a>A factor SHALL be `calibrated` when the standard error of its logarithm is 0.15 or less, and `uncalibrated` otherwise; an `uncalibrated` factor SHALL keep its fitted value.  
6. <a name="7.6"></a>Samples used to fit SHALL be disjoint from samples used to report accuracy. A corpus capture with a complete weighed record SHALL be put on one side by a fixed seed from its attempt identity, and keep that side in every build; one with a partial weighed record SHALL be used to fit only; a dataset's published test split SHALL never be fitted on. A capture used in a fit SHALL NOT be scored in any accuracy figure, on the phone or the Mac, nor in the estimate order (16.10) or a measured bound (16.15).  
7. <a name="7.7"></a>A `calibrated` factor SHALL be marked device-verified only when five or more weighed captures from the corpus contain its class with its method worked out, and the 90 % interval of the ratio of the factor fitted from corpus captures alone to the factor of the full fit lies within 0.90 to 1.10.  
8. <a name="7.8"></a>The calibration SHALL record, per class, the density used in the fit; the food-database command SHALL set every factor of a class whose recorded density differs from the database's to 1, `uncalibrated`, and SHALL report it.  
9. <a name="7.9"></a>One food-database command SHALL build the bundled food database from its source tables and, optionally, a calibration, recording an edition, the source tables' versions, the calibration's lineage and the licence record (2.5).  
10. <a name="7.10"></a>The same inputs SHALL give a byte-identical food database and the same edition.  
11. <a name="7.11"></a>IF the food database's food list differs from the estimator's, or a calibration is given whose lineage is incomplete, THEN the food-database command SHALL fail.  
12. <a name="7.12"></a>The same samples, densities and seed SHALL give the same factors.  
13. <a name="7.13"></a>The calibration command SHALL also fit, and report only, a form that adds a volume offset for each class and method to the factor, with its mass error on the samples kept out of fitting beside the factor's alone; an offset SHALL NOT be bundled.  
14. <a name="7.14"></a>A sample that is not a corpus capture SHALL inform the class effects only: in place of the method effect and the class-and-method effect it SHALL carry an effect of its dataset and method.  

### 8. Replay and the benchmark on the Mac

**User Story:** As the developer, I want to re-run any capture from the phone on the Mac with any model or database, so that a change is judged on real meals before it ships.

**Acceptance Criteria:**

1. <a name="8.1"></a>The replay command SHALL run a bundle through the same estimator the phone runs and report every quantity the estimation log records (section 12), with the model, calibration and food database it was given or, by default, those the bundle names.  
2. <a name="8.2"></a>Replaying a bundle with the model, calibration and food database it names SHALL give the carbohydrate total the phone recorded to within 0.01 g; the replay SHALL report the difference for every capture and list each larger one as a mismatch.  
3. <a name="8.3"></a>Each replay SHALL report a status: `replayed`, `missing bundle`, `not replayable` or `no estimate`.  
4. <a name="8.4"></a>The benchmark command SHALL report, over the corpus's weighed captures kept out of calibration and separately for each capture path and method, the figures of 14.2, 14.3 and 14.10, computed the same way as on the phone; the truth SHALL be the carbohydrate the weighed record stores (13.4), never worked out again from another edition of the food database.  
5. <a name="8.5"></a>The benchmark command SHALL score only weighed captures; a capture with a partial weighed record, or with a stated amount and no weighed record, SHALL be listed as skipped.  
6. <a name="8.6"></a>The remote-scoring command SHALL send corpus captures to one named remote model with the request the phone sends ([estimation 12.2](../estimation/requirements.md#12.2)), carrying the volumes of the method the incumbent order chooses for each capture, and report: carbohydrate error on weighed captures for each way of applying the answer ([estimation 12.12](../estimation/requirements.md#12.12)) and the share of user-relabelled foods it named correctly, each beside the on-device figure for the same captures; the share of invalid answers; median latency; and cost per call where the provider reports it.  
7. <a name="8.7"></a>The remote-scoring report SHALL state, for each way of applying the answer, `eligible` when its mean absolute carbohydrate error is no greater than the on-device figure on the same captures, `not eligible` when it is greater, and `not measured` under 1.3.  
8. <a name="8.8"></a>A remote answer SHALL be kept with its request; scoring the same capture with the same model and request again SHALL make no new call.  
9. <a name="8.9"></a>The remote-scoring command SHALL read provider credentials from the Mac's environment and SHALL NOT write them to any report, record or the corpus.  
10. <a name="8.10"></a>A kept answer SHALL record the method whose volumes its request carried; WHEN the incumbent order chooses another method for its capture, the answer SHALL be marked for rescoring, and the order command (16.10) SHALL NOT use it until it has been rescored.  
11. <a name="8.11"></a>The parity command SHALL run each bundle's inputs through the bundled models on the Mac and report, for each capture and overall, the difference between the model outputs on the Mac and those the phone recorded, and between the carbohydrate totals they give.  
12. <a name="8.12"></a>The benchmark command SHALL report, by food, what the estimates missed: foods left as `Unknown food`, under the name the user gave them where there is one, foods the user changed to one the food list does not hold ([estimation 5.3](../estimation/requirements.md#5.3)), and foods merged into another ([estimation 3.4](../estimation/requirements.md#3.4), [3.5](../estimation/requirements.md#3.5)) or not detected, each with the number of captures and, where a weighed record gives them, the weighed mass and carbohydrate, the foods with the most carbohydrate missed first.  
13. <a name="8.13"></a>The replay and benchmark commands SHALL take the compute units every given model runs on, by default those the app uses, how long each run of a model is waited for, by default 30 seconds, and a choice that gives every bundled model not named.  

### 9. Developer settings

**User Story:** As the developer, I want to see what developer mode is collecting and to stop the largest part of it, so that the phone's storage stays under my control.

**Acceptance Criteria:**

1. <a name="9.1"></a>What developer mode collects ([platform 4.7](../platform/requirements.md#4.7), [4.8](../platform/requirements.md#4.8)) SHALL be: notes with their screenshots, capture bundles, estimation-log entries, weighed records and spoken requests ([voice 7.2](../voice/requirements.md#7.2)).  
2. <a name="9.2"></a>WHILE developer mode is on, the Developer screen SHALL offer a `Capture bundles` switch, on by default and kept between launches; WHILE it is off, no bundle SHALL be written and everything else SHALL still be collected.  
3. <a name="9.3"></a>The Developer screen SHALL show, beside the total size, the count and size of each kind in 9.1.  
4. <a name="9.4"></a>Deleting what developer mode collected SHALL remove everything in 9.1 and SHALL NOT remove any event, meal artefact, preset or setting.  
5. <a name="9.5"></a>WHEN a meal is deleted ([records 10.8](../records/requirements.md#10.8)), the system SHALL delete from the phone its bundle, its kept input (11.8), its estimation-log entry, its weighed record and every note linked to it, with their screenshots.  
6. <a name="9.6"></a>A failure to write anything in 9.1 SHALL be logged and SHALL NOT show an error on, or change, the surface it was collected from, except as 10.9 states for a note the developer is saving.  

### 10. Notes

**User Story:** As the developer, I want to jot down what I see the moment I see it, on whatever screen I am on, so that an observation is not lost by the time I am at the Mac.

**Acceptance Criteria:**

1. <a name="10.1"></a>WHILE developer mode is on, a note affordance SHALL be reachable on every screen, including the capture surface and every sheet, and SHALL open the note sheet over that screen without closing or changing it. It SHALL be draggable to anywhere on the screen clear of the system's bars and SHALL stay where it is dropped, over every screen, until the app closes.  
2. <a name="10.2"></a>WHEN the affordance is used, the system SHALL take a screenshot of the screen as it then stood, including the camera image, with the note sheet absent from it.  
3. <a name="10.3"></a>The note sheet SHALL accept typed text and dictated text in one field; dictated text SHALL be editable before saving.  
4. <a name="10.4"></a>Dictation SHALL be transcribed on the phone only, and its audio SHALL NOT be stored.  
5. <a name="10.5"></a>WHEN dictation is first used, the system SHALL request microphone and speech access ([platform 3.4](../platform/requirements.md#3.4)) and SHALL download the speech language asset if the phone lacks it; this download and the requests to the model host ([estimation 15.3](../estimation/requirements.md#15.3)) are the only network requests developer mode makes.  
6. <a name="10.6"></a>WHILE speech access is denied or the language asset is unavailable, typed entry SHALL work and the sheet SHALL say why dictation is unavailable.  
7. <a name="10.7"></a>A saved note SHALL hold its creation time, the screen it was raised from (an entry sheet with its mode), the screenshot, the text exactly as entered and the build stamp.  
8. <a name="10.8"></a>A note raised from meal review, meal detail or a capture refusal SHALL also hold the identity of the meal or attempt, or, for a refusal made before the estimator ran, which has no attempt, the refusal's reason in its place, a copy of the estimate as then displayed, and an optional carbohydrate amount in whole grams from 0 to 999 that the developer states.  
9. <a name="10.9"></a>IF a note cannot be saved, THEN the sheet SHALL stay open with its text and SHALL say that the save failed.  
10. <a name="10.10"></a>Closing the note sheet, saved or not, SHALL leave the screen beneath as it was, with any input and any estimate in progress intact.  

### 11. Capture bundles

**User Story:** As the developer, I want every real capture kept in a form the Mac can re-run, so that a failure seen at the table can be reproduced at the desk.

**Acceptance Criteria:**

1. <a name="11.1"></a>WHILE developer mode and `Capture bundles` are on, the system SHALL write one bundle for each attempt, whether it ends in an estimate, a refusal or an error or is interrupted (11.10), and none for a capture that is cancelled, or that is refused before the estimator runs.  
2. <a name="11.2"></a>A bundle SHALL hold everything the estimator received for the attempt, each model's output, unless a model stage failed or the attempt was interrupted, and the build stamp, each model's source and version ([estimation 15.1](../estimation/requirements.md#15.1)), food-list version and food-database edition, so that 8.2 holds for it with no other file from the phone; one with no model output SHALL be replayable with models given (8.1).  
3. <a name="11.3"></a>A bundle SHALL carry the identity of its attempt and, where a meal was saved, of its meal.  
4. <a name="11.4"></a>A bundle SHALL NOT be changed or overwritten once written, and a partly written bundle SHALL never be visible to a pull.  
5. <a name="11.5"></a>Writing a bundle SHALL start only after the attempt's result is displayed or, from a kept input (11.10, 11.12), when the app next opens, and SHALL NOT cause the app to be terminated.  
6. <a name="11.6"></a>IF the phone has less than 1 GB of free storage, THEN the bundle SHALL NOT be written and the attempt's estimation-log entry SHALL record that it was skipped for storage.  
7. <a name="11.7"></a>A bundle SHALL NOT contain credentials ([platform 3.1](../platform/requirements.md#3.1)), glucose or insulin values.  
8. <a name="11.8"></a>WHILE developer mode and `Capture bundles` are on, the system SHALL store everything the estimator received for an attempt before any model starts for it. This **kept input** is not a bundle: it SHALL never be listed for a pull, and 11.6 and 11.7 SHALL apply to it as to a bundle.  
9. <a name="11.9"></a>The system SHALL remove an attempt's kept input once its bundle is written, once its bundle is recorded as skipped or switched off, or once the capture is cancelled; IF writing the bundle fails or the app ends during it, THEN the kept input SHALL stay until the app next opens.  
10. <a name="11.10"></a>WHEN the app opens and finds the kept input of an interrupted attempt, the system SHALL try once to write the attempt's bundle from it, SHALL write an estimation-log entry whose result is an error of kind `interrupted`, naming the estimation stage that had started last, and SHALL remove the kept input.  
11. <a name="11.11"></a>A kept input that is only partly written SHALL never be taken for a capture, and a failure to store one SHALL be logged and SHALL NOT stop or change the estimate.  
12. <a name="11.12"></a>WHEN the app opens and finds the kept input of an attempt whose estimation-log entry has no bundle because writing it failed, the system SHALL try once to write the bundle from it, SHALL leave the entry's result as it is, and SHALL remove the kept input.  

### 12. Estimation log

**User Story:** As the developer, I want a record of every attempt and what each stage did, so that I can see on the phone why an estimate came out as it did.

**Acceptance Criteria:**

1. <a name="12.1"></a>WHILE developer mode is on, the system SHALL write one estimation-log entry for each attempt that ends while the app runs and for each interrupted one whose input was kept (11.10).  
2. <a name="12.2"></a>An entry SHALL hold: the time; the attempt's identity and its meal's where one was saved; the result (estimate, refusal with its reason, or error with its description) and, where a remote model then supplied the estimate ([estimation 12.8](../estimation/requirements.md#12.8)), that it did; the capture path, the chosen method and each food's volume by every method worked out; the build stamp, each model's source and version, food-list version and food-database edition; the duration of each estimation stage; for the reconstruction model and the depth-completion model, whether it answered, failed, ran out of time or was not started, and how long it was waited for; for each detected food its class, volume before and after calibration, calibration factor, mass and carbohydrate; the surface used and its residual, the depth coverage, the factor of [estimation 4.12](../estimation/requirements.md#4.12), the reconstruction's own scale and its reliability value, the confidence factors and each photo's tilt deviation, as the estimate gives them ([estimation 8.2](../estimation/requirements.md#8.2)); and whether a bundle was written, skipped or switched off.  
3. <a name="12.3"></a>WHERE remote estimation ran for the attempt, the entry SHALL also hold the model tag, the outcome, the latency and, where the provider reports it, the cost.  
4. <a name="12.4"></a>An entry SHALL hold no image.  
5. <a name="12.5"></a>The Estimation log screen SHALL list entries newest first, each row showing the time, the result and, for an estimate, the carbohydrate total; with no entries it SHALL show an empty state titled `No estimates`.  
6. <a name="12.6"></a>WHEN a row is tapped, the system SHALL show every value the entry holds.  
7. <a name="12.7"></a>The Estimation log SHALL offer no editing and no deletion.  
8. <a name="12.8"></a>An entry SHALL hold the least memory the app had left while the estimate ran, where the phone reports it; an interrupted attempt's SHALL have none.  

### 13. Weighed mass

**User Story:** As the developer, I want to record what the foods I put on the scale actually weighed, without having to weigh the whole plate, so that the estimate can be judged against the scale.

**Acceptance Criteria:**

1. <a name="13.1"></a>WHILE developer mode is on, the meal's menu on meal review and on meal detail SHALL offer `Weighed mass`, opening a sheet that lists each of the meal's displayed foods once ([estimation 10.19](../estimation/requirements.md#10.19)), with an optional field for whole grams from 1 to 5,000.  
2. <a name="13.2"></a>In the sheet the developer SHALL be able to remove a listed food and to add any food from the food database. A complete record is the weighed truth of what was on the plate; a partial record is weighed truth only for the foods that have a mass.  
3. <a name="13.3"></a>The save control SHALL be disabled until at least one listed food has a mass; a food MAY be left without one.  
4. <a name="13.4"></a>Saving SHALL store one weighed record on the meal, at once from meal detail and from meal review as part of the write `Record` makes ([estimation 8.1](../estimation/requirements.md#8.1)), with `Retake` and `Discard` dropping it; the record SHALL hold each listed food and, for each that has a mass, its grams and its carbohydrate from the build's food database, with that database's edition and the time of entry.  
5. <a name="13.5"></a>WHEN the sheet is opened on a meal that has a weighed record, it SHALL open filled with that record, and saving SHALL replace it.  
6. <a name="13.6"></a>A change to a food's grams made on meal review or meal detail SHALL NOT create or change a weighed record.  

### 14. Benchmark

**User Story:** As the developer, I want to see on the phone how far estimates have been from the scale, so that I know how much to trust them today.

**Acceptance Criteria:**

1. <a name="14.1"></a>The Benchmark screen SHALL score every meal that has a complete weighed record, has an on-device carbohydrate total and was estimated with every model `bundled`, once for each method worked out for it: the estimate is the on-device carbohydrate total that method's volumes give, without corrections and without any remote answer, and the truth is the weighed record's carbohydrate total. A figure for the chosen method SHALL be marked as such.  
2. <a name="14.2"></a>For each capture path and method the screen SHALL show the number of scored meals, the mean absolute error in grams with its 95 % interval (± 1.96 standard errors), the mean absolute percentage error, and the share of meals within ± 10 g.  
3. <a name="14.3"></a>Beside every error figure the screen SHALL show the completion rate for that capture path and method: of the attempts in the estimation log on that path made with every model `bundled`, the share in which the method was worked out and could be chosen, with the number of attempts; an attempt the phone refused counts as not ended in one even where a remote model then supplied the estimate.  
4. <a name="14.4"></a>WHILE a capture path and method has fewer than two scored meals, its error figures SHALL be absent and its count SHALL still show.  
5. <a name="14.5"></a>A meal whose weighed carbohydrate is 0 g SHALL be left out of the mean absolute percentage error and counted in every other figure.  
6. <a name="14.6"></a>Below the figures the screen SHALL list the scored meals newest first, each with its date, estimated and weighed carbohydrate and the signed difference; a row SHALL open meal detail.  
7. <a name="14.7"></a>With no complete weighed record stored, the screen SHALL show an empty state titled `No weighed meals`.  
8. <a name="14.8"></a>The figures SHALL follow a weighed record being saved, replaced or deleted with no action from the developer.  
9. <a name="14.9"></a>The screen SHALL show the number of meals that have a partial weighed record; they SHALL NOT be scored.  
10. <a name="14.10"></a>For each capture path and confidence tier ([estimation 6.3](../estimation/requirements.md#6.3)), the screen SHALL show the number of scored meals estimated at that tier, the mean absolute error of their chosen method's total and the share within ± 10 g.  

### 15. Wired pull and corpus

**User Story:** As the developer, I want one command that brings what the phone collected to the Mac and files it where every tool finds it, so that field data is never copied by hand or lost.

**Acceptance Criteria:**

1. <a name="15.1"></a>The pull command SHALL copy from a phone connected by cable the notes with their screenshots, the spoken requests, a snapshot of the database and, when asked, the bundles; the app SHALL offer no other way for them to leave the phone.  
2. <a name="15.2"></a>IF developer mode is off on the phone, THEN the pull SHALL copy nothing and say so.  
3. <a name="15.3"></a>The pull SHALL add each capture to one corpus on the Mac, outside the repository, keyed by attempt identity, with an index recording for each capture its pull, result, capture path, the methods worked out and the chosen method, its side of the calibration split (7.6), build stamp, each model's source and version, food-database edition, the refusal's reason and whether a remote model supplied the estimate, whether it has a weighed record and whether that record is complete, and its use (`training`, `evaluation` or none).  
4. <a name="15.4"></a>The pull SHALL state the total size before copying and progress per file, SHALL verify each copied file against the phone's by checksum, and WHEN run again after an interruption SHALL copy only what is missing or failed verification.  
5. <a name="15.5"></a>IF the database snapshot cannot be copied or fails an integrity check, THEN the pull SHALL fail and SHALL add nothing to the corpus.  
6. <a name="15.6"></a>Running the pull twice with nothing new on the phone SHALL leave the corpus unchanged and report zero added.  
7. <a name="15.7"></a>The pull SHALL join notes, weighed records, log entries and bundles by attempt or meal identity only, never by time or food; an item it cannot join SHALL be kept and reported with a reason (`missing bundle`, `ambiguous meal`).  
8. <a name="15.8"></a>WHEN a meal has been deleted on the phone, the next pull SHALL remove from the corpus the capture of it and everything joined to it, and SHALL report each capture so removed; it SHALL remove no capture whose meal still exists and none that never had a meal. A corpus command SHALL remove a named capture and everything joined to it from the corpus.  
9. <a name="15.9"></a>WHEN asked, the pull SHALL remove from the phone those bundles whose corpus copy passed verification, and nothing else.  
10. <a name="15.10"></a>The derive command SHALL produce, from corpus captures that carry a relabel, a kept remote answer or a weighed record, training labels and calibration samples in the forms sections 3 and 7 read, each recording its capture and its label source: `user`, the remote model's identifier, or `weighed`. A partial weighed record SHALL yield samples only for the foods it weighs. A capture the phone refused whose meal was recorded from a remote answer SHALL yield labels like any other, each also recording the refusal's reason, so that training can be directed at the cases the phone failed on. Training SHALL be able to leave out labels by source. From each corpus capture with usable depth it SHALL also produce a reconstruction training pair (16.1): the top-down photo and the food's measured shape above the resting surface.  
11. <a name="15.11"></a>The notes report command SHALL list every note not linked to a meal or attempt, grouped by the screen it was raised from, with its text, time and screenshot. It SHALL also list the spoken requests, in the order [voice 7.3](../voice/requirements.md#7.3) gives.  
12. <a name="15.12"></a>WHEN a bundle has been written, the system SHALL publish what a pull may copy, so that a pull needs neither the app to leave the foreground nor a new launch.  

### 16. Shape models and the estimate order

**User Story:** As the developer, I want the models that give a food's shape trained, checked and bundled like the segmenter, and the estimate order built from weighed meals, so that the volume behind every estimate can be traced and improved.

**Acceptance Criteria:**

1. <a name="16.1"></a>The reconstruction training command SHALL train from pairs of a top-down photo and the food's measured shape above its resting surface, taken from datasets with overhead depth, from scanned meshes rendered from above, and from corpus captures (15.10); 3.1 to 3.6 SHALL apply to it as to the segmenter.  
2. <a name="16.2"></a>The reconstruction export command SHALL turn a checkpoint into the model file the app bundles, carrying the model version (3.2), the licence record (2.5) and the scale threshold (16.6), and SHALL report the size of the exported weights.  
3. <a name="16.3"></a>The export SHALL run a fixed reference image set through the exported model and through the checkpoint, SHALL fail unless the food volume of every reference image agrees to within 2 %, and SHALL write a report whether it passed or failed; 4.6 and 4.7 SHALL apply to the exported model.  
4. <a name="16.4"></a>The reconstruction evaluation command SHALL report, on held-out samples, the mean absolute and mean signed percentage error of food volume against measured volume, overall and for each food class with 20 or more samples, twice: with the model's own scale, and with the true scale applied.  
5. <a name="16.5"></a>5.2 to 5.4 SHALL apply to the reconstruction evaluation; all images of one plate or one scanned object SHALL fall on the same side of every split.  
6. <a name="16.6"></a>The scale threshold SHALL be the lowest reliability value at which, over corpus captures with usable depth that the model was not trained on, the exact one-sided 90 % upper confidence bound on the share of captures at or above it whose volume at the model's own scale differs by more than 20 % from their volume at depth's scale ([estimation 4.12](../estimation/requirements.md#4.12)) is 10 % or less. The evaluation SHALL report it with the number of captures and the share that reach it; with no such value the threshold SHALL be one no capture reaches.  
7. <a name="16.7"></a>The benchmark command SHALL report, over corpus captures with usable depth, the number of captures, the median of the factor of [estimation 4.12](../estimation/requirements.md#4.12), and the share of captures in which it lies within 10 % of 1.  
8. <a name="16.8"></a>The comparison of section 6 SHALL accept a candidate reconstruction model as it does a candidate segmenter.  
9. <a name="16.9"></a>The tooling MAY train a model that predicts mass, carbohydrate or nutrient density directly from the photo or the reconstruction; it SHALL be scored by the comparison of section 6 against the incumbent estimate, and SHALL NOT be bundled.  
10. <a name="16.10"></a>The order command SHALL build one estimate order for each capture path ([estimation 4.18](../estimation/requirements.md#4.18)) from the corpus, starting from the previous build's order for that path, or from the default order where there is none. Its entries SHALL be the methods the build carries, the blends of 16.14, and the two remote entries of each model 8.6 has scored; an entry not in the starting order SHALL join it at the end. An entry SHALL move above one ranked higher only when, on 30 or more weighed captures on that path kept out of calibration and scored by both, a one-sided paired sign-flip permutation test (10,000 flips, seed 0) of the mean difference in absolute carbohydrate error gives p < 0.05; otherwise the pair SHALL be `unresolved` and keep its place. The same corpus SHALL give the same orders.  
11. <a name="16.11"></a>The order command SHALL report, for each path and entry, its place, its number of scored captures and its error with the 95 % interval, and for each pair tested the number of shared captures, the mean difference, p, and whether the lower entry moved or the pair is `unresolved`; the bundling command SHALL place a named order in the build, with its blends' weights and its measured bounds (16.15), and the build SHALL print it.  
12. <a name="16.12"></a>Replay (8.1) SHALL work out every method a bundle allows, so that every method is scored on every weighed capture that allows it, whichever was chosen on the phone.  
13. <a name="16.13"></a>The depth-completion model ([estimation 4.20](../estimation/requirements.md#4.20)) SHALL be trained, exported and evaluated by the commands of 16.1 to 16.5 and compared by 16.8, from pairs of a top-down photo with coarse depth and the food's measured surface, with the scale threshold and the model's own scale left out; a published checkpoint MAY be exported and bundled without further training.  
14. <a name="16.14"></a>The order command MAY add blends as entries, each naming two or more methods with weights from 0 to 1 that sum to 1, fitted on weighed captures kept out of calibration; a blend's error on each capture SHALL be scored with weights fitted without that capture.  
15. <a name="16.15"></a>For each capture path and each entry scored on 9 or more weighed captures on that path kept out of calibration with an estimated total above 0 g, the order command SHALL ship with the order a measured bound: of the n ratios of absolute carbohydrate error to estimated total, the ⌈0.9 × (n + 1)⌉-th smallest. It SHALL report each bound with its n.  

### 17. Model host

**User Story:** As the developer, I want my Mac to run a model for the phone, so that an open-weight model or a checkpoint can be tried on real meals before it is exported.

**Acceptance Criteria:**

1. <a name="17.1"></a>The host command SHALL serve, on the Mac's local network, the reconstruction of a named checkpoint or open-weight model, and MAY serve a segmentation and the completed surface of a named depth-completion model, in answer to the request [estimation 15.3](../estimation/requirements.md#15.3) defines.  
2. <a name="17.2"></a>Each answer SHALL give the model's output in the form the bundled model gives it, with the model's name and version (3.2).  
3. <a name="17.3"></a>IF a served model has no licence record (2.5), THEN the host SHALL print that it has none and SHALL still serve it.  
4. <a name="17.4"></a>The host SHALL keep nothing it receives and SHALL answer only while the command runs.  
5. <a name="17.5"></a>An attempt in which any model's source was `host` SHALL be kept in the corpus with that source and SHALL be left out of the phone's Benchmark (14.1, 14.3); replay (8.1) SHALL be able to run it with any model.  

### 18. Phone runner

**User Story:** As the developer, I want one command that runs a model file on my phone and says whether it fits, how long it takes and whether it answers as it does on the Mac, so that a model can be tried without building the app.

**Acceptance Criteria:**

1. <a name="18.1"></a>The phone-run command SHALL run a named model file on the phone, as the app runs its segmenter, reconstruction model or depth-completion model, on the top-down photo and depth of a named corpus capture, without building Medata or the runner. It SHALL take the compute units, the number of predictions and a time limit, by default the units the app uses, one prediction and 600 seconds.  
2. <a name="18.2"></a>The model SHALL run in an app of its own, the **runner**, which one command installs, which reads and changes nothing of Medata's, and which no build of Medata contains.  
3. <a name="18.3"></a>The runner SHALL have the memory limit Medata has, unless it is installed with the larger one iOS offers.  
4. <a name="18.4"></a>WHEN a model file of the same content has been copied to the runner before, the command SHALL NOT copy it again.  
5. <a name="18.5"></a>WHEN a run is over, however it ended, the command SHALL remove its capture and its results from the phone or, where the phone cannot be reached, at the next run; the model SHALL stay until the command is asked to remove every model.  
6. <a name="18.6"></a>The runner SHALL keep the screen on and SHALL record each stage of the run before it begins, the load and each prediction also as it ends, and the end of the run, so that what was recorded outlasts the runner being ended.  
7. <a name="18.7"></a>As far as the run got, the command SHALL report the time the model took to load, the time of each prediction, the most memory the runner held, the memory it had left at the start and the least it had left, the last two labelled as measured with the camera off. It SHALL also report what makes two runs comparable: the model file's checksum, the units, the capture, the runner's build stamp and whether it has the larger memory limit, the phone's model and iOS version, its thermal state at the start and at the end, and whether the runner had loaded the same model file on the same units before.  
8. <a name="18.8"></a>The command SHALL run the same model on the same capture on the Mac, on the CPU unless other compute units are named, and SHALL report the largest and the mean difference between the two outputs, with the units on each side, as the difference between two devices and their units and not as an error of the phone. For the segmenter it SHALL also report the share of pixels given the same class. For a shape model, WHERE the capture's bundle holds its foods and usable depth, it SHALL also report each food's volume from each output.  
9. <a name="18.9"></a>IF a run is not done, THEN the command SHALL exit with an error that names the stage that was under way and why it ended: the model's error, the time limit, or the runner being ended, with the reason, and the memory size where memory was the reason, from the phone's own report of it. Where the phone has no such report the command SHALL say that the reason is unknown.  
10. <a name="18.10"></a>The report of every run, done or not, SHALL be kept with the corpus, none in place of another, and removed with its capture (15.8). The command SHALL end with one row for each run kept for that capture: the model, the units, that it was done or why it ended, the load time and whether it was the first load, the prediction time, the most memory held, the least left and the difference from the Mac.  
11. <a name="18.11"></a>One command SHALL install a second copy of Medata on the phone, the **trial copy**, with a name, identifiers and link scheme of its own, and run on it, with the bundled models, estimates of the photo, depth and lens of a named capture: several one after another, then one during which the app is ended, and the launch after it. It SHALL need nobody at the phone once the trial copy has access to the camera, SHALL run with the camera on or, where asked, without it, and SHALL read and change nothing of Medata's.  
12. <a name="18.12"></a>The command SHALL copy the trial copy's estimation log and bundles to a folder of their own on the Mac and SHALL print, for each estimate, how each shape model ended and its time, the least memory left and the total. It SHALL exit with an error where an estimate did not complete, a model gave no answer, an entry lacks one of these, the ended estimate has no `interrupted` entry and bundle (11.10), or a bundle does not replay to its recorded total (8.2).


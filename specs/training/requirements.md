# Training — Requirements

## Introduction

Training is everything that produces or judges what the estimator ships: the datasets and their licences, segmenter training and export, calibration, the food-database build, the weighed benchmark, and the developer field loop that turns everyday use of the phone into evidence. It runs on the developer's Mac and, on the phone, only while developer mode is on. It exists so that every model and database in a build can be traced to its sources and can be compared against weighed meals with what it would replace.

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
- How training runs, reviews and sign-offs are carried out; that is `AGENTS.md`.

## Requirements

An **attempt** is one run of the estimator on one capture, whether it ends in an estimate, a refusal or an error. The **incumbent** is the model, calibration or food database in the current build. A weighed record is **complete** when every food it lists has a mass and **partial** otherwise (section 13); a **weighed capture** is one whose meal has a complete weighed record. Sections 1 to 8 are tooling on the Mac; sections 9 to 15 are the phone in developer mode and the path from it to the Mac.

### 1. Measurement rules

**User Story:** As the developer, I want every accuracy figure to rest on measured truth only, so that a figure means the same thing wherever it is reported.

**Acceptance Criteria:**

1. <a name="1.1"></a>Accuracy SHALL be computed only against weighed truth (section 13). An amount stated in a note, a correction or a dataset's label SHALL NOT be reported as accuracy.  
2. <a name="1.2"></a>A sample without truth SHALL be left out of every metric; its error SHALL be absent, not zero.  
3. <a name="1.3"></a>Every reported metric SHALL state the number of samples it was computed from, and a verdict SHALL be given only from two or more scored samples; with fewer it is `not measured`.  
4. <a name="1.4"></a>A tool that processes many inputs SHALL skip an input it cannot use, continue with the rest, and report the count of skips for each reason, including reasons with a count of zero.  
5. <a name="1.5"></a>An attempt made with the stub segmenter ([platform 4.2](../platform/requirements.md#4.2)) SHALL be left out of every accuracy figure, calibration fit and training output, on the phone and on the Mac.  

### 2. Datasets and licence records

**User Story:** As the developer, I want every dataset's origin and licence recorded and carried into what is built from it, so that About can attribute exactly what the build contains.

**Acceptance Criteria:**

1. <a name="2.1"></a>Each dataset the tooling reads SHALL have a description stating its source address, checksum, licence, attribution text, sample count and class list; a tool SHALL refuse a dataset with no description or with a checksum that does not match.  
2. <a name="2.2"></a>A tool that reads a dataset SHALL refuse it when its class list differs from the one the tool was asked to use.  
3. <a name="2.3"></a>Classes of a source dataset SHALL be mapped to the estimator's food list ([estimation](../estimation/)) by a versioned mapping; a source class with no mapping SHALL become the unknown-food class.  
4. <a name="2.4"></a>Licences SHALL be ordered from least to most strict: Apache 2.0, Open Government Licence v3, CC BY 4.0, CC BY-NC 4.0. A dataset or starting weights under any other licence SHALL be accepted, recorded under the licence's own name, and treated as stricter than every licence in the order.  
5. <a name="2.5"></a>Every trained model, calibration and food database SHALL record each dataset and set of starting weights it derives from, with its licence and attribution text, and the strictest licence among them.  
6. <a name="2.6"></a>The model and the food database in a build SHALL each carry the record of 2.5 in a form the app reads ([platform 8.4](../platform/requirements.md#8.4)); a food database's record SHALL include that of the calibration built into it.  
7. <a name="2.7"></a>IF a model or food database has no licence record, THEN the bundling command SHALL bundle it, SHALL print that it has none, and SHALL give it a record that says only `licence not recorded`.  

### 3. Training

**User Story:** As the developer, I want a training run that survives interruption and records what produced it, so that a model can be reproduced and compared.

**Acceptance Criteria:**

1. <a name="3.1"></a>The training command SHALL produce a checkpoint and a lineage record holding the checkpoint's checksum, each dataset's version and licence, the mapping version, the split seed, the training settings, the code commit and the evaluation figures of section 5.  
2. <a name="3.2"></a>The model version SHALL be the first 12 hexadecimal digits of the checkpoint's SHA-256.  
3. <a name="3.3"></a>WHEN an interrupted run is resumed, training SHALL continue from the last completed epoch, and the lineage SHALL record the epoch it resumed from.  
4. <a name="3.4"></a>IF a resume is asked for with a class list, mapping version, input size, learning rate or batch size different from the interrupted run's, THEN the command SHALL exit with an error naming the difference and SHALL train nothing.  
5. <a name="3.5"></a>IF an interrupted run's state exists and resume was not asked for, THEN the command SHALL refuse to start.  
6. <a name="3.6"></a>Two runs with the same lineage inputs SHALL give evaluation figures that differ by no more than the run-to-run tolerance stated in the evaluation set's description.  

### 4. Export and bundling

**User Story:** As the developer, I want a model refused before it reaches a build when it is too large or no longer agrees with what was trained, so that the phone runs the model that was evaluated.

**Acceptance Criteria:**

1. <a name="4.1"></a>The export command SHALL turn a checkpoint into the model file the app bundles, carrying the model version, the food-list version and the licence record (2.5).  
2. <a name="4.2"></a>IF the exported model's weights exceed 24 MiB at 16-bit precision, THEN the export SHALL fail.  
3. <a name="4.3"></a>IF the exported model's number of output classes differs from the estimator's food list, THEN the export SHALL fail.  
4. <a name="4.4"></a>The export SHALL run a fixed reference image set through the exported model and through the checkpoint, and SHALL fail unless the two agree on the class of more than 99 % of pixels with a maximum absolute difference in class score below 0.5.  
5. <a name="4.5"></a>The export SHALL write a report of the figures of 4.2 to 4.4, whether it passed or failed.  
6. <a name="4.6"></a>One bundling command SHALL place a named exported model in the build; it SHALL refuse a model with no passing export report.  
7. <a name="4.7"></a>A build SHALL print the version of the model it bundles.  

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

**User Story:** As the developer, I want each food class's volume-to-mass correction fitted from measured portions and labelled with how far it can be trusted, so that the app can say which estimates are calibrated.

**Acceptance Criteria:**

1. <a name="7.1"></a>The calibration command SHALL produce, for each food class, a calibration factor with a status of `calibrated` or `uncalibrated`, the number of samples, the standard error, the datasets that contributed and whether it is device-verified (7.7).  
2. <a name="7.2"></a>Every volume used in a fit SHALL come from the estimator the phone runs, applied to the sample's capture data, with the densities of the food database being built; a dataset's own stated volume SHALL NOT be used.  
3. <a name="7.3"></a>For samples in which one food class holds the carbohydrate, the factor SHALL be `exp(mean(ln(C / (V × ρ × κ / 100))))`, where `C` is the sample's true carbohydrate in g, `V` the estimated volume in cm³, `ρ` the class density in g/cm³ and `κ` its carbohydrate in g per 100 g.  
4. <a name="7.4"></a>Samples with several classes SHALL be fitted jointly by least squares over the classes present, with each `uncalibrated` class held at 1.  
5. <a name="7.5"></a>A class SHALL be `calibrated` only with 30 or more samples, each counted by the class's share of the sample's carbohydrate, and a relative standard error of 0.15 or less; every other class SHALL be `uncalibrated` with a factor of 1.  
6. <a name="7.6"></a>Samples used to fit SHALL be disjoint from samples used to report accuracy, split by a fixed seed; a dataset's published test split SHALL never be fitted on.  
7. <a name="7.7"></a>A `calibrated` class SHALL be marked device-verified only when five or more weighed captures from the corpus contain it and the factor fitted from those captures alone lies within two standard errors of the class's factor.  
8. <a name="7.8"></a>The calibration SHALL record, per class, the density used in the fit; the food-database command SHALL set to `uncalibrated` any class whose recorded density differs from the database's and SHALL report it.  
9. <a name="7.9"></a>One food-database command SHALL build the bundled food database from its source tables and, optionally, a calibration, recording an edition, the source tables' versions, the calibration's lineage and the licence record (2.5).  
10. <a name="7.10"></a>The same inputs SHALL give a byte-identical food database and the same edition.  
11. <a name="7.11"></a>IF the food database's food list differs from the estimator's, or a calibration is given whose lineage is incomplete, THEN the food-database command SHALL fail.  

### 8. Replay and the benchmark on the Mac

**User Story:** As the developer, I want to re-run any capture from the phone on the Mac with any model or database, so that a change is judged on real meals before it ships.

**Acceptance Criteria:**

1. <a name="8.1"></a>The replay command SHALL run a bundle through the same estimator the phone runs and report every quantity the estimation log records (section 12), with the model, calibration and food database it was given or, by default, those the bundle names.  
2. <a name="8.2"></a>Replaying a bundle with the model, calibration and food database it names SHALL give the carbohydrate total the phone recorded to within 1 g; the replay SHALL report the difference for every capture and list each larger one as a mismatch.  
3. <a name="8.3"></a>Each replay SHALL report a status: `replayed`, `missing bundle`, `not replayable` or `no estimate`.  
4. <a name="8.4"></a>The benchmark command SHALL report, over the corpus's weighed captures and separately for each capture path, the figures of 14.2 and 14.3, computed the same way as on the phone.  
5. <a name="8.5"></a>The benchmark command SHALL score only weighed captures; a capture with a partial weighed record, or with a stated amount and no weighed record, SHALL be listed as skipped.  
6. <a name="8.6"></a>The remote-scoring command SHALL send corpus captures to one named remote model with the request the phone sends ([estimation](../estimation/)) and report: carbohydrate error on weighed captures and the share of user-relabelled foods it named correctly, each beside the on-device figure for the same captures; the share of invalid answers; median latency; and cost per call where the provider reports it.  
7. <a name="8.7"></a>The remote-scoring report SHALL state `eligible` when the model's mean absolute carbohydrate error is no greater than the on-device figure on the same captures, `not eligible` when it is greater, and `not measured` under 1.3.  
8. <a name="8.8"></a>A remote answer SHALL be kept with its request; scoring the same capture with the same model and request again SHALL make no new call.  
9. <a name="8.9"></a>The remote-scoring command SHALL read provider credentials from the Mac's environment and SHALL NOT write them to any report, record or the corpus.  

### 9. Developer settings

**User Story:** As the developer, I want to see what developer mode is collecting and to stop the largest part of it, so that the phone's storage stays under my control.

**Acceptance Criteria:**

1. <a name="9.1"></a>What developer mode collects ([platform 4.7](../platform/requirements.md#4.7), [4.8](../platform/requirements.md#4.8)) SHALL be: notes with their screenshots, capture bundles, estimation-log entries and weighed records.  
2. <a name="9.2"></a>WHILE developer mode is on, the Developer screen SHALL offer a `Capture bundles` switch, on by default and kept between launches; WHILE it is off, no bundle SHALL be written and everything else SHALL still be collected.  
3. <a name="9.3"></a>The Developer screen SHALL show, beside the total size, the count and size of each kind in 9.1.  
4. <a name="9.4"></a>Deleting what developer mode collected SHALL remove everything in 9.1 and SHALL NOT remove any event, meal artefact, preset or setting.  
5. <a name="9.5"></a>WHEN a meal is deleted ([records 10.8](../records/requirements.md#10.8)), the system SHALL delete from the phone its bundle, its estimation-log entry, its weighed record and every note linked to it, with their screenshots.  
6. <a name="9.6"></a>A failure to write anything in 9.1 SHALL be logged and SHALL NOT show an error on, or change, the surface it was collected from, except as 10.9 states for a note the developer is saving.  

### 10. Notes

**User Story:** As the developer, I want to jot down what I see the moment I see it, on whatever screen I am on, so that an observation is not lost by the time I am at the Mac.

**Acceptance Criteria:**

1. <a name="10.1"></a>WHILE developer mode is on, a note affordance SHALL be reachable on every screen, including the capture surface and every sheet, and SHALL open the note sheet over that screen without closing or changing it.  
2. <a name="10.2"></a>WHEN the affordance is used, the system SHALL take a screenshot of the screen as it then stood, including the camera image, with the note sheet absent from it.  
3. <a name="10.3"></a>The note sheet SHALL accept typed text and dictated text in one field; dictated text SHALL be editable before saving.  
4. <a name="10.4"></a>Dictation SHALL be transcribed on the phone only, and its audio SHALL NOT be stored.  
5. <a name="10.5"></a>WHEN dictation is first used, the system SHALL request microphone and speech access ([platform 3.4](../platform/requirements.md#3.4)) and SHALL download the speech language asset if the phone lacks it; this download is the only network request developer mode makes.  
6. <a name="10.6"></a>WHILE speech access is denied or the language asset is unavailable, typed entry SHALL work and the sheet SHALL say why dictation is unavailable.  
7. <a name="10.7"></a>A saved note SHALL hold its creation time, the screen it was raised from (an entry sheet with its mode), the screenshot, the text exactly as entered and the build stamp.  
8. <a name="10.8"></a>A note raised from meal review, meal detail or a capture refusal SHALL also hold the identity of the meal or attempt, or, for a refusal made before the estimator ran, which has no attempt, the refusal's reason in its place, a copy of the estimate as then displayed, and an optional carbohydrate amount in whole grams from 0 to 999 that the developer states.  
9. <a name="10.9"></a>IF a note cannot be saved, THEN the sheet SHALL stay open with its text and SHALL say that the save failed.  
10. <a name="10.10"></a>Closing the note sheet, saved or not, SHALL leave the screen beneath as it was, with any input and any estimate in progress intact.  

### 11. Capture bundles

**User Story:** As the developer, I want every real capture kept in a form the Mac can re-run, so that a failure seen at the table can be reproduced at the desk.

**Acceptance Criteria:**

1. <a name="11.1"></a>WHILE developer mode and `Capture bundles` are on, the system SHALL write one bundle for each attempt, whether it ends in an estimate, a refusal or an error, and none for a capture that is cancelled or refused before the estimator runs.  
2. <a name="11.2"></a>A bundle SHALL hold everything the estimator received for the attempt, the segmenter's output, and the build stamp, segmenter source, food-list version and food-database edition, so that 8.2 holds for it with no other file from the phone.  
3. <a name="11.3"></a>A bundle SHALL carry the identity of its attempt and, where a meal was saved, of its meal.  
4. <a name="11.4"></a>A bundle SHALL NOT be changed or overwritten once written, and a partly written bundle SHALL never be visible to a pull.  
5. <a name="11.5"></a>Writing a bundle SHALL start only after the attempt's result is displayed and SHALL NOT cause the app to be terminated.  
6. <a name="11.6"></a>IF the phone has less than 1 GB of free storage, THEN the bundle SHALL NOT be written and the attempt's estimation-log entry SHALL record that it was skipped for storage.  
7. <a name="11.7"></a>A bundle SHALL NOT contain credentials ([platform 3.1](../platform/requirements.md#3.1)), glucose or insulin values.  

### 12. Estimation log

**User Story:** As the developer, I want a record of every attempt and what each stage did, so that I can see on the phone why an estimate came out as it did.

**Acceptance Criteria:**

1. <a name="12.1"></a>WHILE developer mode is on, the system SHALL write one estimation-log entry for each attempt.  
2. <a name="12.2"></a>An entry SHALL hold: the time; the attempt's identity and its meal's where one was saved; the result (estimate, refusal with its reason, or error with its description) and, where a remote model then supplied the estimate ([estimation 12.8](../estimation/requirements.md#12.8)), that it did; the capture path; the build stamp, segmenter source, food-list version and food-database edition; the duration of each estimation stage; for each detected food its class, volume before and after calibration, calibration factor, mass and carbohydrate; the surface used and its residual, the depth coverage, the confidence factors and each photo's tilt deviation, as the estimate gives them ([estimation 8.2](../estimation/requirements.md#8.2)); and whether a bundle was written, skipped or switched off.  
3. <a name="12.3"></a>WHERE remote estimation ran for the attempt, the entry SHALL also hold the model tag, the outcome, the latency and, where the provider reports it, the cost.  
4. <a name="12.4"></a>An entry SHALL hold no image.  
5. <a name="12.5"></a>The Estimation log screen SHALL list entries newest first, each row showing the time, the result and, for an estimate, the carbohydrate total; with no entries it SHALL show an empty state titled `No estimates`.  
6. <a name="12.6"></a>WHEN a row is tapped, the system SHALL show every value the entry holds.  
7. <a name="12.7"></a>The Estimation log SHALL offer no editing and no deletion.  

### 13. Weighed mass

**User Story:** As the developer, I want to record what the foods I put on the scale actually weighed, without having to weigh the whole plate, so that the estimate can be judged against the scale.

**Acceptance Criteria:**

1. <a name="13.1"></a>WHILE developer mode is on, the meal's menu on meal review and on meal detail SHALL offer `Weighed mass`, opening a sheet that lists the meal's displayed foods, each with an optional field for whole grams from 1 to 5,000.  
2. <a name="13.2"></a>In the sheet the developer SHALL be able to remove a listed food and to add any food from the food database. A complete record is the weighed truth of what was on the plate; a partial record is weighed truth only for the foods that have a mass.  
3. <a name="13.3"></a>The save control SHALL be disabled until at least one listed food has a mass; a food MAY be left without one.  
4. <a name="13.4"></a>Saving SHALL store one weighed record on the meal, at once from meal detail and from meal review as part of the write `Record` makes ([estimation 8.1](../estimation/requirements.md#8.1)), with `Retake` and `Discard` dropping it; the record SHALL hold each listed food and, for each that has a mass, its grams and its carbohydrate from the build's food database, with that database's edition and the time of entry.  
5. <a name="13.5"></a>WHEN the sheet is opened on a meal that has a weighed record, it SHALL open filled with that record, and saving SHALL replace it.  
6. <a name="13.6"></a>A change to a food's grams made on meal review or meal detail SHALL NOT create or change a weighed record.  

### 14. Benchmark

**User Story:** As the developer, I want to see on the phone how far estimates have been from the scale, so that I know how much to trust them today.

**Acceptance Criteria:**

1. <a name="14.1"></a>The Benchmark screen SHALL score every meal that has a complete weighed record, has an on-device carbohydrate total and was not estimated with the stub segmenter, taking as the estimate the meal's original on-device carbohydrate total, without corrections and without any remote answer, and as truth the weighed record's carbohydrate total.  
2. <a name="14.2"></a>For each capture path the screen SHALL show the number of scored meals, the mean absolute error in grams with its 95 % interval (± 1.96 standard errors), the mean absolute percentage error, and the share of meals within ± 10 g.  
3. <a name="14.3"></a>Beside every error figure the screen SHALL show the completion rate for that capture path: of the attempts in the estimation log not made with the stub segmenter, the share that ended in an on-device estimate, with the number of attempts; an attempt the phone refused counts as not ended in one even where a remote model then supplied the estimate.  
4. <a name="14.4"></a>WHILE a capture path has fewer than two scored meals, its error figures SHALL be absent and its count SHALL still show.  
5. <a name="14.5"></a>A meal whose weighed carbohydrate is 0 g SHALL be left out of the mean absolute percentage error and counted in every other figure.  
6. <a name="14.6"></a>Below the figures the screen SHALL list the scored meals newest first, each with its date, estimated and weighed carbohydrate and the signed difference; a row SHALL open meal detail.  
7. <a name="14.7"></a>With no complete weighed record stored, the screen SHALL show an empty state titled `No weighed meals`.  
8. <a name="14.8"></a>The figures SHALL follow a weighed record being saved, replaced or deleted with no action from the developer.  
9. <a name="14.9"></a>The screen SHALL show the number of meals that have a partial weighed record; they SHALL NOT be scored.  

### 15. Wired pull and corpus

**User Story:** As the developer, I want one command that brings what the phone collected to the Mac and files it where every tool finds it, so that field data is never copied by hand or lost.

**Acceptance Criteria:**

1. <a name="15.1"></a>The pull command SHALL copy from a phone connected by cable the notes with their screenshots, a snapshot of the database and, when asked, the bundles; the app SHALL offer no other way for them to leave the phone.  
2. <a name="15.2"></a>IF developer mode is off on the phone, THEN the pull SHALL copy nothing and say so.  
3. <a name="15.3"></a>The pull SHALL add each capture to one corpus on the Mac, outside the repository, keyed by attempt identity, with an index recording for each capture its pull, result, capture path, build stamp, model version, food-database edition, the refusal's reason and whether a remote model supplied the estimate, whether it has a weighed record and whether that record is complete, and its use (`training`, `evaluation` or none).  
4. <a name="15.4"></a>The pull SHALL state the total size before copying and progress per file, SHALL verify each copied file against the phone's by checksum, and WHEN run again after an interruption SHALL copy only what is missing or failed verification.  
5. <a name="15.5"></a>IF the database snapshot cannot be copied or fails an integrity check, THEN the pull SHALL fail and SHALL add nothing to the corpus.  
6. <a name="15.6"></a>Running the pull twice with nothing new on the phone SHALL leave the corpus unchanged and report zero added.  
7. <a name="15.7"></a>The pull SHALL join notes, weighed records, log entries and bundles by attempt or meal identity only, never by time or food; an item it cannot join SHALL be kept and reported with a reason (`missing bundle`, `ambiguous meal`).  
8. <a name="15.8"></a>WHEN a meal has been deleted on the phone, the next pull SHALL remove from the corpus the capture of it and everything joined to it, and SHALL report each capture so removed; it SHALL remove no capture whose meal still exists and none that never had a meal. A corpus command SHALL remove a named capture and everything joined to it from the corpus.  
9. <a name="15.9"></a>WHEN asked, the pull SHALL remove from the phone those bundles whose corpus copy passed verification, and nothing else.  
10. <a name="15.10"></a>The derive command SHALL produce, from corpus captures that carry a relabel, a kept remote answer or a weighed record, training labels and calibration samples in the forms sections 3 and 7 read, each recording its capture and its label source: `user`, the remote model's identifier, or `weighed`. A partial weighed record SHALL yield samples only for the foods it weighs. A capture the phone refused whose meal was recorded from a remote answer SHALL yield labels like any other, each also recording the refusal's reason, so that training can be directed at the cases the phone failed on. Training SHALL be able to leave out labels by source.  
11. <a name="15.11"></a>The notes report command SHALL list every note not linked to a meal or attempt, grouped by the screen it was raised from, with its text, time and screenshot.  

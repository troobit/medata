# Estimation — Requirements

## Introduction

Estimation turns one or two photos of a meal into a carbohydrate figure: the capture surface takes the photos, the phone works out each food's volume in every way the capture allows and looks up its density and composition, and the review lets the user correct the result before recording it. It owns the meal record, the corrections stored beside it, meal detail, and the optional request to a remote vision model on the user's own account. It exists so that a meal costs two touches to record and the figure can be checked against the photo it came from.

## Non-Goals

- Estimating a photo from the photo library, and saving meal photos to it; every estimate comes from the live camera.
- A meal spread over more than one capture, and choosing the capture path automatically.
- Editing a food's outline (brush, lasso, grow or shrink); a wrong outline is absorbed by correcting the amount.
- Per-food confidence, scores or percentages on any surface, and a confidence indicator apart from the suggested dose ([dosing](../dosing/)).
- Showing protein, fibre or energy on any surface, and fat anywhere but the mass line (9.1); they are stored with the meal only.
- A user-edited food database, user-defined foods or user-defined servings.
- Changing a meal's time.
- Keeping an estimate that was not recorded, including one lost because the app was terminated during the review.
- Re-estimating a recorded meal, or changing any model, density or calibration factor on the device from the user's corrections.
- Recognising a glass, can or other vessel to assume a liquid's volume.
- Alcohol for a meal, beer and wine included; alcohol is recorded on an intake or a quick-add preset ([records 3.2](../records/requirements.md#3.2), [records 4.1](../records/requirements.md#4.1)).
- Limits, caching, retries or cost display for remote requests; using a remote answer that arrives after its timeout.
- A scale object other than a card (4.15), a card in 1-view, and reading or keeping anything printed on a card.
- A video sweep around the plate, and any capture of more than two photos.
- Working out mass or carbohydrate by a model that predicts them directly; they come from volume, density and composition (section 5).
- Choosing which method's figure is shown by any rule but the estimate order (4.18), and changing that order on the phone by anything but the user's own setting (13.12).
- A limit on the size of a bundled model; a model is bounded by the time it takes (14.3, 14.6) and the memory the phone allows the app (14.4).
- A flash, the front camera, and pinch or tap gestures on the camera preview.
- The suggested dose and its working ([dosing](../dosing/)).
- Weighed-mass entry, notes, capture bundles, the estimation log, the benchmark, the model host that runs on the Mac, and how the models, the calibration factors and the food database are produced ([training](../training/)).
- The preset that `Save as quick-add` creates ([records 4.7](../records/requirements.md#4.7)), and the Records and Graph rows themselves ([records 9.1](../records/requirements.md#9.1), [records 11.12](../records/requirements.md#11.12)).

## Requirements

Terms used below: the **top-down** photo is taken from above the food (target tilt 0°) and the **oblique** photo from the side (target tilt 25°). The **1-view** path is one top-down photo; the **2-view** path is a top-down photo then an oblique one. The **reconstruction** is the three-dimensional shape of the food above the resting surface that the bundled reconstruction model makes from the top-down photo alone (4.1). The **resting surface** is what the food sits on: the plate, board or tray, or the table only where food sits directly on it. **Depth** is what a phone's depth sensor measures; a phone may have none, and depth is **usable** for a capture as 4.11 defines. The **completed surface** is the food's upper surface that the bundled depth-completion model makes from the top-down photo and depth together (4.20). The **card** is the scale object of 4.15. A **method** is one way of getting a food's volume from a capture (4.10), and the **chosen method** is the one whose figures the estimate shows (4.17). A meal is **recorded** when `Record` has written it (8.1); until then it is an estimate.

### 1. Capture surface

**User Story:** As a user, I want a camera that shows me only what affects the measurement, so that I can frame the plate and shoot without reading.

**Acceptance Criteria:**

1. <a name="1.1"></a>The capture surface SHALL offer a path control `1-VIEW | 2-VIEW`; the choice SHALL be kept between launches and SHALL be 1-view when the app is first used.  
2. <a name="1.2"></a>A torch toggle SHALL light the scene continuously while on; it SHALL be off whenever the surface opens and SHALL stay as set through both photos of a 2-view capture.  
3. <a name="1.3"></a>A level SHALL show which way and how far the phone is tilted from the current photo's target (0° or 25°), forward, back, left, right or any mix of these, in one state within 5° of the target and another beyond it; it SHALL gate nothing.  
4. <a name="1.4"></a>A telemetry line SHALL always show the live tilt in degrees to one decimal and the distance from the camera to the food in whole centimetres.  
5. <a name="1.5"></a>The distance SHALL be measured to the food in view, not to the centre of the frame.  
6. <a name="1.6"></a>WHILE the camera's position tracking is not yet established the surface SHALL show `Initialising`, and WHILE it is lost `hold steady`; one status SHALL show at a time, in the priority [capture.md](../platform/visual/pages/capture.md) lists.  
7. <a name="1.7"></a>WHILE camera access is denied ([platform 3.6](../platform/requirements.md#3.6)), the surface SHALL show `Camera access denied` with a route to system settings, the shutter, path control and torch SHALL be disabled, and `Close` SHALL stay usable.  
8. <a name="1.8"></a>The camera SHALL run only while the capture surface is presented and the app is in the foreground, and SHALL stop within 200 ms of either ending; returning to the surface SHALL restore the live preview without a relaunch.  
9. <a name="1.9"></a>WHEN the capture surface is presented before the app is in the foreground, as from a link or a launcher, the camera SHALL start once the app is in the foreground.  

### 2. Shutter and capture sequence

**User Story:** As a user, I want the shutter to fire only when the photo can be measured, so that I do not wait for an estimate that was never going to work.

**Acceptance Criteria:**

1. <a name="2.1"></a>The surface SHALL have one shutter, enabled only WHILE every condition in the table below holds; a capture SHALL NOT start by any route while one fails.  
2. <a name="2.2"></a>WHEN the disabled shutter is tapped, the system SHALL play a warning haptic, show for 1.5 seconds the chip of the first failing condition as [capture.md](../platform/visual/pages/capture.md) words it, and change nothing else.  
3. <a name="2.3"></a>A tap while a photo is being taken or an estimate is running SHALL be ignored; a double tap SHALL take at most one photo.  
4. <a name="2.4"></a>In 2-view the surface SHALL name the photo it is waiting for, top-down first, SHALL move to the oblique only after the top-down has been taken, and SHALL then show a thumbnail of the top-down photo.  
5. <a name="2.5"></a>WHEN the last photo of a capture is taken, the surface SHALL show the photo or photos blurred and dimmed with the loading mark ([platform 9.6](../platform/requirements.md#9.6)) and `Estimating`, with every control but `Close` hidden; WHILE the estimate runs the surface SHALL name the step in progress as [capture.md](../platform/visual/pages/capture.md) words it, so that a wait is seen to be moving.  
6. <a name="2.6"></a>WHEN the estimate succeeds, the review (section 9) SHALL open with no interaction.  
7. <a name="2.7"></a>IF the surface is closed or the app leaves the foreground while an estimate is running, THEN the estimate SHALL be abandoned and the surface SHALL next show the live camera.  
8. <a name="2.8"></a>For every shutter tap the system SHALL log one line saying that it fired or which condition blocked it, and for each stage of the estimate that follows one line at its start and one at its end with its duration in milliseconds, within [platform 2.5](../platform/requirements.md#2.5) and [platform 5.3](../platform/requirements.md#5.3).  
9. <a name="2.9"></a>WHILE an estimate is running, the system SHALL keep the screen from locking by itself.  

| Condition | Applies |
| --- | --- |
| Position tracking is established | always |
| No photo is being taken and no estimate is running | always |
| The food is 25 to 50 cm from the camera | always |
| Food was seen in the live view within the last 750 ms | top-down photo |
| Tilt is within ±15° of 25° | oblique photo |
| A card was seen in the live view within the last 750 ms | top-down photo of a 2-view capture, on a phone with no depth sensor |

The tilt of the top-down photo does not gate the shutter.

### 3. Detected foods

**User Story:** As a user, I want the app to find and name the foods on my plate, so that I only correct what it got wrong.

**Acceptance Criteria:**

1. <a name="3.1"></a>The bundled segmenter SHALL assign every pixel of each photo to one food in the food list, to `Unknown food`, to unsupported liquid, or to background.  
2. <a name="3.2"></a>The food list SHALL hold the 93 solid foods white rice, brown rice, pasta, white bread, wholemeal bread, boiled potato, mashed potato, chips, chicken, beef, pork, white fish, egg, cheese, salad leaves, broccoli, carrot, peas, baked beans, lentils, apple, banana, tomato, mixed vegetables, cereal, breaded chicken, cordon bleu, breaded fish, salmon, prawns, sausages, bacon, ham, salami, tofu, yoghurt, hummus, avocado, strawberries, blueberries, raspberries, grapes, orange, pear, kiwi, melon, mango, pineapple, peach, plum, cherries, fruit salad, lemon, green beans, cucumber, pepper, onion, mushrooms, courgette, aubergine, cauliflower, cabbage, sweetcorn, asparagus, beetroot, spinach, sweet potato, pumpkin, olives, nuts, chickpeas, kidney beans, couscous, quinoa, risotto, noodles, lasagne, pizza, burger, sushi, curry, croissant, biscuits, cake, fruit pie, quiche, ice cream, chocolate, crisps, pancakes, flatbread, crackers and dried fruit, and the 8 liquids water, coffee, tea, milk, fruit juice, soup, beer and wine; a composite dish SHALL be one food, and a sauce or gravy on a solid food SHALL belong to that food.  
3. <a name="3.3"></a>A detected food SHALL be all the pixels assigned to one food; an estimate SHALL have one row per detected food, however many separate areas it covers, and rows of the same food SHALL show as 10.15 says.  
4. <a name="3.4"></a>A food covering less than 5 % of a photo's food area SHALL be merged, area by area, into the food along most of that area's border; a photo's only food SHALL NOT be merged away.  
5. <a name="3.5"></a>Foods that touch SHALL stay separate foods, except as 3.4 merges them. In 2-view, WHEN each photo has exactly one food left after 3.4, the two SHALL be one food: the top-down photo's food SHALL win over the oblique's, and a food from the list over `Unknown food`.  
6. <a name="3.6"></a>A capture SHALL NOT be refused because its food is unknown: the estimate SHALL have one `Unknown food` row with its measured volume and no mass, carbohydrate or other nutrient value.  
7. <a name="3.7"></a>Unsupported liquid SHALL have no row and SHALL contribute no volume, mass or carbohydrate.  
8. <a name="3.8"></a>For each detected food the system SHALL keep up to five other foods of the same kind (solid or liquid), ranked by how strongly the segmenter supported each over that food's pixels; keeping them SHALL change no figure, and a failure to produce them SHALL NOT fail the estimate.  
9. <a name="3.9"></a>The mask kept with a meal SHALL be the one its volumes were measured from and its outlines are drawn from.  

### 4. Scale and volume

**User Story:** As a user, I want the amount of each food measured, not guessed from its picture, so that the figure reflects my portion.

**Acceptance Criteria:**

1. <a name="4.1"></a>For every capture, on every phone, WHERE the build has a reconstruction model, that model SHALL make the reconstruction from the top-down photo alone, with no network: the space the food occupies above the resting surface, on a grid of cells of one known size.  
2. <a name="4.2"></a>Volume SHALL be measured upward from the resting surface; nothing below that surface SHALL count, and the height of a plate above the table SHALL NOT be counted as food.  
3. <a name="4.3"></a>WHERE the resting surface cannot be identified, the system SHALL measure from the surface surrounding the food, SHALL record that it did, and SHALL lower confidence (6.2).  
4. <a name="4.4"></a>In 1-view, a food's volume by a method SHALL be the volume between that method's surface and the resting surface, over the food's pixels.  
5. <a name="4.5"></a>In 2-view, a food's volume by a method SHALL be that part of the volume of 4.4 which, seen from the oblique photo, falls on food of any kind or outside the photo's frame; a part that falls on the resting surface or the background there SHALL NOT count, and no part of the space SHALL be counted for two foods.  
6. <a name="4.6"></a>In 2-view, a food seen only in the top-down photo SHALL be measured from that photo alone and SHALL lower confidence (6.2); a food seen only in the oblique photo SHALL NOT be measured.  
7. <a name="4.7"></a>A liquid's volume by a method SHALL be the volume between its surface and the resting surface where the method gives that surface; otherwise the liquid SHALL be left out of the estimate.  
8. <a name="4.8"></a>A solid food's volume by a method SHALL be the volume that method measures multiplied by the calibration factor that [training](../training/) supplies for that food and that method; a food with no factor for the method, and every liquid, SHALL use 1.  
9. <a name="4.9"></a>The same photos, depth and settings SHALL always give the same on-device estimate on the same build, where the same models gave an answer (7.7).  
10. <a name="4.10"></a>For each capture the system SHALL work out every food's volume by every method the build carries that the capture allows, and the estimate SHALL record them all; the table below gives the methods. A build carries `fused` only with a depth-completion model, and `scaled`, `card`, `stereo` and `own` only with a reconstruction model.  
11. <a name="4.11"></a>A capture's depth coverage SHALL be the share of the food area with a depth reading the sensor reports at its highest confidence. Depth SHALL be usable for a capture when the phone has a depth sensor and the depth coverage is at least 30 %; a capture without usable depth SHALL be treated in every rule as one from a phone with no depth sensor.  
12. <a name="4.12"></a>WHERE depth is usable, the resting surface SHALL be fitted from depth, and the estimate SHALL record the factor by which the scale of the `scaled` method differs from the reconstruction's own.  
13. <a name="4.13"></a>WHERE depth is not usable, the resting surface SHALL be the one the reconstruction gives.  
14. <a name="4.14"></a>With its reconstruction the model SHALL give its own scale and a reliability value for it; that scale SHALL be reliable when the value is at or above the threshold [training](../training/requirements.md#16.6) ships with the model.  
15. <a name="4.15"></a>The card SHALL be any card of ID-1 size (85.60 × 53.98 mm), a bank card for one, lying flat on the surface the plate stands on and wholly visible in the top-down photo; scale SHALL be set from its outline alone.  
16. <a name="4.16"></a>The card's area SHALL be blanked in every photo the system stores or sends, and its corner positions SHALL be kept with the capture so that the measurement can be repeated.  
17. <a name="4.17"></a>An estimate's measured volumes, and every figure worked out from them, SHALL be those of one method, the chosen method: the first method in the estimate order for the capture's path (4.18) that the table allows to be chosen for the capture. With no such method the capture SHALL be refused (7.1).  
18. <a name="4.18"></a>Each capture path SHALL have its own estimate order, the one [training](../training/requirements.md#16.10) ships with the build: the methods and the remote entries (12.12), placed by their measured error on weighed meals. For a path whose order the build does not ship, the default order SHALL be used: `depth`, `fused`, `scaled`, `card`, `stereo`, `own`, with no blend and no remote entry. WHILE the user has set an order (13.12), it SHALL be used for both paths in place of these.  
19. <a name="4.19"></a>The estimate order SHALL change on the phone only by the user's setting (13.12); with the same build and the same setting, the same order SHALL be used for every capture on a path.  
20. <a name="4.20"></a>WHERE depth is usable and the build has a depth-completion model, that model SHALL make the completed surface from the top-down photo and depth together, with no network: the height of the food's upper surface at every food pixel, at the scale depth gives.  
21. <a name="4.21"></a>In 2-view, WHERE position tracking held between the two photos, the system SHALL find points of the food and of the resting surface that both photos show and SHALL place each from the camera positions tracking gives for the two photos; where those positions are less than 50 mm apart it SHALL place none. The estimate SHALL record how many it placed; with fewer than 20 the `stereo` method SHALL NOT be worked out.  
22. <a name="4.22"></a>A blend SHALL be a method, named and weighted by the estimate order, whose volume for a food is the weighted mean of that food's volumes (4.8) by the methods the order names for it; it SHALL have no calibration factor of its own, and no weight SHALL be set or changed on the phone.  
23. <a name="4.23"></a>A build MAY carry a method the table does not list. It SHALL have a name of its own, SHALL be worked out and recorded as 4.10 requires, SHALL be calibrated by its own factors (4.8), and SHALL be chosen only through the estimate order (4.17).  

| Method | Surface | Scale | Worked out when | May be chosen when |
| --- | --- | --- | --- | --- |
| `depth` | The surface depth measures; at a food pixel with no depth reading (4.11), the surface of `scaled` or, in a build with no reconstruction model, the distance the sensor gives there at a lower confidence | depth | depth is usable | worked out |
| `fused` | The completed surface (4.20) | depth | depth is usable | worked out |
| `scaled` | The reconstruction | set so that its distances from the camera agree with depth over the food area | depth is usable | worked out |
| `card` | The reconstruction | the card (4.15) | 2-view, and a card is found in the top-down photo | worked out |
| `stereo` | The reconstruction | set so that it agrees with the points placed from the two photos (4.21) | 2-view, and 4.21 placed 20 or more points | worked out |
| `own` | The reconstruction | the reconstruction's own | always | its scale is reliable (4.14) |
| a blend (4.22) | The weighted mean of its methods' volumes | its methods' | every method it names is worked out | worked out |

### 5. Mass and carbohydrate

**User Story:** As a user, I want each food's carbohydrate worked out from published composition data, so that the figure can be traced to its source.

**Acceptance Criteria:**

1. <a name="5.1"></a>For each detected food in the food list, mass SHALL be its volume (4.8) in cm³ multiplied by the food's density in g/cm³, and carbohydrate, protein, fat, fibre and energy SHALL each be that mass multiplied by the food's value per 100 g.  
2. <a name="5.2"></a>Values SHALL be stored unrounded; carbohydrate and mass SHALL be shown to the nearest gram and volume to the nearest cm³.  
3. <a name="5.3"></a>The food database SHALL be bundled and SHALL hold every food in the food list and, as further foods the user can choose, every other food of CoFID that is eaten as its record describes it and has a value for carbohydrate. The food list SHALL limit what the segmenter names (3.1) and never what the user can choose. For each food the database SHALL hold a density, energy in kJ, carbohydrate, protein, fat and, where its source has it, fibre per 100 g, and the source of each value, naming the table and, for composition, the record in it.  
4. <a name="5.4"></a>Composition SHALL describe the food as served and SHALL come from the first of these sources that has it: CoFID, AFCD, USDA FoodData Central (Foundation Foods, then SR Legacy), Open Food Facts; a food none of them holds as served SHALL be worked out by weight from their records of its parts. `cereal` SHALL be a breakfast cereal with semi-skimmed milk. Carbohydrate SHALL be available carbohydrate in monosaccharide equivalents; a value a source states by another convention SHALL be converted to it when the database is built, and the conversion SHALL be recorded with the value's source.  
5. <a name="5.5"></a>Density SHALL be that of the food as served, including the air between its pieces; it MAY be worked out from the weight a source gives for a measured volume of the food, in USDA FoodData Central or USDA Home and Garden Bulletin 72, or from a food weighed and scanned in MetaFood3D, by the volume between its upper surface and the table as the app measures it. A further food (5.3) with no density of its own SHALL take the middle density of the foods most like it, and its source SHALL say so.  
6. <a name="5.6"></a>The database SHALL hold, for each food that has one, a household serving in use in Ireland and the UK: its unit name, grams per unit and step; a food without one SHALL be shown and stepped in grams.  
7. <a name="5.7"></a>A meal's carbohydrate total SHALL be the sum over its foods that are not removed and have a carbohydrate value, and its plate mass the sum of their masses; a meal on which no such food exists SHALL have no total and no plate mass ([product rule 10](../README.md#product-rules)), and no surface SHALL show a figure in their place.  
8. <a name="5.8"></a>A meal's fat total SHALL be the sum of the fat of its foods that are not removed and have a fat value, each food's fat following its amount as its carbohydrate does (10.8); a food a remote model set SHALL take its fat per 100 g from its closest food in the food list and SHALL have none where there is no closest food. A meal on which no food has a fat value SHALL have no fat total.  

### 6. Confidence

**User Story:** As a user, I want how far an estimate can be trusted worked out the same way every time, so that the tint on its dose means something.

**Acceptance Criteria:**

1. <a name="6.1"></a>A meal's confidence value SHALL be the geometric mean of its segmentation and geometry factors, each taken as at least 0.01.  
2. <a name="6.2"></a>The factors SHALL be computed as the table below defines.  
3. <a name="6.3"></a>WHERE the build ships a measured bound for the capture's path and for the method or remote entry whose figures the estimate shows ([training 16.15](../training/requirements.md#16.15)), the tier SHALL be set from that bound multiplied by the carbohydrate total those figures give: High at 10 g or less, Moderate to 20 g, Low to 40 g, and Very low above 40 g. Otherwise the tier of an on-device figure SHALL be set from the confidence value: High at 0.75 and above, Moderate from 0.50, Low from 0.20, and Very low below 0.20.  
4. <a name="6.4"></a>The confidence value SHALL be computed once, from the on-device measurement, and SHALL NOT change with corrections or a remote answer. WHERE a remote answer is applied, by the order or by the user, the tier SHALL be that of its remote entry's measured bound (6.3) and SHALL be absent where the build ships none; a correction by the user SHALL NOT change the tier. A meal made without measurements (12.8) SHALL have no confidence value and no tier.  
5. <a name="6.5"></a>The tier SHALL be shown only where [dosing](../dosing/) shows it, on the suggested dose and in its working; the review SHALL look and behave the same whatever the tier.  

| Factor | Value |
| --- | --- |
| Segmentation | The mean, over the pixels of foods from the food list, of the probability the segmenter gave the food assigned |
| Geometry | View × scale × surface × occlusion × tilt |
| View | 2-view with every food in both photos: 1.00. 2-view with a food in one photo only: 0.75. 1-view: 0.90 |
| Scale | By the chosen method. `depth`, `fused` or `scaled`, with depth coverage (4.11) of at least 80 %: 1.00; 50 to 80 %: 0.70; 30 to 50 %: 0.35. `card`: 1.00. `stereo`: 0.70. `own`: 0.50. A blend: the lowest value among its methods. Any other method (4.23): 0.35 |
| Surface | WHERE depth is usable, e^(−r ÷ 5 mm), where r is the residual of the resting-surface fit; otherwise 0.80. Multiplied by 0.8 where 4.3 applied |
| Occlusion | 1-view where two foods meet at a height step above 10 mm: 0.80. Otherwise 1.00 |
| Tilt | The cosine of the tilt's deviation from its target, for the photo that deviates more |

### 7. Refusals, degraded estimates and signals

**User Story:** As a user, I want an estimate whenever one can be made, and a plain reason and a way forward when it cannot, so that a capture never ends in a dead end.

**Acceptance Criteria:**

1. <a name="7.1"></a>The system SHALL refuse a capture only in the cases the table below lists; any other shortfall SHALL give an estimate with lower confidence.  
2. <a name="7.2"></a>A refusal SHALL be shown as an overlay on the frozen photo with the chip and hint [capture-error.md](../platform/visual/pages/capture-error.md) gives for its case; a failure outside the table SHALL show that page's `error` pair, naming the kind of error or saying that none was given, and SHALL log the kind of error.  
3. <a name="7.3"></a>The overlay SHALL offer `Retry`, which returns to the live camera at the photo that failed, keeping a top-down photo already taken where it can still be paired; `Cancel`, which returns to the live camera with nothing kept; and, for a 1-view capture, `2-view`, which selects 2-view and returns to the live camera.  
4. <a name="7.4"></a>An estimate made by a remote model without volumes (12.8) SHALL be marked degraded, naming `measurements` as what it lacked; its carbohydrate SHALL be shown like any other.  
5. <a name="7.5"></a>The review and meal detail SHALL show each signal in the second table below, as its own row, WHILE its condition holds for the meal as estimated.  
6. <a name="7.6"></a>A meal estimated by the Debug stubs ([platform 4.2](../platform/requirements.md#4.2)) SHALL be recorded as such, and meal detail SHALL show `Placeholder estimate` beside its total.  
7. <a name="7.7"></a>IF the reconstruction model or the depth-completion model fails, or gives no answer in the time 14.7 allows, THEN the estimate SHALL go on without that model, by the rules for a build that does not carry it (4.10, 4.13), and SHALL NOT record it as a model it ran (15.1); no error SHALL be shown.  

In the table, a refusal at **capture** happens before the estimator runs; one at **estimate** is the estimator's own result.

| Refused when | Stage | Remote request without volumes (12.8) |
| --- | --- | --- |
| The oblique photo's tilt is more than 30° from 25° | capture | no |
| Position tracking was lost between the two photos | capture | no |
| The photo shows no food | estimate | no |
| No resting surface can be found | estimate | yes |
| With usable depth, the resting-surface fit's residual exceeds 20 mm | estimate | yes |
| No method may be chosen (4.17), in 1-view | estimate | yes |
| No method may be chosen (4.17), in 2-view | estimate | yes |
| No food has a volume above zero | estimate | yes |

| Signal | Condition |
| --- | --- |
| Calibration | Judged on the chosen method's factors, or for a blend on those of every method it names. Full wording where any solid food from the food list has no calibration factor or one [training](../training/) marks uncalibrated; else softened wording where any is calibrated without the device-verified flag; else none. Liquids and `Unknown food` are not counted. Never on a stub meal or a meal made without measurements |
| Liquid over-estimate | A liquid was measured (4.7) |
| Liquid not estimated | Unsupported liquid was detected, or a liquid was left out (4.7) |
| Unknown region | The meal has an `Unknown food` row that has not been given a food or removed |
| Made without measurements | 7.4 applies |

### 8. Meal record and artefacts

**User Story:** As a user, I want each meal kept with the photo and measurements behind its figure, so that I can check it later and nothing about it is silently changed.

**Acceptance Criteria:**

1. <a name="8.1"></a>WHEN `Record` is tapped in the review, the system SHALL write, as one record, one meal event ([records 1.1](../records/requirements.md#1.1)) whose time is the instant its top-down photo was taken, with the estimate (8.2), the corrections made in the review (10.1) and the remote request's record (12.9); [platform 6.15](../platform/requirements.md#6.15) and [platform 6.16](../platform/requirements.md#6.16) apply to this write.  
2. <a name="8.2"></a>The meal SHALL hold, as estimated: the capture path; for each food its name, measured volume, the calibration factor and status of every method worked out, mass, carbohydrate, protein, fat, fibre and energy, with the density and per-100 g values used and their sources; the totals; the confidence value, its factors and each photo's tilt deviation; the tier and, where it was set from one, the measured bound (6.3); the chosen method (4.17), each food's volume by every method worked out (4.10), the estimate order used with any blend's weights and whether the user set it, the number of points 4.21 placed, and the factor of 4.12; the reconstruction's own scale and its reliability value; the surface used (resting or surrounding) and, where depth is usable, its residual; the depth coverage of the food area; the degraded mark; the other foods of 3.8; and each model's source and version (15.1), the food-list version, the food-database edition, and the build stamp.  
3. <a name="8.3"></a>The same write SHALL store the meal's artefacts ([platform 1.2](../platform/requirements.md#1.2)): its photo or photos, its depth where the phone gave any, its mask, and the card's corner positions where a card was found (4.16).  
4. <a name="8.4"></a>IF an artefact cannot be written, THEN the meal SHALL still be recorded; a meal with no photo SHALL show a placeholder in the photo's place and one with no mask SHALL show the photo without outlines, and neither SHALL block any action.  
5. <a name="8.5"></a>Until `Record` has written it, the system SHALL store nothing about an estimate: no event, no artefact, no correction and no remote record, apart from what developer mode collects about the attempt ([training 9.1](../training/requirements.md#9.1)); this holds for a refused capture, an abandoned estimate (2.7) and a review left any other way (9.6).  
6. <a name="8.6"></a>The estimated values in 8.2 SHALL never change once recorded, whatever is corrected and whichever models, food list, database or calibration a later build carries.  
7. <a name="8.7"></a>Every surface showing a recorded meal SHALL show its total and plate mass (5.7) after every correction in effect (section 10), and SHALL name each food by its current name.  
8. <a name="8.8"></a>WHEN a meal is deleted ([records 10.8](../records/requirements.md#10.8)), the system SHALL remove its event, its artefacts, every correction and the remote request's record; nothing of the meal SHALL remain.  

### 9. Meal review

**User Story:** As a user, I want to see what was found and record it in one tap, so that an estimate I agree with costs nothing more.

**Acceptance Criteria:**

1. <a name="9.1"></a>The review SHALL show the top-down photo with each detected food outlined, the total with its markers (11.5) and the suggested dose that [dosing](../dosing/) defines, the mass line `≈ N g on plate`, followed by ` · N g fat` WHILE the estimate has a fat total (5.8), the `Record` action, the signals (7.5), the food rows (9.4, 10.15), and `Add a food`; WHILE the estimate has no total, the total, the suggested dose and the mass line SHALL be absent.  
2. <a name="9.2"></a>Each food's areas SHALL be outlined, not filled, and numbered to match its row, those of a merged row as 9.10 says; a food with no volume and unsupported liquid SHALL NOT be outlined.  
3. <a name="9.3"></a>Tapping an outlined area SHALL select its row, keep every area of that row clear and dim the rest of the photo; tapping elsewhere on the photo SHALL clear the selection.  
4. <a name="9.4"></a>Each row SHALL show the food's number, its name, its amount as servings to the nearest half unit followed by grams (`≈ 2 potatoes · 180 g`) or grams alone where the food has no serving, and its carbohydrate; rows SHALL stay in their numbered order whatever is changed.  
5. <a name="9.5"></a>The `Record` action SHALL be labelled `Record N g` with the total as it changes, or `Record` alone WHILE the estimate has no total; it SHALL be available as soon as the review appears and, once the write has succeeded, SHALL close the review and the capture surface with no prompt; the insulin sheet then opens where [dosing 8.6](../dosing/requirements.md#8.6) says.  
6. <a name="9.6"></a>The review SHALL hold the estimate and its corrections unsaved, as work in the sense of [platform 6.10](../platform/requirements.md#6.10); `Retake`, `Discard` and closing the review SHALL drop them with no prompt.  
7. <a name="9.7"></a>In portrait on the reference device, the photo, total, suggested dose, mass line and `Record` SHALL all be visible without scrolling for an estimate with four foods and every signal.  
8. <a name="9.8"></a>Counted from the shutter tap that completes the capture, with each tap counting one, a meal SHALL be recordable within the interactions below.  
9. <a name="9.9"></a>`Record`, `Retake` and `Discard` SHALL work whatever the state of the camera, including after the phone was locked or the app left the foreground during the review.  
10. <a name="9.10"></a>Every area of every part of a merged row (10.15) SHALL carry the merged row's number, wherever it lies on the plate. Parts that touch SHALL be outlined as one area and areas apart SHALL each keep their own outline. WHILE the row is selected, the line between parts that touch SHALL show as well, and foods lying between its areas SHALL be dimmed with the rest; WHILE it is not, no line SHALL show between them. `Split` SHALL bring back each part's outline and number.  

| Job | Interactions |
| --- | --- |
| Record the estimate unchanged | 2 |
| Set the portion eaten and record | 5 |
| Step one food's amount once and record | 3 |
| Change one food from the shortlist and record | 4 |

### 10. Corrections

**User Story:** As a user, I want to fix a wrong food or amount in a touch or two, so that the recorded figure is right and the app keeps what it first thought.

**Acceptance Criteria:**

1. <a name="10.1"></a>Every correction SHALL be kept beside the estimated values and never over them, with its time and its author: the user, or a remote model by its exact model identifier. Corrections made in the review SHALL be written by `Record` (8.1); one made in meal detail SHALL be written as it is made.  
2. <a name="10.2"></a>Every correction SHALL be reversible, on the review and on meal detail: a food that was changed SHALL offer `Keep <estimated name>`, which restores its estimated name and amount, except on a merged row (10.18), and a removed food `Restore`; the corrections SHALL keep that a food was reverted.  
3. <a name="10.3"></a>Tapping a food row SHALL open the change-food sheet: a shortlist of at most five foods, then `Not in the database`, `Keep <estimated name>` where 10.2 offers it, and `Remove`, then `All foods`: every food in the food database, sorted by name, with search. While the search field holds a word, the sheet SHALL show `Not in the database` and then the foods found, and SHALL leave out the shortlist, `Keep` and `Remove` until the search is cleared. It SHALL list only foods of the same kind (solid or liquid) as the detected food. Search SHALL find each food whose name holds every word typed, in any order, those whose name begins with the first word before the rest.  
4. <a name="10.4"></a>The shortlist SHALL hold first the foods the user chose for that estimated food in recorded meals, most recent first, then the other foods of 3.8 in rank order; for a merged row the estimated food SHALL be that of its lowest-numbered part that has one. It SHALL be headed `Recent` when every entry is of the first kind and `Suggested` otherwise.  
5. <a name="10.5"></a>WHEN the user chooses a food, the row SHALL take its name, and its mass and nutrients SHALL be worked out again by 4.8 and 5.1 from the measured volume with the chosen food's calibration factor for the chosen method, its density and its composition; an amount the user had set SHALL be kept, with its carbohydrate following the chosen food.  
6. <a name="10.6"></a>The corrections SHALL keep, for each change of food, the chosen food's position in the shortlist or that it came from `All foods`, and whether the shortlist was `Recent` or `Suggested`.  
7. <a name="10.7"></a>`Not in the database` SHALL name the food with the text typed in the search field and SHALL leave its amount and carbohydrate, present or absent, as they were.  
8. <a name="10.8"></a>Each row with an amount SHALL offer a stepper that changes it by the food's serving step, or by 10 g where it has no serving, never below zero, and tapping the amount SHALL open an editor for whole grams from 0 to 9,999; carbohydrate SHALL change in proportion to mass, and a row whose amount differs from the estimate SHALL also show `estimated N g`.  
9. <a name="10.9"></a>`Portion eaten`, in the menu of the review and of meal detail, SHALL offer `All | ¾ | ½ | ¼` and SHALL set every food's amount to that fraction of its amount at `All`; choosing another fraction SHALL replace the one in effect, not compound it, and an amount set on a row while a fraction is in effect SHALL stand as set. The corrections SHALL keep the fraction chosen, and the menu SHALL show the fraction in effect.  
10. <a name="10.10"></a>Removing a food, by a swipe that reveals `Remove` or from the change-food sheet, SHALL take it out of the totals (5.7), leaving its row and areas shown dimmed.  
11. <a name="10.11"></a>The `Unknown food` row SHALL show its volume in cm³, no carbohydrate and no amount controls; choosing a food for it SHALL give it an amount and nutrients by 10.5.  
12. <a name="10.12"></a>`Add a food` SHALL offer the solid foods in the food database, sorted by name, with the search of 10.3; the chosen food SHALL join the estimate as a new row captioned `added`, at one serving or at 100 g where it has no serving, with the gram editor open; WHERE the new row merges with another (10.15), the editor SHALL open on the merged row.  
13. <a name="10.13"></a>The review's menu SHALL hold `Portion eaten` (10.9), `Save as quick-add`, `Retake`, `Discard`, `Use <model tag>` WHILE a remote answer is held unapplied (12.4), and, WHILE developer mode is on, `Weighed mass`, whose behaviour [training](../training/) defines. `Retake` SHALL return to the live camera and `Discard` SHALL close the capture surface.  
14. <a name="10.14"></a>`Save as quick-add` SHALL ask only for a name, filled in with the first two foods' names joined by ` + ` and followed by ` +N` for N further foods, each food counted once (10.19), each name cut at its first comma and the whole at 40 characters, and SHALL create the preset of [records 4.7](../records/requirements.md#4.7); its `Save` SHALL be disabled WHILE the name is not one a preset may have, and `Save as quick-add` itself SHALL be disabled WHILE the total is absent or outside 1 to 999 g ([records 4.1](../records/requirements.md#4.1)).  
15. <a name="10.15"></a>Rows whose current food has the same name and is the same food of the food database, or that have the same typed name (`Not in the database`), SHALL show as one **merged row**, of which they are the **parts**, with no action from the user and however they came to have the same food: a change of food, `Add a food`, `Restore` or a remote answer. A removed row SHALL merge only with other removed rows, and `Unknown food` rows SHALL never merge. The merged row SHALL show the lowest number of its parts, the food's name, the sum of its parts' grams and the sum of their carbohydrate, each over the parts that have a value, the caption `N merged` in place of `added`, N being the number of parts, and a `Split` button; every other row SHALL keep its number.  
16. <a name="10.16"></a>In the change-food sheet and the `Add a food` sheet, a food whose choice would merge with another row SHALL carry `Merges with row N`, N being that row's number, wherever the sheet lists it, `Keep <estimated name>` included.  
17. <a name="10.17"></a>`Split` SHALL show the parts of a merged row as rows again, each with its own grams, carbohydrate and number, and each of those rows SHALL then offer `Merge`, which joins them again. They SHALL stay apart until `Merge`, or until one of them is changed to another food, which from then on SHALL follow 10.15. WHILE two or more rows of a food are split, a further row that comes to have that food SHALL stay apart beside them and SHALL be joined by the same `Merge`.  
18. <a name="10.18"></a>An action on a merged row SHALL act on every part. A change of food SHALL change each part by 10.5, from its own volume, and the parts SHALL stay merged. An amount, stepped or typed (10.8), SHALL be shared among the parts that have one in proportion to their grams, or equally where all are at 0 g, and the parts SHALL add up to the grams entered. `Remove` and `Restore` SHALL remove and restore every part. `Keep <estimated name>` SHALL NOT be offered on a merged row; each part offers it after `Split`. `estimated N g` SHALL give the sum of the parts' estimated grams, and SHALL show WHILE the merged row's amount differs from it.  
19. <a name="10.19"></a>Merging SHALL be worked out from the rows and SHALL change neither the estimate nor the meal's total, plate mass, fat total or suggested dose. An action on a merged row SHALL be kept as one correction for each part, all written together or not at all; `Split` and `Merge` SHALL each be kept as a correction naming the rows it acts on. Wherever a meal's foods are listed by name apart from its food rows, each food SHALL appear once, whether its rows are merged or split.  

### 11. Meal detail and markers

**User Story:** As a user, I want to open a recorded meal and see its figure with the evidence behind it, so that I can check or adjust it later.

**Acceptance Criteria:**

1. <a name="11.1"></a>Meal detail SHALL show the photo with outlines as in the review, the total with its markers, the line `estimated N g` WHILE the estimated total exists and differs from it, the suggested dose that [dosing](../dosing/) defines, the mass line, the signals (7.5), the food rows in the review's order, with rows made up only of added foods after the others, `Add a food`, and one line giving the capture path, the chosen method where the meal has one, and the meal's date and time; WHILE the meal has no total, the total, the suggested dose and the mass line SHALL be absent.  
2. <a name="11.2"></a>Meal detail SHALL offer every correction the review offers, by the same rules (section 10): a change of food, removal and restoring, the stepper and gram editor, `Add a food` and `Portion eaten`, each written as it is made (10.1). Its menu SHALL hold `Portion eaten`, `Delete`, which deletes the meal and returns to the list it was opened from, and, WHILE developer mode is on, `Weighed mass`, whose behaviour [training](../training/) defines.  
3. <a name="11.3"></a>A change made in meal detail SHALL show on every surface without further action ([records 1.4](../records/requirements.md#1.4)); a change followed by its opposite SHALL leave the total as it was.  
4. <a name="11.4"></a>A removed food SHALL show in meal detail as a dimmed row outside the totals.  
5. <a name="11.5"></a>On the review and meal detail the total, and on a meal's Records row and Graph day-list row its value line, SHALL be followed by `corrected` WHILE a correction by the user other than `Split` or `Merge` is in effect on the meal, and by the model tag (12.11) WHILE any of its foods is as a remote model set it; the two rows SHALL carry the same markers.  

### 12. Remote estimation

**User Story:** As a user, I want a remote model to name and weigh the foods the phone outlined, on my own account, so that I get a better figure without typing.

**Acceptance Criteria:**

1. <a name="12.1"></a>WHILE remote estimation is on and a key is stored for the selected model's provider, the system SHALL send one request per capture to the selected model, directly to its provider, after the on-device estimate succeeds or is refused in a case the table in section 7 marks `yes`, or fails (7.2); otherwise it SHALL send none.  
2. <a name="12.2"></a>The request SHALL carry only: the top-down photo, without its metadata, with the on-device outlines drawn and numbered as the review shows them; each numbered food's measured volume in cm³; the capture path; the photo's scale at the resting surface; and the names in the food list. It SHALL NOT carry the on-device food names, masses or carbohydrate.  
3. <a name="12.3"></a>A valid answer SHALL give, for each numbered food, a name, the closest food in the food list or none, grams and carbohydrate grams, and MAY give the same for foods the outlines missed, each with an outline on the photo; any other answer is invalid.  
4. <a name="12.4"></a>WHEN a valid answer arrives within the timeout (13.10) and the estimate order (4.18) places one of the model's remote entries (12.12) above the chosen method, the system SHALL apply the answer in the way of the higher such entry, as one correction authored by the model (10.1), before the review appears. Otherwise the review SHALL show the on-device estimate and SHALL hold the answer unapplied, and `Use <model tag>` in the review's menu SHALL apply it in the way of the model's higher entry in the order, or whole where the order holds neither.  
5. <a name="12.5"></a>A food a model set SHALL behave as any other row in the review: its amount steps by the serving of its closest food in the food list, or by 10 g, with carbohydrate in proportion; `Keep <estimated name>`, where 10.2 offers it, restores the on-device food and amount; and the user MAY change or remove it.  
6. <a name="12.6"></a>A remote answer SHALL NOT change the mask, the measured volumes, the scale, the confidence or the degraded mark.  
7. <a name="12.7"></a>The estimating state (2.5) SHALL last until the answer arrives or the timeout (13.10) passes, naming the model by its tag while it waits. On a timeout, a failure or an invalid answer the review SHALL show the on-device estimate with no error; the request SHALL NOT be repeated, and an answer arriving after the timeout SHALL be discarded.  
8. <a name="12.8"></a>WHEN the request follows a refusal or a failure, it SHALL carry no volumes and no scale; a valid answer SHALL become the estimate, degraded (7.4), with every food set by the model and none revertible, and otherwise the refusal or the error SHALL stand (7.2).  
9. <a name="12.9"></a>A recorded meal SHALL hold, for its request: the provider, the exact model identifier, the model tag, the version of the request wording, the time sent, the time taken, the token counts the provider reports, the answer, whether it was applied, in which way (12.12) and whether by the order or by the user, and the outcome — `answered`, `timeout`, `invalid`, `rate_limited`, `refused` (the provider declined, a rejected key or failed payment included) or `network_error`.  
10. <a name="12.10"></a>Showing a recorded meal SHALL never send a request.  
11. <a name="12.11"></a>The model tag SHALL be the selected entry's tag, lowercase, as it stood when the answer was made (`sonnet5.5`). It SHALL follow the name of each food that is as a model set it or that a model added, on the review and meal detail, and the name of a merged row WHILE any of its parts is such a food; it SHALL NOT otherwise appear on a food the user has since changed or reverted, nor where the answer equalled the on-device name, grams and carbohydrate.  
12. <a name="12.12"></a>A valid answer SHALL be applied in one of two ways, and each way of each model SHALL be its own remote entry, which the estimate order may place (4.18). **Whole**: each numbered food takes the model's name, grams and carbohydrate, and each further food becomes a row with its outline. **Named**: each numbered food for which the answer gives a closest food in the food list takes that food, with its mass and nutrients worked out by 10.5 from the measured volume; every other food stays as estimated, and no row is added.  

### 13. Settings

**User Story:** As a user, I want to choose how I capture and whether a remote model is used, so that the app works my way and sends nothing I did not switch on.

**Acceptance Criteria:**

1. <a name="13.1"></a>The Capture screen in Settings SHALL offer the capture path, the same value as the capture surface's control (1.1).  
2. <a name="13.2"></a>The Remote estimation screen SHALL offer one switch, off by default; turning it off SHALL stop requests from the next capture and SHALL leave recorded answers and their tags as they are.  
3. <a name="13.3"></a>WHILE the switch is on, the screen SHALL offer the model, chosen from a bundled list, and a field for the user's own key for each provider in that list, kept as [platform 3.1](../platform/requirements.md#3.1) requires.  
4. <a name="13.4"></a>The bundled list SHALL hold models of Anthropic and OpenAI; each entry SHALL fix its provider, one exact model identifier, a display name and a tag, and one entry SHALL be the default selection.  
5. <a name="13.5"></a>A request SHALL go only to the selected entry's exact model; no other model SHALL be substituted, whatever the provider reports.  
6. <a name="13.6"></a>WHILE the switch is on and no key is stored for the selected model's provider, the screen SHALL say that a key is needed.  
7. <a name="13.7"></a>WHEN a request's outcome is `refused`, the screen SHALL show the provider's reason until a later request is answered.  
8. <a name="13.8"></a>WHILE the switch is on, the Remote estimation row in Settings SHALL show the selected model's display name, and the provider and model About names ([platform 8.3](../platform/requirements.md#8.3)) SHALL be the selected entry's.  
9. <a name="13.9"></a>WHILE developer mode is on ([platform 4.5](../platform/requirements.md#4.5)), the Developer screen SHALL offer `Oblique tilt unlocked`, off by default, which removes the oblique tilt condition of 2.1; it SHALL have no effect while developer mode is off.  
10. <a name="13.10"></a>WHILE the switch is on, the Remote estimation screen SHALL offer the timeout, the longest a request is waited for: 15 seconds by default, settable from 5 to 60 seconds in steps of 5, and the same for every model. A change SHALL apply from the next capture.  
11. <a name="13.11"></a>WHILE developer mode is on, the Developer screen SHALL offer `Depth sensor off`, off by default; WHILE it is on, every capture SHALL be made and estimated as on a phone with no depth sensor, with no depth captured. It SHALL have no effect while developer mode is off.  
12. <a name="13.12"></a>The Capture screen SHALL offer `Estimate order`: the methods the build carries, listed in the order in effect, which the user can rearrange, and `Reset`, which returns to the order of 4.18. An order the user has set SHALL hold methods only, with no blend and no remote entry, and SHALL apply from the next capture.  
13. <a name="13.13"></a>WHILE developer mode is on, the Developer screen SHALL offer `Model wait`, the longest a run of a model is waited for (14.7): 30 seconds, or 1, 2, 5 or 10 minutes; 30 seconds by default, kept between launches, and one value for every model. A change SHALL apply from the next capture. It SHALL have no effect while developer mode is off.  

### 14. Performance

**User Story:** As a user, I want capture to stay fluid and the estimate to arrive while I am still holding the phone, so that photographing a meal is quicker than typing it.

**Acceptance Criteria:**

1. <a name="14.1"></a>On the reference device the camera preview SHALL hold at least 30 frames a second while the capture surface is live, and the estimating state SHALL appear within 100 ms of the shutter tap that completes a capture.  
2. <a name="14.2"></a>The wait for a remote answer SHALL add no more than the timeout (13.10) to the time before the review appears.  
3. <a name="14.3"></a>On the reference device the segmenter SHALL process one photo within 250 ms.  
4. <a name="14.4"></a>With developer mode off, an estimate on the reference device SHALL complete on every capture path, with every bundled model the capture uses, without the system ending the app for the memory it uses.  
5. <a name="14.5"></a>An on-device estimate SHALL complete with the device in aeroplane mode ([platform 2.3](../platform/requirements.md#2.3)).  
6. <a name="14.6"></a>On the reference device the reconstruction model and the depth-completion model SHALL each process one capture within 30 seconds.  
7. <a name="14.7"></a>An estimate SHALL wait for each run of a model, the loading of the model included, up to 30 seconds or, WHILE developer mode is on, up to the `Model wait` set (13.13). A segmenter that gives no answer in that time SHALL be a failure (7.2).  
8. <a name="14.8"></a>WHILE a reconstruction or depth-completion model that was no longer waited for is still running, no other SHALL be started; an estimate that would start one SHALL go on without it (7.7).  

### 15. Model sources

**User Story:** As the developer, I want the app to run with stub models, or with a model running on my Mac, so that the app and a candidate model can each be worked on before the model is ready for the phone.

**Acceptance Criteria:**

1. <a name="15.1"></a>Every estimate SHALL record, for each model it ran (the segmenter, the reconstruction model and the depth-completion model), its source (`bundled`, `stub` or `host`) and its version.  
2. <a name="15.2"></a>WHILE developer mode is on, the Developer screen SHALL offer `Model host`, off by default, with a field for the host's address; it SHALL have no effect while developer mode is off.  
3. <a name="15.3"></a>WHILE `Model host` is on, each capture's reconstruction, its completed surface where depth is usable, and its segmentation where the host offers one, SHALL be asked of the model host ([training](../training/requirements.md#17.1)) at that address; the request SHALL carry only the capture's photos, its depth where captured and the camera's lens parameters.  
4. <a name="15.4"></a>A request to the model host SHALL go only to an address on the phone's local network.  
5. <a name="15.5"></a>The host's answer SHALL stand in for the bundled model's output and for nothing else: scale, volume, mass, carbohydrate, confidence and refusals SHALL be worked out on the phone by the same rules.  
6. <a name="15.6"></a>IF the host gives no valid answer within 10 seconds, THEN the bundled model SHALL be used, the estimate SHALL record `bundled` as that model's source, and the failure SHALL be logged; no error SHALL be shown.  


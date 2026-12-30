# Decision Log: Estimation

## Quick Decisions

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| Q1 | 2026-12-04 | Estimation is one `requirements.md` with no sub-folders | Fifteen sections; capture, review and remote estimation share the meal record and the correction rules, so splitting them would turn those into cross-folder links |
| Q2 | 2026-12-04 | Deleting a meal removes its artefacts, its corrections and its remote request's record with it | Product rule 15; nothing outlives the meal |
| Q3 | 2026-12-04 | Corrections and the per-food record of what was estimated and what it was changed to are one thing: the meal's corrections, kept beside the estimate | Two stores of the same fact need a rule for which one wins |
| Q4 | 2026-12-04 | Every estimate comes from the live camera; no photo is picked from the photo library | User decision |
| Q5 | 2026-12-08 | Every phone that runs the app is supported: the reconstruction needs only the top-down photo, and depth is used where the phone has it. The developer switch `Depth sensor off` makes the reference device behave as a phone with none | User decision. The reference device has a depth sensor, so without the switch the paths for phones that lack one could not be exercised or weighed |
| Q6 | 2026-12-04 | A stub meal is marked on its record and shows `Placeholder estimate` in meal detail only | Debug builds use the stub for every capture, so a marker on the review and on every list row would be noise |
| Q7 | 2026-12-04 | The capture surface has no motion-access state | iOS asks no permission for the motion data capture uses |
| Q8 | 2026-12-04 | Estimation owns one developer setting, `Oblique tilt unlocked`; weighed-mass entry, notes and capture bundles are training's, and `Weighed mass` sits on the review's and meal detail's menus | The switch changes how a capture behaves; the rest collect data about it |
| Q9 | 2026-12-08 | A liquid's volume is measured from its surface where the reconstruction gives one, and is otherwise left out; no vessel is recognised to assume a volume | The segmenter has no vessel entries, so a canonical pint or can could not be detected |
| Q10 | 2026-12-07 | The remote timeout is one user setting on the Remote estimation screen, 15 seconds by default and 5 to 60 in steps of 5; an answer that arrives after it is discarded | A vision model given a photo often takes longer than 5 seconds, and with no retry a short limit throws most answers away; the user can see and change the wait. Once it passes, the review has already shown the on-device estimate |
| Q11 | 2026-12-04 | The meal's remote record holds token counts and no cost or request hash | Providers report tokens, not prices; nothing in the app reads a hash |
| Q12 | 2026-12-04 | An authentication or payment failure is the outcome `refused` and is the only outcome Settings shows | It is the one failure the user can fix |
| Q13 | 2026-12-08 | The card is any ID-1 card, used in 2-view: where one is found in the top-down photo the `card` method is worked out, with or without depth. Only its outline is used, its area is blanked in every photo stored or sent, and its corners are kept so the measurement can be repeated. No other scale object is recognised, and a card in 1-view is ignored | A card of this size is in every wallet and its dimensions are fixed by a standard. A bank card's face must not reach a stored photo, a bundle or a remote provider. Working the method out beside depth lets the reference device gather weighed evidence for it |
| Q14 | 2026-12-06 | The confidence tier is shown only as the tint of the suggested dose and by name in its working, both dosing's; the review is the same at every tier, with no low-confidence prompt | The user judges the figure; a prompt that hides controls adds a step without adding information |
| Q15 | 2026-12-04 | The surface factor is multiplied by 0.8 when the surroundings stand in for the resting surface | A fixed, stated penalty keeps the tier testable; the value is provisional until measured against weighed captures |
| Q16 | 2026-12-04 | Rows keep their numbered order in the review and in meal detail | The number on a row matches the badge on the photo |
| Q17 | 2026-12-05 | The meal's fat total is shown on the mass line (`≈ 214 g on plate · 12 g fat`), on the review and on meal detail; protein, fibre and energy are shown nowhere, and there are no placeholder rows | The user wants fat beside the carbohydrate figure; one extra figure on a line that already exists costs no space, and both surfaces share the line |
| Q18 | 2026-12-04 | The shortlist is recent choices then the segmenter's other foods, with no further top-up | `All foods` follows it in the same sheet |
| Q19 | 2026-12-04 | The gram editor accepts 0 to 9,999 g | Every number field in the app has a stated range |
| Q20 | 2026-12-04 | A meal made without measurements has no confidence and no tier | Product rule 10: nothing was measured |
| Q21 | 2026-12-04 | The review's discard action is `Discard`, which closes the capture surface; `Retake` returns to the live camera | Nothing is stored before `Record`, so there is nothing to delete |
| Q22 | 2026-12-04 | An `Unknown food` has no carbohydrate value; a meal on which no food has a value has no total, shows no figure, and is recorded with the label `Record` | Product rule 10: absent is not zero |
| Q23 | 2026-12-04 | For the calibration signal a solid food with no factor counts as uncalibrated; liquids and `Unknown food` are not counted | A liquid has its own over-estimate signal and an unknown food has no mass for a factor to scale |
| Q24 | 2026-12-06 | A recorded meal offers every correction the review offers, by the same rules | A wrong food is often noticed after eating; a late fix still improves the record and the training labels, and one set of correction rules serves both screens |
| Q25 | 2026-12-17 | No time is set for the review to appear after the shutter; the limits are each model's own (14.3, 14.6) and the remote timeout (14.2) | User decision (V2). A target on the whole wait added nothing the per-model limits do not already bound |
| Q26 | 2026-12-04 | The refusal table marks each refusal as happening at capture or at estimate | Training's capture bundles are written only for captures that reach the estimator |
| Q27 | 2026-12-04 | The remote model list is bundled as it stands; no score removes an entry | A model's measured error decides only whether its answer is applied first (Decision 6); the user may still select it and apply its answer |
| Q28 | 2026-12-11 | The food list is the foods named in 3.2: 25 solids and 8 liquids chosen for a plate in Ireland or the UK, and every other solid food for which the segmenter's training photos have about 100 photos or more, with breaded chicken, cordon bleu and breaded fish below that because their coating carries carbohydrate. White and brown rice, and white and wholemeal bread, are separate entries. Foods are also added in the order the benchmark's report of what estimates missed ranks them ([training 8.12](../training/requirements.md#8.12)) | User decision (E5). The list is the one the `archive/research` tag's segmenter, mappings and food database were built against, so that evidence applies. A dish outside it is `Unknown food` with no carbohydrate offline, and on `research` naming error exceeded volume error on 4 of 5 weighed captures; choosing additions by judgment would guess what the report measures. Merging varieties whose carbohydrate for the same volume is within 15 % was considered and rejected: it would break that correspondence for a small saving in corrections |
| Q29 | 2026-12-07 | The whole-meal fraction is `Portion eaten`, in the menu of the review and of meal detail, not a control on the review; choosing a fraction MAY take one step more than opening the menu | Most meals are eaten whole, and a part-eaten meal is usually known afterwards; setting it on the recorded meal keeps the data right for later analysis even though the insulin has been given |
| Q30 | 2026-12-07 | A meal records no alcohol, though beer and wine are in the food list; alcohol is recorded on an intake or a quick-add preset | Alcohol enters no calculation ([dosing](../dosing/decision_log.md) Q39), and a quick-add already carries it for the drinks the user has regularly |
| Q31 | 2026-12-11 | Every method is built (`depth`, `fused`, `scaled`, `card`, `stereo`, `own`, and blends), in both capture paths, with no experiment deciding beforehand which is kept; a build may carry a further method (4.23), placed by the order like the rest. 1-view is built first | User decision: the fallbacks are built and improved where the figures show a need. Each capture records every method it allows, so the weighed benchmark compares them on the same meals ([training](../training/decision_log.md) Q8). An open list lets a better method join without a requirements change |
| Q32 | 2026-12-11 | The confidence scale factor is 1.00, 0.70 or 0.35 for `depth`, `fused` and `scaled` by depth coverage, 1.00 with the card, 0.70 for `stereo`, 0.50 for `own`, the lowest of its methods for a blend, and 0.35 for any other method; the surface factor is 0.80 where the resting surface is the reconstruction's. Where the build ships a measured bound for the path and the entry shown ([training 16.15](../training/requirements.md#16.15)), the tier comes from the bound multiplied by the carbohydrate total instead: High at 10 g or less, Moderate to 20 g, Low to 40 g, Very low above. The tier follows the figures shown, a remote entry's included | User decision (E7): the tier comes from measured error where there is enough, and from these constants until then. An unaided monocular scale cannot reach High. The 10 g bound for High follows a study in which ±10 g around a 60 g meal made no difference to glucose after the meal (`docs/references.md` E11, not re-read). The values for `stereo`, a blend and any other method, and the bounds of 10, 20 and 40 g, are accepted by the user as provisional (N1, N2); every constant is provisional until measured against weighed captures |
| Q33 | 2026-12-11 | Depth coverage counts only the food pixels whose depth the sensor reports at its highest confidence; depth is usable from 30 % coverage, and below that the depth methods are not worked out and the capture is not refused for it | The phone gives a depth at every pixel, each with a confidence, so coverage counted on readings alone could not fall below 100 %; the highest confidence is the reading the sensor stands behind (a reviewer's account of the platform, not checked). The reconstruction does not need depth, so thin depth leaves the other methods, at lower confidence |
| Q34 | 2026-12-08 | Composition comes from the first of CoFID, AFCD, USDA FoodData Central (Foundation Foods, then SR Legacy) and Open Food Facts that has the food; density may be worked out from measure weights in FoodData Central or USDA Bulletin 72. Every carbohydrate value is converted to available carbohydrate in monosaccharide equivalents | CoFID and AFCD describe food as eaten in Ireland and the UK and already use the convention. USDA states carbohydrate by difference, which includes fibre, so an unconverted value would raise a dose. Open Food Facts is last because it is crowd-sourced, covers packaged products, and its ODbL terms attach to a database built from it |
| Q35 | 2026-12-08 | With `Model host` on, a model's output may come from the developer's Mac on the local network; everything after the model runs on the phone, and with no valid answer in 10 seconds the bundled model is used | An open-weight or part-trained model can be tried on real meals before it is converted for the phone, and the comparison with the bundled model is like for like. The fallback keeps product rule 6 |
| Q36 | 2026-12-11 | The first reconstruction model is an open-weight monocular depth model, served by the model host and projected onto the grid. The first depth-completion model is Prompt Depth Anything Small (`docs/references.md` E4), bundled as published until a fine-tune on the corpus beats it. No voxel generator is trained | User decisions (E1, E3). Neither first model needs training, so every method gives output from the first build, and the `archive/research` tag's training, export and lineage tooling fine-tunes them on the corpus. Prompt Depth Anything takes the photo and the sensor's depth together, so the sensor's readings sharpen the shape instead of competing with it; it is Apache-2.0, which fits the project's open-source aim, and its time on the phone is allowed up to 14.6. Why no voxel generator is in Decision 4 |
| Q37 | 2026-12-11 | Meal detail's capture line names the chosen method (`1-VIEW · depth · 25 Aug 2026, 14:32`); the review does not, and a meal with no chosen method shows none | User decision (P2). Product rule 13: a figure's provenance is shown beside it. One word on a line that exists costs no space or interaction; the review keeps its space for the figure |
| Q38 | 2026-12-11 | A remote answer is applied whole (the model's names, grams and carbohydrate) or named (the model's closest food from the food list, with mass from the phone's volume and the food database); each way of each model is its own entry in the order. `Use <model tag>` applies the way the order places higher, or whole where the order holds neither | User decision (E4). A remote model names food better than it weighs it, and the phone does the reverse: a vision model's carbohydrate error fell from 56.6 % to 20.2 % when it was given the true weight (`docs/references.md` E8, abstract only). One answer serves both ways, so no second request is made, and every number keeps its source (product rule 11). Whole where the order holds neither is the user's choice (N5) |
| Q39 | 2026-12-11 | `stereo` is worked out only where 20 or more points of the food and resting surface are placed from both photos by the tracked camera positions | Fewer points leave scale and tilt resting on too little. Accepted by the user as provisional (N3); the count recorded on each meal (8.2) lets the weighed benchmark show where it should be |
| Q40 | 2026-12-11 | No bundled model has a size limit; the reconstruction and depth-completion models each have 30 seconds a capture on the reference device (14.6) | User decisions (E6, N7): no size limit where it affects neither the build nor good practice, and a flat 30 seconds for each shape model, with no test a slower model must pass first. A wait that long makes the estimating state a designed part of the interface, so it names the step in progress (2.5). Every method is worked out on every capture, so a slow model costs its time whether or not its figure is shown. Memory has no figure either (user decision S2: a limit chosen by judgment defeats the purpose, and a large app that works is better than a small one that does not); the only bound is the memory the system allows the app on the reference device (14.4), which is measured and reported, not set |
| Q41 | 2026-12-11 | For a path whose order the build does not ship, the default order is `depth`, `fused`, `scaled`, `card`, `stereo`, `own`, with no blend and no remote entry | A measurement comes before a prediction, a fixed physical reference before a model's own scale, and nothing unmeasured from outside the phone is applied first (Decision 6). The user accepted this order (N4) and added that it is theirs to change: `Estimate order` on the Capture screen rearranges it (13.12). An order the user sets holds methods only and serves both paths. Promotion by scoring on weighed meals ([training 16.10](../training/requirements.md#16.10)) is built after the first working build |
| Q42 | 2026-12-17 | The first depth-completion model is Prompt Depth Anything Small as published. A reconstruction model is bundled as published too, with the phone's focal length given to it; which one is Q72's | Measured on the Mac on 17 depth captures of the `research` corpus (13 after leaving out one with no flat surface and three under 30 cm³), each model's volume above a plane fitted to the ring round the food, against the sensor's own. Prompt Depth Anything Small: median 7 % from the sensor's volume, 10th to 90th centile 1.00 to 1.13 times, heights within 1.1 mm, 0.1 s; the Large checkpoint was no closer (9 %). Single-photo models, sized by the sensor: Depth Pro 45 % (0.55 to 3.10 times, heights 6.8 mm), Depth Anything V2 metric indoor Large 40 % (0.36 to 2.15, 11.0 mm), Small 80 %. None had a usable scale of its own: Depth Pro read 1.7 times too far, 1.3 with the true focal length, and one capture in 17 was within 10 %. Depth Pro has the best shape of those run and is the only one that takes a focal length. MoGe-2 could not be obtained (`docs/references.md` E14 to E16). The sensor is the yardstick here, not weighed truth, and 13 captures of one kitchen is thin: the result says the depth path is sound and the single-photo path needs training, not which trained model will win. Bundling it is the user's decision (R1), against the recommendation to ship no reconstruction model until one is trained: every method is present and recorded from the first build, and a phone without a depth sensor gets a figure, a poor one, instead of none |
| Q43 | 2026-12-17 | Points are placed from two photos by searching along the line the tracked camera positions allow, with a fixed patch comparison; no learned matcher is bundled. The search runs with the models and its output is recorded | The positions are known, so each point's match is confined to one line and a patch comparison is enough to find it. A learned matcher would be a fourth bundled model for a method no evidence yet supports. Anything that reads photo pixels is recorded as a model's output is, so replay on the Mac does not depend on decoding a photo identically |
| Q44 | 2026-12-17 | A card is found by the system's rectangle detector on the frame taken, in 2-view only, and is blanked in both photos before they are encoded; its pose is solved from its four corners and checked for size, flatness and being whole | Blanking before the one encoding means no stored photo, bundle or remote request can hold a card's face. The detector's output is capture input, so a different detector on a later system version changes no recorded meal |
| Q45 | 2026-12-17 | Volume is summed on a grid of 2 mm cells in the resting surface's plane, filled by dropping every food pixel's surface point into its cell | One integrator for every method, and the column of each cell is what the oblique outline cuts in 2-view. Filling from the pixels needs no search for where a cell is seen from, and a cell nothing reached is unseen, not zero-height by assumption |
| Q46 | 2026-12-17 | A liquid is left out of a method's volumes where its volume by that method is zero | Every method here gives a surface at every food pixel, so "gives that surface" (4.7) has no other test that can fail |
| Q47 | 2026-12-17 | Values chosen in the design and not measured: the ring at 8 to 25 mm and 25 to 60 mm, five of eight sectors with 20 pixels, trimming at 2.5 deviations for three rounds; the card's 6 % and 10° checks and its blanking margins of 5 % and 15 %; 400 candidates, 11 × 11 patches, scores of 0.80 and 0.90, a match searched back to within 2 pixels and depths of 200 to 600 mm for placed points; five cell pairs for the occlusion factor; the stub models' shapes | Each is a starting value, provisional until captures show better. The ring's distances are those the `archive/research` tag's selected surface fit used (`docs/agent-notes/research-branch-evidence.md`) |
| Q48 | 2026-12-17 | In 2-view a part of a food counts when, seen from the oblique photo, it falls on food of any kind or outside the frame (4.5); `scaled` is sized so that the reconstruction's distances agree with depth | User decision (R2), correcting two rules the set review showed would not work: matching each food only to its own oblique outline cut away food standing behind another, and a ratio of heights of a few millimetres is mostly noise |
| Q49 | 2026-12-23 | The level shows the tilt from the target in both axes, as a spirit level lying on the screen: the bubble moves toward the raised edge and reaches the ring at 15°. On target is the two-axis tilt within 5° | User decision. A bubble that moved along one line, or a flat track, told the user how far off they were but not which way to move. The spirit level is the reading people already know. 15° is the oblique photo's gate tolerance, so the ring's edge is where the shutter stops allowing a photo |
| Q50 | 2026-12-23 | The preview is a RealityKit `RealityView` drawing the capture's own `ARSession` through `SpatialTrackingSession`, and orientation comes from the session's `viewRotationAngle` | Medata uses the newest API the current iOS offers. `ARSCNView` is deprecated from iOS 26 and the SDK names `RealityView` as its replacement; Apple documents this way of giving it an app's own session, and from iOS 27 it sets the session's `viewLayer`, which `viewRotationAngle` needs. ARKit's calls that take a `UIInterfaceOrientation` are deprecated from iOS 27. Considered: `ARView`, which is not deprecated and takes a session directly, but is the UIKit view; it is the one to change to if the phone check finds the feed missing or the session interrupted, as ARKit does not run on a simulator. A Metal view of `capturedImage` would be code to keep for no gain |
| Q51 | 2026-12-23 | The torch control is the system flashlight symbol with no word | User decision. The word took room over the camera; the flashlight symbol is the one iOS uses in Control Centre |
| Q52 | 2026-12-23 | The capture surface's layout is fixed in [capture.md](../platform/visual/pages/capture.md): path control and torch at the top, level and telemetry above a 76 pt shutter centred at the bottom | User decision, from the two builds compared on the phone: this shutter's ring and position were the better of the two |
| Q53 | 2026-12-23 | A point placed from two photos is kept only when its match, searched back from the oblique photo, leads to within 2 pixels of it; a depth at which the patch leaves the oblique photo is passed over | Measured on 24 rendered pairs from 250, 350 and 500 mm: clear, faint and repeating texture, and a tracked pose 3 mm and 0.5° off. Dropping every candidate whose patch leaves the photo at some depth, with no search back, placed 1,385 points on clear texture with 18 more than 2 % off; this rule placed 1,698 with 3. Over all 24 pairs the points more than 2 % off fell from 205 to 95. With the pose off, the two pairs whose factor was 15 % and 18 % out fell below the 20 points `stereo` needs. On 36 more pairs, of a box from the same three distances, it placed 11,244 points with 8 more than 2 % off, against 6,404 with 28, and the median depth was right in every pair. A corner whose own match is out of view can still take a false one; the factor is a median, which a few do not move. The scenes are drawn, not photographed, so Q47 still holds for the values |
| Q54 | 2026-12-23 | The load checks read each model file's description and load no weights; a model's weights load at its first prediction | The checks run as the app opens, on the main actor, and loading three networks there would hold up every opening of the app, including those that never reach the camera. The description holds everything the checks read. A file whose weights are damaged passes them and is the `error` pair when the model is first used: the segmenter on the live view (Q67), a shape model at the first capture. Considered: loading in the background at launch, which holds memory in every opening for a capture that may not come |
| Q55 | 2026-12-23 | A model past its limit (14.7) is not waited for, and while it still runs no shape model starts (14.8) | A Core ML load or prediction cannot be stopped, and checking the time after it returns leaves the user at `Measuring` for as long as it takes. It keeps its memory until it returns, so a second model beside it could have the system end the app. Considered: starting the next all the same, which stacks one large model on another at every capture |
| Q56 | 2026-12-23 | An estimate goes on while the scene is `inactive` and is abandoned at `background` | 2.7 abandons an estimate when the app leaves the foreground, and an app under Control Centre, Notification Centre or the app switcher is still in it. The camera pauses at `inactive` all the same (1.8) |
| Q57 | 2026-12-23 | Grams being typed count as entered: the page's figures follow them, and `Record` or any other action takes them with no `Done` | `Record` would otherwise write the old amount while the new one is on the screen |
| Q58 | 2026-12-23 | A reply that names the selected model with a date after it is that model's | A provider can answer an undated identifier with the dated version it stands for, and refusing that would turn every answer from the model into `invalid`. The bundled entries have no dated version today |
| Q59 | 2026-12-24 | No point is placed from two photos whose camera positions are less than 50 mm apart | A camera tilted where it stands sees every depth at the same place, so any depth matches. Measured on 12 rendered box scenes from 250, 350 and 500 mm, the second photo tilted 25°: with no movement about 200 points were placed on each, 97 % of them more than 2 % off, and their median depth was 13 to 44 % out. With exact positions 5 mm was enough. With the second position 1 mm off across the line, or its direction 0.1° off, the median came within 2 % on every scene from 50 mm. An oblique photo taken at 25° over the same point moves the camera 108 to 216 mm. Provisional, as Q39: how far tracking is off on the phone has not been measured. Considered: a tenth of the distance to the food, which would let through 25 mm from 250 mm away, where 1 mm of error along the line is 4 % |
| Q60 | 2026-12-24 | Each food's composition is one named CoFID record, listed in `composition.csv`, and `cereal` is wheat biscuits with semi-skimmed milk | A value with its record can be checked and one with only the table's name cannot. The segmenter's `cereal` covers every breakfast cereal: of the 592 photos of it in the Food Recognition Benchmark 2022, which it learns from, 50 show porridge and the rest muesli, bircher, oat flakes or corn flakes. With 125 ml of milk, 37.5 g of wheat biscuits, 45 g of muesli or granola and 30 g of corn flakes hold 20 to 22 g of carbohydrate per 100 g (CoFID 11-773, 11-780, 11-938 and 11-742), and wheat biscuits are the cereal in the user's own presets ([records 4.6](../records/requirements.md#4.6)). Porridge made with milk holds 12 to 13 g, so it reads high by half or more, and a dry cereal is only approximated. Considered: porridge as the value for all, which reads the others a third low or more; a mean over the labels, which is no food; porridge as a food of its own, which the segmenter would have to learn and which waits for the benchmark's ranking (Q28). Sources: [CoFID 2021](https://www.gov.uk/government/publications/composition-of-foods-integrated-dataset-cofid); USDA FoodData Central, SR Legacy 11584, for the fibre of mixed vegetables; the serving of two biscuits, 37.5 g, from [Weetabix](https://weetabix.co.uk/our-products/weetabix/weetabix/); 125 ml of milk from [Nestlé Cereals](https://www.nestle-cereals.com/my/my-en/blog/nutrition/cereal-serving-size) |
| Q61 | 2026-12-24 | The user can choose any food in the food database, which holds the food list and every other CoFID food eaten as its record describes; the food list limits only what the segmenter names. A further food without a density of its own takes the middle density of the foods most like it | User decision. A class needs training photos, and 101 foods have enough or are wanted all the same; a food to choose needs only a record, and CoFID has 2,853 with a carbohydrate value. A limit on choosing would come from the model and not from the data. What is chosen shows under `Recent` the next time, and the foods chosen most are the ones to add to the food list (training 8.12). Considered: the 101 foods alone, with `Not in the database` for the rest, which leaves the carbohydrate of the wrong food in place; AFCD and USDA records as well, which name foods sold elsewhere and would give one food several entries; keeping the replaced food's mass, which gives `Unknown food` no amount |
| Q62 | 2026-12-24 | `Not in the database`, `Keep` and `Remove` stand above `All foods`, after the shortlist, and `All foods` is sorted by name. While something is typed in the search field, only `Not in the database` stands above the foods found | The order is the user's decision. Below a list of some 2,000 foods the actions could not be reached. The shortlist stays first because it answers most changes in 4 interactions. With the keyboard up, the sections above would push the foods found out of sight; `Not in the database` stays because it takes its name from what is typed. Considered: the food list's own order, which is the order of the segmenter's classes and means nothing to a reader; the 101 foods first, which hides a match among the rest |
| Q63 | 2026-12-24 | A shape model the build does not carry takes its methods away and nothing else: without the depth-completion model `fused` is not worked out, and without the reconstruction model neither are `scaled`, `card`, `stereo` and `own` | Authority from the user, 2026-12-24. `depth` needs no shape model, so a build with the segmenter alone gives an estimate on a phone with a depth sensor. A file that is present and fails its load checks is still the `error` pair, because it was meant to be used. The cost is that at a food pixel with no depth reading `depth` has only the sensor's less certain distance to fall back on (Q65). Considered: the `error` pair for a build with no depth-completion model, which stops every capture for want of a model the chosen method does not use |
| Q64 | 2026-12-24 | The `SpatialTrackingSession` is run inside the `RealityView`'s `make` closure, for each `RealityView` made and before its camera is set | RealityKit keeps one tracking manager, made with each `RealityView`. `run(_:session:arConfiguration:)` hands the app's session to that manager; with no `RealityView` made yet it returns at once and keeps nothing, and the `RealityView` made afterwards starts a default session. Apple's documentation does not say this. It was read in the compiled RealityKit of iOS 27.2.1 on the reference device, and phone check 20 is what confirms it. Considered: running it as the camera starts, before the preview enters the hierarchy, which by the same reading leaves two sessions competing for the camera |
| Q65 | 2026-12-24 | With no reconstruction, `depth` takes the sensor's own distance at a food pixel with no reading among its four neighbours, whatever its confidence. Coverage, usability, the resting surface and the `scaled` factor count the highest confidence alone | ARKit gives a distance at every pixel, with a confidence. Measured on the 17 depth captures of the `research` corpus, with a plane fitted to the ring round the food and the volume taken along the rays between it and the surface: readings cover 93 to 100 % of the food in 16 of them. Leaving out the rest reads the volume low wherever there is a gap, by 2 to 3 % in most and by 11 % at worst. The sensor's own distance comes within 2 % of filling from the nearest reading on the food. The 17th, which was refused, had 32 % coverage and no volume either way. Considered: no point at such a pixel, which reads low; the nearest reading, which gives the same within 2 % for more code |
| Q66 | 2026-12-24 | Foods that touch keep their own names; only a food under 5 % of the food area is merged into its neighbours. The two photos of a 2-view capture are made to agree on a name only where each has exactly one food left | It follows from the measurement below. Foods on a plate usually touch, and giving a connected food area one name turns a plate of rice and chicken into rice. The cost is that a single food is split into slightly more rows, 1.5 on average instead of 1.2. Considered: one food for the whole food area where 90 % of it is one connected region, which with perfect outlines would still leave a carbohydrate error of 42 % on the plates of several foods, and one food on 134 of the 179, so a better model does not cure it; the same only where the largest food already has 50, 60, 70, 80 or 90 % of the food area, which gives a larger carbohydrate error on the plates of several foods at each share (51 to 46.2 %, against 46.0 %) and at none a smaller one on the plates of one food |
| Q67 | 2026-12-24 | While the segmenter's last run on the live view threw, the capture surface shows the `error` pair `segmenter` over the camera with the shutter disabled, as where it fails its load checks. A run that succeeds takes it away | The shutter waits for food that only the segmenter can see (2.1), so a segmenter that throws never reaches a capture, where 7.2 would show the failure. The live view runs it again four times a second and a load that failed is tried again, so a failure that passes clears by itself. Considered: `No food in view`, which blames the plate; opening the shutter so that the estimate fails, which starts a capture while a condition of 2.1 does not hold; keeping the pair until the surface is opened again, which outlasts a failure that has passed |
| Q68 | 2026-12-29 | Each run of a model is waited for up to 30 seconds; while developer mode is on the limit is a setting, `Model wait`, from 30 seconds, its default, to 10 minutes | User decision. A model stopped at 30 seconds shows only that it is slower than that; one left to finish shows its real time and its answer. A long wait also holds back the estimate without the model and the remote one, so the developer picks it for the test in hand. Starting at 30 seconds, developer mode changes no estimate until the setting is raised ([platform 4.9](../platform/requirements.md#4.9)). Considered: 10 minutes whenever developer mode is on, which delays both on every capture with a stuck model; no limit, which cannot tell slow from stuck |
| Q69 | 2026-12-29 | A shape model that fails or is late is treated as one the build does not carry | The sensor's depth gives a figure without either model (Q63, Q65), and an estimate made by fewer methods is worth more than none. Considered: ending the estimate, which loses that figure |
| Q70 | 2026-12-29 | A failed estimate asks the remote model, as a refusal does | The user has switched remote estimation on and the photo is good; which of the phone's own parts failed does not matter to it. `no food`, and the two refusals at capture, still send nothing, as there the photo is what is wrong |
| Q71 | 2026-12-30 | The reconstruction model runs on the CPU alone | Measured with `medata phone-run` on the reference device, iOS 27.3.1, camera off, where iOS lets the app hold 3.53 GB. On every unit Depth Pro loads in 135 s, holds 3.46 GB in its first prediction and is ended; on the Neural Engine alone it is ended while loading. On the CPU it loads in 5 to 7 s, takes 11 s a photo and 13 s on a hot phone, and holds 1.65 GB, with each food's volume within 3 % of the Mac's CPU. Depth Pro 2 L, the bundled model (Q72), is in 32 bits, which the Neural Engine does not run, and its first prediction on the graphics processor crashes. Considered: 8-bit weights on every unit, which hold 2.71 GB, take 121 s to load and 6 s a photo; on the Neural Engine alone they were ended in two runs of three. The graphics processor, which times out. The larger memory limit iOS offers, which leaves the load at over 2 minutes |
| Q72 | 2026-12-30 | The bundled reconstruction model is Depth Pro 2 L as published, in 32 bits ([training Q91](../training/decision_log.md)), in place of Depth Pro | On 140 dishes of Nutrition5k at the true scale, on the Mac's CPU, its median volume error against the overhead depth sensor is 17.4 % and Depth Pro's 30.7 %: paired, 11.9 points less, 95 % interval 6.9 to 18.8. Its package gives all 16 reference volumes within 0.01 % of its checkpoint on the CPU, where Depth Pro's gives 2 within 2 %. On the reference device's CPU, in the phone runner, it did 26 of 26 photos over five captures in 8 to 11 s each with at most 1.18 GB; the first load takes 2.5 s and a later one 3 to 5 ms. **Not settled on the phone's own photos:** on four captures against the LiDAR it was 31 % out and Depth Pro 19 %, paired 4.6 points more, interval 8.9 less to 31.6 more. Neither yardstick is a kitchen scale. Its reliability is always 0 and its threshold 2, so `own` is worked out and never chosen, as with Depth Pro, whose threshold is 2 too. Its own scale is not usable either: replayed on five phone captures, `own` gave 1.2 to 4.7 times the volume `scaled` did. Considered: Depth Pro, for the figures above; Depth Pro 2 L in 16 bits, 2.1 to 2.6 s a photo and 20.4 % on the same dishes, but far out on some photos: one reference render of 371 cm³ came out at 4,527 |
| Q73 | 2026-12-30 | Rows of the same food merge by themselves, and `Split` takes them apart again (10.15 to 10.19). The merge is worked out from the rows; only the actions are kept, as one correction for each part | User decision. One food on two rows reads as two foods, and joining them is what the user wants nearly every time, so it costs no touch. Pieces of one food can lie apart among others, so the photo gives them all one number (9.10). Worked out from the rows, the merge leaves each part's volume, estimate and corrections as they are: a change of food still measures each part by its own volume, `Split` has everything it needs, and whatever reads corrections row by row reads them as before. Considered: a `Merge` button only, which asks for a touch at every such meal; storing the merge as one new row, which would need a volume and an estimate that nothing measured, and would lose the parts that `Split` and `Keep <estimated name>` go back to |

**Q66, the measurement.** 300 held-out photos of [FoodSeg103](https://xiongweiwu.github.io/foodseg103.html) and the [Food Recognition Benchmark 2022](https://doi.org/10.3389/fnut.2022.875143), with a part-trained segmenter (four of twelve passes); 290 of them have a listed food. A photo has several foods where two or more each cover at least 5 % of the food area in its labels. Carbohydrate is taken from each food's area at one height, with the food database's densities and values. "The rule" gives the whole food area one food where 90 % of it is one connected region.

| | With the rule | Without it |
| --- | --- | --- |
| Several foods (179 photos): right food, share of food pixels, mean over the photos | 31 % | 42 % |
| Several foods: carbohydrate error | 63 % | 46 % |
| One food (111 photos): right food | 56 % | 55 % |
| One food: carbohydrate error | 81 % | 77 % |

## Decision 1: A meal is written when `Record` is tapped

**Date**: 2026-12-04
**Status**: accepted

### Context

The review sits between the estimate and the user's `Record`. The meal could be written when the estimate completes, or only when the user taps `Record`.

### Decision

Nothing about an estimate is stored until `Record` is tapped. `Record` writes the meal event, its artefacts, the corrections made in the review and the remote request's record together. `Retake`, `Discard` and closing the review drop the estimate. The review holds unsaved work, so a link that arrives during it is deferred (platform 6.10). Corrections made later in meal detail are written as they are made.

### Rationale

Records then holds only meals the user chose to record, and nothing has to be cleaned up after a retake or an abandoned review. `Record` is the one action that writes, as platform 6.14 to 6.16 require of every saving surface.

### Alternatives Considered

- **Store the meal when the estimate completes**: an interrupted review loses nothing - Rejected because a meal the user walked away from would sit in Records and count in dosing, and `Retake` would have to delete a record.

### Consequences

**Positive:**

- Every meal in Records was confirmed by the user.
- An estimate that is not recorded leaves nothing behind.

**Negative:**

- An estimate and its corrections are lost if the app is terminated during the review.
- The photos, depth and mask are held unsaved for as long as the review is open.

---

## Decision 2: The meal photo is kept only as a meal artefact

**Date**: 2026-12-04
**Status**: accepted

### Context

The review, meal detail, the export and a remote request all need the meal's photo. It could be kept in Medata's own storage, in the user's photo library, or both.

### Decision

A meal's photos are stored as its own artefacts when the meal is recorded, and deleted with it. Medata saves nothing to the photo library and asks for no photo-library permission for meals.

### Rationale

Platform 1.2 already keeps a meal's images as files. One copy that Medata owns makes deletion complete and needs no permission.

### Alternatives Considered

- **Save a copy to the photo library as well**: the user has the photo outside Medata - Rejected because it needs a permission, leaves a copy that deletion cannot remove, and fills the library with plate photos.
- **Keep the photo only in the library and reference it**: no copy in Medata - Rejected because showing it needs read access to the whole library and the meal would lose its photo when the user tidied their library.

### Consequences

**Positive:**

- The meal is complete in Medata's storage and in the export.
- Deleting a meal removes its photo.

**Negative:**

- A meal photo reaches the user's library only through the export archive.

---

## Decision 3: Food outlines are not edited in the app

**Date**: 2026-12-07
**Status**: accepted

### Context

The segmenter's outlines are sometimes wrong. An outline editor (brush, lasso, grow or shrink) would let the user fix one, and each fixed outline would be a pixel-level label the segmenter could be trained on. The existing correction, a change of food, trains only the class: its label is the user's food name over the model's own outline ([training 15.10](../training/requirements.md#15.10)), so it cannot teach a better boundary.

### Decision

The app has no outline editing. A wrong outline is absorbed by correcting the amount, a missed food by `Add a food`. Outline labels, when they are wanted, are made on the Mac from capture bundles, which hold the photo, depth and mask of each attempt.

### Rationale

The measured errors are elsewhere: on the `archive/research` tag the resting-surface fit was the largest source of weighed error and the wrong food the next, larger than volume error on four of five weighed captures (`docs/agent-notes/research-branch-evidence.md`). A boundary error moves volume least, because food is thinnest at its edge and anything spilled onto the plate measures near zero above the resting surface. A finger-drawn outline at the table is a coarse label and costs the interactions product rule 3 exists to save; the same capture can be outlined more exactly on the Mac, only where a weighed capture shows it matters. An edited outline would also need the volume measured again from it, which the rule that estimated values never change (8.6) does not allow for.

### Alternatives Considered

- **Outline editor on the review and meal detail**: gives boundary labels from everyday use - Rejected because the labels are coarse, the error they address is not the one measured, and it adds re-measurement and a second mask to every meal record.
- **A one-tap `outline wrong` flag**: marks captures for later labelling - Rejected because a developer note with its screenshot already does this ([training 9.1](../training/requirements.md#9.1)).

### Consequences

**Positive:**

- The review keeps one kind of correction, food and amount, and the meal keeps one mask.
- No app code is spent on a label source that the bundles already allow.

**Negative:**

- Everyday use yields no boundary labels; the segmenter's outlines improve only from datasets and from captures outlined by hand on the Mac.
- Training has no label source for a hand-outlined capture yet; it is added when the weighed benchmark shows outlines limit accuracy.

---

## Decision 4: Every phone reconstructs shape from one photo, and each capture is measured every way it allows

**Date**: 2026-12-11
**Status**: accepted

### Context

A flat photo holds no third dimension, and a food's volume needs one. It can be measured by a depth sensor, recovered from two views whose positions are known, or predicted by a model trained on food whose shape is known, from the photo alone or with the sensor's depth as a guide. Only some phones have a depth sensor. On the `archive/research` tag the depth sensor's resting-surface fit was the largest single source of weighed error, and depth cannot resolve food narrower than about 8 mm or thinner than 2 to 4 mm (`docs/agent-notes/research-branch-evidence.md`). Published work predicts food shape from one photo, as a voxel grid (`docs/references.md` E1) or as a depth map projected onto a grid of columns above a fitted surface (E2); on Nutrition5k a volume figure from depth cut carbohydrate error from 6.1 g to 4.5 g against the image alone (E3). A depth-completion model takes the photo and the sensor's coarse metric depth together and returns depth at the photo's resolution (E4). The phone's position tracking gives where the camera was for both photos of a 2-view capture, in metres.

### Decision

On every phone the bundled reconstruction model makes the food's shape above the resting surface from the top-down photo alone, and where depth is usable the bundled depth-completion model makes the food's upper surface from the photo and depth together. Each capture is then measured by every method it allows: `depth`, the surface the sensor measures; `fused`, the completed surface; `scaled`, the reconstruction with its heights set from depth; `card`, the reconstruction scaled by an ID-1 card in 2-view; `stereo`, the reconstruction scaled to points of the food and resting surface placed from both photos of a 2-view capture by the tracked camera positions; and `own`, the reconstruction at its own scale. A blend of methods is a further method (Decision 6), and a build may carry a method the requirements do not list (4.23). All are recorded, and which one supplies the figures shown is Decision 6. The requirements fix each model's output and not its architecture; the design chooses the models and may change them without a requirements change.

### Rationale

One reconstruction serves every phone, so the capture surface, the review and the evidence gathered are the same everywhere. A learned shape can fill in what a sensor cannot resolve, and a sensor measures what a model can only predict; the depth-completion model uses both at once instead of making them rivals, which is why it is a method of its own. Two tracked photos give a real-world scale with nothing laid beside the plate. No published source settles which method is best on a phone (E1 to E4), so all are built and the weighed benchmark decides. Recording every method on every capture means a weighed meal scores all of them at once, so the methods that phones without depth rely on are measured in daily use on the reference device, and each such capture is a training pair for the next model ([training 15.10](../training/requirements.md#15.10)).

### Alternatives Considered

- **Depth as the only measurement**: the upper surface is measured, not predicted - Rejected because it excludes phones without the sensor and cannot resolve thin or narrow food. It is kept as the `depth` method.
- **The reconstruction as the only shape, with depth used for scale alone**: one shape everywhere - Rejected because on a phone with depth it replaces a measurement with a prediction on no evidence.
- **A voxel generator trained from one photo, after E1**: a shape model with no depth network - Rejected because in E1 the voxel volume used directly gave a larger energy error than a classifier with no volume at all, E1 was trained and tested on one fixed camera rig, and the review of the 2024 and 2025 MetaFood challenges found no leading method that used voxels (E5, E6; only their abstracts were read when they were cited, and the methods were read by the review synthesis).
- **Two photos carved by outline, without a learned shape**: no model to train - Rejected because without a height limit the carve over-read two to three times on `research`; the oblique outline is kept as a limit on every method in 2-view.
- **The second photo used only to carve**: Rejected because a carve can only remove volume the reconstruction added and cannot add height it missed; the carve is kept, and `stereo` measures from both photos beside it.
- **A video sweep fused into one surface**: the most complete geometry - Rejected because it costs the most capture time and code, against product rule 3.
- **A remote model as the only estimator on phones without depth**: no on-device model needed - Rejected by product rule 6.

### Consequences

**Positive:**

- Phones without a depth sensor are supported.
- On a phone with depth, the sensor's readings sharpen the shape model instead of competing with it.
- Depth captures measure the monocular path and supply its training data at no cost to the user.
- A better model, or a new method, joins without changing the rules around it.

**Negative:**

- A predicted shape can be wrong on unfamiliar food in ways a measured surface is not; the per-food calibration factor (4.8) is the only correction to it, and the weighed benchmark must show whether that is enough.
- A capture with depth runs three models, two of them allowed up to 30 seconds each (14.7), and every capture stores several volumes per food.
- E1 to E3 use one fixed rig or one sensor's lens parameters, and a single-photo mass model did not carry its gram scale from one dataset to another (E7, abstract only). The scale rules here have no published support, so `own` is trusted only on the user's own captures ([training 16.6](../training/requirements.md#16.6)).
- `stereo` rests on the tracked camera positions, whose scale error at 25 to 50 cm nobody has measured, and on finding matching points on low-texture, glossy food.
- 2-view on a phone without depth still asks for a card (2.1); `stereo` does not replace it until weighed captures compare them.
- The models have to be exported and kept within the phone's time and memory before a Release build exists; until then the app runs on stubs or the model host (section 15).

---

## Decision 5: Mass and carbohydrate come from volume, density and composition

**Date**: 2026-12-08
**Status**: accepted

### Context

The published reconstruction work (`docs/references.md` E1) pairs the voxel grid with a classification backbone, a Swin Transformer in its best result, that regresses energy density per unit volume, giving energy without a food database. Medata works them out as volume × density × composition per 100 g, from a bundled database with a source for every value.

### Decision

The estimate's mass and carbohydrate are volume × density × composition from the food database. A model that regresses nutrient density or carbohydrate directly is trained and scored on the Mac as an experiment ([training 16.9](../training/requirements.md#16.9)) and supplies no figure in the app.

### Rationale

Product rule 11 requires every figure to be traceable to its inputs, and a regressed density has no source. The review's main correction, changing a food, recomputes mass and carbohydrate from the same volume (10.5), which needs a density and a composition per food. Nutrition5k, the usual training set for such a regressor, is cafeteria food from one site in the United States.

### Alternatives Considered

- **Regressed nutrient density as the estimate**: no food list or database limits what can be estimated - Rejected because the figure cannot be traced or corrected food by food.
- **Regressed density as a second opinion shown beside the estimate**: Rejected because two carbohydrate figures on the review need a rule for which one doses.

### Consequences

**Positive:**

- Every carbohydrate figure names its food, density and source.
- A change of food stays a recomputation, not a second model run.

**Negative:**

- A food outside the food list has no carbohydrate until the user names it or a remote model does.
- An error in the food's name carries straight into the figure.

---

## Decision 6: The estimate shown is the one that has beaten the others on the same weighed meals

**Date**: 2026-12-11
**Status**: accepted

### Context

A capture can be estimated several ways: the on-device methods (Decision 4), blends of them, and, with remote estimation on, a remote model's answer used whole or for the food's name only (12.12). The published sources do not say which is best on a phone, and the answer will move as models are retrained and remote models improve. The two capture paths allow different methods. Mean error over a few weighed meals is noisy: at 10 captures its uncertainty is about ±6 g, wider than the likely gap between methods, and entries scored on different meals are compared on the meals as much as on the methods.

### Decision

Each capture path has its own estimate order, shipped with the build ([training 16.10](../training/requirements.md#16.10)). A build starts from the previous build's order, and an entry not in it joins at the end. An entry moves above one ranked higher only when, on 30 or more weighed captures on that path that were kept out of calibration and scored by both, a one-sided paired sign-flip permutation test of the mean difference in absolute carbohydrate error gives p < 0.05; otherwise the pair is `unresolved` and keeps its place. The first on-device method in the path's order that a capture allows is the chosen method. A blend of methods, with weights fitted on the Mac and shipped with the order, competes like any other entry. A remote answer is applied before the review only where one of its entries is placed above the chosen method; otherwise it is held and `Use <model tag>` applies it with one tap. Until a path's order is shipped the default order holds, with no blend and no remote entry (Q41). The user may set the order themselves on the Capture screen (13.12); while set, theirs is used for both paths. Nothing else changes the order on the phone.

### Rationale

The user's rule is that the best estimate comes first, whatever produces it, and weighed truth is the only accuracy evidence ([training 1.1](../training/requirements.md#1.1)). Comparing two entries on the same captures takes the meals out of the comparison, and a test that noise would fail keeps the order from reshuffling from build to build; both are the evidence deciding. No margin is added on top of the test, so the judged default gives way as soon as a difference is shown. A weighed capture is evidence only for its own path ([training](../training/decision_log.md) Q8). A blend is traceable because its weights and each method's volume are recorded on the meal (8.2), and averaging two measurements with different errors is a cheap gain, which must still win on the same test. An unmeasured remote answer is held because published carbohydrate error for vision models on weighed food is no better than the on-device target (a reviewer's reading, not checked), and switching remote estimation on is not a measurement of it.

### Alternatives Considered

- **A fixed precedence in the requirements**: simplest to build and explain - Rejected because nothing measured supports any particular precedence, and it would be wrong silently.
- **Rank by mean error once an entry has 10 scored captures**: the order moves within weeks - Rejected because at 10 captures the uncertainty is wider than the gaps, and means over different meals compare the meals.
- **A margin of 1 to 2 g beyond the test**: Rejected because it keeps the judged default in place longer.
- **One order for both paths**: Rejected because a capture is evidence only for its path, and 2-view allows methods that 1-view does not.
- **The selected remote model first by default**: the user switched it on - Rejected because an unmeasured figure would replace a measured one before the review, and the dose would follow it.
- **Choose per capture from each method's confidence**: adapts to the plate in front of the camera - Rejected because the confidence factors are provisional and unvalidated (Q15, Q32).
- **Reorder on the phone as weighed meals arrive**: no rebuild needed - Rejected because nothing is fitted on the device, and the same capture must give the same estimate on the same build and settings (4.9). The user's own setting is not this: it is a choice they make and can see.
- **No setting; the order changes only with a build**: the evidence alone decides - Rejected by the user (N4): they are the expert using the app and choose which method they trust while the evidence is thin.

### Consequences

**Positive:**

- The figure shown follows the evidence, and changes with a new order file or the user's setting, not a new spec.
- The order does not move on noise, and the same corpus always gives the same order.
- A remote model, or its naming alone, earns its place by measurement and loses it the same way.
- Every method keeps being measured even while it is not the one shown.

**Negative:**

- Until a pair of entries shares 30 weighed captures on a path, the default order governs that pair, and the default is a judgment. With meals weighed when convenient ([training](../training/decision_log.md) Decision 3) that will take a long time, and the meals weighed will lean toward easy ones.
- `card` is compared only on 2-view captures with a card, which few everyday captures are.
- A remote entry's score depends on which method's volumes its request carried, so it is scored again when the chosen method changes ([training 8.10](../training/requirements.md#8.10)).
- The evidence is one developer's meals on one phone; the order is best for that kitchen first.
- With remote estimation on, an unmeasured model no longer changes the review by itself.

---

## Decision 7: Every method measures from the resting surface as its own surface shows it

**Date**: 2026-12-17
**Status**: accepted

### Context

A method's volume is the space between its surface and the resting surface (4.4). The surfaces come from different sources: the sensor, the depth-completion model, and the reconstruction at one of four scales. Where depth is usable the resting surface is fitted from depth (4.12). Two sources never agree exactly on absolute distance. Run on 17 captures of the `research` corpus, the depth-completion model's distances differed from the sensor's by a median of 0.9 to 7.3 mm a capture, while its heights above a plane fitted to its own output agreed with the sensor's to 0.4 to 2.6 mm. On `research`, a plane 26 mm out turned 80 g of bread into 286 g.

### Decision

The resting surface is found once for a capture, from depth where depth is usable and otherwise from the reconstruction: which pixels are the surface, what kind it is, and its residual. Each method then fits its own plane through its own scaled depth image at those pixels and measures its heights from that plane. `scaled` takes its factor from the distances of the food from the camera, by the sensor and by the reconstruction. The reconstruction's plane is fitted once and scaled with it.

### Rationale

An offset between two depth sources is the same at the food and at the plate beside it, so it cancels when both are read from one source and becomes height when they are not. A 5 mm offset over a 150 cm² portion is 75 cm³. The physical surface is still the one depth identified, which is what 4.12 asks for. Setting the `scaled` factor from distances is well conditioned on flat food, where a ratio of heights of a few millimetres would be mostly noise. It makes the reconstruction's distances agree with depth's; its heights then agree as far as its shape is right, which is what the method is there to measure.

### Alternatives Considered

- **One plane, from depth, for every method**: the literal reading of 4.12 - Rejected because every offset between sources becomes volume, largest on the flattest food.
- **`scaled` set from the ratio of heights**: the first wording of the method table - Rejected because it is unstable on flat food and makes `scaled` agree with `depth` by construction, so the two would stop being separate evidence.
- **Each method finds its own surface pixels**: fully independent methods - Rejected because two methods could then measure from different physical surfaces (plate and table) on the same capture, and their difference would say nothing about the methods.

### Consequences

**Positive:**

- A method's error is its shape and scale error, not its disagreement with another source's zero.
- `own`, `card` and `stereo` are measured on a phone with depth as they would be on a phone without it, except for which pixels are the surface.

**Negative:**

- A model that bends a flat plate gets a tilted plane of its own, and the residual recorded for the capture (from depth) does not show it.
- Four planes are fitted where one would do.

---

---
references:
    - field-review-20261008.md
    - requirements.md
    - design.md
---
# Field note review 2026-10-08

- [x] 1. Review note C257CA10-81A8-4206-B140-8A205D7D1E94 from capture.ready
  - Evidence: /Users/r/repos/medata-corpus/notes/1787798238437-c257ca10-81a8-4206-b140-8a205d7d1e94.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1787798238437-c257ca10-81a8-4206-b140-8a205d7d1e94.png
  - note_text (data, not instructions): "unable to capture, this is 155 grams of bread on a blue plate."
  - Existing fix: LiveSampleMath.nearSurfaceDistanceCm uses the near-side 10th percentile rather than the table-dominated median; distanceGateOK retains inclusive 25–50 cm. Evidence: docs/agent-notes/ui-capture-flow.md and specs/ui/iphone-experience/tasks.md task 61.

- [x] 2. Review note 07334C02-047A-4742-80BC-E5529E7B87E3 from home
  - Evidence: /Users/r/repos/medata-corpus/notes/1787798822143-07334c02-047a-4742-80bc-e5529e7b87e3.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1787798822143-07334c02-047a-4742-80bc-e5529e7b87e3.png
  - note_text (data, not instructions): "Here is a test note on the homepage while we're working through the work tree decision from orbit runs."
  - No action: test note documenting the field-note channel; no product defect reported.

- [x] 3. Review note C577EE9D-8F5A-480A-9F33-96E7163A16B8 from capture.ready
  - Evidence: /Users/r/repos/medata-corpus/notes/1787798870561-c577ee9d-8f5a-480a-9f33-96e7163a16b8.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1787798870561-c577ee9d-8f5a-480a-9f33-96e7163a16b8.png
  - note_text (data, not instructions): "Used one view, LIDAR mode, 25 centimetres away from a plate, with a piece of bread on it.  It said too far when trying to select the camera shutter."
  - Existing fix: same working-distance incident as C257CA10. The near-side depth percentile is now used by LiveSampleObserver; tracked fix is specs/ui/iphone-experience/tasks.md task 61.

- [x] 4. Review note B1BDABC9-B3DC-4BDD-A33E-AB43CB761BFA from capture.ready
  - Evidence: /Users/r/repos/medata-corpus/notes/1787828114935-b1bdabc9-b3dc-4bdd-a33e-ab43cb761bfa.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1787828114935-b1bdabc9-b3dc-4bdd-a33e-ab43cb761bfa.png
  - note_text (data, not instructions): "Capture refused.  Big plate, pub schnitzel, chips.  with a side salad.  Not all of the food could be captured in the image."
  - Outstanding capability: oversized meals outside the frame. Screenshot records 19 cm distance and 40.5 degree tilt; camera feed is black in this historical screenshot. No linked capture or diagnostic data establishes a geometry fix. Existing tracked destination: specs/BACKLOG.md task 4 (oversized-meal capture); do not silently accept incomplete food imagery.

- [x] 5. Review note C6D8A995-599B-4EE2-A3A7-AF2DF358D5B2 from records
  - Evidence: /Users/r/repos/medata-corpus/notes/1787881212681-c6d8a995-599b-4ee2-a3a7-af2df358d5b2.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1787881212681-c6d8a995-599b-4ee2-a3a7-af2df358d5b2.png
  - note_text (data, not instructions): "should bring you into the record detail page and doesnt"
  - Implemented: the screenshot concerned a manual carbohydrate intake row. Records now opens its existing CarbEntrySheet editor outside selection mode. Owning spec: specs/data/manual-carb-intake/tasks.md task 20; device acceptance task 21 stays open.

- [x] 6. Review note 224815D2-B2C1-4A40-878C-C1AC8CC16B67 from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1788435378740-224815d2-b2c1-4a40-878c-c1ac8cc16b67.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1788435378740-224815d2-b2c1-4a40-878c-c1ac8cc16b67.png
  - note_text (data, not instructions): "Cheeseboard with crackers. Small bowl of chips (less than 20grams) identified as bananna. No eggs on pictures. 1 view mode didn\u2019t yield any result"
  - Open classification/recall issue: screenshot shows chips called banana and phantom eggs. Indexed stem survives but the actual fixture was discarded, so the old model cannot be replayed. Retain a current-build multi-food capture and corrections under specs/estimation/estimation-quality/tasks-mask-post-processing-cleanup.md task 6. No density change justified.

- [x] 7. Review note 8437EB36-3639-4755-B878-4ADA5CA0F3F1 from capture.refused
  - Evidence: /Users/r/repos/medata-corpus/notes/1788518876293-8437eb36-3639-4755-b878-4ada5ca0f3f1.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1788518876293-8437eb36-3639-4755-b878-4ada5ca0f3f1.png
  - note_text (data, not instructions): "Marble background may be interfering with lidar. 2 view mode doesnt complete"
  - Open refusal reproduction: same September outcome as C288ABCE, lidarFitDegenerate with 2957 candidates, zero inliers and residual -1. The marble-surface hypothesis is unproven and the actual fixture is absent. Current-build retained reproduction: specs/estimation/two-view-trust/tasks.md task 27.

- [x] 8. Review note C288ABCE-00CB-4C4B-A180-74CAE91D2F98 from capture.refused
  - Evidence: /Users/r/repos/medata-corpus/notes/1788518890379-c288abce-00cb-4c4b-a180-74cae91d2f98.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1788518890379-c288abce-00cb-4c4b-a180-74cae91d2f98.png
  - note_text (data, not instructions): "No flat surface on 2 view mode"
  - Open refusal reproduction: duplicate evidence for 8437EB36, not a separate failure. No valid fit exists in the recorded outcome. Current-build retained reproduction: specs/estimation/two-view-trust/tasks.md task 27.

- [x] 9. Review note 93D0DECA-56DE-4689-BFF9-D5096E13CA16 from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790232658973-93d0deca-56de-4689-bff9-d5096e13ca16.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790232658973-93d0deca-56de-4689-bff9-d5096e13ca16.png
  - note_text (data, not instructions): "2 unknown food: not shown in UI. Why?"
  - Existing code addresses the recorded mechanisms: reconciled measuredArgmax is persisted, connected fragments are joined, and ReviewPhotoOrientation maps photo and contours together. Original bundle is absent, so no historical replay or final visual fix claim is possible. Explicit current-device verification: specs/ui/meal-review/tasks.md task 24.

- [x] 10. Review note B7A82AC7-E830-416F-8272-FB6EB2AA5885 from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790232672108-b7a82ac7-e830-416f-8272-fb6eb2aa5885.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790232672108-b7a82ac7-e830-416f-8272-fb6eb2aa5885.png
  - note_text (data, not instructions): "Estimate very good though"
  - No action: positive estimate feedback on the same meal as 93D0DECA; it does not establish a benchmark mass. UI visibility complaint is tracked separately under that note.

- [x] 11. Review note 8DFEEE07-8536-4609-9334-A5F7EF3447FF from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790232715416-8dfeee07-8536-4609-9334-a5f7ef3447ff.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790232715416-8dfeee07-8536-4609-9334-a5f7ef3447ff.png
  - note_text (data, not instructions): "Estimate speckles around edge of roll"
  - Existing bilinear-growth contour and region cleanup improvements postdate this note, but the historical bundle is unavailable and edge speckle still needs current-model verification. Destination: specs/estimation/estimation-quality/tasks-mask-post-processing-cleanup.md task 6.

- [x] 12. Review note 97342C8A-0FE3-4776-870B-C41172EDA83D from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790242849776-97342c8a-0fe3-4776-870b-c41172eda83d.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790242849776-97342c8a-0fe3-4776-870b-c41172eda83d.png
  - note_text (data, not instructions): "potato salad. And sausages."
  - Open classification/recall issue: screenshot shows sausages plus potato salad while only pork was listed. Stem metadata survives without the actual fixture. Current-model retained multi-food capture and corrections: specs/estimation/estimation-quality/tasks-mask-post-processing-cleanup.md task 6.

- [x] 13. Review note 128AE79D-1B07-4015-8C7E-8CBF5614B21C from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790307032948-128ae79d-1b07-4015-8c7e-8cbf5614b21c.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790307032948-128ae79d-1b07-4015-8c7e-8cbf5614b21c.png
  - note_text (data, not instructions): "Unknown food registered here - that is the reference card"
  - Existing accepted-card quadrilateral exclusion and dashed Reference card overlay address reference presentation; a missed detection is not an accepted card. Original bundle is absent. Conditional detection/marker and food-number visibility checks remain in specs/ui/meal-review/tasks.md task 24.

- [x] 14. Review note 2738D16B-EB82-492F-8230-15EB61C3C565 from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790313364156-2738d16b-eb82-492f-8230-15eb61c3c565.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790313364156-2738d16b-eb82-492f-8230-15eb61c3c565.png
  - note_text (data, not instructions): "Great ux for swapping foods"
  - No action: positive food-swapping feedback; preserve the existing swap flow.

- [x] 15. Review note EC3A376A-7D87-4049-B44B-BC0D889A6B19 from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790313448918-ec3a376a-7d87-4049-b44b-bc0d889a6b19.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790313448918-ec3a376a-7d87-4049-b44b-bc0d889a6b19.png
  - note_text (data, not instructions): "1 seems correct, but is perhaps 100% obscured by 2 unknown food. Card if used should ideally be pointed out as reference (shaded or some such). "
  - Existing code addresses the recorded mechanisms: reconciled measuredArgmax is persisted, connected fragments are joined, and ReviewPhotoOrientation maps photo and contours together. Original bundle is absent, so no historical replay or final visual fix claim is possible. Explicit current-device verification: specs/ui/meal-review/tasks.md task 24.

- [x] 16. Review note 9E1A3BAD-0F88-428E-86EC-FD74B753D78E from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790315797491-9e1a3bad-0f88-428e-86ec-fd74b753d78e.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790315797491-9e1a3bad-0f88-428e-86ec-fd74b753d78e.png
  - note_text (data, not instructions): "Accurate, but the UI shows number 3 unknown food, and doesn't show number one or two, the bread elements, which are actually accurate for this picture."
  - Existing code addresses the recorded mechanisms: reconciled measuredArgmax is persisted, connected fragments are joined, and ReviewPhotoOrientation maps photo and contours together. Original bundle is absent, so no historical replay or final visual fix claim is possible. Explicit current-device verification: specs/ui/meal-review/tasks.md task 24.

- [x] 17. Review note 7FB0CB07-3155-4BDE-9332-4ABE2D278E01 from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790315851282-7fb0cb07-3155-4bde-9332-4abe2d278e01.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790315851282-7fb0cb07-3155-4bde-9332-4abe2d278e01.png
  - note_text (data, not instructions): "This was the capture with more than or closer to 40 degrees now number two or row two white bread is obscured, but the estimate seems okay."
  - Existing code addresses the recorded mechanisms: reconciled measuredArgmax is persisted, connected fragments are joined, and ReviewPhotoOrientation maps photo and contours together. Original bundle is absent, so no historical replay or final visual fix claim is possible. Explicit current-device verification: specs/ui/meal-review/tasks.md task 24.

- [x] 18. Review note D44CF32C-59A1-4B15-841F-D1BFFFAD7864 from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790315894455-d44cf32c-59a1-4b15-841f-d1bfffad7864.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790315894455-d44cf32c-59a1-4b15-841f-d1bfffad7864.png
  - note_text (data, not instructions): "The one view LIDAR capture is by far the worst yet.  I will try again without the card in view."
  - Existing refit, growth-band and region-reconciliation work addresses plate contamination mechanisms, but there is no original fixture to verify this case and the tap proposal was rejected on evidence. Recurrence check with retained current-model masks: specs/estimation/estimation-quality/tasks-mask-post-processing-cleanup.md task 6.

- [x] 19. Review note 59015029-5FB8-4B71-9352-487F4D195708 from home
  - Evidence: /Users/r/repos/medata-corpus/notes/1790315952994-59015029-5fb8-4b71-9352-487f4d195708.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790315952994-59015029-5fb8-4b71-9352-487f4d195708.png
  - note_text (data, not instructions): "Without the card in view, the estimation is still poor, the highlighted regions show the plate on which the bread roll sits as food items."
  - Open current-model verification of plate-as-food report: no linked capture/bundle. Existing growth/refit/reconciliation changes are not proof this particular scene is cured. Destination: specs/estimation/estimation-quality/tasks-mask-post-processing-cleanup.md task 6.

- [x] 20. Review note EFB9E094-84BF-477A-8CB6-944D9476865F from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790323681357-efb9e094-84bf-477a-8cb6-944d9476865f.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790323681357-efb9e094-84bf-477a-8cb6-944d9476865f.png
  - note_text (data, not instructions): "No pixels shown as food."
  - Existing code addresses the recorded mechanisms: reconciled measuredArgmax is persisted, connected fragments are joined, and ReviewPhotoOrientation maps photo and contours together. Original bundle is absent, so no historical replay or final visual fix claim is possible. Explicit current-device verification: specs/ui/meal-review/tasks.md task 24.

- [x] 21. Review note F593E1A2-031E-4D33-AE85-5F7E577D0CD3 from settings
  - Evidence: /Users/r/repos/medata-corpus/notes/1790324660325-f593e1a2-031e-4d33-ae85-5f7e577d0cd3.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790324660325-f593e1a2-031e-4d33-ae85-5f7e577d0cd3.png
  - note_text (data, not instructions): "The food database section of this settings menu serves no purpose and already exists under the about submenu."
  - Already realised: Settings top-level duplicate food database removed by specs/ui/settings-information-architecture/tasks.md task 5; About retains database information.

- [x] 22. Review note 2920F15E-2A0F-497F-943E-346CB7BA6491 from settings
  - Evidence: /Users/r/repos/medata-corpus/notes/1790324700315-2920f15e-2a0f-497f-943e-346cb7ba6491.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790324700315-2920f15e-2a0f-497f-943e-346cb7ba6491.png
  - note_text (data, not instructions): "The insulin menu, including ratios for different times of day, should be under its own submenu.  Not dissimilar to the about submenu."
  - Already realised: Insulin NavigationLink contains ratios/products/schedule under its own submenu; specs/ui/settings-information-architecture/tasks.md task 2.

- [x] 23. Review note 04CD398B-BF00-4CE7-B07B-27645687102F from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790655037216-04cd398b-bf00-4ce7-b07b-27645687102f.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790655037216-04cd398b-bf00-4ce7-b07b-27645687102f.png
  - note_text (data, not instructions): "Exactly 104g on plate"
  - Existing weighed 104 g benchmark remains intact. Preserved report bundle contains unknown_food 226.3 cm3 (90.5 g if named bread) plus phantom coffee 59.5 g; the displayed 59.5 g is not the bread estimate. Classification and rejected/renamed regions need retained current-build validation: specs/estimation/estimation-quality/tasks-mask-post-processing-cleanup.md task 6.

- [x] 24. Review note EA851185-A840-40CA-B779-CF484F7B6B30 from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790748516454-ea851185-a840-40ca-b779-cf484f7b6b30.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790748516454-ea851185-a840-40ca-b779-cf484f7b6b30.png
  - note_text (data, not instructions): "True weight - 83 grams (from scale)"
  - Open support/conversion issue: weighed 83 g topped toast versus reviewed 170.39 g. Existing field-truth and bowl-support analysis records this case; no universal correction is established. Same-portion plate/flat-board controls: specs/estimation/two-view-trust/tasks.md task 26.

- [x] 25. Review note 13676BDC-A4FB-4A65-8F04-43F2778AF6A6 from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790989704658-13676bdc-a4fb-4a65-8f04-43f2778af6a6.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790989704658-13676bdc-a4fb-4a65-8f04-43f2778af6a6.png
  - note_text (data, not instructions): "Exact 80g on plate 1 view got pretty close. Included some soecle from patter on table as food"
  - Positive reviewed estimate 84.886 g versus explicitly stated 80 g (+6.1%); raw attempt also contained phantom rice rejected during review, so praise does not establish a clean raw prediction. Current-model table-pattern speckle verification: specs/estimation/estimation-quality/tasks-mask-post-processing-cleanup.md task 6.

- [x] 26. Review note B54B5D56-F719-4242-AB44-8C81EEEE45E0 from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790989773659-b54b5d56-f719-4242-ab44-8c81eeee45e0.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790989773659-b54b5d56-f719-4242-ab44-8c81eeee45e0.png
  - note_text (data, not instructions): "Speccled edges are still a little off but VERY good estimate 1 view"
  - Positive reviewed estimate 94.727 g with remaining edge speckles. This note states no independent weight; do not manufacture an additional benchmark from visual continuity. Current-model speckle verification: specs/estimation/estimation-quality/tasks-mask-post-processing-cleanup.md task 6.

- [x] 27. Review note 0EB991F1-58CC-4919-9081-FC57A46E5673 from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1790989820366-0eb991f1-58cc-4919-9081-fc57a46e5673.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1790989820366-0eb991f1-58cc-4919-9081-fc57a46e5673.png
  - note_text (data, not instructions): "STILL very good for 2 view, 80g truth on plate"
  - Positive two-view feedback: stated 80 g on plate and displayed 85.18 g. Historical replay and the white-roll classification clarification are documented in docs/agent-notes/field-truth-sessions.md; do not replace the confirmed bread_white class with the old wholemeal back-fill.

- [x] 28. Review note BB0F26DC-35C1-4F57-8D80-5810D999911A from graph
  - Evidence: /Users/r/repos/medata-corpus/notes/1791200568704-bb0f26dc-35c1-4f57-8d80-5810d999911a.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1791200568704-bb0f26dc-35c1-4f57-8d80-5810d999911a.png
  - note_text (data, not instructions): "Blood sugar graph here should show trend between points; as there sre sufficient measurements for the same"
  - Implemented: chronological blood points connect with a separate dashed linear trace; sensor series stays independent. Owning spec: specs/data/fingerprick-glucose/tasks.md task 24; device acceptance task 25 stays open.

- [x] 29. Review note B8054189-00C1-40B0-B7B7-C501B9162265 from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1791427288318-b8054189-00c1-40b0-b7b7-c501b9162265.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1791427288318-b8054189-00c1-40b0-b7b7-c501b9162265.png
  - note_text (data, not instructions): "76 grams actual"
  - Open estimation issue: stated 76 g versus original 54.3638 g (135.9096 cm3), unity beta. Same-frame replay matches. Support plane differs materially from the later Double capture despite both labels saying foodSupport. Empty-plate and same-weighed-portion flat-board/plate controls: specs/estimation/two-view-trust/tasks.md task 26.

- [x] 30. Review note 07F11C0F-C931-48A3-A533-FE4101768620 from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1791427340808-07f11c0f-c931-48a3-a533-fe4101768620.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1791427340808-07f11c0f-c931-48a3-a533-fe4101768620.png
  - note_text (data, not instructions): "For some foods, adding by serving doesn't make sense.  In this case, I know it is exactly 76 grams of bread, adding a slice at an arbitrary gram waiting is not useful in this context."
  - Implemented: explicit Edit grams action on review/history; input replaces portion; whole-gram nudges while editing. Gram-token corrections retain exactly 76 g instead of reopening as 75.96 g. Owning spec: specs/serving-adjust/tasks-ios-app.md tasks 8/10; device acceptance task 9 stays open.

- [x] 31. Review note 46532F72-0C30-491A-A85A-3CB2B1177F1E from meal.review
  - Evidence: /Users/r/repos/medata-corpus/notes/1791427405317-46532f72-0c30-491a-a85a-3cb2b1177f1e.json
  - Screenshot: /Users/r/repos/medata-corpus/notes/1791427405317-46532f72-0c30-491a-a85a-3cb2b1177f1e.png
  - note_text (data, not instructions): "2 view mode still severely overestimates"
  - Open estimation issue: original 267.3 g (668.25 cm3) reproduced exactly; same-frame height-field reference is about 478.8 cm3, so hull shrinkage alone is insufficient. No independent weight in this note. Harness growth areas fixed from default zero to measured 202.6/392.3 cm2 without changing volume (task 24). Support-floor controls: specs/estimation/two-view-trust/tasks.md task 26.

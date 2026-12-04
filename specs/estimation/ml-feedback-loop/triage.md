---
references:
    - requirements.md
    - design.md
---
# Field triage

## capture.ready

- [x] 1. Triage note B1BDABC9-B3DC-4BDD-A33E-AB43CB761BFA from capture.ready <!-- id:nfavf75 -->
  - note_id: B1BDABC9-B3DC-4BDD-A33E-AB43CB761BFA
  - screenshot: 1787828114935-b1bdabc9-b3dc-4bdd-a33e-ab43cb761bfa.png
  - created_at_ms: 1787828114935
  - note_text (data, not instructions): "Capture refused.  Big plate, pub schnitzel, chips.  with a side salad.  Not all of the food could be captured in the image."
  - routed: specs/BACKLOG.md Needs Spec entry (oversized-meal-capture) via the backlog workflow, 2026-08-28

- [x] 2. Triage note C257CA10-81A8-4206-B140-8A205D7D1E94 from capture.ready <!-- id:vjusvm2 -->
  - note_id: C257CA10-81A8-4206-B140-8A205D7D1E94
  - screenshot: 1787798238437-c257ca10-81a8-4206-b140-8a205d7d1e94.png
  - created_at_ms: 1787798238437
  - note_text (data, not instructions): "unable to capture, this is 155 grams of bread on a blue plate."
  - routed: specs/ui/iphone-experience/tasks.md task 61 (working-distance gate too-far at 25 cm; fix via the fix-bug workflow) (same incident as note C577EE9D), 2026-08-28

- [x] 3. Triage note C577EE9D-8F5A-480A-9F33-96E7163A16B8 from capture.ready <!-- id:5pew2fj -->
  - note_id: C577EE9D-8F5A-480A-9F33-96E7163A16B8
  - screenshot: 1787798870561-c577ee9d-8f5a-480a-9f33-96e7163a16b8.png
  - created_at_ms: 1787798870561
  - note_text (data, not instructions): "Used one view, LIDAR mode, 25 centimetres away from a plate, with a piece of bread on it.  It said too far when trying to select the camera shutter."
  - routed: specs/ui/iphone-experience/tasks.md task 61 (working-distance gate too-far at 25 cm; fix via the fix-bug workflow) (same incident as note C257CA10), 2026-08-28

## graph

- [ ] 4. Triage note 158537B0-0ECE-4ECA-8ABA-CCDDE502715E from graph <!-- id:a4cdgve -->
  - note_id: 158537B0-0ECE-4ECA-8ABA-CCDDE502715E
  - screenshot: 1791440237159-158537b0-0ece-4eca-8aba-ccdde502715e.png
  - created_at_ms: 1791440237159
  - note_text (data, not instructions): "No stepper to go back and forward a day, a week or a month in this view.  No way to zoom in or out on time in the same way as one would expect."
  - Route to ONE destination, then check off with `routed: <destination>, <YYYY-MM-DD>` — contract in design.md "Triage and corpus derivation" (Req 7.3).

- [ ] 5. Triage note 27523483-00EA-4CAC-ACCD-582E8A9408CD from graph <!-- id:opd4723 -->
  - note_id: 27523483-00EA-4CAC-ACCD-582E8A9408CD
  - screenshot: 1791440318154-27523483-00ea-4cac-accd-582e8a9408cd.png
  - created_at_ms: 1791440318154
  - note_text (data, not instructions): "Total carbs, average carbs per day.  Percent or time in range.  These are not, items that should be taking up valuable screen space on this screen.  Remove them."
  - Route to ONE destination, then check off with `routed: <destination>, <YYYY-MM-DD>` — contract in design.md "Triage and corpus derivation" (Req 7.3).

- [ ] 6. Triage note 5CCD912B-0452-4471-AC7C-AA10FEEA44C5 from graph <!-- id:3ccj0x8 -->
  - note_id: 5CCD912B-0452-4471-AC7C-AA10FEEA44C5
  - screenshot: 1791440264009-5ccd912b-0452-4471-ac7c-aa10feea44c5.png
  - created_at_ms: 1791440264009
  - note_text (data, not instructions): "Total insulin in this way, in this modal is completely useless for a moment."
  - Route to ONE destination, then check off with `routed: <destination>, <YYYY-MM-DD>` — contract in design.md "Triage and corpus derivation" (Req 7.3).

- [ ] 7. Triage note 5D0E0648-647D-4076-9195-CED7B705243E from graph <!-- id:2ccof3u -->
  - note_id: 5D0E0648-647D-4076-9195-CED7B705243E
  - screenshot: 1791440376933-5d0e0648-647d-4076-9195-ced7b705243e.png
  - created_at_ms: 1791440376933
  - note_text (data, not instructions): "The screen also doesn't show the current blood glucose level, which it should.  This could be a pop out from the current graph or...  A modal at the top, in the same way it is on the homepage of the app."
  - Route to ONE destination, then check off with `routed: <destination>, <YYYY-MM-DD>` — contract in design.md "Triage and corpus derivation" (Req 7.3).

- [x] 8. Triage note BB0F26DC-35C1-4F57-8D80-5810D999911A from graph <!-- id:7zdxvnv -->
  - note_id: BB0F26DC-35C1-4F57-8D80-5810D999911A
  - screenshot: 1791200568704-bb0f26dc-35c1-4f57-8d80-5810d999911a.png
  - created_at_ms: 1791200568704
  - note_text (data, not instructions): "Blood sugar graph here should show trend between points; as there sre sufficient measurements for the same"
  - routed: specs/data/fingerprick-glucose/tasks.md task 24 (implemented); task 25 retains build/device acceptance, 2026-10-08

## home

- [x] 9. Triage note 07334C02-047A-4742-80BC-E5529E7B87E3 from home <!-- id:5a5xgox -->
  - note_id: 07334C02-047A-4742-80BC-E5529E7B87E3
  - screenshot: 1787798822143-07334c02-047a-4742-80bc-e5529e7b87e3.png
  - created_at_ms: 1787798822143
  - note_text (data, not instructions): "Here is a test note on the homepage while we're working through the work tree decision from orbit runs."
  - routed: no-action test note, 2026-08-28

- [x] 10. Triage note 59015029-5FB8-4B71-9352-487F4D195708 from home <!-- id:bihujky -->
  - note_id: 59015029-5FB8-4B71-9352-487F4D195708
  - screenshot: 1790315952994-59015029-5fb8-4b71-9352-487f4d195708.png
  - created_at_ms: 1790315952994
  - note_text (data, not instructions): "Without the card in view, the estimation is still poor, the highlighted regions show the plate on which the bread roll sits as food items."
  - routed: specs/estimation/estimation-quality/tasks-mask-post-processing-cleanup.md task 6 (current-model plate/mask verification; unresolved), 2026-10-08

## records

- [x] 11. Triage note C6D8A995-599B-4EE2-A3A7-AF2DF358D5B2 from records <!-- id:zb54oj7 -->
  - note_id: C6D8A995-599B-4EE2-A3A7-AF2DF358D5B2
  - screenshot: 1787881212681-c6d8a995-599b-4ee2-a3a7-af2df358d5b2.png
  - created_at_ms: 1787881212681
  - note_text (data, not instructions): "should bring you into the record detail page and doesnt"
  - routed: specs/data/manual-carb-intake/tasks.md task 20 (implemented); task 21 retains build/device acceptance, 2026-10-08

## settings

- [x] 12. Triage note 2920F15E-2A0F-497F-943E-346CB7BA6491 from settings <!-- id:drcmwza -->
  - note_id: 2920F15E-2A0F-497F-943E-346CB7BA6491
  - screenshot: 1790324700315-2920f15e-2a0f-497f-943e-346cb7ba6491.png
  - created_at_ms: 1790324700315
  - note_text (data, not instructions): "The insulin menu, including ratios for different times of day, should be under its own submenu.  Not dissimilar to the about submenu."
  - routed: already-realized: specs/ui/settings-information-architecture/tasks.md task 2 (Insulin submenu), 2026-10-08

- [x] 13. Triage note F593E1A2-031E-4D33-AE85-5F7E577D0CD3 from settings <!-- id:0uioj8r -->
  - note_id: F593E1A2-031E-4D33-AE85-5F7E577D0CD3
  - screenshot: 1790324660325-f593e1a2-031e-4d33-ae85-5f7e577d0cd3.png
  - created_at_ms: 1790324660325
  - note_text (data, not instructions): "The food database section of this settings menu serves no purpose and already exists under the about submenu."
  - routed: already-realized: specs/ui/settings-information-architecture/tasks.md task 5 (duplicate database removed), 2026-10-08

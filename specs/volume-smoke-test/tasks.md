---
references:
    - specs/volume-smoke-test/smolspec.md
---
# Volume smoke test

- [ ] 1. Scenes are rendered from MetaFood3D meshes <!-- id:ayredwa -->
  - Each mesh, standing on a flat plane, yields colour frames, exact food outlines, depth and camera positions for a top-down view, a view tilted 25 degrees and an arc of at least 90 degrees
  - The renderer, metadata derivation and millimetre unit gate come from the research branch (smolspec, Reused from research) with their tests
  - Depth can also be produced at 256 x 192 with 5 mm Gaussian noise from a fixed seed
  - Verified by tests on a cube and a hemisphere of known size: rendered depth matches the analytic value within 1 mm

- [ ] 2. One shared routine fits the resting surface <!-- id:ayredwb -->
  - Given a scene's depth and food outline it returns the plane the food sits on and its distance from the true plane where that is known
  - Verified by tests: recovers a known plane within 1 mm on rendered scenes, with and without degraded depth
  - Blocked-by: ayredwa (Scenes are rendered from MetaFood3D meshes)

- [ ] 3. Single shot measures volume <!-- id:ayredwc -->
  - Volume between the food's upper surface in one top-down frame and the resting surface
  - Verified by tests: within 2 % on the rendered cube and hemisphere with clean depth
  - Blocked-by: ayredwb (One shared routine fits the resting surface)

- [ ] 4. Two view measures volume <!-- id:ayredwd -->
  - Space above the resting surface inside the outline in both the top-down and the 25 degree frame, capped at the height depth measures
  - Verified by tests: within 2 % on the cube; the hemisphere figure is asserted against its expected value for this method; a scene whose two frames do not overlap is reported as unmeasured with a reason
  - Blocked-by: ayredwb (One shared routine fits the resting surface)

- [ ] 5. Sweep measures volume <!-- id:ayredwe -->
  - Depth from every frame of the arc fused into one surface, volume taken down to the resting surface
  - Verified by tests: within 2 % on the cube and hemisphere with clean depth; the same inputs give the same figure
  - Blocked-by: ayredwb (One shared routine fits the resting surface)

- [ ] 6. Stage A runs and reports <!-- id:ayredwf -->
  - At least 100 objects over at least 20 categories, once with clean depth and once degraded
  - The report holds every figure the smolspec requires per method, lists unmeasured scenes with reasons, and is identical on a second run
  - Verified by a test on a three-object fixture and by the full run completing
  - Blocked-by: ayredwc (Single shot measures volume), ayredwd (Two view measures volume), ayredwe (Sweep measures volume)

- [ ] 7. Developer weighs and records ten plates <!-- id:ayredwh -->
  - For the developer; nothing but task 9 waits on it
  - Ten plates on the iPhone 16 Pro, at least five different foods, at least two piled or granular; each food weighed on a kitchen scale before capture; one colour-and-depth sweep per plate with an existing recorder app
  - The weights and food names are written to one file beside the recordings

- [ ] 8. A phone recording loads as a scene <!-- id:ayredwg -->
  - Starts by confirming on one recording that the recorder's export holds metric depth, camera positions and lens parameters for every frame; if it does not, stop and report which is missing
  - The top-down frame, the frame nearest 25 degrees and the arc are picked from the one recording
  - Food outlines come from an existing promptable segmentation model, one prompt per food, and are saved so every method uses the same ones
  - Verified by tests on one committed sample recording: frame selection and the loaded depth scale
  - Blocked-by: ayredwb (One shared routine fits the resting surface)

- [ ] 9. Stage B runs, and the report states the verdict <!-- id:ayredwi -->
  - Mass error per method from volume times one recorded density per food; carbohydrate error in grams and the share within 10 g; the resting-surface distance per plate
  - The five weighed captures from the research branch are listed as earlier results, outside the verdict
  - The verdict follows the smolspec's rule, including not measured below ten plates
  - Output is docs/research/volume-smoke-test.md with a CSV of per-scene figures; verified by a test of the verdict rule on fixed figures
  - Blocked-by: ayredwf (Stage A runs and reports), ayredwh (Developer weighs and records ten plates), ayredwg (A phone recording loads as a scene)

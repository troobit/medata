# Decision Log: Volume smoke test

## Quick Decisions

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| Q1 | 2026-12-05 | Stage A renders from the MetaFood3D meshes; the dataset's RGB-D videos are not used | The videos carry no camera positions and store depth as JPEG images, so two of the three methods cannot run on them |
| Q2 | 2026-12-05 | The renderer, metadata derivation and unit gate are copied from the `research` branch; the three volume methods are written new | The data plumbing is proven and unchanged; the estimators on `research` carry a reference card, grown food regions and height caps that the specs do not have, and their two-photo path had defects recorded in its audit |
| Q3 | 2026-12-05 | The verdict rests on Stage B only, and needs a 5-point lower error to adopt two view or sweep | Rendered depth flatters every method; a second photo or a sweep costs capture time and code, so a small gain does not pay for it |
| Q4 | 2026-12-05 | The five weighed captures from the `research` branch are shown in the report and left out of the verdict | They are all bread, were made by different code, and have no sweep; they are context, not a fair comparison |
| Q5 | 2026-12-05 | Stage B is captured with an existing recorder app, not Medata | The experiment must not depend on the app being built, nor the app on it: 1-view is built without waiting for the verdict (estimation Q31) |

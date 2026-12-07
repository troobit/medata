# Specs rewrite

- [ ] 1. platform spec
  - Sources: _source/platform.md sections 1-13 and 16; _source/frontend.md sections 1, 11.1, 12.1, 12.6, 12.7, 13, 14, 15, 17
  - Process rules (_source/platform.md sections 14, 15) go to the repository AGENTS.md, not into this spec
  - Replace old IDs (UI-n, EST-n, ...) and design/ paths in platform/visual/ with links to the new requirements
  - Add the list of shared elements to platform/visual/components.md (platform 9.7)
  - Remove accessibility requirements from platform/visual/ pages (out of scope, platform decision Q4)
  - _source/ says field and product profiles; these are now developer mode on and off in one Release build (platform decision 4)
  - [x] 1.1. requirements.md approved
  - [x] 1.2. design.md approved
  - [ ] 1.3. tasks.md approved

- [ ] 2. records spec
  - Sources: _source/data.md sections 1, 5, 6, 7.1-7.4, 8.3, 10, 11, 16.4; _source/frontend.md sections 7, 8, 9, 16; _source/integrations.md sections 3, 11
  - Workouts from Apple Health (_source/integrations.md section 3) are dropped: the developer wears no watch, so the import cannot be tested. Activity is hand-entered only; nothing may rule out adding an import later
  - Records timeline: `cgm` readings arrive every few minutes and would fill the screen, so the view can collapse or hide them, with basic filtering by record type (_source/frontend.md 7.1 says no filters; that is overturned)
  - Provenance labels are `cgm` and `bgl`, unexplained
  - Deletion is final (product rule 15): deleting a record removes everything derived from it, in single and bulk deletes
  - Keep the event log open to further kinds of personal data (docs/drivers.md): a new kind of record is a new event type, with no change to existing ones
  - The export is a plain archive; Medata has no dependency on medreg
  - [x] 2.1. requirements.md approved
  - [ ] 2.2. design.md approved
  - [ ] 2.3. tasks.md approved

- [ ] 3. glucose spec
  - Sources: _source/data.md sections 8, 9; _source/integrations.md sections 1, 2, 4, 5, 6; _source/frontend.md sections 2, 11.2-11.5, 12.2
  - Provenance values in data are `cgm` and `bgl` (_source/ says `sensor` and `blood`); do not expand or explain the acronyms anywhere
  - Every `cgm` reading the Libre 3+ gives is stored, one a minute; the records bounds (records 9.8, 10.12, 11.14) assume it
  - Owns: a widget that cannot read credentials shows its last stored state; Apple Health hides read denial and cannot be read while the phone is locked
  - The sensor is the FreeStyle Libre 3+ (not the Libre 2+). A spare disposable Libre 3+ is available for capturing its Bluetooth traffic, to work out the direct connection; that capture needs the developer and the sensor, so it is an early task for the developer in the glucose task list; it does not hold up the glucose design or any other task that can proceed without it
  - Adopt and update the existing direct-sensor work instead of starting again: ~/repos/medata/specs/data/cgm-direct/ (requirements, design, prerequisites, tasks, decisions), ~/repos/medata/docs/agent-notes/libre3-direct-ble.md (feasibility; out of date), ~/repos/medata/docs/research/libre-rea.md. It splits the work into a Bluetooth heartbeat that wakes the cloud fetch (proven) and on-device decryption of the value. Those notes are out of date: on-device decryption is not blocked, the tools for it are in hand, and what remains is the instruction and process for it
  - New: glucose values are read from the Libre sensor directly; _source/integrations.md section 6 describes only a wake signal and is replaced
  - [x] 3.1. requirements.md approved
  - [ ] 3.2. design.md approved
  - [ ] 3.3. tasks.md approved

- [ ] 4. dosing spec
  - Sources: _source/data.md sections 7.5, 12, 13, 14, 15, 16; _source/integrations.md section 9; _source/frontend.md sections 2.2, 10, 12.4
  - Glucose provenance in the working and the calculation snapshot is `cgm` or `bgl`
  - State band hours, the IOB curve and every constant in this spec; do not define anything by reference to medreg
  - Dosing parameters are typed by the user in Settings; no import
  - Open: the default time offered for carbohydrate entered from the low line (dosing 15.3) is the low's first reading. Find from published evidence whether the low's start, its lowest reading or some minutes before glucose turns up is the better default; record the source in docs/references.md and change 15.3 if it differs. Closed when 15.3 cites its source
  - [x] 4.1. requirements.md approved
  - [ ] 4.2. design.md approved
  - [ ] 4.3. tasks.md approved

- [ ] 5. estimation spec
  - Sources: _source/estimation.md; _source/data.md sections 2, 3, 4; _source/frontend.md sections 3, 4, 5, 6, 12.3, 12.5, 14.8; _source/integrations.md sections 8, 10
  - Deletion is final (product rule 15): _source/data.md 4.5 and 10.3 and _source/estimation.md 17.3 keep correction and outcome records after a meal is deleted; they are now deleted with it
  - Owns: a meal estimated by the Debug stub segmenter is recorded as such, so it never passes as a real estimate
  - Owns: the per-shutter-tap log trail (fired or blocked, stage start, end and duration)
  - iOS has no motion permission to deny; drop the old 'Motion access denied' state
  - Largest spec: decide in its requirements phase whether it needs sub-folders (capture, review, remote)
  - Design volume measurement as one replaceable step with 1-view as the default; 2-view is a second work stream whose tasks are blocked by the smoke test's verdict (item 7, estimation decision Q31)
  - [x] 5.1. requirements.md approved
  - [ ] 5.2. design.md approved
  - [ ] 5.3. tasks.md approved

- [ ] 6. training spec
  - Sources: _source/training-pipeline.md; benchmark and estimation-log rows of _source/frontend.md section 12.1
  - Deletion is final (product rule 15): deleting a meal deletes its capture bundle and notes on the phone; decide what happens to copies already pulled to the Mac corpus
  - Define the developer settings and what the estimation log records (platform 4.5-4.8)
  - Owns: every shipped model and food database records the strictest licence among its source data (platform 8.4 reads it)
  - Decide in its requirements phase whether the field loop needs its own sub-folder
  - [x] 6.1. requirements.md approved
  - [ ] 6.2. design.md approved
  - [ ] 6.3. tasks.md approved

- [ ] 7. volume smoke test (smolspec)
  - Spec: specs/volume-smoke-test/smolspec.md. A Mac-side experiment comparing three ways of measuring food volume (one top-down photo, two photos, a video sweep) against ground truth, before any app code
  - 1-view capture from depth (estimation 4.4) is the default and is approved: its design, tasks and build do not wait for this experiment, and nor does any other spec
  - Its verdict decides only whether a second way of measuring volume is kept or added: 2-view (estimation 4.5, 4.6) or a sweep. The 2-view criteria (estimation decision Q31 lists them) are designed with the rest of estimation, as an addition to 1-view that can be left out, and their build tasks are the only ones blocked by the verdict
  - The developer weighs and records ten plates at home (an early task for the developer; nothing else waits on it)
  - [x] 7.1. smolspec.md approved
  - [ ] 7.2. tasks.md approved

- [ ] 8. Close the rewrite
  - Designs and task lists are validated together, not one spec at a time: once every spec has a design, all designs are reviewed as a set for duplication, conflicts and things to simplify, and only then approved; the same for task lists once all exist. Until then a design.md or tasks.md approval above stays unticked
  - Check every numbered item in _source/ is either owned by exactly one spec or deliberately dropped
  - Carry the estimation, dataset and library references from docs/references.md on the research branch into docs/references.md here, each tied to a requirement and marked with what was read
  - Delete specs/_source/ and this ledger
  - Write the repository AGENTS.md with the process rules

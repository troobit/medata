---
references:
    - field-intake-20261010.md
    - requirements.md
    - design.md
---
# Saturday field-note intake

## Preparation

- [x] 1. Review everyday recording paths and existing feedback
  - Reviewed current entry paths and all six notes outside the previous 31-note review; evidence and source-based interaction counts are in field-intake-20261010.md.

- [x] 2. Prepare phone handoff and evidence-based review priorities
  - Created docs/handoffs/2026-10-10-field-notes.md and appended the current source review to specs/general/UI-IMPROVEMENTS.md; device checks remain open.

- [x] 3. Validate field tooling and preparation documents
  - 404 Python tests pass; make spell, git diff --check, AST and Ruff E9/F checks pass. Broader host Ruff findings were compared with HEAD: 18 existing style/file-mode findings remain and none were added. Four ledgers parse; 226 documentation links resolve.

- [x] 4. Repair meal-only note joins and verify retained bread evidence
  - Feedback-loop Decision 24; specs/bugfixes/field-note-meal-id-join/report.md. Seven regression cases; all 404 Python tests pass. Re-ingesting saved pull 20261008-2 after SQLite backup restored 13 additional note links.

## Next intake

- [ ] 5. Review incoming Saturday field notes
  - Await user notes or a later device pull at midday or later Saturday Australia/Melbourne time. Review all notes including meal-linked UI feedback; preserve raw evidence and route fixes into their owning specs.

- [ ] 6. Resolve follow-ups from the six already-pulled notes
  - All six have evidence-backed review dispositions in field-intake-20261010.md. Four Graph items remain pending in triage.md; define period navigation and current-reading behaviour, and reconcile summary-card requirements before code changes.
  - Two bread notes now join retained bundles. Diagnose food identity and geometry separately; their stated 93 g figures are not benchmark truth.

- [ ] 7. Route recording-reliability findings into owning specs
  - Source review in specs/general/UI-IMPROVEMENTS.md: commit haptics on failed writes; retryable field-note drafts; voice finalisation before Save; entry-sheet screen identity. Record capability requirements and acceptance before implementation, prioritising observed daily friction.

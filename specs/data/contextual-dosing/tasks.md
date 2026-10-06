---
references:
    - specs/data/contextual-dosing/design.md
    - docs/mvp-delivery.md
---
# Contextual dosing MVP delivery

- [x] 1. Implement explicit glucose, activity and usual-meal inputs in the pure calculator

- [x] 2. Wire settings, timestamped history and inspectable working across meal surfaces

- [x] 3. Preserve calculation inputs with the actual bolus and keep meal seeds out of basal

- [-] 4. Run required checks, build and install, then publish the next executable handoff
  - make test: XCTest 730 executed
  - 3 skipped
  - 0 failures; Swift Testing 612 tests. Release app build and spelling pass. Installation attempted with make dev but Xcode error 70 requires unlocked device. Handoff is docs/mvp-delivery.md. Resume make dev after unlock.

- [ ] 5. Observe one live plate through recording and contextual dose entry

- [x] 6. Import Apple Health workouts on launch and foreground with stable event IDs

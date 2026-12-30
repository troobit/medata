---
references:
    - specs/voice/requirements.md
    - specs/voice/design.md
    - specs/voice/decision_log.md
---
# Voice — Tasks after the lookup is merged

## After the lookup is merged

- [ ] 1. Wire the real lookup <!-- id:bmes0xc -->
  - Run only once the lookup's branch is merged into this one: `FoodLookupService`, `FoodMatch.detail`, `FoodAnswerRow`, `MealText.working` and a public `MealState.whole` are then present. Read `specs/lookup/design.md` and `FoodLookup.swift` as they then stand.
  - Stream: 1
  - Requirements: [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.5](requirements.md#2.5), [3.1](requirements.md#3.1), [3.2](requirements.md#3.2), [9.3](requirements.md#9.3)
  - [ ] 1.1. Write tests over the real lookup <!-- id:bmes0xd -->
    - `Packages/MedataKit/Tests/VoiceTests/`: `VoiceResolver` over a real `FoodLookupService` with the starting presets and the test food database: `a pint` gives the preset's values and the mark; `two pints` doubles them; a food with a usual serving completes with `isStated` false; a volume needs the amount.
    - `MedataTests/VoiceServicesTests.swift`: a recorded food's `detail` holds `lookup`, an array of the one `FoodMatch.detail`, and `FoodMatch(detail:)` of it gives the match back; rounding equals `MealState.whole`. `DictationTests` and `CardIntentTests`: the food's row is `FoodAnswerRow` and a tap shows the working. With `MEDATA_LOOKUP` unset the app answers from the real service.
    - Stream: 1
    - Requirements: [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.5](requirements.md#2.5), [3.1](requirements.md#3.1), [3.2](requirements.md#3.2), [9.3](requirements.md#9.3)
  - [ ] 1.2. Give the app's lookup to voice <!-- id:bmes0xe -->
    - `Medata/App/AppData.swift`: the `VoiceResolver` takes `lookup`. `VoiceResolver` rounds through `MealState.whole`; `Understood.draft` adds the `lookup` key, and `VoiceServices` words an undone food from it; `RecordCard` and `FoodRows` place `FoodAnswerRow`.
    - Handle any source kind `FoodSource.Kind` has gained: the line says the source's name whatever its kind.
    - Update `docs/VOICE.md` and `docs/agent-notes/voice-requests.md` for a food now being looked up. Run `make lint && make test && make test-ui`.
    - Stream: 1
    - Requirements: [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.5](requirements.md#2.5), [3.1](requirements.md#3.1), [3.2](requirements.md#3.2), [9.3](requirements.md#9.3)

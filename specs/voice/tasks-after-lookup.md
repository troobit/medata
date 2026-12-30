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
    - `Medata/App/AppData.swift`: the `VoiceResolver` takes `lookup`. `VoiceResolver` rounds through `MealState.whole`; `Understood.draft` adds the `lookup` key; `RecordCard` and `FoodRows` place `FoodAnswerRow`.
    - Handle any source kind `FoodSource.Kind` has gained: the line says the source's name whatever its kind.
    - Update `docs/VOICE.md` and `docs/agent-notes/voice-requests.md` for a food now being looked up. Run `make lint && make test && make test-ui`.
    - Stream: 1
    - Requirements: [2.1](requirements.md#2.1), [2.2](requirements.md#2.2), [2.5](requirements.md#2.5), [3.1](requirements.md#3.1), [3.2](requirements.md#3.2), [9.3](requirements.md#9.3)

- [ ] 2. Follow what the lookup gives a drink, and keep what it answers a choice from <!-- id:bmes0xf -->
  - Read `specs/lookup/requirements.md`, `specs/lookup/design.md` and `FoodLookup.swift` as they stand after the merge, and use the names they have for a volume (`MatchedAmount.millilitres`), an answer's alcohol, `FoodMatch.detail(asked:place:)`, and the wait for an online answer. Where the lookup has not built one of these, leave its part out and say so in `docs/agent-notes/voice-requests.md`.
  - Blocked-by: bmes0xc (Wire the real lookup)
  - Stream: 1
  - Requirements: [2.1](requirements.md#2.1), [2.6](requirements.md#2.6), [2.7](requirements.md#2.7), [3.1](requirements.md#3.1)
  - [ ] 2.1. Write tests over the real lookup's drinks and choices <!-- id:bmes0xg -->
    - `Packages/MedataKit/Tests/VoiceTests/` over the real `FoodLookupService`: `a pint of Guinness` completes with the match's `millilitres` 568; `a pint` is the quick add; `a pint of lager` needs a choice; `a glass of milk` uses the serving; a volume of a solid needs the amount.
    - `MedataTests`: the line is `Stout, Guinness, 568 ml (574 g): 18 g carbohydrate, CoFID 2021` (`MealText.spoken`), and the stored `lookup` key holds `millilitres`; an answer that gives alcohol stores `alcohol_std` in standard drinks beside the food's own carbohydrate; the stored `lookup` key is `FoodMatch.detail(asked:place:)`; after a choice is made through a tool's `run` or on the sheet and recorded, the same words asked again are answered with that food and no choice.
    - Voice starts no timer of its own: with a fake clock and the lookup's wait set to 20 s, `resolve` returns only when the lookup does.
    - Stream: 1
    - Requirements: [2.1](requirements.md#2.1), [2.6](requirements.md#2.6), [2.7](requirements.md#2.7), [3.1](requirements.md#3.1)
  - [ ] 2.2. Implement the volume in the line, the alcohol and the choice <!-- id:bmes0xh -->
    - `MealText.spoken`: the volume before the grams where `millilitres` is set. `VoiceResolver`: `SpokenIntake.alcohol` from `FoodMatch.alcohol` ÷ 10 to one decimal; `Understood.draft` writes the `lookup` key with `detail(asked:place:)`. Voice keeps no choice and tells the lookup nothing.
    - Update `docs/VOICE.md`. Run `make lint && make test && make test-ui`.
    - Blocked-by: bmes0xg (Write tests over the real lookup's drinks and choices)
    - Stream: 1
    - Requirements: [2.1](requirements.md#2.1), [2.6](requirements.md#2.6), [2.7](requirements.md#2.7), [3.1](requirements.md#3.1)

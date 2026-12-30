# Meal review

**Inherits:** `MASTER.md` and `components.md`. This page holds only the copy and state lists the requirements point to. Layout — position, size, grouping and order of elements — is the builder's choice, using the tokens and the kit components those two files name.

**Requirements:** [estimation](../../../estimation/requirements.md) sections 7, 9, 10 and 12; [dosing](../../../dosing/requirements.md) section 6.

**Brief:** One screen that shows what was detected and lets the user fix it. An unchanged estimate records in one tap.

## Dose pill

The suggested dose is one pill ([dosing 6.3](../../../dosing/requirements.md#6.3)): a button holding the `syringe` symbol and whole units (`4 U`), tinted with the confidence token of the meal's tier and neutral where there is none. Tapping it opens the working. It is the same element on meal review, meal detail, the carbohydrate amount form and the insulin sheet.

## Copy

| Element | Copy |
|---|---|
| Total | `47 g carbs` |
| User-correction marker | `corrected` |
| Model tag | lowercase and verbatim, `sonnet5.5`; plain text, not a control |
| Mass line | `≈ 214 g on plate · 12 g fat` |
| Record | `Record 47 g`, or `Record` with no total |
| Food row amount | `≈ 2 potatoes · 180 g`, with `estimated 160 g` where it differs |
| Added food | `added` |
| Merged row | `2 merged`, with `Split`; once split, `Merge` on each row |
| Food in a sheet that would merge | `Merges with row 1`, beneath its name |
| Unknown food | `Unknown food`, with its volume, `90 cm³` |
| Change-food sheet | `Recent` or `Suggested`; `Not in the database`, `Keep <estimated name>`, `Remove`; `All foods`. While searching: `Not in the database`, then the foods found |
| Removed food | `Restore` |
| Menu | `Portion eaten` (`All`, `¾`, `½`, `¼`), `Save as quick-add`, `Retake`, `Discard`, and `Use sonnet5.5` (the model's tag) while a remote answer is held unapplied |

## Signals

One row each ([estimation 7.5](../../../estimation/requirements.md#7.5)), a symbol with text.

| Signal | Copy |
|---|---|
| Calibration, full wording | `Uncalibrated estimate` |
| Calibration, softened wording | `Calibration unverified` |
| Liquid over-estimate | `Liquid · may be over-estimated` |
| Liquid not estimated | `Liquid · not estimated` |
| Unknown region | `Unknown region · not in total` |
| Made without measurements | `Made without measurements` |

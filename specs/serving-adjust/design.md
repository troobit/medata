# Design: Discoverable exact gram adjustment

## Evidence and scope

Field note `07F11C0F-C931-48A3-A533-FE4101768620` (`1791427340808`, build
`d99da07-dirty-20261007-103744`) asks to enter exactly 76 g of bread instead of
adding an arbitrary slice. The screenshot shows a serving amount beside an
unmarked 72 g label. `ServingAmountButton` already opens `ServingGramEditor`,
so the missing behaviour is an explicit entry cue and appropriate steps while
that editor is active.

## Shared amount control

`App/Shared/ServingRows.swift` keeps one implementation for capture review and
history. The collapsed amount stacks the household serving above the gram
mass with the functional action **Edit grams**. Without a serving definition,
the gram mass is the primary line and **Edit grams** is secondary. The whole
label keeps its 44 pt minimum hit target and existing accessibility identifier;
VoiceOver identifies the action and reads the current gram amount.

The existing digits-only editor continues to replace the current amount as the
user types. Its approximate serving equivalence moves beneath the field so
long household units do not compete with the row's four action buttons. It
accepts 0–5000 whole grams, keeps the previous amount during an empty typing
state, and uses the existing keyboard Done action.

## Steps and persistence

The existing row edit state selects the step: while the gram editor is open,
`ServingStepLogic` rounds the current amount to the displayed whole gram and
steps by 1 g. Outside the editor, serving definitions and the existing 10 g
fallback remain unchanged. Both paths clamp at 0 and 5000 g. No separate
persistent unit preference is needed.

Review continues through `MealReviewModel.setAmount`; history continues through
`pendingGrams` and its existing Log action. Entering 76 replaces the bread row's
amount with 76 g and derives its carbohydrate contribution from that food's
existing coefficient. The serving display is approximate and cannot round the
stored mass to a slice. Estimation geometry, density and calibration remain
outside this change. The separate field-build Weighed mass sheet continues to
record benchmark truth; adjusting a personal portion never implies scale truth.

Both correction writers use `ServingNote.Amount.grams` to store gram tokens
in the existing note format. Previously the note rounded
serving counts to two decimals: 76 g / 36 g per slice became 2.11 slices and
reopened as 75.96 g. Storing `bread_wholemeal=76g` preserves the entered mass
without depending on serving-table weights. Fractional scaled masses retain
the existing two-decimal gram precision. Household context remains a display
lookup, not a saved unit preference. Both history readers already accept gram
tokens; their serving-count and legacy portion-fraction branches remain intact.
Review's per-food correction records, mass-source flags, scale base and
transaction boundaries are unchanged.

## Portability and validation

The interaction is platform-independent: show the gram action, replace the
current portion with the entered mass, and use whole-gram nudges during exact
entry. SwiftUI focus selects this transient mode on iOS; another platform can
use its own editor state with the same semantics. No persistence schema change
is required.

Use the repository Makefile for spelling, the existing core tests and the final
app build; no app-test scaffolding is introduced. Trace both writers and their
readers to check that gram mass and carbohydrate totals retain the same row
keys, including relabelled and added foods. On-device acceptance remains a person checking the
two-line affordance, keyboard entry of 76 g, live totals, whole-gram steps,
restored serving steps after Done, and long unit labels at larger text sizes.

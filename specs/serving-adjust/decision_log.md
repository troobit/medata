# Decision Log: Serving-Based Portion Adjustment

## Decision 1: Meal review supersedes the plate-fraction card, the confirm pill and the no-new-schema non-goal

**Date**: 2026-08-09
**Status**: accepted

### Context

`specs/ui/meal-review/` merges the post-capture segmentation-review and result screens into one review surface with relabelling, rejection and a per-food correction corpus. Its supersession register names three parts of this PRD: §iOS app item 2 (the plate-fraction control), §iOS app item 4 (the confirm pill and the edit-by-exception persistence rule), and the non-goal "no new correction mechanism, event types, or schema changes".

### Decision

The text of §iOS app items 2 and 4 is removed from `prd.md`, each replaced by a one-line removal marker so item numbering stays stable, and the no-new-schema non-goal is deleted. Items 1, 3 and 5 remain in force and are cited, not restated, by meal-review Req 6.1 (with the gram-stepper increment held unchanged by its Req 6.2).

### Rationale

Item 2's whole-meal scale control survives as a control, but meal-review Req 6.3–6.5 restates its stops (fractions at or below one) and its base (each row's currently derived amount, so it composes with relabels and never compounds); two normative statements of one control would drift. Item 4 contradicts meal-review directly: corrections now apply live and are retained at the moment they are made (its Req 7.4, 9.4), and unchanged foods are kept as records rather than written off by exception (its Req 9.1). The non-goal forbade exactly the correction schema meal-review Req 9 requires — one carrying class identity, correction kind, palette version and lineage — so keeping it would leave the spec set contradicting itself. Superseded text is edited out of the document that holds it, per the practice in meal-review's supersession register, with this entry as the trail.

### Alternatives Considered

- **Annotate the superseded items in place, keeping the text**: More visible history - Rejected because the spec set must hold one answer per surface; the removal markers plus this entry preserve the trail without a second live statement.
- **Retain the confirm pill on the merged surface**: Familiar edit-then-commit pattern - Rejected by meal-review Req 7.4 (its Decision 6): a confirmation step between the primary action and the meal being recorded is precisely what that spec removes.

### Consequences

**Positive:**
- One owner each for the scale control and the persistence rule.
- Items 1, 3 and 5 stay binding without restatement, so the serving data model, gram path and retired correction screen are untouched.

**Negative:**
- The PRD no longer reads standalone; understanding the current adjustment surface requires following the pointer to `specs/ui/meal-review/`.
- The removed non-goal's restraint survives only as the `estimation/pipeline` Req 14.3/14.4 obligations meal-review takes on, which is a less visible guard than a stated non-goal.

---

## Decision 2: Expose exact grams within the existing amount control

**ID**: serving-adjust-002

**Date**: 2026-10-08

**Status**: accepted

### Context

Field note `07F11C0F-C931-48A3-A533-FE4101768620` reports that slice increments
are unhelpful when the bread is known to weigh exactly 76 g. The screenshot
shows approximately two slices and 72 g, but nothing identifies the amount as
an editing action. Both review and history already have a gram editor behind
that amount. Their steppers keep adding a household serving even during gram
entry, which conflicts with the exact unit the user is then working in.
The correction note also rounds serving counts to two decimals, turning 76 g
at 36 g per slice into 2.11 slices and restoring only 75.96 g in history.

### Decision

Add explicit **Edit grams** copy to the shared collapsed amount, with the gram
mass beneath the household serving. Retain the existing direct gram editor and
use whole-gram nudges while it is active. Closing the editor restores the usual
serving or fallback step. Personal portion correction and the separate weighed
benchmark action keep their existing persistence paths.
New correction notes carry gram tokens through the existing writer; historical
serving-count tokens continue to parse unchanged.

### Rationale

The existing editor already accepts 76 g without rounding it to a serving.
Making that action visible solves the reported discovery failure on both
surfaces, and using its active unit for nudges makes the controls consistent.
An extra screen or persistent mode would add state and navigation without
improving this single-row operation.
Persisting grams preserves the exact whole-gram input without coupling it to
the household-unit weight; the existing format already supports gram tokens.

### Alternatives Considered

- **Change every food to gram-first controls:** rejected because household
  measures remain useful when weight is unknown, and this note asks for an
  exact alternative rather than removal of serving adjustment.
- **Add a per-row persistent servings/grams switch:** rejected because the
  existing editor already identifies when the user is working in grams; a
  second control would widen an already dense action row and add saved state.
- **Direct the user to Weighed mass:** rejected because benchmark truth and a
  personal portion correction have different purposes and persistence; truth
  entry should not be required to adjust the amount eaten.
- **Increase serving-count precision:** rejected because household units are
  display context, and saving a mass as grams directly avoids conversion
  quantisation without altering the legacy format or its readers.

### Consequences

**Positive:**
- Known weights can be discovered and entered directly, including 76 g between
  slice increments.
- Review and history share one cue and one step rule, retaining the serving
  path and existing correction storage.
- Exact gram entries reopen without the previous serving-count quantisation.

**Negative:**
- The amount uses two lines rather than the previous single line.
- The step size depends on the active editor, so device acceptance must check
  that Done restores the familiar serving increments.
- Fractional scaled mass still uses the note's existing two-decimal precision;
  this work guarantees whole-gram entry rather than arbitrary decimal input.

---

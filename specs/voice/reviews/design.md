# Voice — Design reviews

Reviews of [design.md](../design.md) against [requirements.md](../requirements.md). The reviewers were told what the result is used for: the records voice writes feed an insulin dose, so a dose stored with the wrong units, kind or time, or a food with a wrong carbohydrate figure, is the failure that matters.

## design-critic

Each finding ends with what was done about it.

1. **Siri can supply a value nobody said.** The design trusts the values a language model hands over. `add 4 units` can arrive with a kind; `a muffin` can arrive as `muffin 113 g`; `four and a half units` can arrive as 4 or as 5, because `units` is an `Int`. Requirement 1.2 says a number that is not whole is asked for, and the first draft could not tell that a fraction had been said. Where is the evidence that a description saying `leave empty` is obeyed? There is none yet. *Changed:* the resolver's table and the first risk now name the fraction; the script holds examples with no kind, no time, no amount and a fraction, each expecting the value empty, and is to be run before anything is built on the tools. The parser refuses a fraction itself. *Left open:* this stays the most serious risk, and only the phone settles it.
2. **A food tool with a carbohydrate value invites a made-up figure.** Already answered by the design (two tools, Q13). The price is that 2.4 depends on one tool handing over to another, which is unverified. The fallback brings the value back. Accepted as a risk; no change.
3. **The card is unverified.** 5.1 and 9.1 rest on a snippet intent with three buttons being shown for a tool's result. Apple's pages describe no such thing for tools. If it fails, the fallback meets 5.1 and 9.1 only by voice. *No change to the design;* the risk says that the requirements would then need to change, and the report raises it.
4. **Time as free words.** Siri may hand over `now`, an ISO date, or `13:45` in place of `twenty minutes ago`. The first draft's parser knew none of the first two and would have asked `When was it?` for `now`. *Changed:* `SpokenTime` reads `now` and ISO 8601.
5. **A clock time after midnight.** `at 11 pm`, said at 00:30, is yesterday's, and the design treats it as later than now and asks. Asking is the safe side for a dose's time, and no criterion asks for more. No change.
6. **The same request run twice.** If Siri runs a tool again after a question, or the user repeats a request that seemed to fail, two doses are stored. Nothing in the design can tell a retry from a second dose, and the requirements ask for no check. The line said after each record is the only signal. No change; raised in the report.
7. **Undo does not undo the scheduled dose.** A dose misheard as `basal` logs tonight's scheduled basal ([dosing 11.9](../../dosing/requirements.md#11.9)). `Undo` removes the dose and, by [dosing 11.11](../../dosing/requirements.md#11.11), the occurrence stays logged, so the reminder for the real basal never comes. That is dosing's rule, not voice's, but voice makes it easy to reach. *Changed:* the design states it. Raised in the report as a question about dosing.
8. **`Stepper` is not a dial.** 6.3 says dial. *Changed:* a wheel `Picker`, with its stops stated and logged (Q22). The stops are a design choice the requirements do not give.
9. **Twenty journal entries.** Why twenty? Because a reading cannot be marked as voice's without a table change, a list is needed, and a list needs an end. The number is not derived from anything. Logged (Q17); no change.
10. **`changed` is derived from the line.** An intake's line carries no time unless one was said, so a later change of time alone is not seen as a change. The report exists to find requests that were heard wrongly, and a wrong time on an intake that had none said is not one of those. No change.
11. **Several dictated records are not one transaction.** The insulin saver has its own transaction, so `all or none` cannot hold across records. The design says what happens instead (the written ones leave the list). Accepted.
12. **The description file and the tools can drift.** A tool's wording cannot be read from a file at run time. The design ties them by a test, which is as strong as the test is thorough. The test's list (title, description, names, ranges, synonyms, questions) covers what Siri reads. Accepted.
13. **`VoiceServices` was declared `Sendable` with a mutable property.** *Changed:* it is a main-actor observable class.
14. **Tools cannot be unit-tested through `perform`,** since a dependency traps outside a system run. *Changed:* each tool's work is a static function the tests call.
15. **`Adjust` with a sheet already open** was not specified. *Changed:* it goes through the Records page's own sheet and the router's rules.
16. **The lookup's design arrived while this was written.** Voice's first draft named its own `lookup` keys and its own rounding. *Changed:* the keys, the rounding and the row that shows a match are the lookup's (`FoodMatch.detail`, `FoodWorking`, `FoodAnswerRow`), and the risk about a quick add's name is gone, since the lookup design fixes it.
17. **The script on the phone may not run at all.** The project's notes say UI tests on a phone stop at the automation prompt. The fallback (say it by hand, compare what was kept) needs `medata spoken check`, which is a command the design names only in the risk. Accepted as written: it is built only if the risk comes true.

Questions that must be answered before the tools are built on:

- Does Siri leave `kind`, `time` and the amount empty when they are not said, and `units` empty for a fraction? (Risk 1; the script.)
- Does a tool's card show, with working buttons? (Risk 2.)
- Do questions asked inside `perform` reach the user? (Risk 3.)
- Should an undone dose free the scheduled dose it logged? (The user's, with dosing.)

## explain-like

### Beginner level

**What this does.** Medata keeps a diary of insulin, food, blood glucose and exercise. Today each entry is typed. With voice, the user says a sentence and the entry is made. There are two ways to speak. One is to Siri: `add 4 units bolus`. Siri works out that this is for Medata, hands Medata the number 4 and the word bolus, and Medata writes the entry and tells Siri what to say back. The other is inside Medata: a microphone button on the entry screen turns speech into text on the phone, Medata reads the text, fills in the form, and the user taps save.

**Why it matters.** The diary is what the app uses to suggest an insulin dose. A day with missing entries gives a wrong suggestion, and so does an entry with the wrong number. Speaking is quicker than typing, so more gets recorded; the design's care goes into making sure that what is recorded is what was said.

**Key ideas.**

- *Tool*: a job the app offers to Siri, like a form with named blanks (`units`, `kind`). Siri fills the blanks from the sentence.
- *Request*: the filled-in form, in the same shape whether Siri or the microphone produced it.
- *Resolving*: checking the form. Is a blank empty? Then ask for just that. Is it a food? Then look its carbohydrate up.
- *Card*: the small panel Siri shows with the result and three buttons: `Undo`, `Adjust`, `Save as quick-add`.
- *Quick add*: a saved food with its figures, such as `A pint`. Saying its name records it.
- *The description*: one file listing every sentence shape voice understands. Siri's side and the microphone's side are both tested against it, so they cannot disagree.
- *The script*: thirty or more test sentences, run against the real Siri on a phone before a new build is used.

### Intermediate level

**Overview.** A new package module, `Voice`, holds everything that is not Apple's: the description (`Requests.json`), a grammar parser for dictated text, a resolver, a recorder, a small journal of what voice wrote, and the wording of results. Ten App Intents carry `@AppIntent(.tool)`: seven in the app target that record, undo or save a quick add, and the three launchers in `Launchers`. Developer mode's copy of each request is a JSON file under `developer/spoken/`, owned by `Training` with the other collectors, and pulled and reported by the `medata` tool.

**Approach.** Both entrances produce a `SpokenRequest`. `VoiceResolver.resolve` is a pure read: it returns `complete` or the one `Missing` value. A tool loops on it, asking Siri for the missing value; the entry sheet shows the same `Missing` as an empty field. `VoiceRecorder.record` writes through the existing writers (`HandEntry`, `EventLog`, `InsulinDoseSaver`), then reads the row back and words the reply from it. Nothing is added to the database's tables: an intake carries extra keys in its `detail` JSON, and two settings and the journal are in `UserDefaults`.

**Trade-offs.**

- A fixed grammar for dictation, not a language model: predictable and testable on the Mac, at the cost of understanding fewer phrasings.
- Two food tools, so that Siri has nowhere to put a carbohydrate figure of its own; the cost is a hand-over between tools that has not been seen working.
- Time as words parsed by Medata, so one rule serves both entrances; the cost is depending on Siri to pass the words through.
- `changed` computed on the Mac from the snapshot, which keeps voice out of the edit path.

### Expert level

**Deep dive.** The background tools run in the app's process, possibly in a launch with no scene, and reach the database through a registered dependency that opens it on demand; before first unlock they fail closed with `Nothing was recorded.`. A dose goes through `InsulinDoseSaver` with no opening, so it gets no calculation snapshot but does take part in schedule matching, and the 11.10 question is put by Siri after the result. The reply is built from the committed row, which is also what makes the Siri script able to check a record through `SiriResponse` without reading the database. Undo is `RecordDeletion` by `seq`; the kept request is detached first (`record` cleared) so that the deletion's own sweep does not remove it.

**Architecture impact.** `Voice` depends on `Dosing`, `FoodLookup` and `Training`; the platform's module table, page inventory, link list (6.7 gains `medata://speak`) and component list (a dial) change, and those files are not this spec's. `Training` gains a kind, a store and a manifest field; `RecordDeletion` gains a call. `Dictation` moves to `Shared/`. The tools' wording is duplicated between Swift and JSON by necessity and held by one test.

**Potential issues.**

- Everything about Siri's behaviour inside a tool run (questions, cards, hand-over, optional values, filling values not said) is from the SDK's declarations, not from seeing it work. The first tool task has to settle most of it on the phone.
- Duplicate runs of a tool store duplicate records.
- An undone dose leaves its scheduled occurrence logged.
- The trial copy and the app both hold the same tools; which of the two an unnamed request reaches is unverified.
- A two-second pause ends listening; a slow speaker loses the tail of a sentence.
- The script may not be runnable from Xcode on a phone.

### Validation findings

**Gaps identified.**

- The requirements do not say what Siri does where a food has no usual serving and no amount was said. The design asks for the amount; the lookup would give carbohydrate per 100 g ([lookup 2.3](../../lookup/requirements.md#2.3)), which cannot be recorded.
- The requirements do not say what a count does to a quick add (`two pints`). The design multiplies (Q19).
- The requirements do not say whether Siri asks the scheduled-dose question. The design has it ask (Q16).
- 6.3's dial has no stops given. The design chooses them (Q22).
- Platform 6.7 lists six links and the platform's components list has no dial; both need a line for what this design adds.

**Logic issues.**

- The first draft defined `RecordRef` in `Voice` and said it lived in `Training`. Corrected: it is `Training`'s.
- The first draft rounded a food's carbohydrate itself while saying voice does no arithmetic. Corrected: `FoodWorking` rounds.
- The first draft proposed a test comparing table SQL with another commit, which nothing in the repository does. Removed; the table check before an install is the one in RELEASE.md.

**Questions raised.**

- Explaining the card to a beginner shows that `Save as quick-add` on Siri's card cannot take a typed name. The design asks by voice where the record has no name; with a name it is one tap, as 9.1 says.
- Explaining undo shows it reaches dictated records too. That is a choice (Q18), stated in the design.

**Recommendations.** All of the corrections above are made in the design. The gaps are in the report for the user to settle.

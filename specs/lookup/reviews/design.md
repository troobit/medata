# Food lookup — Design reviews

Reviews of [design.md](../design.md). The reviewers were told what the result is used for: the figures feed an insulin dose, and a wrong match or serving gives a wrong suggested dose. Each finding ends with what became of it.

## design-critic

### Findings

1. **A volume was turned into grams through any liquid's density.** Most liquids in the food database take their density from another food (`density of Milk`), and some densities are Medata's own estimates. Neither is a published figure, so a weight made from one breaks 2.2. *Changed:* a volume is used only through an `ml` portion the build writes, and only where the density traces to a record of a published table.
2. **`steak and mash` matched nothing.** `and` and `with` were compared as words, and no food's name holds them. The user story of requirement 3 is this phrase. *Changed:* both are dropped by `FoodWords`.
3. **A place's dish was used for `two slices`.** A row of `places.csv` is one dish; a count of a named unit is not a number of dishes. *Changed:* such a question passes the place table by, as it passes quick adds by.
4. **A `words` row in `portions.csv` can take in foods it should not.** `muffins` fits English muffins, which weigh about two thirds of the Irish database's 100 g. The build printed only rows that fitted nothing. *Changed:* the build prints the foods each row fitted. The danger remains a matter of reading that list; it is in Risks through the accuracy check.
5. **Where every match is within 10 g, the first is given without asking, and the order is lexical.** For `muffin` the fewest-unmatched-words rule ranks `Muffins, bran, homemade` first. This is what 2.4 asks for, and the error is bounded by its 10 g. *Not changed.* How often the first is not what the user meant is unknown until the phrase fixture and the accuracy check are run.
6. **Most generic descriptions will be choices.** With six muffins and one portion row, the answer is a choice of six; `bread` is a choice of dozens. The design gives all of them, as 2.4 says, and leaves the length to the asker. *Not changed;* it is a Risk with a fallback, and a question for the user.
7. **The accuracy check scores a choice by its first match.** That is generous: the user has to choose. *Changed:* the number of choices is printed with the count. Whether a choice should count as a miss is the user's to say.
8. **5.1 is judged with online lookup on, a switch that is off by default.** A user who leaves it off gets the phone-only count, which the check prints but 5.1 does not bind. *Not changed;* it is put to the user.
9. **A place found from the position is sent to Open Food Facts.** 4.1 lists `any place the user named`; 4.2 lets location `find` the place and does not say its name may be sent on. The design sends it. *Not changed;* put to the user.
10. **The place's name is kept in the record though location is not stored.** A figure must name its source (2.2), and the source of a place's figure is the place. The design keeps the name and never the position. *Not changed;* put to the user.
11. **Open Food Facts is unverified as an interface.** The search address and parameters were not confirmed, its figures are typed by volunteers, and it asks for a contact address the design does not send. Three separate Risks cover this; any of them can leave online lookup returning nothing, in which case the phone's sources still answer.
12. **`places.csv` is hand-typed data in the path to a dose.** A typing error is a wrong figure with a respectable source beside it. The row keeps its page and date, and the build refuses a row with no page; nothing checks the number. *Not changed:* there is no machine-readable form of a pub's nutrition page to check against.
13. **Step 4 runs only where the food database has nothing.** A packet food that shares its words with a generic food (`protein bar`) gets the generic figure and never the packet's. That is the order 3.1 gives. *Not changed.*
14. **Place search shares the 8 seconds.** A slow first position leaves the online request little time. It is a Risk with a fallback.

### Questions that must be answered before tasks are written

- Is 5.1 judged with online lookup on, off, or both?
- Does a choice count as found in 5.1?
- May a place found from the position be sent to Open Food Facts, and kept in the record as a source?
- Is a hand-typed table of places' figures wanted at all?
- May a contact address be sent to Open Food Facts if it insists on one?

## explain-like

### Beginner level

**What this does.** You tell Medata what you ate in your own words: `a muffin`, `two slices of bread`, `steak and mash at the pub`. The lookup finds that food in a list, works out how many grams of carbohydrate it holds, and tells you where the number came from.

**Why it matters.** The number is used to work out insulin. A wrong food or a wrong size gives a wrong dose, so the lookup never invents a number: every figure comes from a published table, a packet, a place's own menu figures, or a quick add you saved yourself.

**Key ideas.**

- *Four places to look, in order.* Your own quick adds first; then the figures of the place you are at; then a food table kept on the phone; then, if you allow it, a public website of packet labels called Open Food Facts. The first that knows the food answers.
- *Usual serving.* If you do not say how much, the lookup uses a typical portion from a published survey, such as the middle weight Irish adults eat of that food, and marks it as assumed.
- *Per 100 g.* If nobody publishes a typical portion, you get the carbohydrate in 100 g and are told the amount is missing.
- *A choice.* If `muffin` could be several foods whose carbohydrate differs by more than 10 g, you are shown all of them to pick from.
- *The working.* Tap a figure and you see the sum: `80 g × 47.8 g per 100 g = 38 g`.
- *Two switches, both off.* One lets the lookup ask the website. The other lets it use the phone's position to find which shop or pub you are in.

### Intermediate level

**Overview.** A `FoodLookup` package module with no network or location code holds the interface, word matching, the three phone sources, the arithmetic and one service that orders the sources. The network client for Open Food Facts and the location and map-search code live in `RemoteEstimation`, the module the lint rules already allow to make requests, and are handed to the service as protocol values. A new bundled file, `LookupTables.json`, built by a Mac command from two committed CSV tables, carries portions and place figures with the source of each.

**Approach.** Matching is deterministic: names and descriptions are folded, split into whole words, made singular by one small rule and compared as sets. Each source returns ranked matches; the service takes the first non-empty source and applies one rule to decide between a single match and a choice. Online work is raced against one 8-second clock for the whole call; the phone's answer is always ready first. Settings are two `UserDefaults` keys. Nothing is added to the database: a recorded match is a key in the event's `detail` JSON.

**Trade-offs.** Word-set matching is simple and testable but blunt, so many descriptions yield a choice. Portions come from a hand-curated table and not from an automatic join of CoFID to USDA names, which would be larger but unreliable. A place's own figures are typed into a table since pubs publish in no common form. Open Food Facts supplies both the place's packets and other packets, as one client.

### Expert level

**Deep dive.** The safety property is that every `FoodMatch` carries a figure source and, unless the user said grams, an amount source; the build refuses rows that cannot name one and the runtime drops products without a maker. The choice rule treats a missing amount as differing, which prevents a worse-ranked food with a known serving from winning. Volume is handled as a built `ml` portion, so the runtime has one mechanism for weights. Cancellation at the deadline relies on `URLSession` and `CLLocationUpdate` honouring task cancellation.

**Architecture impact.** `FoodLookup` depends on `Estimation` for `FoodDatabase` and on `Records` for `Presets` and `Detail`; `RemoteEstimation` gains two folders with no connection to estimation beyond sharing the network allowance. The lint rule on location is split so that one folder may read it. Platform's module table, page inventory, lint row and About, and training's command list, change with this spec. `LookupTables.json` is tied to a food database edition, so the two files are rebuilt together.

**Potential issues.** The ranking's first place is lexical, not semantic. The Irish medians are averages over everyone who ate the food. CoFID's carbohydrate convention differs from a label's by about a tenth for starch, which alone can use much of 5.1's 10 g on a large portion. When-in-use location may not be delivered to an intent running in the background. Open Food Facts' limit of 10 searches a minute is reached by one sentence naming more than ten foods.

### Validation findings

**Gaps identified.**

- `Monosaccharide equivalents` and `ephemeral session` were used without saying what they mean. *Changed:* both are now said in plain words.
- It was not said what `Use my location` does while `Online lookup` is off. *Changed:* the Settings section says the place is then used for the figures on the phone.
- What the asker does after the user picks from a choice is not in this design. It belongs to the asker; voice's design has to say it.
- A food with 0 g of carbohydrate (cheese) is a valid answer, but an intake of 0 g is outside the range hand entry accepts. This is the asker's to settle, and is reported.

**Logic issues.**

- The diagram shows the place's online products before the food database, while the text says the phone's sources are worked out first. Both are true: the diagram is the order of precedence, the text the order of work. The section on the limit says so.
- A sentence naming more than ten foods would exceed Open Food Facts' rate limit in one call. Not changed: the failed requests return nothing and those foods are answered from the phone.

**Questions raised.** Those of the design-critic list, and: how many foods may a choice hold before it stops being usable by voice?

**Recommendations.** Run the accuracy check and the phrase fixture before any surface is built on the lookup: both the ranking and the portions table are judged only by them.

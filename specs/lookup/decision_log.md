# Food lookup — Decision Log

| # | Date | Decision | Reason |
| --- | --- | --- | --- |
| Q1 | 2026-12-30 | The lookup is a spec of its own, used by voice first | User direction: it is useful in itself, and photo estimates are to use it later, where there is no LiDAR or card but the foods and the pub are known |
| Q2 | 2026-12-30 | Only figures with a named source are given | User direction: the data have to be reliably sourced. A language model may match words to a food; it may not supply the figure or do the arithmetic, which Medata does and shows |
| Q3 | 2026-12-30 | Location is sent only for an online lookup, behind its own switch | User direction that it may be shared. [platform 2.4](../platform/requirements.md#2.4) forbids it on every path and changes with this spec |

## Facts the design starts from

- The food database has 2,289 foods, of which 57 have a usual serving. It has six muffins and no serving for any of them.
- To be checked as sources of servings: the measures published with Australia's AUSNUT survey foods and with the USDA's FoodData Central. As sources of packet and venue figures: Open Food Facts, and chains' own nutrition pages.

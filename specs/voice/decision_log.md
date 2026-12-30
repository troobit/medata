# Voice — Decision Log

| # | Date | Decision | Reason |
| --- | --- | --- | --- |
| Q1 | 2026-12-30 | A request to Siri is recorded at once and can be undone; dictation in the app is saved with one tap | User direction. The user states the record, so it is not an automatic one ([scope](../README.md#scope)) |
| Q2 | 2026-12-30 | Siri is reached through the custom app actions iOS 27.3 adds, not fixed phrases | User direction. Fixed phrases cannot hold a number such as the units. Apple's rule: while any custom action exists, Siri no longer runs the app's fixed phrases, so Capture and Log dose become custom actions as well (8.1) |
| Q3 | 2026-12-30 | The food lookup is not part of voice | [lookup](../lookup/decision_log.md) Q1 |
| Q4 | 2026-12-30 | Any meal or intake can become a quick add, whenever it was recorded | User direction: repeating a food should cost almost nothing. A quick add can otherwise be made only in the meal review or while typing an amount, so records 3.4 and 4.7 and estimation 10.13 change with this spec |
| Q5 | 2026-12-30 | Away from the app, a shortcut named by the user or the Action button is used, not the app's name | User direction not to say the name. Siri does not pass a request on without it (below). A Live Activity would allow it, but the user finds one obtrusive, and iOS ends it after 8 hours |
| Q6 | 2026-12-30 | What voice understands is described once, apart from Siri | User direction: Android and web versions are to take the same requests |
| Q7 | 2026-12-30 | Where matches differ by more than 10 g, the user is asked which | The figure feeds a dose, and a food saved as a quick add is not asked about again. To be confirmed in use |
| Q8 | 2026-12-30 | `Undo` keeps the developer's copy of the request; deleting the record in Records removes it | An undone request is the one most worth reading. Deletion stays final (product rule 15) |
| Q9 | 2026-12-30 | A switch in Settings makes a spoken dose with no kind a bolus | User direction: most spoken doses are short-acting, so saying the kind each time is a wasted word. Off until turned on; a kind that is said always wins |

## Facts the design starts from

- Siri's custom app actions need iOS 27.3 and Apple Intelligence, and work in a build signed for development and run on the device ([Apple](https://developer.apple.com/documentation/appintents/siri-ai-developer-preview)). Apple says they may change while in preview.
- With Medata in the background a request has to name it. It need not while Medata is in the foreground, while a Live Activity of Medata's is showing, or in a conversation in the Siri app that has already named it (same source).
- Siri does not take a request to Medata that leaves out its name. On the phone, with Medata Trial in the background, dose requests went to Health and none reached the app. A custom action runs only where the app is named, on screen, has a Live Activity, or has something in Siri's context from a search.
- With Medata Trial on screen, `add 4 units bolus` without the name reached the app once, as 4 units, bolus.
- Siri once heard `bolus` as `Bose`, and `Medata` as `data`.
- A shortcut of the user's own, `quick dose`, recorded 4 units bolus from outside the app by asking for the units. `Record a muffin` reached the app with it on screen.
- Not known: whether alternative app names in the build's Info.plist make Siri hear `Medata` right.

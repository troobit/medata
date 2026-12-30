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
| Q10 | 2026-12-30 | Siri's tools and dictation both become one `SpokenRequest`, resolved and written by one piece of code | 1.5 and 10.4 ask that Siri, a shortcut and dictation behave alike. Rejected: each tool writing its own record, which lets the three drift apart |
| Q11 | 2026-12-30 | The description of what can be said is a JSON file in the `Voice` module, held to the tools, the parser and the script by tests | A tool's wording is read by the system at build time, so it cannot be read from a file at run time; a test is what ties them. Rejected: a Markdown page, which nothing can be checked against |
| Q12 | 2026-12-30 | Dictated text is read by a fixed grammar, not a language model | The same words always give the same record, it runs on the Mac's tests, and nothing can put in a number that was not said. Rejected: the phone's language model, which needs Apple Intelligence and can invent a value |
| Q13 | 2026-12-30 | The food tool has no value for carbohydrate or weight; a stated figure is a tool of its own | Siri's model could fill such a value from its own knowledge, and only a named source may give a figure ([lookup](../lookup/decision_log.md) Q2). Rejected: one tool with an optional carbohydrate value, kept as the fallback if one tool cannot hand over to another |
| Q14 | 2026-12-30 | A time is passed as the words said and read by Medata's own parser | Siri and dictation then read a time by one rule. Rejected: a number of minutes worked out by Siri, whose arithmetic would set the time of a dose |
| Q15 | 2026-12-30 | A said time that is later than now or not understood is asked for; it is not replaced by the present | A dose stored at the wrong time changes the insulin still counted as working. Rejected: storing at the instant of the request without saying so |
| Q16 | 2026-12-30 | A dose by voice is written by the saver the insulin sheet uses, with no calculation, and Siri puts the scheduled-dose question where one arises | A dose saved any way logs or asks about its scheduled dose ([dosing 11.9, 11.10](../dosing/requirements.md#11.9)). Rejected: showing the question in the app when it is next opened, by when it is stale |
| Q17 | 2026-12-30 | The records voice wrote are a list of twenty in `UserDefaults` | A glucose reading has no field to say voice wrote it, and no table may change (8.2). Twenty is how far back undoing by voice reaches; older records are deleted in Records |
| Q18 | 2026-12-30 | Undo by voice reaches records saved from dictation as well as Siri's | One write path keeps one list. Rejected: Siri's records only, which needs the route stored with each entry for no gain |
| Q19 | 2026-12-30 | A quick add said with a count (`two pints`) records each of its values times the count | The lookup multiplies the carbohydrate, and the alcohol and macros have to follow it. Rejected: ignoring the count, which halves what was drunk |
| Q20 | 2026-12-30 | Whether a request was changed afterwards is worked out on the Mac from the pulled database, not noted on the phone | The pull already holds both. Rejected: a hook in every edit of a record, in code that has nothing else to do with voice |
| Q21 | 2026-12-30 | Listening ends at a tap or after two seconds without a word | A record is to be spoken hands-busy (section 6). Rejected: a tap only |
| Q22 | 2026-12-30 | The amount dial is a wheel of every 5 g, or every quarter serving | 6.3 asks for a dial; a wheel needs fixed stops, and 5 g of any food is under 5 g of carbohydrate. Rejected: a stepper, which is not a dial and takes many taps |
| Q23 | 2026-12-30 | The script runs against the trial copy of the app | Each request writes a record, and the script's are not the user's. Rejected: the user's own app with a delete after each request |
| Q24 | 2026-12-30 | The recording tools are in the app target; only the three launchers are in `Launchers` | The widgets link `Launchers` and never open the database |
| Q25 | 2026-12-31 | A spoken food is recorded with its protein and fat, also where its carbohydrate is 0 g | User direction, with [lookup](../lookup/decision_log.md) and records 3.2 |
| Q26 | 2026-12-31 | `Undo` leaves a scheduled dose the undone dose had logged as it is | User direction: the less code. It is what any deletion does ([dosing 11.11](../dosing/requirements.md#11.11)) |
| Q27 | 2026-12-31 | A food with 0 g of carbohydrate whose source gives no protein or fat is not recorded; Siri says its line and that nothing was recorded | The entry rules take 0 g only beside protein, fat or alcohol ([records 3.2](../records/requirements.md#3.2)). Rejected: storing protein and fat as 0, which states figures the source does not give |

## Facts the design starts from

- Siri's custom app actions need iOS 27.3 and Apple Intelligence, and work in a build signed for development and run on the device ([Apple](https://developer.apple.com/documentation/appintents/siri-ai-developer-preview)). Apple says they may change while in preview.
- With Medata in the background a request has to name it. It need not while Medata is in the foreground, while a Live Activity of Medata's is showing, or in a conversation in the Siri app that has already named it (same source).
- Siri does not take a request to Medata that leaves out its name. On the phone, with Medata Trial in the background, dose requests went to Health and none reached the app. A custom action runs only where the app is named, on screen, has a Live Activity, or has something in Siri's context from a search.
- With Medata Trial on screen, `add 4 units bolus` without the name reached the app once, as 4 units, bolus.
- Siri once heard `bolus` as `Bose`, and `Medata` as `data`.
- A shortcut of the user's own, `quick dose`, recorded 4 units bolus from outside the app by asking for the units. `Record a muffin` reached the app with it on screen.
- Not known: whether alternative app names in the build's Info.plist make Siri hear `Medata` right.

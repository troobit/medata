# Voice: the Voice page of Settings

`Medata/Pages/Settings/Voice/VoiceSettingsPage.swift` is the page the `Voice` row of Settings pushes: the `Bolus when no kind is said` switch and the steps to make three shortcuts. Tests are `MedataUITests/VoiceSettingsTests`, and the row's place in `SettingsTests`. Spec: [voice design, Settings](../../specs/voice/design.md#settings); the guide is [VOICE.md](../VOICE.md#voice-settings). The value the switch sets and where it is read are in [voice-services.md](voice-services.md) and [voice-requests.md](voice-requests.md).

Numbers such as 1.5 below are criteria of the voice spec, and `Q` numbers rows of its [decision log](../../specs/voice/decision_log.md).

## The row

`SettingsPage.Row.voice` is after `remoteEstimation` and before `export`, the order of [platform 8.1](../../specs/platform/requirements.md#8.1). That criterion also names Food lookup, before Voice; its row is the lookup's to add, and Settings has none.

## The switch (1.5)

- The page makes its own `VoiceSettings.Store()` over `UserDefaults.standard`, the same key `AppData.voice` reads through, and holds the value in `@State`. A change is written at once by `onChange`. `VoiceResolver` reads the store at each `resolve`, so the next dictated dose follows the switch with no relaunch.
- A UI test sets it without the page through `MEDATA_VOICE_SETTINGS`, and finds it as `app.switches["VoiceBolusWhenNoKind"]`; like the developer switches, the tap goes to its inner `switches.firstMatch`.

## The steps (10.2)

- `VoiceShortcut` is the table of the three: its title, the action to add, the value to set to `Ask Each Time`. `steps` gives the five lines of a page from those, so the three pages cannot differ in anything else.
- The question in the last step is the `ask` of that value in `Requests.json` (`RequestCatalogue.bundled`), found by the request (`dose`, `food`, `glucose`) and the value's name, which is `value` in lower case. A value renamed in the description file would leave the question empty, which the same test fails on.
- The action and value names are the titles of a tool and of one of its values. `MedataTests/RecordingToolTests` holds each to `Requests.json`, which the same suite holds to the tools ([voice-siri.md](voice-siri.md#held-to-the-description)).
- `VoiceStepsPage` is pushed by a `NavigationLink` with a destination, not a value: Settings' path is `[SettingsPage.Row]`, which holds no page beneath a row (Q63). A link from Home or elsewhere can therefore open Voice settings but not a set of steps.
- Identifiers: `VoiceSettingsPage` (the list), `VoiceSteps.dose`, `.food`, `.reading` (the rows), `VoiceStepsPage`, and each step's text as `VoiceStep.open`, `.action`, `.value`, `.name`, `.say`.

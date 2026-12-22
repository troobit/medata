# Dosing: the Insulin settings page

`Medata/Pages/Settings/Insulin/InsulinSettingsPage.swift` and `InsulinSettingsModel.swift`. Requirements section 10, 11.1, 12.8, 12.9, 14.1. The stores are in `dosing-calculation.md` (settings) and `dosing-scheduled-doses.md`.

## Model

- `InsulinSettingsModel` is the app's one instance, made in `MedataApp.init` and put in the environment. It holds what the stores hold and reads them again after every write, so a value the store refused leaves the page showing the stored one (10.4). It swallows the throw; nothing is shown for a refused value.
- Text parsers are static: `tenths` takes `5`, `5.0` and `5,0` and refuses a second decimal place; `minuteOfDay` takes `7:30`, `07:30` and `0730`. Empty text clears a clearable value; text that is no value sets nothing.
- `perTenGrams` is `roundedQuotient(1000, ratio.raw)` as `Tenths`: `= 2.0 U per 10 g` for 5.0 g/U.
- A ratio the user has not set shows the band's default, which is what the calculation uses.
- `update(_:)` asks for notification access only when a dose goes from off to on, and after the store has the change, so the dose is on whatever the answer. `refresh()` reads the access and asks for nothing; the page runs it on appearing and on each change of scene phase, which covers coming back from system settings.
- A new scheduled dose is 15 U basal at 12:00, off.

## Page

- One `Form`, sections in the design's order: product names, ratios, correction, activity reduction with the lookback, usual meal, scheduled doses, reminders.
- `SettingField` commits its text when focus leaves or the page disappears, then shows the stored value. It does not commit per keystroke, so a half-typed value is never checked against the range. It takes a change of the stored value even while focused: the usual meal's `Clear` changes it from outside the field, and text left there would be stored again when the focus leaves.
- Scheduled-dose rows are identified by position (`Schedule.0.on`, `.time`, `.units`, `.kind`, `.delete`), since ids are random.
- `PermissionNotice` sits at the top of the scheduled-doses section and shows only while access is denied.

## Tests

- `MedataTests/InsulinSettingsModelTests` covers the parsers, refused values, clearing, the four-dose limit and when access is asked for.
- The UI test's `reach` drags slowly and holds at the end, towards the middle of the span it wants the row in. A quick drag carries on by momentum, and for the narrow span above the keyboard the row then swings past it both ways until the test's time runs out.
- `MEDATA_NOTIFICATIONS=undetermined|denied|granted` (Debug) swaps the notification centre for `DebugNotifications`, which starts with that access, answers a request with a refusal and schedules nothing. A UI test sees that a request was made by the denied notice appearing.

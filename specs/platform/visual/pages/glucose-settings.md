# Glucose settings

**Inherits:** `MASTER.md` and `components.md`. This page holds only the copy and state lists the requirements point to. Layout — position, size, grouping and order of elements — is the builder's choice, using the tokens and the kit components those two files name.

**Requirements:** [glucose](../../../glucose/requirements.md) sections 3 to 6, 8.2, 9.2 and 12.

**Brief:** Everything about where glucose comes from, on one screen: connect a source, see whether it works, and set the hold window and the target range.

## Copy

Dates and times are as on Records (`25 Aug 2026, 14:32`); `–` stands for a time there is none of yet.

| Element | Copy |
|---|---|
| Title | `Glucose` |
| Sections | `cgm connection`, `Apple Health`, `LibreLinkUp`, `Sensor`, `Apple Health writers`, `Target range` |
| `cgm` connection | `Sensor`, `LibreLinkUp` |
| Times | `Last reading`, `Last fetch` |
| Actions | `Connect`, `Disconnect`; the sensor's is `Pair`, `Disconnect` |
| Writer | The writer's name, with `cgm` or `bgl` |
| Hold window | `Hold window`, `15 min` |
| Target range | `Lower`, `Upper`, each as `3.9 mmol/L` |
| Disputed readings | `Disputed readings`, with the count |

## States

A source shows one state. When it is not working, or the sensor cannot be read, the reason is shown beneath.

| Source | State | Copy |
|---|---|---|
| Any | Not connected | `Not connected` |
| Any | Working | `Working` |
| Any | Not working | `Not working`, with the reason |
| Apple Health | Connected, nothing ever received | `No readings received`, through the permission notice |
| LibreLinkUp | Not the selected `cgm` connection | `Not selected` |
| Sensor | The states of [glucose 6.6](../../../glucose/requirements.md#6.6) | `Not paired`, `Not selected`, `Bluetooth off`, `Searching`, `Connected`, `No signal`, `Cannot read sensor` with the reason, `Sensor ended` |
| Sensor | Bluetooth access denied | `Bluetooth access denied` with `Open Settings`, through the permission notice |

| Reason a source is not working | Copy |
|---|---|
| A response or sample not in the expected form | `Data not recognised` |
| LibreLinkUp rejects the email and password | `Sign-in rejected` |
| LibreLinkUp asks for a step in its own app | `Finish account setup in LibreLinkUp` |
| The account follows no one | `Account follows no one` |
| The account follows more than one person | `Account follows more than one person` |
| LibreLinkUp signals the request rate | `Too many requests` |
| LibreLinkUp refuses the client version | `Client version refused` |
| Network failure or timeout | `Cannot reach LibreLinkUp` |
| The stored sign-in cannot be read | `Stored sign-in unavailable` |
| An Apple Health query fails | `Apple Health unavailable` |

| Reason the sensor cannot be read | Copy |
|---|---|
| What the sensor sent is not in the expected form | `Data not recognised` |
| The sensor refused the session | `Sensor refused` |

## Sheets

| Sheet | Copy |
|---|---|
| LibreLinkUp sign-in | Title `LibreLinkUp`; fields `Email`, `Password`; action `Connect`; on failure, the reason from the table above |
| Sensor pairing | Title `Sensor`; each sensor found, by the name it announces |

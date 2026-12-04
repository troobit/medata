# Libre App Investigation with REA

## Purpose and ownership

This note records the Libre-specific starting point for a future REA investigation
in MeData. The reusable investigation and Starwave planning process is specified
in `agentic-coding/specs/rea-feature-discovery/`; product work belongs here.
No new Libre service or product requirements are established by this note.

## Supplied target, 2026-10-25

- Abbott Libre iPhone app, build `1.4.2.2128` (user supplied).
- iOS `26.7.1` (user supplied).
- Only the installed phone app is available. No local IPA, app bundle, or source
  code has been supplied.
- App Store region, bundle identifier, sensor model, and account region are unknown.
  Existing regional examples elsewhere in MeData do not establish these fields
  for this app installation.
- The particular app behaviour to investigate has not yet been selected.

## Existing capability owners

| Capability | Existing spec | Context |
| --- | --- | --- |
| Import readings from Libre screenshots | [Libre Ingestion](../../specs/data/libre-ingestion/requirements.md) | [Implementation notes](../agent-notes/libre-ingestion.md) |
| HealthKit and cloud follower ingestion | [CGM Connect](../../specs/data/cgm-connect/requirements.md) | [LibreLinkUp contract notes](../agent-notes/librelinkup-api.md) |
| Direct sensor access and BLE wake research | [CGM Direct](../../specs/data/cgm-direct/requirements.md) | [Feasibility record](../agent-notes/libre3-direct-ble.md) |

Choose the owner from the desired behaviour before adding requirements or
creating another spec. Existing feasibility and unofficial API notes are dated
research, not proof about the supplied Libre build; re-check relevant claims
before using them in a new design.

## Access and evidence limits

[REA's Apple application workflow](https://github.com/morluto/rea/blob/main/docs/apple-application-analysis.md)
uses supplied local artifacts and inventory Evidence. Knowing that the app is
installed on the iPhone does not give REA access to its files. A native
decompilation also requires an available analysis provider. No Libre binary,
runtime session, sensor traffic, credentials, or glucose data was inspected.

Abbott documents
[Libre app → LibreView cloud → LibreLinkUp sharing](https://www.freestyle.abbott/en-us/support/faq/apps/how-the-librelinkup-app-shares-glucose-data.html).
That is evidence of a sharing feature, not a public third-party API contract or
proof that cloud retrieval is the behaviour to investigate.

The REA `6.7.0` production-stdio MCP check passed on the analysis Mac on
2026-10-25, including server identity, tool discovery, and a target-free
`binary_session` call. Ghidra, Hopper, and IDA were unconfigured. Server readiness
does not establish access to this target or validate a MeData implementation.

## Continuation

Select the Libre behaviour or mechanism to investigate, identify the existing
MeData spec that owns the desired outcome, and record which supported inputs
are available. Preserve new findings and their limits with that spec, then
continue its current Starwave stage. A file-access prerequisite can block an
internal-code question while still allowing documented behaviour and scoped
requirements to be discussed.

# Specs: how they are kept, and the owner's standing decisions

What the app must do is written in six specs, and [specs/README.md](../../specs/README.md) is the map of them, with the rules of the set and a glossary. This note holds what an agent needs beside that: how to edit the specs without breaking them, what the owner has decided about how Medata is built, where the rules that are most often looked for are, and findings that no spec holds. A number such as 8.3 is a criterion of the spec named, and a `Q` or `D` number an entry of its `decision_log.md`.

## Editing a spec

- `requirements.md`, `design.md`, the decision logs and these notes state what is true at this commit. Never write that something changed, was dropped or is "now" so: state the rule. An option not taken appears only in a decision log's Alternatives Considered, with why. `.agentic.json` sets `decision_mode: overwrite`: a changed decision is edited in place.
- The decision logs use starwave's format: a full entry for a real trade-off, a Quick Decisions row for a minor one.
- When a criterion or decision goes or its number changes, fix every reference in the same change: links, bare numbers in the spec's own files, the decision logs, `docs/references.md`, `docs/dosing-fit-targets.md`, code comments and these notes. Check a quoted number against the file before relying on it.
- Links out of `specs/platform/visual/`: to platform's requirements `../requirements.md#n.m`, to another spec `../../<spec>/`; from `visual/pages/` add one more `../`.
- `specs/platform/visual/pages/*.md` hold copy, states, priorities and token use, and a layout only where the owner has fixed one under its own heading. All other layout is the builder's choice, so do not add it (platform Q10).
- Each app page is one file or folder, named as the user sees the page (platform section 10).
- Shared terms: the estimator's list of foods is the *food list*, with a food-list version; the food database's version is its *edition*. *Class* is kept for a source dataset's own classes and for calibration per class.
- `docs/references.md` is the record of external sources: the citation, what was read and when (`Read` or `Abstract only`), which criteria rest on it, and which rules have no published source. A decision log cites it by number. Never attribute a claim to a paper's body on the strength of its abstract. J Diabetes Sci Technol full text cannot be fetched by machine (PMC and Europe PMC both refuse); abstracts come from `https://www.ebi.ac.uk/europepmc/webservices/rest/search?query=DOI:<doi>&resultType=core&format=json`.

## Task lists

Each spec's `tasks.md` is kept with `rune`. Which tasks are open is in [RUNBOOK.md](../RUNBOOK.md#state-of-the-specs) and `rune list specs/<spec>/tasks.md --filter pending`; how runs are started, tagged and closed is in the run book, and Orbit's own behaviour in [orbit-runs.md](orbit-runs.md).

- `rune batch` takes the JSON file as its positional argument, with the target ledger in the JSON `file` field. It can reject an absolute path there ("path traversal attempt detected", seen on a file with phases): run it from the repository root with a relative path. `add` operations accept `details` directly.
- rune does not treat a subtask as blocked because its parent is. Set `blocked_by` on the subtasks themselves, or `rune streams` and `rune next` report them ready. In `specs/platform/tasks.md` each first subtask carries its parent's blockers and each later one is blocked by the one before it.
- `rune remove` renumbers the rest but does not fix task numbers quoted in other tasks' details; grep for `task[s]? [0-9]` afterwards.
- The lists have no STOP tasks and no starwave `prerequisites.md`, by the owner's preference. Device checks are listed in each design's Testing Strategy and are made together on the phone at the end.

## The owner's standing decisions

- **Which estimate comes first is decided by evidence, never by a requirement** (estimation Decision 6). Do not write a precedence between methods into a spec. All methods are built and recorded; the benchmark scores each one (estimation Q31, training Q8), and the user may set the order themselves (estimation 13.12).
- **No limit is chosen by judgment** (2026-12-14). Models have no size or memory figure: an estimate must complete on the reference device without the system ending the app (estimation 14.4). Values that are provisional are listed as such in estimation Q47 and `docs/references.md`.
- **Improvement is iterative** (2026-12-17, P1). Weighed meals are used whenever they arrive, are weighed when convenient (training Decision 3), and every accuracy report says so (training 1.6). Calibration, the measured bounds and the estimate order all wait on them.
- **Dosing is not hedged against incomplete records** (2026-12-15; dosing Q44). No allowance, guard, confirming question or warning is added to the dose rules or the insulin sheet, there or elsewhere: the user is the expert, reads the working, dismisses a wrong figure and backdates a dose they forgot. Do not propose such safeguards again.
- **The event log holds only what was recorded**, corrected in place (2026-12-14). Anything assumed or worked out (the usual meal, snapshots, `noeat`) lives outside it in its own structure. The dose arithmetic keeps its five terms. This is the tiebreak for an open decision.
- **Settings and presets are in `UserDefaults`, records in the database** (2026-12-12; [records-design-inputs.md](records-design-inputs.md)).
- **Insulin is entered by hand** (2026-12-15). The user has no smart pen; do not design for one.
- **The only sensor is the FreeStyle Libre 3+** (2026-12-17). Nothing in glucose is generalised for a second one. Its on-device decryption is not blocked: the tools are in hand, and what is missing is the written instruction and process.
- **The app never switches for the user**: not the capture path, not the `cgm` connection.
- **Licences are not ours to check** (2026-12-11): reference every source; the tooling records licences as found and refuses nothing (training 2.4, 2.7).
- **A Live Activity is not wanted**: the user finds it obtrusive. The app icon has no badge.
- **Conversation does not go in the repository**: requests for opinions belong on SpaDRe (below), and the root `README.md` restates nothing from the specs.

## Where the rules most often looked for are

| Question | Where |
| --- | --- |
| How is a volume measured, and what is each method? | [estimation 4](../../specs/estimation/requirements.md#4-scale-and-volume), Decisions 4 and 7; [estimation-volume.md](estimation-volume.md) |
| Which figure is shown, and when does a method move up the order? | [estimation Decision 6](../../specs/estimation/decision_log.md), [training 16.10](../../specs/training/requirements.md#16.10) |
| Where does the confidence tier come from? | [estimation 6](../../specs/estimation/requirements.md#6-confidence), [training 16.15](../../specs/training/requirements.md#16.15) |
| When is a remote answer used? | [estimation 12](../../specs/estimation/requirements.md#12-remote-estimation) |
| Which models does a build use: bundled, stub or from the Mac? | [estimation 15](../../specs/estimation/requirements.md#15-model-sources), [training 17](../../specs/training/requirements.md#17-model-host); what is bundled is in `Config/bundled.json` |
| How is calibration fitted, and what may be scored? | [training 7](../../specs/training/requirements.md#7-calibration-and-the-food-database) and [8](../../specs/training/requirements.md#8-replay-and-the-benchmark-on-the-mac) |
| Which datasets are used, and for what? | [training 2.8](../../specs/training/requirements.md#2.8), Q53 |
| How is a dose worked out? | [dosing 1](../../specs/dosing/requirements.md#1-dose-calculation), with a worked table |
| What was simplified in the dose, to be fitted later? | [dosing-fit-targets.md](../dosing-fit-targets.md): add a row whenever a dosing edge case is deferred to "fit it later" |
| What does a deletion remove? | [Set-wide Decisions 3 and 4](../../specs/decision_log.md), [records 10](../../specs/records/requirements.md#10-deletion) |
| What may a widget do? | [glucose 11](../../specs/glucose/requirements.md#11-widgets), platform Decision 6 |
| What is not designed yet? | "Not yet designed" at the end of the [glucose](../../specs/glucose/design.md#not-yet-designed) and [dosing](../../specs/dosing/design.md#not-yet-designed) designs |

## Findings no spec holds

- **Deletion speed.** A child table needs its foreign-key column first in its key, or indexed: on a Mac model of the schema, delete-everything took 157 s without and about 1.6 s with.
- **SQLite and GRDB.** GRDB binds a `UUID` as a blob unless told otherwise, so every identity is bound as `uuidString`. `VACUUM INTO` cannot run inside a transaction. The write-ahead log keeps deleted pages until a checkpoint, so a deletion is followed by `wal_checkpoint(TRUNCATE)`.
- **The card.** Vision's rectangle aspect ratio is shorter over longer (0 to 1). A card's size cannot be checked from its four corners after rectifying, only from the homography's column norms.
- **Tall food off the axis.** Forward splatting over-reads it by 5 to 6 % (simulated).
- **WidgetKit rations reloads**, 40 to 70 a day for a frequently viewed widget by Apple's account. Not counted: the app in the foreground, an active audio or navigation session, the Now Playing app, a reload caused by a button on the widget, StandBy. Push updates for widgets need a server and are rationed too. Considered for a figure fresh to the minute and not adopted: a silent mixable audio session (every reload is free; it costs battery and App Review), the icon badge, one silent notification replaced at each reading, a calendar event.
- **A widget button does nothing on a locked phone** until it is unlocked (Apple's documentation).
- **SF Symbols has no robot or shrug glyph** (CoreGlyphs `name_availability.plist`), which is why the capture `error` hint is `figure.arms.open`.
- **Published shape models** were compared on 17 depth captures (estimation Q42). MoGe-2 was not run: its Hugging Face repositories held no weights on 2026-12-17, and its package needs `--no-deps` on macOS (a Linux-only dependency).
- **`~/repos/medata-corpus` is in the `research` format** (protobuf fixtures named by timestamp) and cannot replay through this estimator; move it aside before the first pull. The fixtures parse with `protoc` from `archive/research:MedataCore/Sources/PortableContracts/Schemas/`: PNG photo 1920 × 1440, depth 256 × 192 `Float32` mm, confidence bytes 0, 127, 255, class map with food at 0 to 24 and 34.
- **Calibration factors are not keyed by capture path**, on purpose; the training design lists it as a risk.
- What was measured on the `archive/research` tag is indexed in [research-branch-evidence.md](research-branch-evidence.md).

## Reviewing through SpaDRe

SpaDRe (`~/repos/platform/spadre`) serves the specs as pages the owner comments on and answers decisions in.

- Serve `tmp/review/` (git-ignored), not `specs/` or the repository root: it holds copies of `specs/` and `docs/` side by side, so links between them resolve, plus `review/` with reading aids. The repository root cannot be served because `data/` breaks the watcher. Refresh the copies after every spec edit: `rsync -a --delete specs/ tmp/review/specs/ && rsync -a --delete docs/ tmp/review/docs/`.
- Start the instance with `make -C ~/repos/platform/spadre review SRC=$PWD/tmp/review REVIEW_SESSION=medata-site`; it prints the access code. Always pass a session name and check it first with `tmux has-session`: the target kills whatever tmux session has that name, and the default, `spadre-review`, has been found holding an unrelated Claude Code session. The make settings carry no `SPADRE_` prefix (`REVIEW_SESSION`, `REVIEW_PORT`); a prefixed name is refused after the instance has started under the default session name.
- The instance listens on every interface at port 4180: `http://studio:4180` over the tailnet, `http://studio.local:4180` or the Mac's address on the LAN.
- After changing `packages/core` in spadre, restart it (`review-stop` then `review`, both with `REVIEW_SESSION=medata-site`): the running server keeps the core it started with, and a newer page answers 500.
- A decision set is added, and its answers waited for, with the spadre CLI under the values `make -C ~/repos/platform/spadre decide-env SRC=$PWD/tmp/review` prints: `decisions add <set.json> --local`, then `decisions wait --set <slug> --local --timeout <s> --out <file>`. Adding under the same title replaces the set and keeps the answers of items still in it. The CLI has no remove: delete an unanswered set's folder, under `~/repos/platform/spadre/.reviews/medata-tmp-review-e08855/data/decisions/`.
- In a decision set, links in an item's `body` and `more` resolve from the item's `source.path`, as links in that file would. Write them relative to that file (`../specs/estimation/requirements.md#4.10`), never to the served folder.
- Each item has `Ask about this`. A question reaches a session only while one runs `decisions questions --wait --set <slug> --local --timeout <s> --out <file>` under the same `decide-env` values: run one per set, in the background, beside the `decisions wait` for its answers. Reply with `decisions reply --set <slug> --question q<n> <file|-> --local`, then start the waiter again. A question asks for an explanation: never take it as an instruction to edit a spec or decide an item. Only the answers file, after Send, changes the specs.
- Keep the site small (user, 2026-12-17: "info overload"). When a set is answered and folded in, move its folder from `…/.reviews/medata-tmp-review-e08855/data/decisions/medata-tmp-review-e08855/` to `…/.reviews/medata-tmp-review-e08855/closed-decisions/`, and spent reading aids from `tmp/review/review/` to `tmp/handover/closed-aids/`. SpaDRe keeps a removed file's page: also move its `data/versions/…/<path>.json`, and its `data/threads/…` folder once resolved, to `…/closed-docs/`. `tmp/review/review/README.md` is a short status page: where each spec stands and what is next.
- How the user works with review pages is recorded for spadre's requirements in `~/repos/platform/spadre/specs/general/interaction-observations.md`: add a row whenever they use a page, or answer in chat instead of on it. Raw changes to answers, questions and threads are appended to `~/repos/platform/spadre/.reviews/medata-tmp-review-e08855/interaction-log.jsonl` by a background recorder that must be started again in each session (it polls the review's `data/decisions` and `data/threads` every 2 seconds).
- The `peer-review-validator` agent's second reviewer is a Claude subagent when Kiro is unavailable; say so when reporting.

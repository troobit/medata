# Run book

A run is any stretch of agent work that changes code or bundled models: an Orbit build of a task list, a set of sub-agents working streams of one, or a model training run. This file says how a run is started, tagged, merged and closed, and lists every run.

The specs are the source of truth. A run builds open tasks of a spec's `tasks.md` and nothing else; work that has no task gets one first.

## Rules

1. **A run is approved before it starts.** The user says to start it. Its row is added to [Runs](#runs) before the first agent or command is started, with who approved it and when.
2. **A run has a name**, `<spec>-<what>`, used for its tags, its branches and its working folder `tmp/runs/<run>/`.
3. **A run starts from a tag** on `integration` and ends in a tag on `integration`.
4. **Nothing is pushed by an agent.** The user pushes branches and tags.
5. **A run that stops early is still recorded**: its row says what was left open, and the tasks stay unchecked.

## Kinds of run

| Kind | When | How |
| --- | --- | --- |
| Orbit variants | A spec's first build, by more than one model | [agent-notes/orbit-runs.md](agent-notes/orbit-runs.md), Sequence for one spec |
| Orbit single | A short follow-up phase on built code | [agent-notes/orbit-runs.md](agent-notes/orbit-runs.md), Follow-up phases |
| Sub-agent streams | Open tasks that split into streams (`rune streams <tasks file>`) | [Sub-agent streams](#sub-agent-streams) below |
| Training | A model is trained, exported and bundled | [MODEL_TRAINING.md](MODEL_TRAINING.md) |

## Tags

| Tag | Put on | By |
| --- | --- | --- |
| `<run>-pre` | The `integration` commit a run starts from | Whoever starts the run, before it starts |
| `<spec>-<model>` | One model's build of a spec, as built (`platform-fable`, `platform-opus`) | After an Orbit variant run, before `orbit finalize` |
| `<run>-<stream>` | A sub-agent stream's branch tip, as built | The main agent, before merging it |
| `<spec>-merged` | The accepted build of a spec on `integration`, or the merge that completes a run | After the merge |
| `<spec>-<round>` | The `integration` merge at which a spec's follow-up tasks of that round were all complete (`estimation-ios27`) | After the merge |
| `phone-test-<n>` | A commit built for the phone, installed with `make dev TAG=phone-test-<n>` | Before the install |
| `<name>-pre`, `<name>-post` | Either side of one change worth comparing on the phone | By hand |

`platform-merge` is the one accepted build tagged without the final `d`.

A tag is never moved. `git tag -l '<spec>-*'` lists a spec's tags; `git tag --sort=-creatordate` lists the newest first. Opening a tag in Xcode is in [running-in-xcode.md](running-in-xcode.md); installing one on the phone is `make dev TAG=<tag>`.

## Sub-agent streams

1. Check the tree is clean and on `integration`. Add the run's row to [Runs](#runs). Tag `<run>-pre`.
2. Write `tmp/runs/<run>/brief.md`: the rules every agent of the run follows (where to work, the checks before a commit, the commit form, what it must never do, what to report).
3. One worktree and one branch for each ready stream: `git worktree add .worktrees/<run>-<stream> -b stream/<run>-<stream> integration`.
4. Start one agent for each worktree with its stream number, its worktree, the tasks file and the brief. Each does its tasks' tests first, marks tasks complete with `rune complete`, updates `docs/agent-notes/`, and commits on its branch. No agent touches `CHANGELOG.md`, this file or tags.
5. When an agent reports, read what it left undone. Tag its branch tip `<run>-<stream>`.
6. Merge each branch into `integration` with `--no-ff`. Both sides check off tasks in `tasks.md`; keep both.
7. On the merged code: `make lint`, the package tests, the Python tests, and the app tests (`make test`, about 90 minutes for all of them).
8. Write the changelog entry. Tag `<spec>-merged` when `rune list specs/<spec>/tasks.md --filter pending` is empty, otherwise `<run>-merged`.
9. Remove the worktrees and branches, and fill in the row.

## Closing a spec

A spec is closed when all four hold:

- `rune list specs/<spec>/tasks.md --filter pending` reports nothing.
- Its build is merged into `integration` and tagged.
- `CHANGELOG.md` has its entry and `docs/agent-notes/` describes what was built.
- The device checks in its design's Testing Strategy have been made on the phone, from a `phone-test-<n>` tag.

A device finding after that goes back into the spec as a new phase of tasks, and a new run builds it.

## Runs

Newest first. `Approved` is who said to start it and when; `not recorded` means nothing in the repository says.

| Run | Kind | Built | From | To | Approved | State |
| --- | --- | --- | --- | --- | --- | --- |
| `docs-entry` | Sub-agent streams | No spec task: the documentation checked and cleaned up as a way into the codebase (streams `entry`, `guides`, `notes`) | `docs-entry-pre` | | User, 25 Dec 2026 | Running |
| `training-close` | Sub-agent streams | training 8, 25, 28 (stream `shape`); 22, 30, 31 (stream `order`) | `training-close-pre` | | User, 25 Dec 2026 | Running |
| 24 December build | Sub-agent streams, 33 merges, and a training run | training 1 to 7, 9 to 21, 23, 24, 26, 27, 29, and 8's code; platform 22 to 24; glucose 20; dosing 21, 22; estimation 31 to 44; the food model `5492381a83a0` (`data/runs/r16_size641_foods101_seed1`) | `ios27-pre` | `training-close-pre`; installed as `phone-test-2` | not recorded | Merged. The four Orbit single runs planned for the app's follow-up tasks were not run; these agents built them, and `platform-ios27`, `glucose-ios27`, `dosing-ios27` and `estimation-ios27` mark where each spec's tasks were complete |
| `estimation` | Orbit variants | estimation 1 to 30 | `dev-merged` | `estimation-merged` (variant 1, `estimation-fable`; variant 2 is `estimation-opus`) | User | Merged |
| `dev` | By hand | `make dev`, the phone install of a tag | `dosing-merged` | `dev-merged` | not recorded | Merged |
| `dosing` | Orbit variants | dosing 1 to 20 | `glucose-graph-post` | `dosing-merged` (`dosing-opus`; the other is `dosing-fable`) | User | Merged |
| `glucose` | Orbit variants | glucose 1 to 19 | `records-merged` | `glucose-merged` (`glucose-fable`; the other is `glucose-opus`); `glucose-graph-pre` and `glucose-graph-post` are either side of a Graph change | User | Merged |
| `records` | Orbit variants | records 1 to 14 | `platform-merge` | `records-merged` (`records-fable`; the other is `records-opus`) | User | Merged |
| `platform` | Orbit variants | platform 1 to 21 | | `platform-merge` (`platform-opus`; the other is `platform-fable`) | User | Merged |

## State of the specs

| Spec | Open tasks | Last tag | Device checks made |
| --- | --- | --- | --- |
| platform | none | `platform-ios27` | not recorded |
| records | none | `records-merged` | not recorded |
| glucose | none | `glucose-ios27` | not recorded |
| dosing | none | `dosing-ios27` | not recorded |
| estimation | none | `estimation-ios27` | not recorded |
| training | 8, 22, 25, 28, 30, 31 | `phone-test-2` | not recorded |

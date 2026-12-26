# Run book

A **run** is one piece of work that is started, tagged and merged as a unit, whatever it produces: code, a trained model or documentation. This file says how a run goes from approval to closing, and lists [every run](#runs). Many runs are done by coding agents, but none has to be: [Working by hand](#working-by-hand) is all a person needs. *The user* is the person who owns the repository and relies on the app; if that is you, your own word is the approval.

A run is bracketed by git tags so that the user can compare what it did, install it on the phone, or go back.

`integration` is the branch all finished work is merged into. A run that changes the app or its tools builds open tasks of a spec's `tasks.md` and nothing else; work that has no task gets one first. A documentation run needs no task, and its row says what it covers.

## Rules

1. **A run is approved before it starts.** The user says to start it. Its row, with who approved it and when, is committed to [Runs](#runs) before the work starts.
2. **A run has a name**, `<spec>-<what>` or `docs-<what>`, used for its tags, its branches and its working folder `tmp/runs/<run>/`.
3. **A run starts from a tag and ends in a tag**, both on commits that `integration` contains.
4. **Nothing is pushed by an agent.** The user pushes branches and tags.
5. **A run that stops early is still recorded**: its row says what was left open, and the tasks stay unchecked.

## Kinds of run

| Kind | When | How |
| --- | --- | --- |
| Orbit variants | A spec's first build, made by more than one model with the `orbit` command, so the better one can be chosen | [agent-notes/orbit-runs.md](agent-notes/orbit-runs.md), Sequence for one spec |
| Orbit single | A short follow-up phase on built code, by one model | [agent-notes/orbit-runs.md](agent-notes/orbit-runs.md), Follow-up phases |
| Sub-agent streams | Work that splits into parts, called streams, that agents can do side by side. `rune streams <tasks file>` lists those of a task list (`rune` is the command-line tool that reads and checks off `tasks.md`) | [Sub-agent streams](#sub-agent-streams) below |
| Training | A model is trained, exported and bundled | [MODEL_TRAINING.md](MODEL_TRAINING.md) |
| By hand | A person makes the change, with git, make and an editor | [Working by hand](#working-by-hand) below |

## Tags

| Tag | Put on | By whom, or when |
| --- | --- | --- |
| `<run>-pre` | The commit a run starts from, which holds its row | Whoever starts the run, before it starts |
| `<spec>-<model>` | One model's build of a spec, as built (`platform-fable`, `platform-opus`) | After an Orbit variant run, before `orbit finalize` |
| `<run>-<stream>` | A sub-agent stream's branch tip, as built | The main agent, before merging it |
| `<spec>-merged` | The accepted build of a spec | Orbit: after `orbit finalize`, before the merge into `integration`. Sub-agent streams: after the last merge |
| `<run>-merged` | The last merge of a run that leaves its spec with open tasks, or has no spec | After the merge |
| `<spec>-<round>` | The `integration` merge at which a spec's follow-up tasks of that round were all complete (`estimation-ios27`) | After the merge |
| `phone-test-<n>` | A commit built for the phone ([RELEASE.md](RELEASE.md#promote-code)) | Before the install |
| `<name>-pre`, `<name>-post` | Either side of one change worth comparing on the phone | By hand |

`platform-merge` is the one accepted build tagged without the final `d`.

A tag is never moved. `git tag <name>` makes one on the commit that is checked out. `git tag -l '<spec>-*'` lists a spec's tags; `git tag --sort=-creatordate` lists the newest first. Opening a tag in Xcode is in [running-in-xcode.md](running-in-xcode.md); installing one on the phone, and what that can erase, in [RELEASE.md](RELEASE.md).

## Working by hand

One change, from the idea to the phone. `<run>` is its name, such as `platform-stamp`.

1. **Start clean, on `integration`.** `git status` prints nothing to commit.
2. **Write the task.** Change the spec first where the behaviour changes, and add an open task to its `tasks.md` ([specs/README.md](../specs/README.md#changing-a-spec)). A change to documentation alone needs none.
3. **Record the run.** Add a row at the top of [Runs](#runs) with the state `Started`, commit both files, and tag the commit:

   ```sh
   git commit -am "[<initials>]: the run book records <run>"
   git tag <run>-pre
   git switch -c <run>
   ```

4. **Read before changing.** [CODEBASE.md](CODEBASE.md#to-change-something) gives, for each area, the file to start in and its notes.
5. **Make the change**, its test first. Run the part you touched as you go ([QUICKSTART.md](QUICKSTART.md#run-the-tests)).
6. **Finish the branch.** Correct the area's notes in `docs/agent-notes/`, check the task off by changing `[ ]` to `[x]`, run `make lint`, and commit.
7. **Merge and test the merged code:**

   ```sh
   git switch integration
   git merge --no-ff <run>
   make lint && make test && make test-ui
   ```

   If a test fails, fix it on `integration` before the next step.
8. **Close the run.** Add a line under `[Unreleased]` in `CHANGELOG.md`, fill in the row (`To`, and the state `Merged`), correct the spec's line in [State of the specs](#state-of-the-specs), and commit. Then tag and tidy:

   ```sh
   git tag <run>-merged
   git branch -d <run>
   ```

9. **Put it on the phone** when it is wanted there: [RELEASE.md](RELEASE.md#promote-code).
10. **Push**, if you are the user: `git push origin integration <run>-pre <run>-merged`, and any `phone-test-<n>` you made.

To abandon the work before the merge, `git switch integration` and `git branch -D <run>`; the row then says what was left open. After the merge, `git revert -m 1 <merge commit>` undoes it in a new commit. `git diff <run>-pre <run>-merged` shows everything a run did.

To keep two pieces of work apart, give each a *worktree*, a second checkout of the same repository: `git worktree add .worktrees/<run> -b <run> integration`, and `git worktree remove .worktrees/<run>` when done. `make models` finds the models from there by itself.

## Sub-agent streams

For work that agents do side by side. A person does the same work one stream after another, by the steps above.

1. Check the tree is clean and on `integration`. Add the run's row to [Runs](#runs) and commit it. Tag that commit `<run>-pre`.
2. Write `tmp/runs/<run>/brief.md`: the rules every agent of the run follows (where to work, the checks before a commit, the commit form, what it must never do, what to report).
3. Make one worktree (a second checkout of the repository) and one branch for each ready stream: `git worktree add .worktrees/<run>-<stream> -b stream/<run>-<stream> integration`.
4. Start one agent for each worktree with its stream, its worktree, the tasks file and the brief. Each writes its tasks' tests first, marks tasks complete with `rune complete`, updates `docs/agent-notes/`, and commits on its branch. No agent touches `CHANGELOG.md`, the tables below or tags.
5. When an agent reports, read what it left undone. Tag its branch tip `<run>-<stream>`.
6. Merge each branch into `integration` with `--no-ff`. Both sides check off tasks in `tasks.md`; keep both.
7. On the merged code: `make lint`, `make test` and `make test-ui` ([QUICKSTART.md](QUICKSTART.md#run-the-tests)). For documentation alone: `npx --yes markdownlint-cli2 <files>`, and that links resolve.
8. Write the changelog entry. Tag `<spec>-merged` when `rune list specs/<spec>/tasks.md --filter pending` finds nothing, otherwise `<run>-merged`.
9. Remove the worktrees and branches, and fill in the row.

## Closing a spec

A spec is closed when all four hold:

- It has no open task: `grep -nE '^ *- \[[ -]\]' specs/<spec>/tasks.md` prints nothing, or `rune list specs/<spec>/tasks.md --filter pending` finds none.
- Its build is merged into `integration` and tagged.
- `CHANGELOG.md` has its entry and `docs/agent-notes/` describes what was built.
- The phone checks listed in its `design.md`, under Testing Strategy, have been made from a `phone-test-<n>` tag. Whoever makes them writes the tag and the date in [State of the specs](#state-of-the-specs).

What the phone shows after that goes back into the spec as a new phase of tasks, and a new run builds it.

## Runs

Newest first. `Approved` is who said to start it and when; `not recorded` means nothing in the repository says.

| Run | Kind | Built | From | To | Approved | State |
| --- | --- | --- | --- | --- | --- | --- |
| `docs-manuals` | Sub-agent streams | No spec task: the manuals for a developer who does not know Swift and works without an AI agent: the app's code (stream `app`), training (`training`), building, releasing and working by hand (`hand`); then checked by readers from a clean clone | `docs-manuals-pre` | `docs-manuals-merged` | User, 26 Dec 2026 | Started |
| `platform-make` | By hand | platform 25: the app's UI tests on four simulators at once under `make test-ui`, a quick `make test`, and `make dev` building the checkout it is run in | `platform-make-pre` | `platform-make-merged`; for the phone, `phone-test-5` with all three models | User, 26 Dec 2026 | Merged |
| `models-out` | By hand | training 32, 8.2: models kept in `data/` and out of git, and both shape models in the app. The food model's package was taken out of the unpushed commits, and the 11 tags on them moved to the rewritten ones | `training-close-merged` | `training-merged`; for the phone, `phone-test-3` without Depth Pro and `phone-test-4` with it | User, 26 Dec 2026 | Merged |
| `docs-entry` | Sub-agent streams | No spec task: the documentation checked and cleaned up as a way into the codebase (streams `entry`, `guides`, `notes`, `training`) | `docs-entry-pre` | `docs-entry-merged` | User, 25 Dec 2026 | Merged |
| `training-close` | Sub-agent streams | training 8, 25, 28 (stream `shape`); 22, 30, 31 (stream `order`) | `training-close-pre` | `training-close-merged` | User, 25 Dec 2026 | Merged; task 8.2 closed by `models-out` |
| 24 December build | Sub-agent streams, 33 merges, and a training run | training 1 to 7, 9 to 21, 23, 24, 26, 27, 29, and 8's code; platform 22 to 24; glucose 20; dosing 21, 22; estimation 31 to 44; the food model `5492381a83a0` (`data/runs/r16_size641_foods101_seed1`) | `ios27-pre` | `training-close-pre`; installed as `phone-test-2` | not recorded | Merged. The four Orbit single runs planned for the app's follow-up tasks were not run; these agents built them, and `platform-ios27`, `glucose-ios27`, `dosing-ios27` and `estimation-ios27` mark where each spec's tasks were complete |
| `estimation` | Orbit variants | estimation 1 to 30 | `dev-merged` | `estimation-merged` (variant 1, `estimation-fable`; variant 2 is `estimation-opus`) | not recorded | Merged |
| `dev` | By hand | `make dev`, the install on the phone | `dosing-merged` | `dev-merged` | User, whose commit it is (`93f45bce`) | Merged |
| `dosing` | Orbit variants | dosing 1 to 20 | `glucose-graph-post` | `dosing-merged` (`dosing-opus`; the other is `dosing-fable`) | not recorded | Merged |
| `glucose` | Orbit variants | glucose 1 to 19 | `50a73d92`, after `records-merged` | `glucose-merged` (`glucose-fable`; the other is `glucose-opus`); `glucose-graph-pre` and `glucose-graph-post` are either side of a Graph change | not recorded | Merged |
| `records` | Orbit variants | records 1 to 14 | `platform-merge` | `records-merged` (`records-fable`; the other is `records-opus`) | not recorded | Merged |
| `platform` | Orbit variants | platform 1 to 21 | `50d63915`, untagged | `platform-merge` (`platform-opus`; the other is `platform-fable`) | not recorded | Merged |

## State of the specs

| Spec | Open tasks | Last tag | Phone checks made | Closed |
| --- | --- | --- | --- | --- |
| platform | none | `platform-make-merged` | not recorded | no: phone checks |
| records | none | `records-merged` | not recorded | no: phone checks |
| glucose | none | `glucose-ios27` | not recorded | no: phone checks |
| dosing | none | `dosing-ios27` | not recorded | no: phone checks |
| estimation | none | `estimation-ios27` | not recorded | no: phone checks |
| training | none | `training-merged` | not recorded | no: phone checks |

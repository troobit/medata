# Orbit runs: building a spec with more than one model

How a spec's task list is built, compared, accepted and merged up. The user-facing part (opening a tag in Xcode) is `docs/running-in-xcode.md`. Every run, by Orbit or by sub-agents, has a row in `docs/RUNBOOK.md` before it starts; the tag names and the sub-agent sequence are there.

## Sequence for one spec

Run from the spec's worktree (`.worktrees/<spec>`, branch `<spec>`), which must first contain `integration`.

1. `orbit run --variants 2 --parallel --variant-agents fable,opus`. The tasks file is found from the branch name. Variants live in `specs/<spec>/.orbit/worktrees/` on branches `orbit-impl-<n>/<spec>`; logs are in `specs/<spec>/.orbit/logs/variant-<n>/`. When every variant succeeds, orbit writes `specs/<spec>/comparison-report/`.
2. Commit what each variant's post-completion review left uncommitted, then tag the tips `<spec>-<model>`.
3. Compare the variants item by item and write what the others do better into the chosen one's spec, as a follow-up phase (below) whose tasks name the code to take at the `<spec>-<model>` tag. Each item then has a design row, a test and a commit of its own. `orbit finalize` needs no consolidation first. The other way is `orbit consolidate <spec> --variant <n> --force`, one agent turn that ports the improvements into the chosen variant and runs the tests and a review pass; it can leave uncommitted changes to commit, and it loses its work if the turn ends without a commit.
4. `orbit finalize <spec> --variant <n> --force` moves the `<spec>` branch to the chosen variant and deletes every variant worktree and branch. Tag the result `<spec>-merged`.
5. Merge `<spec>` into `integration` in the main checkout with `--no-ff`, then merge `integration` into the next spec's branch.

## Follow-up phases on built code

What a phone test finds after a spec is built goes back into the specs, and its work becomes a new open phase at the end of the owning spec's `tasks.md`. Finished tasks stay checked, so a run builds only the new phase, on top of the chosen build. A finished build is not rebuilt from the start.

1. Edit requirements, design, decision log and the new phase on a branch of their own (`spec-fixes`, from `integration`) while a variant run is in flight. Committing them on `<spec>` would stop `orbit finalize`: it refuses a spec branch that has moved since the run started, and it moves the branch with `git checkout <spec>` and `git merge --ff-only` in the spec's worktree, so an uncommitted edit to a file the chosen variant changed also stops it.
2. Finish the variant run as in the sequence above, then merge `spec-fixes` into `<spec>`. Each spec's new phase is appended after its last phase, beside lines the variant checked off, so `tasks.md` can conflict at its end; keep both sides.
3. Run each open phase in single-run mode, one spec after another, in the order their tasks depend on. Single-run mode makes no worktrees and commits in the current one, and logs go to `specs/<spec>/.orbit/`. A short follow-up phase gains little from two variants. `orbit run` exits non-zero when it fails, so the runs chain, each committing what its review left and tagging its result:

   ```sh
   for s in platform glucose dosing estimation; do
     orbit run --agent opus --tasks-file specs/$s/tasks.md || break
     git add -A && { git diff --cached --quiet || git commit -qm "[ml][claude][chore]: $s, changes its review left"; }
     git tag $s-<round>
   done
   ```

   Start with a clean tree, since `git add -A` takes everything. After a failure, run the loop again from the spec that stopped.
4. Check `rune next specs/<spec>/tasks.md` reports nothing open for each spec.
5. Install the last tag on the phone (`make dev TAG=<tag>`), make the designs' device checks, then merge into `integration` with `--no-ff`. `make test` builds for the simulator only, so code compiled for the device alone, such as the camera preview, is first proven here.

## Things that are not obvious

- There is no resume flag. Running the same `orbit run` command again finds the existing run and asks `[c/n/q]` on standard input; `c` skips completed variants and restarts a failed one at its first unfinished phase, keeping its worktree. It could not resume the interrupted agent session and started a new one for the phase, which picks up uncommitted files from disk.
- The `[c/n/q]` prompt has no time limit and no flag answers it. A queued restart such as `sleep 7740 && orbit run …` (waiting for a usage limit to reset) stops at the prompt until someone types. Answer it on standard input instead: `sleep 7740 && orbit run … <<< c`. Nothing else in `orbit run` reads standard input.
- To tell a run waiting at the prompt from one that is working: `pgrep -P <orbit pid>` prints nothing while orbit is at the prompt and the agent's `claude` process while a phase runs. `tmux capture-pane -p -t orbit:0.0` shows the prompt without touching the pane.
- A phase that ends with the full `make test` is silent for as long as the suite takes, and the suite grows with each spec's UI tests (about 37 minutes at 94 UI tests). The agent redirects it to a file in `/tmp`; lines other than `IDELaunchParametersSnapshot` only appear when the simulator stage ends, but a new `IDELaunchParametersSnapshot` pair is written at each app launch, so a rising count of them means the UI tests are advancing.
- Start the run in its own `tmux` session (`tmux new -s orbit`), not in a pane that is also used for typing. One Ctrl+C in orbit's pane stops both variants after their current phase; a second kills the agents and what they started. A variant killed this way is recorded as `failed` with `phase <name>: signal: killed`, its second session log shows no cost and no turns, and the phase's uncommitted work stays in the variant worktree.
- A phase prints nothing between `starting phase` and `finished phase`, often for 40 minutes or more. To see whether a variant is working, follow its live session transcript or look at `git status` in its worktree. Orbit copies a phase's transcript into the variant's log directory only when the phase ends, so the newest one there belongs to the previous phase.
- Each phase, and the post-completion review after the last phase, runs in a new agent session. Orbit's terminal does not print the session id; `~/.orbit/logs/<run>.jsonl` has it only on debug lines such as `post-completion session <id> (resume=false)`. Following the previous session's file shows nothing while the variant works in a new one. The live ids come from the agents' command lines: `ps -o command= -p $(pgrep -P <orbit pid>)` shows `--session-id <id>` for a phase and `--resume <id>` for a continued post-completion review, and `lsof -a -p <agent pid> -d cwd` gives the worktree. The transcript is `~/.claude/projects/<worktree path with / and . as ->/<id>.jsonl`. It is written only when a tool call returns, and a blocking test wait returns at most every 10 minutes, so ten quiet minutes is normal. Orbit's process id changes with every restart.
- `Variant <n>: session resume failed, starting fresh session` on a continued run is expected, not a failure.
- If a variant was killed, check for a leftover `make test` or `xcodebuild` on its simulator (`ps -eo pid,etime,command | grep orbit-impl`) before continuing; it holds the variant's simulator and `.build/DerivedData`.
- A variant that stops on the account's usage limit is recorded as `failed` with `exit status 1`, and the comparison report shows it with no cost and no turns. The real cause is in `logs/variant-<n>/phase-<k>-run-<r>-session.txt` (or `post-completion-run-<r>-session.txt`) under `Output:`; `grep -H -E "Failed to authenticate|hit your .*limit" specs/<spec>/.orbit/logs/variant-*/*session.txt` finds every one. Parallel variants on one login share the 5-hour limit; a model limit (`You've hit your Fable limit · resets Dec 25 at 8pm`) stops only the variants on that model. Orbit's wait-until-reset matches only `hit your limit` and `hit your session limit` with a time-of-day reset (`internal/agents/claudecode/errors.go` in the orbit repository), so neither `5-hour limit` nor a model limit is waited out: the variant fails.
- A Claude Code login has a lifetime it cannot renew past, and a run of many hours can outlast it. Every variant then fails at its next API call with `Failed to authenticate: this login reached its time limit and cannot be renewed`, recorded as `exit status 1`; an agent waiting on `make test` fails as soon as the suite returns. Continuing before logging in fails every variant within two seconds. Run `/login` in an interactive `claude`, then continue with `<<< c`. The message itself suggests `claude setup-token` and `CLAUDE_CODE_OAUTH_TOKEN` for unattended jobs; that route has not been tried.
- After a continued run, the report's cost and duration for that variant cover the continued run only.
- `orbit finalize` deletes the variant branches, so the `<spec>-<model>` tags are what keeps the builds that were not chosen. Tag before finalizing.
- `orbit consolidate` runs its agent as one headless turn and takes a turn that ends without a commit as a failure: it then runs `git reset --hard` and `git clean -fd` in the chosen variant's worktree, which removes every edit the agent made. An agent that starts `make test` in the background and ends its turn to wait for it loses its work this way, and the test run is left orphaned on the variant's simulator. The edits can be replayed from the agent's transcript, `~/.claude/projects/<the variant worktree's path with / as ->/<session>.jsonl`, which holds every command it ran. Committing by hand with orbit's `feat(consolidate): …` title keeps `--rollback` working.
- Orbit's consolidation commit is titled `feat(consolidate): …`, not in the repository's `[ml][harness][type]` form.
- Consolidation follows scope rules that forbid build-configuration changes, so an improvement that needs a Makefile or `.swiftlint.yml` change is skipped and listed in its report.
- All variants build the same bundle identifier. Agents made their own simulators (`Medata orbit-impl-2`) so that parallel test runs do not share one. A variant runs `make test SIMULATOR='Medata orbit-impl-<n>'`. On the default `iPhone 18 Pro` a run beside another variant's had 18 UI tests in a row end with `Test crashed with signal kill`; the same classes passed on the variant's own simulator. The messages are in the result bundle: `xcrun xcresulttool get test-results summary --path .build/DerivedData/Logs/Test/<newest>.xcresult`.

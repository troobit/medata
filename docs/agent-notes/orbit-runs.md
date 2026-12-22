# Orbit runs: building a spec with more than one model

How a spec's task list is built, compared, accepted and merged up. The user-facing part (opening a tag in Xcode) is `docs/running-in-xcode.md`.

## Sequence for one spec

Run from the spec's worktree (`.worktrees/<spec>`, branch `<spec>`), which must first contain `integration`.

1. `orbit run --variants 2 --parallel --variant-agents fable,opus`. The tasks file is found from the branch name. Variants live in `specs/<spec>/.orbit/worktrees/` on branches `orbit-impl-<n>/<spec>`; logs are in `specs/<spec>/.orbit/logs/variant-<n>/`. When every variant succeeds, orbit writes `specs/<spec>/comparison-report/`.
2. Commit what each variant's post-completion review left uncommitted, then tag the tips `<spec>-<model>`.
3. `orbit consolidate <spec> --variant <n> --force` ports the other variants' improvements into the chosen one, runs the tests and a review pass. The review pass can also leave uncommitted changes; commit them.
4. `orbit finalize <spec> --variant <n> --force` moves the `<spec>` branch to the chosen variant and deletes every variant worktree and branch. Tag the result `<spec>-merge`.
5. Merge `<spec>` into `integration` in the main checkout with `--no-ff`, then merge `integration` into the next spec's branch.

## Things that are not obvious

- There is no resume flag. Running the same `orbit run` command again finds the existing run and asks `[c/n/q]` on standard input; `c` skips completed variants and restarts a failed one at its first unfinished phase, keeping its worktree. It could not resume the interrupted agent session and started a new one for the phase, which picks up uncommitted files from disk.
- The `[c/n/q]` prompt has no time limit and no flag answers it. A queued restart such as `sleep 7740 && orbit run …` (waiting for a usage limit to reset) stops at the prompt until someone types. Answer it on standard input instead: `sleep 7740 && orbit run … <<< c`. Nothing else in `orbit run` reads standard input.
- To tell a run waiting at the prompt from one that is working: `pgrep -P <orbit pid>` prints nothing while orbit is at the prompt and the agent's `claude` process while a phase runs. `tmux capture-pane -p -t orbit:0.0` shows the prompt without touching the pane.
- A phase that ends with the full `make test` is silent for as long as the suite takes, and the suite grows with each spec's UI tests (about 37 minutes at 94 UI tests). The agent redirects it to a file in `/tmp`; lines other than `IDELaunchParametersSnapshot` only appear when the simulator stage ends, but a new `IDELaunchParametersSnapshot` pair is written at each app launch, so a rising count of them means the UI tests are advancing.
- Start the run in its own `tmux` session (`tmux new -s orbit`), not in a pane that is also used for typing. One Ctrl+C in orbit's pane stops both variants after their current phase; a second kills the agents and what they started. A variant killed this way is recorded as `failed` with `phase <name>: signal: killed`, its second session log shows no cost and no turns, and the phase's uncommitted work stays in the variant worktree.
- A phase prints nothing between `starting phase` and `finished phase`, often for 40 minutes or more. To see whether a variant is working, look at the newest `phase-<k>-run-<r>-transcript.md` in its log directory or at `git status` in its worktree.
- `Variant <n>: session resume failed, starting fresh session` on a continued run is expected, not a failure.
- If a variant was killed, check for a leftover `make test` or `xcodebuild` on its simulator (`ps -eo pid,etime,command | grep orbit-impl`) before continuing; it holds the variant's simulator and `.build/DerivedData`.
- A variant that stops on the account's usage limit is recorded as `failed` with `exit status 1`, and the comparison report shows it with no cost and no turns. The real cause is in `logs/variant-<n>/phase-<k>-session.txt`. Parallel variants on one login share the limit.
- After a continued run, the report's cost and duration for that variant cover the continued run only.
- `orbit finalize` deletes the variant branches, so the `<spec>-<model>` tags are what keeps the builds that were not chosen. Tag before finalizing.
- `orbit consolidate` runs its agent as one headless turn and takes a turn that ends without a commit as a failure: it then runs `git reset --hard` and `git clean -fd` in the chosen variant's worktree, which removes every edit the agent made. An agent that starts `make test` in the background and ends its turn to wait for it loses its work this way, and the test run is left orphaned on the variant's simulator. The edits can be replayed from the agent's transcript, `~/.claude/projects/<the variant worktree's path with / as ->/<session>.jsonl`, which holds every command it ran. Committing by hand with orbit's `feat(consolidate): …` title keeps `--rollback` working.
- Orbit's consolidation commit is titled `feat(consolidate): …`, not in the repository's `[ml][harness][type]` form.
- Consolidation follows scope rules that forbid build-configuration changes, so an improvement that needs a Makefile or `.swiftlint.yml` change is skipped and listed in its report.
- All variants build the same bundle identifier. Agents made their own simulators (`Medata orbit-impl-2`) so that parallel test runs do not share one. A variant runs `make test SIMULATOR='Medata orbit-impl-<n>'`. On the default `iPhone 18 Pro` a run beside another variant's had 18 UI tests in a row end with `Test crashed with signal kill`; the same classes passed on the variant's own simulator. The messages are in the result bundle: `xcrun xcresulttool get test-results summary --path .build/DerivedData/Logs/Test/<newest>.xcresult`.

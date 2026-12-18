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
- A variant that stops on the account's usage limit is recorded as `failed` with `exit status 1`, and the comparison report shows it with no cost and no turns. The real cause is in `logs/variant-<n>/phase-<k>-session.txt`. Parallel variants on one login share the limit.
- After a continued run, the report's cost and duration for that variant cover the continued run only.
- `orbit finalize` deletes the variant branches, so the `<spec>-<model>` tags are what keeps the builds that were not chosen. Tag before finalizing.
- Orbit's consolidation commit is titled `feat(consolidate): …`, not in the repository's `[ml][harness][type]` form.
- Consolidation follows scope rules that forbid build-configuration changes, so an improvement that needs a Makefile or `.swiftlint.yml` change is skipped and listed in its report.
- All variants build the same bundle identifier. Agents made their own simulators (`Medata orbit-impl-2`) so that parallel test runs do not share one.

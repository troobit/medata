# Running a build in Xcode from a tag

Every build worth opening is tagged. The kinds of tag, and who makes each, are in [RUNBOOK.md](RUNBOOK.md#tags); the ones most often opened:

| Tag | Holds |
| --- | --- |
| `<spec>-<model>` | One model's build of the spec, for example `platform-fable` and `platform-opus`. |
| `<spec>-merged` | The accepted build, as `integration` carries it, for example `records-merged` (platform's is `platform-merge`). |
| `<spec>-ios27` | `integration` where the spec's follow-up tasks were complete. |
| `phone-test-<n>` | A commit built for the phone. |

`git tag -l '<spec>-*'` lists the tags of a spec.

## Open a tag

A tag is opened in its own worktree, so the branch you are working on is not disturbed and two tags can be open at once. From the repository root:

```sh
git worktree add .worktrees/platform-opus platform-opus
open .worktrees/platform-opus/Medata.xcodeproj
```

Every worktree's Xcode window is titled `Medata`. The path is in the menu shown by a Command-click on the window title.

When finished, `git worktree remove .worktrees/platform-opus` removes it.

## Run

1. Choose the `Medata` scheme and an iPhone simulator.
2. Run with Command-R. The scheme runs the Debug configuration.

A Release build fails when a model that `Config/bundled.json` lists is not in `Medata/Resources/`.

Every tag builds the same app (`rtob.MeData`), so on one simulator the latest run replaces the earlier one and inherits its data. To keep two builds side by side, give each its own simulator:

```sh
xcrun simctl create "Medata platform-opus" "iPhone 18 Pro"
```

Then choose that simulator as the run destination in the tag's window.

## Test

Command-U runs the app and UI tests, with results in the Test navigator (Command-6). The package tests and the build-script tests are not in that scheme; `make test` in the worktree runs all three sets, and `make lint` runs SwiftLint and the secret scan.

## Compare two tags

```sh
git diff platform-fable platform-opus --stat
git diff platform-opus platform-merge
```

The second shows what the accepted build took from the other one.

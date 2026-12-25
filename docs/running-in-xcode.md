# Opening a tagged build in Xcode

A tag marks a build worth opening again: one model's version of a feature, the version accepted, or what was put on the phone. This page is how to open one, or two side by side. To run the code you have checked out, [QUICKSTART.md](QUICKSTART.md) is enough.

## Find a tag

| Tag | Holds |
| --- | --- |
| `<spec>-<model>` | One AI model's build of the spec, for example `platform-fable` and `platform-opus` |
| `<spec>-merged` | The accepted build, as `integration` carries it, for example `records-merged` (platform's is `platform-merge`) |
| `<spec>-ios27` | `integration` where the spec's follow-up tasks were complete |
| `phone-test-<n>` | A commit built for the phone |

`git tag -l '<spec>-*'` lists the tags of a spec. Every kind of tag, and who makes it, is in [RUNBOOK.md](RUNBOOK.md#tags).

## Open it

Open a tag in its own worktree, a second checkout of the same repository. Your branch is not disturbed and two tags can be open at once. From the repository root:

```sh
git worktree add .worktrees/platform-opus platform-opus
open .worktrees/platform-opus/Medata.xcodeproj
```

Every worktree's Xcode window is titled `Medata`. To tell them apart, Command-click the window title for its path.

When finished, `git worktree remove .worktrees/platform-opus` removes it.

## Run

Choose the `Medata` scheme and an iPhone simulator, and press Command-R.

Every tag builds the same app (`rtob.MeData`), so on one simulator the latest run replaces the earlier one and inherits its data. If the two builds' database tables differ, that data is erased. To keep two builds side by side, give each its own simulator:

```sh
xcrun simctl create "Medata platform-opus" "iPhone 18 Pro"
```

Then choose that simulator as the run destination in the tag's window.

To put a tag on the phone, use `make dev TAG=<tag>` from any checkout; it needs no worktree of yours.

## Test

Command-U runs the app's tests, with results in the Test navigator (Command-6). The other tests are run from the worktree's folder, as in [QUICKSTART.md](QUICKSTART.md#run-the-tests).

## Compare two tags

```sh
git diff platform-fable platform-opus --stat
git diff platform-opus platform-merge
```

The second shows what the accepted build took from the other one.

# Opening a tagged build in Xcode

A tag marks a build worth opening again: one model's version of a feature, the version accepted, or what was put on the phone. This page is how to open one, or two side by side. To run the code you have checked out, [QUICKSTART.md](QUICKSTART.md) is enough.

## Find a tag

`git tag -l '<spec>-*'` lists the tags of a spec. What each kind of tag holds is in [RUNBOOK.md](RUNBOOK.md#tags).

## Open it

Open a tag in its own worktree, a second checkout of the same repository. Your branch is not disturbed and two tags can be open at once. From the repository root:

```sh
git worktree add .worktrees/platform-opus platform-opus
make -C .worktrees/platform-opus models
open .worktrees/platform-opus/Medata.xcodeproj
```

The second line puts in the models the tag records, which are not in git. Leave it out for a tag whose `Makefile` has no `models`.

Every worktree's Xcode window is titled `Medata`. To tell them apart, Command-click the window title for its path.

When finished, `git worktree remove .worktrees/platform-opus` removes it.

## Run

Choose the `Medata` scheme and an iPhone simulator, and press Command-R.

Every tag builds the same app (`rtob.MeData`), so on one simulator the latest run replaces the earlier one and inherits its data. If the two builds' database tables differ, that data is erased. To keep two builds side by side, give each its own simulator:

```sh
xcrun simctl create "Medata platform-opus" "iPhone 18 Pro"
```

Then choose that simulator as the run destination in the tag's window.

To put the tag on the phone, run `make dev` in its worktree ([QUICKSTART.md](QUICKSTART.md#run-it-on-a-phone)).

## Test

Command-U runs the app's tests, with results in the Test navigator (Command-6). The other tests are run from the worktree's folder, as in [QUICKSTART.md](QUICKSTART.md#run-the-tests).

## Compare two tags

```sh
git diff platform-fable platform-opus --stat
git diff platform-opus platform-merge
```

The second shows what the accepted build took from the other one.

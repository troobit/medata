# Opening a tagged build in Xcode

A tag marks a build worth opening again: one model's version of a feature, the version accepted, or what was put on the phone. This page is how to open one, or two side by side. *Xcode* is Apple's editor and build tool; a *scheme* and a *simulator* are explained in [SWIFT_PRIMER.md](SWIFT_PRIMER.md#the-tools). To run the code you have checked out, [QUICKSTART.md](QUICKSTART.md) is enough.

## Find a tag

`git tag -l '<spec>-*'` lists the tags of a spec, and `git tag --sort=-creatordate` all tags, newest first. A tag is never moved.

| Tag | Holds |
| --- | --- |
| `phone-test-<n>` | A build made for the phone ([RELEASE.md](RELEASE.md#promote-code)) |
| `<spec>-merged` | The accepted build of a spec. Platform's is `platform-merge` |
| `<spec>-fable`, `<spec>-opus` | Two separate builds of one spec, of which one was accepted |
| `<spec>-ios27` | The build with a spec's iOS 27 tasks complete |
| `<name>-pre`, `<name>-post` | Either side of one change |
| `archive/research` | The earlier app |

## Open it

Open a tag in its own worktree, a second checkout of the same repository. Your branch is not disturbed and two tags can be open at once. From the repository root:

```sh
git worktree add .worktrees/phone-test-5 phone-test-5
make -C .worktrees/phone-test-5 models
open .worktrees/phone-test-5/Medata.xcodeproj
```

Git says that the worktree is at a *detached HEAD*: it is on the tag, not on a branch. That is enough to build and run.

The second line puts in the models the tag records, which are not in git, and prints `placed` for each. They take about 2 GB in each worktree and have to be in `data/` still. A tag has the `Makefile` of its own commit, so read the top of it for the commands it has. Where there is no `models`, as in `platform-opus`, leave the line out.

Every worktree's Xcode window is titled `Medata`. To tell them apart, Command-click the window title for its path.

When finished, `git worktree remove .worktrees/phone-test-5` removes it, with its models and build. The tag stays.

## Run

Choose the `Medata` scheme and an iPhone simulator, and press Command-R.

Every tag builds the same app (`rtob.MeData`), so on one simulator the latest run replaces the earlier one and inherits its data. If the two builds' database tables differ, that data is erased. To keep two builds side by side, give each its own simulator:

```sh
xcrun simctl create "Medata phone-test-5" "iPhone 18 Pro"
```

Then choose that simulator as the run destination in the tag's window.

To put the tag on the phone, run `make dev` in its worktree ([QUICKSTART.md](QUICKSTART.md#run-it-on-a-phone)). A tag whose `make dev` calls `Config/scripts/dev.sh` wants its own name as well: `make dev TAG=phone-test-4`. Going back to an earlier build on a phone in use is in [RELEASE.md](RELEASE.md).

## Test

Command-U runs the app's tests, with results in the Test navigator (Command-6). The other tests are run from the worktree's folder, as in [QUICKSTART.md](QUICKSTART.md#run-the-tests).

## Compare two tags

```sh
git diff platform-fable platform-opus --stat
git diff platform-opus platform-merge
```

The second shows what the accepted build took from the other one.

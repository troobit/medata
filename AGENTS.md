# Working in this repository

Rules for anyone changing Medata. New here: read [docs/CODEBASE.md](docs/CODEBASE.md) first for what the parts are and where a change starts. The steps of a change are [below](#making-a-change); they need only git, make and an editor. *The user* is the person who owns the repository and relies on the app.

- **Specs come first.** `specs/` is the source of truth ([specs/README.md](specs/README.md)). Code that disagrees with a spec is a defect. Work that has no task in a spec's `tasks.md` gets one first.
- **Training runs are agreed first.** None starts without the user's word and a row in [docs/RUNBOOK.md](docs/RUNBOOK.md).
- **Read the notes, then keep them true.** Before changing code, read its notes in `docs/agent-notes/`, listed by area in [docs/CODEBASE.md](docs/CODEBASE.md#to-change-something). After, update them: how it works and what is not obvious. A new note gets a link there.
- **Write what is true at this commit**, in specs, notes and documents alike, with no history. What was rejected goes in a decision log's Alternatives Considered.
- **Know what an install erases.** A build whose database tables differ from the phone's erases its records: check first ([docs/RELEASE.md](docs/RELEASE.md#will-it-erase-the-records)).
- **Check before a commit:** `make lint`, and the tests of what was touched ([docs/QUICKSTART.md](docs/QUICKSTART.md#run-the-tests)).
- **Commits:** an agent's subject is `[ml][claude][feat|bug|doc|chore]: <summary>`, a person's `[<initials>]: <summary>`; then a body saying what changed and why. No co-author or session lines. Nothing is pushed by an agent; the user pushes.
- **Working files** a person will act on go in the git-ignored `tmp/`.

## Making a change

`integration` is the branch all finished work is merged into.

1. **Write the task.** Where the behaviour changes, change the spec first and add an open task to its `tasks.md` ([specs/README.md](specs/README.md#changing-a-spec)). A change to documentation alone needs none.
2. **Branch:** `git switch integration`, then `git switch -c <name>`.
3. **Make the change**, its test first. [docs/CODEBASE.md](docs/CODEBASE.md#to-change-something) gives the file to start in and its notes.
4. **Finish the branch.** Correct the notes, check the task off, add a line under `[Unreleased]` in `CHANGELOG.md`, run `make lint`, and commit.
5. **Merge, and test the merged code:**

   ```sh
   git switch integration
   git merge --no-ff <name>
   make lint && make test && make test-ui
   git branch -d <name>
   ```

6. **Put it on the phone** when it is wanted there: [docs/RELEASE.md](docs/RELEASE.md#promote-code).

`git revert -m 1 <merge commit>` undoes a merged change in a new commit.

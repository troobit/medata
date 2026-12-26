# Working in this repository

Rules for anyone changing Medata, person or agent. New here: read [docs/CODEBASE.md](docs/CODEBASE.md) first for what the parts are and where a change starts. No rule needs an agent or an agent's tool: [Working by hand](docs/RUNBOOK.md#working-by-hand) is the whole process with git, make and an editor. *The user* is the person who owns the repository and relies on the app.

- **Specs come first.** `specs/` is the source of truth ([specs/README.md](specs/README.md)). Code that disagrees with a spec is a defect. Work that has no task in a spec's `tasks.md` gets one first.
- **Runs are approved.** A run is one piece of work, by an agent or by hand, started, tagged and merged as a unit. None starts without the user's word and a row in [docs/RUNBOOK.md](docs/RUNBOOK.md), which also says how runs are tagged, merged and closed.
- **Read the notes, then keep them true.** Before changing code, read its notes in `docs/agent-notes/`, listed by area in [docs/CODEBASE.md](docs/CODEBASE.md#to-change-something). After, update them: how it works and what is not obvious. A new note gets a link there.
- **Write what is true at this commit**, in specs, notes and documents alike, with no history. What was rejected goes in a decision log's Alternatives Considered.
- **Know what an install erases.** A build whose database tables differ from the phone's erases its records: check first ([docs/RELEASE.md](docs/RELEASE.md#will-it-erase-the-records)).
- **Check before a commit:** `make lint`, and the tests of what was touched ([docs/QUICKSTART.md](docs/QUICKSTART.md#run-the-tests)).
- **Commits:** an agent's subject is `[ml][claude][feat|bug|doc|chore]: <summary>`, a person's `[<initials>]: <summary>`; then a body saying what changed and why. No co-author or session lines. Nothing is pushed by an agent; the user pushes.
- **Working files** a person will act on go in the git-ignored `tmp/`; a run's go in `tmp/runs/<run>/`.

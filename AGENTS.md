# Working in this repository

Rules for anyone changing Medata, person or agent. New here: read [docs/CODEBASE.md](docs/CODEBASE.md) first for what the parts are and where a change starts.

- **Specs come first.** `specs/` is the source of truth ([specs/README.md](specs/README.md)). Code that disagrees with a spec is a defect. Work that has no task in a spec's `tasks.md` gets one first.
- **Runs are approved.** A run is any stretch of agent work that changes code or bundled models. None starts without the user's word and a row in [docs/RUNBOOK.md](docs/RUNBOOK.md), which also says how runs are tagged, merged and closed.
- **Read the notes, then keep them true.** Before changing code, read its notes in `docs/agent-notes/`, listed by area in [docs/CODEBASE.md](docs/CODEBASE.md#to-change-something). After, update them: how it works and what is not obvious. A new note gets a link there.
- **Write what is true at this commit**, in specs, notes and documents alike, with no history. What was rejected goes in a decision log's Alternatives Considered.
- **Check before a commit:** `make lint`, and the tests of what was touched ([docs/QUICKSTART.md](docs/QUICKSTART.md#run-the-tests)).
- **Commits:** `[ml][claude][feat|bug|doc|chore]: <summary>`, then a body. No co-author or session lines. Nothing is pushed by an agent.
- **Working files** a person will act on go in the git-ignored `tmp/`; a run's go in `tmp/runs/<run>/`.

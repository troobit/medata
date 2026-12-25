# Working in this repository

- The specs in `specs/` are the source of truth ([specs/README.md](specs/README.md)). Code that disagrees with a spec is a defect. Work that has no task in a spec's `tasks.md` gets one first.
- No run of agent work starts without the user's word and a row in [docs/RUNBOOK.md](docs/RUNBOOK.md). The run book also says how runs are tagged, merged and closed.
- Before changing code, read the notes for it in `docs/agent-notes/`. After, update them: how it works and what is not obvious, with no history.
- Specs, notes and documents state what is true at this commit. What was rejected goes in a decision log's Alternatives Considered.
- Commits: `[ml][claude][feat|bug|doc|chore]: <summary>`, then a body. No co-author or session lines. Nothing is pushed by an agent.
- Checks before a commit: `make lint`; the tests of what was touched (`swift test --package-path Packages/MedataKit`, `swift test --package-path Tools/medata`, `uv run --project Tools pytest Tools`); `make test` runs everything.
- Working files a person will act on go in the git-ignored `tmp/`; a run's go in `tmp/runs/<run>/`.
- Where things are: [docs/QUICKSTART.md](docs/QUICKSTART.md) to build, [docs/UI_CONFIGURATION.md](docs/UI_CONFIGURATION.md) for the interface's defaults, [docs/MODEL_TRAINING.md](docs/MODEL_TRAINING.md) for models.

# Working in this repository

Read [docs/architecture.md](docs/architecture.md) before changing sync, publishing or accounts, and [docs/design.md](docs/design.md) before changing any screen.

## Layout

- `ComalitoKit/`: everything except UI. Also runs on macOS, so `swift test` needs no simulator.
- `Comalito/`: SwiftUI app. `Design/` holds the shared components, `Features/` one folder per area.
- `backend/`: Cloudflare Worker (Hono, D1, R2, Queues).
- `Config/`: build settings. Change these files, not the Xcode project.

## Rules

- The app is called Comal in everything people read. Code, bundle ID and web addresses keep the older name, Comalito.
- Commits carry only the author's own identity. No co-author or tool attribution. Commit small and often.
- Run `make lint test` before committing. `make setup` installs the pre-commit hook.
- No third-party Swift packages without a decision recorded in `docs/architecture.md`.
- Every write to the store goes through `Library`, so the change and its outbox entry are saved together.
- Every server write is safe to repeat, and every private query filters by owner.
- D1 migrations only add. Remove a column at least one release after the code stops using it.
- Yellow means changed and blue means live. Nothing else uses them.
- The wording in `docs/design.md` under "Words" is fixed. The app never says fork, post, version, AI or transcript.
- Never guess anyone's pronouns in the interface.

## Testing on-device models

The simulator has no speech or language model. `make test-models` runs the real pipeline on a Mac with Apple Intelligence. Debug builds in the simulator write a sample recipe instead.

<img src="assets/icon.svg" width="64" height="64" alt="">

# Comal

A home recipe app for iPhone. Talk through a dish and Comal writes the recipe, on the phone. Cook from it, photograph the meal, and note what to change next time. Share a recipe, and friends can make it theirs.

The app was first called Comalito. The code, bundle ID and web address keep that name.

![Talking, the recipe being written, and cooking with a timer](docs/design/screens.jpg)

- **Talk or import a memo.** Speech and writing run on the iPhone, in English and Spanish. When you correct yourself ("two tomatoes… no, three"), the recipe shows the change and plays you that moment.
- **Cook.** One step at a time, with the amounts it needs and timers that ring when the phone is locked.
- **Meals.** Every meal you've cooked, with its photo, stars and notes.
- **Changes.** Every edit is kept, with why you made it.
- **Friends.** Recipes are private until you publish them. Follow people, make their recipes yours, and see what they changed in yours.

It works without an account and without a connection. Signing in keeps recipes the same on all your devices.

## Working on it

You need Xcode 27, [Bun](https://bun.sh) and an iOS 26 simulator.

```sh
make setup        # once: backend packages and the pre-commit hook
make server       # the backend on localhost:8787
make build        # the app, for the simulator
make lint test
```

The simulator has no speech or language model, so debug builds there use a sample recording and recipe. "Use a test account" on the sign-in sheet replaces Sign in with Apple. Launch arguments fill the app or force a problem:

| Argument | Effect |
| --- | --- |
| `-demo YES` | Starts with recipes and meals |
| `-demoPhotos <folder>` | Uses `1.jpg`, `2.jpg` and `3.jpg` from there for the meals |
| `-testAccount <name>` | Signs in as someone else |
| `-cannotWrite YES` | Acts like an iPhone without Apple Intelligence |
| `-noMicrophone YES` | Acts as if microphone access is off |
| `-call YES` | Interrupts the recording, as a phone call would |

`make test-models` runs the real models on a Mac with Apple Intelligence. `make test-server` runs two phones against `make server`.

## Read more

- [Architecture](docs/architecture.md): how recording, storage, sync, publishing and accounts work
- [Design](docs/design.md): components, screens and wording
- [Runbook](docs/runbook.md): setting up Cloudflare and Apple, releases, and what to do when something breaks
- [Research](docs/research.md): what the decisions are based on

# Overgloss

macOS 26+ (Apple silicon) menu bar app that translates text on the screen, on the device. An optional cloud engine is off until the user turns it on. Read `docs/README.md` first; `docs/04-architecture.md` and `docs/06-technical-design.md` are the source of truth for structure and rules.

## Commands

```bash
swift build            # Linux: Core only. macOS: everything
swift test             # Linux: Core and contract tests. macOS: adapters too
scripts/check-network.sh   # fails if network code exists outside Sources/Egress
scripts/deps/build-llama.sh  # once: llama.cpp, for the helper and its tests
scripts/test-network-check.sh   # tests that check; run it after changing the check
scripts/build-app.sh       # macOS only: builds dist/Overgloss.app
scripts/make-dmg.sh        # macOS only: dist/Overgloss-<version>.dmg and its checksum
scripts/check-dmg.sh <dmg> # mounts it and checks the copy inside
make test-mac              # on your own Mac: all tests, Apple Translation included
```

## Rules

- Swift 6 language mode, strict concurrency. No force unwraps outside tests.
- `Sources/OverglossCore` imports Foundation only, so it builds and tests on Linux. (`CGRect` and friends come from CoreGraphics on a Mac, behind `#if canImport`.) Put logic there, and keep the macOS targets thin.
- Only `Sources/Egress` may use the network, and only `Sources/OverglossApp` may import it. The helper never gets a network right.
- Never write screen text, translations or images to logs or disk, with one exception: the history, text only, written by `HistoryStore` alone and only while the user has it switched on. Log counts, timings and error codes.
- Never fall back to a less private engine. The cloud engine runs only when the user turned it on and selected it; live mode never uses it. Only recognised text is sent, after `CloudGuard` and `Redactor`.
- The user's key is only ever a `CloudKey`, which prints as `<redacted>`. No string that looks like a real key in code, tests or docs: put fake ones together in code.
- New behaviour in Core starts with a failing test. The numbered tests are in `docs/07-test-plan.md`; name the number in the test.
- Fixtures: write our own strings or use CC0 text. Never commit strings from GTK, GNOME or other apps, or real screenshots.
- No third-party package without an entry in the table in `docs/06-technical-design.md`.
- User-facing text: plain, short, and says what to do next.
- If the code has to differ from the docs, change the docs in the same pull request.

## CI

The repository is public. Standard GitHub runners are free, Macs included, but everything in commits, CI logs, artifacts and test pictures can be read by anyone, so nothing personal may appear there.

Build and test on Linux first: it is faster, and it runs on every pull request. The Mac job runs only on pushes to a phase branch that change more than docs. Measuring how well 22 languages are read takes 10 minutes more, so it runs only when reading code changed, or by hand with *measure*. `[no mac]` or `[skip ci]` in a commit message skips it for work in progress. Before a merge, the branch needs a green Mac run of its latest code: a docs-only push after a `[no mac]` commit doesn't start one, so start CI by hand (`workflow_dispatch`). The last commit of a pull request must not have `[skip ci]`: it would skip the Linux checks too.

## Releases

A pushed tag `v<VERSION>` on `main` publishes a release; the steps are in `docs/03-macos-platform.md`. `release.yml` runs by hand as a dry run that publishes nothing. The signing certificate exists only on the owner's Mac: never in the repository, its secrets or CI. Pictures in `docs/images` come from our own Mac tests; look at each one before you commit it.

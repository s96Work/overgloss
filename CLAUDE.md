# Overgloss

macOS 26+ (Apple silicon) menu bar app that translates text on the screen, on the device. Read `docs/README.md` first; `docs/04-architecture.md` and `docs/06-technical-design.md` are the source of truth for structure and rules.

## Commands

```bash
swift build            # Linux: Core only. macOS: everything
swift test             # Linux: Core and contract tests. macOS: adapters too
scripts/check-network.sh   # fails if network code exists outside Sources/Egress
scripts/deps/build-llama.sh  # once: llama.cpp, for the helper and its tests
scripts/test-network-check.sh   # tests that check; run it after changing the check
scripts/build-app.sh       # macOS only: builds dist/Overgloss.app
make test-mac              # on your own Mac: all tests, Apple Translation included
```

## Rules

- Swift 6 language mode, strict concurrency. No force unwraps outside tests.
- `Sources/OverglossCore` imports Foundation only, so it builds and tests on Linux. (`CGRect` and friends come from CoreGraphics on a Mac, behind `#if canImport`.) Put logic there, and keep the macOS targets thin.
- Only `Sources/Egress` may use the network, and only `Sources/OverglossApp` may import it. The helper never gets a network right.
- Never write screen text, translations or images to logs or disk. Log counts, timings and error codes.
- Never fall back to a less private engine.
- New behaviour in Core starts with a failing test. The numbered tests are in `docs/07-test-plan.md`; name the number in the test.
- Fixtures: write our own strings or use CC0 text. Never commit strings from GTK, GNOME or other apps, or real screenshots.
- No third-party package without an entry in the table in `docs/06-technical-design.md`.
- User-facing text: plain, short, and says what to do next.
- If the code has to differ from the docs, change the docs in the same pull request.

## Mac time is limited

The repository is private, so Mac CI minutes come from a small monthly allowance. Build and test on Linux first, batch Mac changes, and use `[no mac]` or `[skip ci]` on commits that don't need a Mac. The last commit of a pull request must not have it: it would also skip the Linux checks. A push that changes only docs never uses a Mac.

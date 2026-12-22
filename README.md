# Overgloss

A macOS menu bar app that translates text on your screen, on your Mac. Press a shortcut, drag over any text, and the translation appears on top of the original. It works on pictures, videos, games and buttons, not only on text you can select.

**Private by design.** Apple Vision reads the text and Apple Translation translates it, both on the device. The app contains no network code. See [PRIVACY.md](PRIVACY.md) and how to check it yourself.

**Status: first version, not released yet.** It translates an area or a whole display between the languages Apple supports. Korean and English are tested first. More languages come next: see the [plan](docs/08-implementation-plan.md).

## What you need

- A Mac with Apple silicon and macOS 26 or later
- Xcode 26 or later, to build it

## Build it

```bash
git clone https://github.com/s96Work/overgloss.git
cd overgloss
scripts/make-signing-cert.sh                                   # once
OVERGLOSS_IDENTITY="Overgloss Signing" scripts/build-app.sh
cp -R dist/Overgloss.app /Applications/
open /Applications/Overgloss.app
```

The certificate step makes macOS remember the Screen Recording permission when you build a new version. Without it, run only `scripts/build-app.sh`; you will then have to give the permission again after each build.

## Use it

| Do this | With |
|---|---|
| Translate an area | `⌃⌥T`, then drag |
| Translate the display under the pointer | `⌃⌥F` |
| Copy the translation, or the original | `⌘C`, `⇧⌘C` |
| Close | `Esc`, scroll, or click elsewhere |

The setup guide opens the first time. It explains the Screen Recording permission, and lets you choose languages, download them and try a sample.

## Work on it

`swift test` runs the core tests on Linux or macOS. `make test-mac` runs everything on a Mac that has Korean and English downloaded for translation. Start with the [docs](docs/README.md).

Licensed under the [MIT License](LICENSE).

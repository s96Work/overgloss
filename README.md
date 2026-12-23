# Overgloss

A macOS menu bar app that translates text on your screen, on your Mac. Press a shortcut, drag over any text, and the translation appears on top of the original. It works on pictures, videos, games and buttons, not only on text you can select.

**Private by design.** Apple Vision reads the text; Apple Translation or a local AI model translates it. All of it happens on the device, unless you turn on the optional [cloud engine](#use-it) with a key of your own. The app goes online only for something you ask for, such as an AI model. See [PRIVACY.md](PRIVACY.md) and how to check it yourself.

**Status: first version, not released yet.** It translates an area or a whole display between the languages Apple supports, and into about 75 more, such as Bengali, with a local AI model. It can't read all of those off the screen yet; that comes next. Korean and English are tested first. See the [plan](docs/08-implementation-plan.md).

## What you need

- A Mac with Apple silicon and macOS 26 or later
- Xcode 26 or later and [CMake](https://cmake.org), to build it
- For languages Apple doesn't have: 1.9 GB of disk space for the AI model

## Build it

```bash
git clone https://github.com/s96Work/overgloss.git
cd overgloss
scripts/make-signing-cert.sh                                   # once
OVERGLOSS_IDENTITY="Overgloss Signing" scripts/build-app.sh
cp -R dist/Overgloss.app /Applications/
open /Applications/Overgloss.app
```

The first build also builds [llama.cpp](https://github.com/ggml-org/llama.cpp), which takes a few minutes.

The certificate step makes macOS remember the Screen Recording permission when you build a new version. Without it, run only `scripts/build-app.sh`; you will then have to give the permission again after each build.

## Use it

| Do this | With |
|---|---|
| Translate an area | `⌃⌥T`, then drag |
| Translate the display under the pointer | `⌃⌥F` |
| Follow subtitles or a chat while they change | *Live Area…* in the menu, then drag |
| Copy the translation, or the original | `⌘C`, `⇧⌘C` |
| Read the translation aloud, or the original | `⌘R`, `⇧⌘R`, or the speaker button |
| Close | `Esc`, scroll, or click elsewhere. A live area has its own buttons for pause and stop |

**More languages.** Choose a language such as Bengali as your target. Setup, or the overlay, then offers the AI model, [Hy-MT3 1.8B](https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF). Settings, *Engines* shows how fast it runs, offers the larger and more accurate 7B if your Mac is fast enough, and lets you use the AI for everything.

**Your own words.** Settings, *Glossary* holds fixed translations for names and terms, and names to keep as they are. It imports and exports CSV and TSV. With Apple Translation an entry counts only when it is the whole text, such as a button. The local AI also uses it inside sentences, nearly always.

**History.** Off until you turn it on in Settings, *Privacy*. It keeps the text of what you translate, never pictures, in a file on your Mac, for as many days as you choose. It can't tell a password from other text: read [what is stored](PRIVACY.md#the-history) first.

**Claude, with your own key.** Off, and the app is complete without it. Settings, *Engines*, *Cloud engine* turns it on after showing what is sent, to whom, how long it is kept and what it costs. Then the recognised text of each area you translate goes to Anthropic, never the picture. Areas with Messages, a password manager, a notification or an app on your list stay on the Mac. A cloud in the menu bar and on the toolbar shows when text goes out. This was built from Anthropic's documentation and tested against a stand-in; nobody has tried it with a real key yet.

The setup guide opens the first time. It explains the Screen Recording permission, and lets you choose languages, download them and try a sample.

## Work on it

`swift test` runs the core tests on Linux or macOS. Run `scripts/deps/build-llama.sh` first to include the ones for llama.cpp. `make test-mac` runs everything on a Mac that has Korean and English downloaded for translation. Start with the [docs](docs/README.md).

Licensed under the [MIT License](LICENSE).

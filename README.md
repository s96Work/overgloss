# Overgloss

A macOS menu bar app that translates text on your screen, on your Mac. Press a shortcut, drag over any text, and the translation appears on top of the original. It works on pictures, videos, games and buttons, not only on text you can select.

**Private by design.** Apple Vision reads the text; Apple Translation or a local AI model translates it. All of it happens on the device, unless you turn on the optional [cloud engine](#use-it) with a key of your own. The app goes online only for something you ask for, such as an AI model. See [PRIVACY.md](PRIVACY.md) and how to check it yourself.

![A Korean page, translated into English in place](docs/images/overlay-light.jpg)

*From our tests, with a made-up page and a prepared translation.*

**Status: 0.10.0.** Every feature planned for 1.0 is written, but it has been used on only one real Mac so far. The other tests ran on GitHub's hosted Macs. That is why it isn't 1.0 yet. If you try it, please [say what happens](https://github.com/s96Work/overgloss/issues/new/choose).

## What it does

- Translates an **area**, a **window** or a whole **display**, drawn over the original in its colours and sizes, or in a list beside it.
- Follows a **live area**, such as subtitles or a chat.
- Translates with **Apple Translation**. For about 75 more target languages, such as Bengali, it uses a **local AI model**. Both run on your Mac.
- Reads what Apple Vision reads, and **21 more languages** after a small download each. 15 of them are marked Beta. ([Languages](docs/09-language-support.md))
- Has a glossary, a history (off by default), reading aloud, and rules for single apps.
- Can use **Claude** with your own key, if you turn that on.

Korean and English were tested first and most.

## What you need

- A Mac with Apple silicon and macOS 26 or later
- For languages Apple doesn't have: 8 GB of memory and 1.9 GB of disk space for the AI model

## Install it

**Download:** get the disk image from [Releases](https://github.com/s96Work/overgloss/releases), and drag Overgloss into Applications. macOS blocks the first start, because we have no paid Apple developer account. Open System Settings, *Privacy & Security*, and click **Open Anyway**. After each update you have to do this again, and allow Screen Recording again.

**Or build and sign it yourself**, with Xcode 26 or later and [CMake](https://cmake.org). macOS should then keep the permission across updates. Recommended for everyday use:

```bash
git clone https://github.com/s96Work/overgloss.git
cd overgloss
scripts/make-signing-cert.sh                                   # once
OVERGLOSS_IDENTITY="Overgloss Signing" scripts/build-app.sh
cp -R dist/Overgloss.app /Applications/
open /Applications/Overgloss.app
```

The [setup guide](docs/11-setup.md) has every step: checking the download, the permission, languages, AI models, updating, removing everything, and troubleshooting.

## Use it

| Do this | With |
|---|---|
| Translate an area | `⌃⌥T`, then drag |
| Translate the display under the pointer | `⌃⌥F` |
| Translate the window in front | `⌃⌥W` |
| See the original | Hold `⌥` |
| Search in a list of originals and translations | `⌘F` |
| Translate the same place again, such as the next page of a comic | `⌃⌥R` |
| Follow subtitles or a chat while they change | `⌃⌥L`, then drag. `⌃⌥L` again pauses it, `⌃⌥⇧L` stops it |
| Copy the translation, or the original | `⌘C`, `⇧⌘C` |
| Read the translation aloud, or the original | `⌘R`, `⇧⌘R`, or the speaker button |
| Close | `Esc`, scroll, or click elsewhere. A live area has its own buttons for pause and stop |

**More languages.** Choose a language such as Bengali as your target. Setup, or the overlay, then offers the AI model, [Hy-MT3 1.8B](https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF). Settings, *Engines* shows how fast it runs, offers the larger and more accurate 7B if your Mac is fast enough, and lets you use the AI for everything.

**Your own words.** Settings, *Glossary* holds fixed translations for names and terms, and names to keep as they are. It imports and exports CSV and TSV. With Apple Translation an entry counts only when it is the whole text, such as a button. The local AI also uses it inside sentences, nearly always.

**History.** Off until you turn it on in Settings, *Privacy*. It keeps the text of what you translate, never pictures, in a file on your Mac, for as many days as you choose. It can't tell a password from other text: read [what is stored](PRIVACY.md#the-history) first.

**Claude, with your own key.** Off, and the app is complete without it. Settings, *Engines*, *Cloud engine* turns it on after showing what is sent, to whom, how long it is kept and what it costs. Then the recognised text of each area you translate goes to Anthropic, never the picture. Areas with Messages, a password manager, a notification or an app on your list stay on the Mac. A cloud in the menu bar and on the toolbar shows when text goes out. This was built from Anthropic's documentation and tested against a stand-in; nobody has tried it with a real key yet.

![Live area over subtitles](docs/images/live.jpg)

The setup guide opens the first time. It explains the Screen Recording permission, and lets you choose languages, download them and try a sample.

## Privacy

- With the cloud engine off, which is the default, no text and no picture leaves your Mac. The app goes online only for downloads that you start.
- Pictures and text are in memory only, and gone when you close a translation. The history is the one exception, if you turn it on.
- Reading and the AI run in a helper process that has no right to use the network.
- There are no accounts, no analytics and no check for new versions.

[PRIVACY.md](PRIVACY.md) has the details, and six ways to check them yourself.

## Limits

- Nobody has rated the translations yet. The AI makes small mistakes that no check finds.
- Numbers in Beta languages can be read wrong. Check them.
- A live area can miss short subtitles, and there is one at a time.
- Protected films are black for every app, so they can't be translated.
- The app itself speaks English and Korean only.
- Not tried yet: a Retina display, two displays, battery use, VoiceOver with a person. The [list for your Mac](docs/12-check-on-your-mac.md) has all of it.

## Work on it

`swift test` runs the core tests on Linux or macOS. Run `scripts/deps/build-llama.sh` first to include the ones for llama.cpp. `make test-mac` runs everything on a Mac that has Korean and English downloaded for translation. Start with the [docs](docs/README.md): the [architecture](docs/04-architecture.md), the [app flow](docs/05-app-flow.md) and the [UI guide](docs/10-ui-ux.md). What changed is in the [changelog](CHANGELOG.md).

Licensed under the [MIT License](LICENSE).

# Changelog

What changed for people who use Overgloss. Newest first. The numbers follow [semantic versioning](https://semver.org).

## 0.10.0

Not released yet.

- New: the app speaks Korean, on a Mac in Korean or when you choose it for Overgloss in System Settings.
- New: *Translate Last Area Again* (`⌃⌥R`) translates the same place once more, without dragging. Good for the next page of a comic or the next line of a game.
- New: shortcuts for the live area. `⌃⌥L` starts it, and then pauses and resumes it. `⌃⌥⇧L` stops it.
- All shortcuts can be changed in Settings, *Shortcuts*. If you already use one of the new ones for something else, yours stays.

## 0.9.1

Fixes from using it on a real Mac.

- Live area: when you switch to another window, the translations of the one before go at once. Mission Control hides the live area.
- Live area: when a window of an app that is never translated goes away, the text below it is translated. Before, it could stay as it was until something in it changed.
- Live area: when a few letters are added to a line, its translation follows. Before, it could stay the one of the shorter line.
- Live area: when the page of a comic is turned, the old translations go at once.
- A line that another window cuts off is no longer translated in pieces.
- Chinese is translated by the local AI once its model is on the Mac. Without the model, Apple Translation does it as before.
- Comics: the lines of a speech bubble stay together, and stay in the middle of it. Japanese bubbles are listed from right to left.
- Comics: translations stay inside their speech bubble. Before, they could stick out at the sides.
- Comics: the small letters beside Japanese columns, which say how to read them, are no longer translated by themselves.
- Comics: the patch behind a translation is as white as its bubble. Before, it could be grey.
- Where there is no room for even one word of a translation, the original stays and the side panel opens with the translation. Before, a wide patch with only "…" could cover it.
- Chinese is read with fewer mistakes when Japanese or Korean is ticked too.
- Text keeps closer to the width of the original.
- Translations from Hebrew, Hindi, Bengali, Thai, Burmese and other such languages have the size of the original. Before, they could be a third too small or too large.
- Subtitles in two languages: the second language is no longer covered.
- News sites: a title of two lines with the time below it is translated as one sentence.
- Mission Control hides the translation of an area, a display or a window too.

## 0.9.0

The first release. Every feature planned for 1.0 is written, but nobody has used it on a real Mac yet. So far it ran only on GitHub's hosted Macs, driven by tests. That is why it is 0.9 and not 1.0. What has to happen before 1.0 is in [the plan](docs/08-implementation-plan.md#phase-4-release).

**Translate what is on the screen**

- Translate an area (`⌃⌥T`), a display (`⌃⌥F`) or a window (`⌃⌥W`). The translation is drawn in place, in the colours and sizes of the original, or in a list beside it.
- Live area: follows one part of the screen, such as subtitles, and translates new text as it comes.
- Hold `⌥` to see the original. Copy, search, or have the text read aloud.

**Languages**

- Apple Translation is the default. It works on the Mac, after macOS has downloaded the languages.
- A local AI model, Hy-MT3, for languages that Apple doesn't have, such as Bengali. It is a download of 1.9 GB or more, and works on the Mac.
- 21 more languages that macOS can't read can be read with a small download each. Most of them are marked Beta.
- Claude in the cloud, with your own key. Off by default. This is the only way that text leaves your Mac. Areas with a password manager, Messages, a notification, a widget or an app you choose are never sent.

**Your own words, and what is kept**

- A glossary: how a term is translated, or that it stays as it is.
- A history of translations. Off by default, on this Mac only, and it can be deleted at any time.
- Rules for single apps: another language, another display style, or never translated.

**Help**

- "Report a Problem…" shows a report with versions, times, counts and error codes to copy. Overgloss sends nothing by itself.
- Korean lines break between words, not inside them.

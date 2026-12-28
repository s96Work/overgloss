# 10. UI and UX

Every surface of Overgloss 0.9.0, its states and its rules. What happens step by step is in the [app flow](05-app-flow.md).

The pictures come from the Mac tests, which open the app's real windows with made-up text. The translations in them are prepared ones, because hosted Macs have no Apple languages, and numbers, such as a speed or a cost, are made up too. All pictures were taken on GitHub's hosted Mac at normal resolution, so text looks less sharp than on a Retina display.

- [Principles](#principles)
- [Menu bar](#menu-bar)
- [Selector](#selector)
- [Overlay](#overlay)
- [Toolbar](#toolbar)
- [Side panel](#side-panel)
- [Live area](#live-area)
- [Setup](#setup)
- [Settings](#settings)
- [History](#history)
- [Cloud engine](#cloud-engine)
- [Report a problem](#report-a-problem)
- [Keyboard](#keyboard)
- [Look: colours, sizes, motion](#look-colours-sizes-motion)
- [Wording](#wording)
- [Accessibility](#accessibility)

## Principles

1. **The translation is where the original was**, about as large and in the same colours, so there is nothing to look for.
2. **Out of the way.** No Dock icon and no main window. The app in use stays the active one, and keeps its focus and its look.
3. **It says where text was translated.** Every toolbar names the engine, and whether anything was sent.
4. **Never silent about a choice.** Downloads, a switch to another engine and sending text all wait for a click.
5. **One problem, one sentence, one next step**, in the place where the user is looking.
6. **What macOS has is used as it is**: its menus, settings forms, tables, file panels and accent colour.

## Menu bar

The icon is a speech bubble with a letter. It is filled while a live area is on, and has a small cloud in its corner while text goes to Claude.

| Entry | Shown |
|---|---|
| Translate Area `⌃⌥T`, Translate Display `⌃⌥F`, Translate Window `⌃⌥W` | Always |
| Translate Last Area Again `⌃⌥R` | Always, below *Translate Area*. Grey until an area was chosen |
| Pick a Window…, Allow Screen Recording… | Without the permission |
| Live Area… `⌃⌥L` | When none is on |
| Pause or Resume Live Area `⌃⌥L`, Stop Live Area `⌃⌥⇧L` | While one is on |
| Translate into (language) | Always. A submenu with Apple's targets, and *More with Local AI* |
| Send Text to Claude | While the cloud engine is set up. A tick shows whether it is used. Without the tick, the engine chosen before is used again |
| History… | While the history is on or has entries |
| Settings… `⌘,`, Setup Guide…, Report a Problem…, Quit Overgloss `⌘Q` | Always |

The shortcuts in the menu are the ones the user chose.

## Selector

![The selector: a dimmed screen with a bright area and a hint](images/selector.jpg)

The screen freezes and gets darker. The chosen area stays bright, with a white border. A pill near the top names the keys. It never gets in the way of the mouse.

| State | What it shows |
|---|---|
| Nothing chosen | A cross as pointer. "Drag over the text", `Space` for a window, `Return` for the whole display, `Esc` to cancel |
| Area chosen by dragging | Translated when the button is released. An area smaller than a few points counts as a click and is ignored |
| Area placed with an arrow key | 480 × 200 points in the middle. Arrows move it by 10 points, with `⌥` by 1. With `⇧` they change its size. `Return` translates |
| Window mode | The window under the pointer is bright. A click translates it, `Space` goes back |

## Overlay

![Translated Korean article in light mode](images/overlay-light.jpg)

![The same in dark mode](images/overlay-dark.jpg)

- Each translation covers its original with the original's background colour, text colour, alignment and weight.
- A waiting block is tinted with the accent colour and shimmers.
- A translation that has no room gets smaller, then its box grows over free space, and at last it is cut with "…". Its tooltip then holds the whole text, and the side panel opens.
- A right click on a block copies or reads its translation or its original.
- Text that isn't translated, such as numbers or text already in the target language, isn't touched.
- Korean lines break between words. A word is broken only when it alone is wider than the line.

![Korean translations that break between words](images/overlay-korean.jpg)

It closes with `Esc`, `⌘W`, the ✕, a click outside, scrolling, and when the app, the Space or the displays change.

## Toolbar

One row under the area, or above it when there is no room below. More rows appear only when there is something to say.

| State | Text |
|---|---|
| Reading | *Reading…* with a small spinner |
| Translating | *Translating…*, then *Korean to English* with the spinner |
| Done | *Korean to English*, a lock, *Apple Translation · On-device* |
| Done, with Claude | A blue badge: *Claude · Sent to Anthropic* |
| Kept on the Mac while the cloud engine is on | A second row says why |
| Problem | A row with an orange triangle, the sentence and its button. If nothing was translated, this is the only row |
| Reading aloud | The speaker button becomes a stop button |

![Toolbar after translating with Claude](images/toolbar-cloud.jpg)

![Toolbar when Messages was in the area](images/toolbar-stayed.jpg)

Buttons, left to right: show the original (eye), side panel, read aloud, copy, languages (globe), rules for this app (window), close. The window button is there only when the app under the area is known. After copying, the copy button shows a tick for 1.5 seconds.

## Side panel

![Side panel with originals and translations](images/side-panel.jpg)

380 × 520 points beside the area, on the side with room. Each row has the translation, and the original smaller and in gray below it. A chosen row gets a frame around its block on the screen. The search field finds text in both.

States: a spinner while nothing is there yet, "Nothing translated yet.", and "No matches.".

## Live area

![Live area over subtitles](images/live.jpg)

A thin border in the accent colour, with a white line outside it, so that it shows on any background. It lies around the area and never inside. Clicks go through it. The badge below has its title, a pause button and a stop button.

| Badge | When |
|---|---|
| Live: waiting for text | No text so far |
| Live: translating… | Text was found and no translation is ready |
| Live: Korean to English | Translating works. The title stays between two subtitles |
| Live: nothing to translate | Only text that is already in the target language, or numbers |
| Live area paused | Paused by the user, or while the screen is off or locked |
| Live area stopped | A problem ended it. The reason is in a second row |
| Live area, with a second row | Something is missing, such as a download |

![A live area that needs a download](images/live-download.jpg)

## Setup

![Setup, step 3: the permission](images/setup-permission.jpg)

A window of 560 × 510 points with seven steps: welcome, target language, permission, languages read, downloads, shortcuts, try it. Each has one symbol, one title, one sentence and one card. Dots show the place. *Back* is on the left, *Continue*, *Skip* or *Done* on the right, and `Return` presses it.

![Setup, step 7: the sample](images/setup-try.jpg)

## Settings

640 × 480 points, eight tabs, each a standard macOS form. Changes count at once; there is no *Save*.

| Tab | Contents |
|---|---|
| General | Start at login; the Screen Recording permission, with a button when it is missing; the setup guide |
| Languages | Target; *Languages I read*, with *Beta* where reading is less reliable; *On this Mac*: what these languages need, with download, pause, resume and remove |
| Engines | *Translate with*: Automatic, Local AI for everything, or Claude once it is set up. The local AI models with size, state and speed. The cloud engine |
| Glossary | Search, table, *Add…*, *Edit…*, *Remove*, *Import…*, *Export* |
| Overlay | *Show translations*: on the original or in a side panel. The rules for single apps |
| Shortcuts | Area, last area, display, window, start or pause the live area, stop it. Setup shows only area, display and window. Click, then press the new keys. *Delete* removes one |
| Privacy | What stays on this Mac, or what leaves it; *Forget Now*; the history: on or off, days, show, delete |
| About | Version, licence, source code, third-party licences, *Report a problem* |

![Settings, Languages](images/settings-languages.jpg)

![Settings, Engines](images/settings-engines.jpg)

![Settings, Glossary](images/settings-glossary.jpg)

A model or a language is in one of these states: not downloaded, downloading with a bar, checking, paused, failed with the reason, ready, in use. A button appears only when it does something in this state.

## History

![History window](images/history.jpg)

A list on the left, newest first, and the chosen entry on the right. The search field covers both languages. Closed, the window holds no text. Empty, it says whether the history is off or nothing was saved yet.

## Cloud engine

![The sheet that asks before the cloud engine can be used](images/cloud-consent.jpg)

One sheet says what is sent, to whom, how long it is kept, what it costs and what stays here. *Test Key and Turn On* works only with a key and a tick. The tick is never set in advance. Turning the engine off counts at once, also for a request that is on its way; the toolbar then says so.

While it is on, three things show it: the cloud in the menu bar icon, the blue badge in each toolbar, and the first words of the privacy page ("What leaves this Mac").

## Report a problem

![The report](images/report.jpg)

The sheet shows everything that *Copy* puts on the clipboard. Its link opens a fixed page on GitHub, and nothing is filled in there.

## Keyboard

| Keys | Where | What |
|---|---|---|
| `⌃⌥T`, `⌃⌥R`, `⌃⌥F`, `⌃⌥W` | Everywhere. Can be changed or removed | Translate an area, the last area again, the display, the front window |
| `⌃⌥L`, `⌃⌥⇧L` | Everywhere. Can be changed or removed | Start, pause or resume the live area; stop it |
| `Space`, arrows, `⇧`, `⌥`, `Return`, `Tab`, `Esc` | Selector | See [Selector](#selector). `Tab` and arrows go through the windows |
| Hold `⌥` | Overlay | Show the original |
| `⌘C`, `⇧⌘C` | Overlay, side panel | Copy the translation, the original |
| `⌘R`, `⇧⌘R` | Overlay, side panel | Read the translation or the original aloud, or stop |
| `⌘F` | Overlay, history | Open the side panel and search, or search |
| `↓`, `Tab` | Search field of the side panel | Into the rows |
| `Esc` | Overlay | Stops reading aloud, else clears the search, else closes |
| `⌘W` | Overlay | Close |
| `Delete` | History, glossary | Delete the chosen entries |

A live area has no keys of its own, because a panel that lets clicks through gets none. Its commands are in the badge, in the menu and on the two global shortcuts.

## Look: colours, sizes, motion

**Colours.** The accent colour and the grays are the system's, so light, dark and the user's accent colour work by themselves. Translations take their colours from the picture instead, and look the same in both modes. Orange with a triangle means a problem, green with a tick means done or allowed, blue with a cloud means sent. Colour is never the only sign.

**Contrast.** Text on the overlay has a contrast of at least 4.5:1 to its background, and 7:1 with *Increase Contrast*, or the best the background allows.

**Sizes.**

| | |
|---|---|
| Translations | 100% down to 60% of the original's size, never below 9 points |
| Toolbar and side panel | Corner radius 12 |
| Live badge | Corner radius 10 |
| Setup cards | Corner radius 10 |
| Blocks | Corner radius 3 |
| Selector | The rest of the screen is 35% black, border 1.5. With *Increase Contrast* 60% and 3 |

**Material.** Toolbar, side panel and hints use macOS's blurred material. The live badge is solid, because blurring would be drawn again for every frame.

**Motion.** The only thing that moves by itself is the shimmer of a waiting block: 0.7 seconds each way. Windows, panels and translations appear without an animation.

## Wording

- Short sentences in the second person: "You chose never to translate this app."
- Say what happened, then what to do. No error codes in the interface; they are in the report.
- Name the thing by its effect: "Translate on This Mac", not "Use offline engine".
- "…" on a button or a menu entry means that something else opens first.
- Say who gets what: "The site sees your internet address and which file you get, never your text."
- Honest limits belong into the interface: "but this can’t find everything", "most of the time".
- Curly quotes and apostrophes. Title case for buttons and menu entries, sentence case for everything else.
- English, and Korean when the Mac or its setting for Overgloss is in Korean, also for the names of languages. In Korean: 하세요 and 합니다, no 당신, short nouns on buttons, and the names macOS uses (손쉬운 사용, 키체인 접근).

## Accessibility

| Built | Checked |
|---|---|
| Each translation is one element for VoiceOver, in reading order: the translation, then the original, with *Copy* actions | A test reads the elements. No person has used it with VoiceOver |
| Results, problems, and moves in the selector are announced | Not heard by a person |
| Buttons with only a symbol have a name and a tooltip | Not heard by a person |
| Everything works from the keyboard, except moving the live area | In tests with real key events. Not with *Full Keyboard Access* |
| *Increase Contrast*: 7:1, darker selector, clear borders | Colours and borders in tests. Not looked at on a real Mac |
| *Reduce Motion*: a still tint instead of the shimmer | Not looked at on a real Mac |
| *Reduce Transparency*: solid backgrounds | Not looked at on a real Mac |
| Arabic, Hebrew and Persian: right to left, aligned to the right | Pictures in tests, not by a reader |

What to try is in the [checklist for your Mac](12-check-on-your-mac.md).

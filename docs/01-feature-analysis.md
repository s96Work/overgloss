# 1. Feature analysis

## Problem

Text that cannot be selected cannot be pasted into a translator: images, video, games, remote desktops, scanned PDFs, and other apps' buttons and menus. Even selectable text costs a copy, a switch, a paste and a switch back. Overgloss removes those steps.

## Who it is for

| User | Situation | What they need most |
|---|---|---|
| Office worker | Shared screen or vendor app in another language | One shortcut, layout kept, nothing confidential uploaded |
| Developer | Foreign docs, error dialogs, admin panels | Accurate terms, code left alone |
| Reader or learner | Comics, articles, scans | Original and translation side by side |
| Gamer or viewer | Dialogue and subtitles that keep changing | Live mode that does not block clicks |

## Features

All of them are built. F1 to F21 are in 0.9.0, F22 and F23 come with 0.10.0. The priorities are the ones from planning. **Must**: 1.0 does not ship without it. **Should**: planned for 1.0. **Could**: planned for later, and done anyway.

| ID | Feature | Priority | Phase |
|---|---|---|---|
| F1 | Translate a dragged area | Must | 1b |
| F2 | Translate the display under the pointer | Must | 1b |
| F3 | Detect the source language automatically, per text block | Must | 1b |
| F4 | Choose and remember the target language | Must | 1b |
| F5 | In-place overlay: translation drawn over the original | Must | 1b |
| F6 | Global shortcuts and a menu bar item | Must | 1b |
| F7 | On-device translation with no account | Must | 1b |
| F8 | First-run setup for permission and language downloads | Must | 1b |
| F9 | Copy the original or the translation | Must | 1b |
| F10 | Translate a chosen window | Should | 3 |
| F11 | Side panel showing original and translation | Should | 3 |
| F12 | Hold a key to peek at the original | Should | 3 |
| F13 | Manual source-language override | Should | 2a |
| F14 | Local AI engine, for languages Apple can't translate | Must | 2a |
| F15 | A cloud engine, Claude, with the user's own key. Off by default | Could | 6 |
| F16 | Glossary: fixed translations for chosen terms. What it can do [depends on the engine](06-technical-design.md#glossary) | Could | 6 |
| F17 | Never send these apps to the cloud (blocklist); part of F15 | Could | 6 |
| F18 | Live mode for a fixed area | Could | 5 |
| F19 | OCR for scripts Apple does not read, such as Bengali | Must | 2b |
| F20 | History, off by default, text only, stored locally, with an expiry | Could | 6 |
| F21 | Read aloud, with the voices on the Mac | Could | 6 |
| F22 | Translate the last area again, without dragging | Should | 7 |
| F23 | Shortcuts to start, pause and stop the live area | Should | 7 |
| F24 | The interface in Korean | Should | 7 |

### Not doing

- Speech or audio translation.
- Azure, DeepL, Google, OpenAI or Gemini as engines, in this release.
- Getting around copy protection. Protected video captures as black and stays that way.
- A backend, accounts or usage analytics.
- Typing translated text into other apps. That needs the Accessibility permission.

## What good looks like

These are **targets to design against, not measurements**. Phase 0 checks whether they are realistic.

| Measure | Target |
|---|---|
| Shortcut released to first translated block, paragraph-sized area, Apple engine | under 1 s |
| Same, local AI, model already loaded, first words visible | under 2.5 s |
| Same, local AI, model not loaded yet | Set by spike S4 |
| Full display of dense text, Apple engine | under 3 s |
| Full display of dense text, local AI | Set by spike S4 |
| Correct source language, blocks of 20+ characters | 98% |
| Characters read wrongly, clean UI text in supported scripts | under 2% |
| Memory when idle, no AI model loaded | under 100 MB |
| Network requests made by the app while translating | **zero** |

## Existing apps

This idea already exists in open source. **Try SwiftyCrow before writing code**: it is close to this brief.

| App | Overlap | Licence | Gap we can fill |
|---|---|---|---|
| [SwiftyCrow](https://github.com/PangMo5/SwiftyCrow) | Area, window and live overlay; fully on-device; macOS 26+ | AGPL-3.0 | Limited to Apple's languages; no local or cloud AI |
| [ScreenTranslate](https://github.com/hcmhcs/screenTranslate) | Area capture, live beta, optional DeepL, Google and Azure keys; macOS 15+ | GPL-3.0 | 20 languages on-device; result in a popup; no AI models |
| [TScreen](https://github.com/LampardNguyen/tscreen) | Apple, Claude and OpenAI engines [S] | Not checked | No local AI model mentioned |
| [screent](https://github.com/m-didenko/screent) | Live region to a floating panel through Claude Code [S] | Not checked | Depends on a cloud tool |

SwiftyCrow and ScreenTranslate are copyleft. Learning from their behaviour is fine. Copying their code would put our app under the same licence.

### Where Overgloss is different

1. **Far more languages, all private**: Apple's (25 on macOS 27) plus the rest of Hy-MT3's 102, with no internet connection. See [language support](09-language-support.md).
2. **Scripts Apple can't read**, Bengali and Tamil among them.
3. **Mixed-language screens**, with a language decided per block.

If those three don't matter to you, contributing to SwiftyCrow is less work than building this.

## Name

**Overgloss.** A *gloss* is a translation written over or beside the original text, which is exactly what the app does. A quick web search found no translation app or project using it. That is not a trademark, domain or App Store check.

| Candidate | Result |
|---|---|
| **Overgloss** | Recommended. No clash found |
| Lingopane | Backup. No clash found; plainer |
| Interlin | Backup. No clash found; easy to misspell |
| Glasslate | Rejected: a Windows screen translator and an Android app already use it |
| Transpane | Rejected: an existing translation tool |
| Dragoman | Rejected: an existing Mac translation app |

Bundle ID: `app.overgloss.mac`. Pick it once. Changing it later resets every user's permission.

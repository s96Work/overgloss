# Overgloss: documentation

**Overgloss** translates whatever is on your screen. Press a shortcut, pick an area, a window or the whole display, and the translation appears on top of the original text.

**Status: version 0.10.0.** All phases of the [plan](08-implementation-plan.md) are written: [Apple's languages](08-implementation-plan.md#status-of-phase-1), the [local AI](08-implementation-plan.md#status-of-phase-2a), [more scripts](08-implementation-plan.md#status-of-phase-2b), the [overlay](08-implementation-plan.md#status-of-phase-3), the [live area](08-implementation-plan.md#status-of-phase-5), the [glossary, history, reading aloud and cloud engine](08-implementation-plan.md#status-of-phase-6), and the [release](08-implementation-plan.md#status-of-phase-4). Apart from one real Mac, it ran only on GitHub's hosted ones so far. Version 1.0 waits for people who use it.

## Where to find what

| You want to | Read |
|---|---|
| Install, set up, update or remove it | [Setup guide](11-setup.md) |
| Know how it is built | [Architecture](04-architecture.md), then the [technical design](06-technical-design.md) |
| Know what it does, step by step | [App flow](05-app-flow.md) |
| Know how it looks and why | [UI and UX](10-ui-ux.md) |
| Help to test it | [Check it on your Mac](12-check-on-your-mac.md) |
| Know which languages work | [Language support](09-language-support.md) |
| Know what is kept and sent | [PRIVACY.md](../PRIVACY.md) |
| See what changed | [CHANGELOG.md](../CHANGELOG.md) |

## The main decisions

| Question | Decision | Why |
|---|---|---|
| First platform | macOS 26 or later, Apple silicon, native Swift | macOS 26 is the first release where Apple's translation engine can be called without a UI view. Capture, OCR and overlays are OS-specific on every platform anyway. |
| How we read the screen | ScreenCaptureKit, then Apple Vision OCR, on the device | No screenshot ever leaves the Mac. |
| Default translation | **Apple Translation**, on the device | Free, fast, private, no key. 25 languages on macOS 27, 20 on 26.7. Bengali is not one of them. |
| More languages: translating | **Hy-MT3** running locally through llama.cpp, used when Apple lacks the language. The 7B where the Mac is fast enough, otherwise the 1.8B | Apache 2.0, 102 languages including Bengali. In its maker's tests the 7B scores close to Claude Opus 5.5. |
| More languages: reading | **Tesseract**, for scripts Apple can't read | Apache 2.0, small models. 6 languages that Apple can’t read pass all our gates on drawn Mac screens, 15 more are usable and marked Beta ([S7](spikes/S7.md)). |
| Cloud translation | Claude, with the user's own key. Off by default, text only, never a fallback | The on-device engines cover the goal, so the app is complete without it. Azure, DeepL and others are not in this release. |
| Live mode | One area at a time, only with the Mac's own engines | Subtitles and chats change faster than anyone can press a shortcut. |
| Backend server | None | Nothing for us to store, leak or pay for. |
| Permission needed | Screen Recording only | No Accessibility, no Full Disk Access. |
| Signing | No developer account, no notarization. The release is built on GitHub with an ad-hoc signature; who builds it on their own Mac can sign with a certificate of their own | A certificate should keep the Screen Recording grant across updates ([S1](spikes/S1.md)), but must never be on GitHub. The disk image loses the grant with each update. |
| Updates | The app doesn't look for them | It makes no request that nobody asked for. Automatic updating with Sparkle waits for a Developer ID. |

**So, can we use AI models with high accuracy and keep it private? Yes.** Hy-MT3, released 24 November 2026, makes a fully local AI engine realistic. For common languages the 7B model scores within about 1 to 3 points of Claude Opus 5.5 out of 100, and within about 5 on less common ones. Those are the maker's own tests on clean sentences. Nobody has rated it on interface text yet ([S4](spikes/S4.md)). The 1.8B model is clearly weaker.

## All documents

1. [Feature analysis](01-feature-analysis.md): users, features, priorities, existing apps, name
2. [Translation engine analysis](02-translation-engines.md): APIs and AI models compared on privacy, accuracy, cost
3. [macOS platform analysis](03-macos-platform.md): capture, OCR, permissions, signing, how a release is made
4. [Architecture](04-architecture.md): targets, processes, data flow, privacy boundary, storage, concurrency, failures, decision log
5. [App flow](05-app-flow.md): every user journey, state and error message
6. [Technical design](06-technical-design.md): interfaces, algorithms, request formats
7. [Test plan](07-test-plan.md): how we test, the numbered tests, quality gates
8. [Implementation plan](08-implementation-plan.md): spikes, phases, what was checked and what wasn't, risks
9. [Language support](09-language-support.md): what each engine covers, reading measurements, how languages are added
10. [UI and UX](10-ui-ux.md): every surface with its states, shortcuts, look, wording, accessibility
11. [Setup guide](11-setup.md): from the download to a complete removal
12. [Check it on your Mac](12-check-on-your-mac.md): what only a person at a real Mac can find out

Also: the [spike results](spikes/README.md), which hold what phase 0 measured, and the release notes of [0.10.0](releases/0.10.0.md), [0.9.1](releases/0.9.1.md) and [0.9.0](releases/0.9.0.md). Documents 1 and 2 are the research from before the first line of code; the others describe what exists. Research date: 22 December 2026.

## Decisions made

- **Korean is the first language**, tested with English in both directions. Apple translates it, so phase 1b is already useful without the AI model.
- **Apple Translation is the default engine, and we support as many more languages as we can.**
- **Claude Opus 5.6 is the cloud model, and Claude Haiku 5.5 the cheaper choice.** No other cloud service in this release.
- **Open source, because of privacy.** An app that reads the screen should let anyone check what it does. Licence: [MIT](../LICENSE). What we publish so people can check is in the [architecture](04-architecture.md#privacy-anyone-can-check).
- **macOS 26 or later on Apple silicon.**
- **The first release is 0.9.0.** 1.0 needs 10 to 20 testers over 14 days.
- **The owner tests on one Mac with 16 GB of memory.** Checks that need other hardware use a virtual Mac or a volunteer ([details](08-implementation-plan.md#testing-with-one-mac)).
- **The name is Overgloss.** A trademark check is still needed before a public launch.
- **Five independent reviews** of this plan, on macOS feasibility, OCR, scope, privacy and consistency, led to the changes listed in the [decision log](04-architecture.md#changes-made-after-review).

## Words used in these docs

| Term | Meaning |
|---|---|
| OCR | Reading text out of a picture |
| Hy-MT3 1.8B, 7B, 30B-A3B | Sizes of the AI model, in billions of parameters. Bigger is better and slower |
| 4-bit, 8-bit | How far a model is compressed. Fewer bits is smaller and slightly less accurate |
| GGUF, llama.cpp | A model file format, and the program that runs it |
| WMT26, FLORES, chrF | A yearly translation contest, a set of test sentences, and an automatic score |
| psm | Tesseract's page mode: 7 reads one line, 13 reads one raw line |
| Gatekeeper, notarization | macOS's check on downloaded apps, and Apple's approval that satisfies it |
| Hardened runtime, sandbox | macOS restrictions on what an app can load and reach |
| XPC service | A separate helper process inside the app, with its own restrictions |

## How far to trust the facts here

Claims that drive a decision carry a tag:

| Tag | Meaning |
|---|---|
| **[P]** | Primary source, read directly (Apple docs, a licence file, vendor docs) |
| **[V]** | A vendor's claim about its own product, not independently checked |
| **[S]** | Secondary source (blog, forum, search summary). Recheck before relying on it |
| **[T]** | To be tested on a real Mac |

"GitHub's hosted Mac, macOS 26.7" means that we ran it there ([what that Mac can't show](spikes/README.md)).

Most of the code was written on Linux and run on that hosted Mac. The status sections of the [plan](08-implementation-plan.md) say for each part what was checked, and how.

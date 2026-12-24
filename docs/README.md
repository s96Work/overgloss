# Overgloss: planning docs

> **Overgloss** (working name) translates whatever is on your screen. Press a shortcut, pick an area, a window or the whole display, and the translation appears on top of the original text. It detects the source language; you choose the target. For scripts Apple can't read, you also tick the languages you read, once.

Status: phases 1, 2a (translating with a local AI), 2b (reading more scripts), 3 (better overlay) and 5 (live mode) are written, and phase 6 (glossary, history, read aloud, cloud engine); see the status of [phase 1](08-implementation-plan.md#status-of-phase-1), [2a](08-implementation-plan.md#status-of-phase-2a), [2b](08-implementation-plan.md#status-of-phase-2b), [3](08-implementation-plan.md#status-of-phase-3), [5](08-implementation-plan.md#status-of-phase-5) and [6](08-implementation-plan.md#status-of-phase-6). Research date: 22 December 2026.

## The plan in one page

| Question | Decision | Why |
|---|---|---|
| First platform | macOS 26 or later, Apple silicon, native Swift | macOS 26 is the first release where Apple's translation engine can be called without a UI view. Capture, OCR and overlays are OS-specific on every platform anyway. |
| How we read the screen | ScreenCaptureKit, then Apple Vision OCR, on the device | No screenshot ever leaves the Mac. |
| Default translation | **Apple Translation**, on the device | Free, fast, private, no key. 25 languages on macOS 27, 20 on 26.7. Bengali is not one of them. |
| More languages: translating | **Hy-MT3** running locally through llama.cpp, used when Apple lacks the language. The 7B where the Mac is fast enough, otherwise the 1.8B | Apache 2.0, 102 languages including Bengali. In its maker's tests the 7B scores close to Claude Opus 5.5. |
| More languages: reading | **Tesseract**, for scripts Apple can't read | Apache 2.0, small models. 13 languages that Apple can’t read pass all our gates on drawn Mac screens, 8 more are usable ([S7](spikes/S7.md)). |
| Cloud translation | Claude, with the user's own key. Off by default, text only, never a fallback | The on-device engines cover the goal, so the app is complete without it. Azure, DeepL and others are not in this release. |
| Live mode | In 1.0, for one area at a time | Subtitles and chats change faster than anyone can press a shortcut. It waited only so that it wouldn't delay the rest. |
| Backend server | None | Nothing for us to store, leak or pay for. |
| Permission needed | Screen Recording only | No Accessibility, no Full Disk Access. |
| Signing | One stable self-signed certificate. No notarization, no developer account | Should keep the Screen Recording grant across updates. The [signature part works](spikes/S1.md); the grant itself needs a test on a real Mac. |
| Updates | The app says when a new version exists; the user downloads it | Automatic updating with Sparkle conflicts with self-signing and our sandbox. It waits for a Developer ID. |

**So, can we use AI models with high accuracy and keep it private? Yes.** Hy-MT3, released 24 November 2026, makes a fully local AI engine realistic. For common languages the 7B model scores within about 1 to 3 points of Claude Opus 5.5 out of 100, and within about 5 on less common ones. Those are the maker's own tests on clean sentences, so spike S4 checks it on interface text before we commit. The 1.8B model is clearly weaker.

## Read in this order

1. [Feature analysis](01-feature-analysis.md): users, features, priorities, existing apps, name
2. [Translation engine analysis](02-translation-engines.md): APIs and AI models compared on privacy, accuracy, cost
3. [macOS platform analysis](03-macos-platform.md): capture, OCR, permissions, what no developer account means
4. [Architecture](04-architecture.md): components, data flow, privacy boundary, decision log
5. [App flow](05-app-flow.md): every user journey, state and error screen
6. [Technical design](06-technical-design.md): interfaces, algorithms, request formats
7. [Test plan](07-test-plan.md): test-driven development rules, first tests, quality gates
8. [Implementation plan](08-implementation-plan.md): spikes, phases, exit criteria, risks
9. [Language support](09-language-support.md): what each engine covers, OCR measurements, how languages are added
10. [Spike results](spikes/README.md): what phase 0 measured on a Mac, and what the owner still has to check

"TDD" can mean *technical design document* or *test-driven development*. Both are covered, in 6 and 7.

## Decisions made

- **Korean is the first language**, tested with English in both directions. Apple translates it, so phase 1b is already useful without the AI model.
- **Apple Translation is the default engine, and we support as many more languages as we can.** Extra languages moved from the last phase to phase 2, and cloud engines moved to phase 6.
- **Claude Opus 5.6 is the cloud model, and Claude Haiku 5.5 the cheaper choice.** No other cloud service in this release.
- **Open source, because of privacy.** An app that reads the screen should let anyone check what it does. Licence: [MIT](../LICENSE). What we publish so people can check is in the [architecture](04-architecture.md#privacy-anyone-can-check).
- **macOS 26 or later on Apple silicon.**
- **Testing assumes one Mac with 16 GB of memory.** Checks that need other hardware use a virtual Mac or a volunteer ([details](08-implementation-plan.md#testing-with-one-mac)).
- **The name is Overgloss.** A trademark check is still needed before a public launch.
- **Five independent reviews** of this plan, on macOS feasibility, OCR, scope, privacy and consistency, led to the changes listed in the [decision log](04-architecture.md#changes-made-after-review).

Nothing is waiting on an answer.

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

These docs were written on Linux. What has been run on a Mac is in the [spike results](spikes/README.md).

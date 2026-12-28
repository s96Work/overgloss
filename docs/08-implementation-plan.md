# 8. Implementation plan

How Overgloss was built, phase by phase, what was checked, and what is still open. **All phases are written. 0.9.0 is the first release; [1.0](#phase-4-release) waits for people who use it.** What only a person at a real Mac can check is collected in the [checklist for your Mac](12-check-on-your-mac.md).

The phases were ordered so that the riskiest unknowns were settled first. Sizes are relative (S, M, L).

```mermaid
flowchart LR
    P0[0 Spikes] --> P1a[1a Walking skeleton]
    P1a --> P1b[1b First version: Apple]
    P1b --> PreK([Preview: Korean testers])
    PreK --> P2a[2a Translate into more languages]
    P2a --> Pre([Preview: more languages])
    Pre --> P2b[2b Read more scripts]
    P2b --> P3[3 Better overlay]
    P3 --> P5[5 Live mode]
    P5 --> P6[6 Glossary, history,<br/>read aloud, cloud]
    P6 --> P4[4 Release 0.9.0]
    P4 --> B([Testers])
    B --> R1([1.0])
```

**The smallest useful version is 1b**, because Korean comes first and Apple should handle all of it. Languages Apple lacks, such as Bengali, start working in 2a (translating into them) and 2b (reading them).

## Phase 0: spikes (M)

Small throwaway programs. Each answers one question. They don't all have to finish before phase 1 starts; the second column shows what each one blocks.

| Spike | Blocks | Question | Passes if | If it fails |
|---|---|---|---|---|
| **S1** | 1b | Does the permission survive an update signed with the same self-signed certificate? | On a Mac that has never seen the certificate (a virtual one is fine), using builds downloaded in a browser: install v1, grant, install v2, still granted. `codesign -d -r -` shows the same requirement for both | Users re-grant per update, or join the Developer Program |
| **S2** | 1b | What do Vision and Translation really support? | Language tables printed from the APIs on each macOS version we have. In a Swift 6 app: headless translation works, and still works after a job is cancelled. Vision reads one image holding several languages. **Korean first**: Vision reads 30 real Korean interface lines, with English and numbers, at 2% error or less; and a Korean speaker rates at least 24 of 30 Apple translations usable in each direction (*start value*) | Update these docs. If Korean reading fails, move Tesseract up into 1b; if Korean translation is poor, move Hy-MT3 up |
| **S3** | 1b, 5 | Can an overlay sit over full-screen apps and receive keys? For live mode: pass clicks and stay out of our own capture? | `Esc` and hold-`⌥` work without Accessibility; shown on two displays | Close with the mouse only; use the side panel |
| **S4** | 2a | Is Hy-MT3 good and fast enough? | A fluent speaker rates at least 24 of 30 interface strings usable (*start value*) in Bengali and in one more language Apple lacks. On a named base chip, with the model loaded, first words appear within 2.5 s. S4 also **sets** three limits from what it measures: cold start, a 60-block screen, and the speed below which the app suggests the 1.8B | Try TranslateGemma or the 30B; ship only languages that pass; make the 1.8B the default if the 7B is too slow |
| **S5** | 2a | Do our parts run together under our signature? | Sandbox, hardened runtime, statically linked llama.cpp using the GPU inside a helper process with no network access, reading a model file the app downloaded | Run in the app's own process and record the risk; drop the sandbox last |
| **S6a** | 2b | Does Tesseract hold up on real Mac text? | Screenshots of real windows through command-line Tesseract, for Bengali, Hindi, Tamil, Hebrew, and Persian or Urdu. Includes English, digits and dark mode. For 3 of the 5: at most 2% error on plain lines, 5% on lines with English, and every number right (using the Marathi model for Hindi numbers) | Try PaddleOCR-VL; ship failing languages as Beta |
| **S6b** | 2b | Can we tell what Vision missed? | The whole [reading process](06-technical-design.md#reading-text), using Vision's own rectangles, finds 95% of unread lines, mixed lines included. 50 lines × 3 models take under 2 s (*start value*) | Let the user mark the language of an area by hand |

### Where the spikes stand

They ran on GitHub's hosted Mac, macOS 26.7. That Mac can't answer questions about permission prompts, translation packs or GPU speed, and nobody rated a translation yet. The details and the owner's checklists are in [`docs/spikes`](spikes/README.md).

| Spike | Result | Still needs the owner |
|---|---|---|
| S1 | Same certificate, same identity | **Whether the permission stays** |
| S2 | Korean reading passes (0 to 0.7% wrong). Languages listed. Headless calls work and fail cleanly without a pack | Rating 30 translations each way, a real translation after a cancel, real app windows |
| S3 | Shown over a full-screen app, gets keys, not in our own capture | Two displays, and `Esc` and `⌥` without Accessibility |
| S4 | The 1.8B runs. Prompt chosen | Ratings, GPU speed, the 7B, the three limits |
| S5 | **Passes**, except for the GPU | A run on a real GPU |
| S6a | Tamil, Hebrew and (at 2×) Bengali pass on drawn lines. Hindi passes on plain lines only, Urdu fails | Real windows |
| S6b | **Fails with Vision alone**: 12 of 18 Bengali lines found | Nothing; phase 2b builds a line finder first |

**Done when** each spike has a one-page result in `docs/spikes/`, and the decision log is updated.

### Testing with one Mac

The owner has one 16 GB Mac. What it can't cover:

| Need | Answer |
|---|---|
| A clean Mac for S1, install and Gatekeeper tests | A macOS virtual machine on the same Mac, reset before each test [T] |
| A second macOS version | Another virtual machine. Screen capture and Apple Translation may behave differently there [T], so confirm important results on real hardware |
| An 8 GB Mac, and other chips | Volunteers, using the previews. Until then the 1.8B on 8 GB is marked untested |
| A second display | Any monitor or TV. If there is none, a volunteer |

## Phase 1a: walking skeleton (S)

One fixed shortcut, capture the display, Vision, Apple Translation with a language pack already installed, plain text in a panel. No settings, no tests, no polish.

**Done when** a Korean dialog is translated into English on your own Mac.

It exists to meet every Apple framework once, before building structure around guesses.

## Phase 1b: first version (L)

*Translate an area or display, drawn in place.* Features F1 to F9. The skeleton is replaced piece by piece, so the app works after every step.

1. Swift package, `PRIVACY.md`, `SECURITY.md`, signing script, hosted CI for the core, the build and Vision fixtures.
2. `ui` and `doc` fixtures for the languages Vision reads, Korean first.
3. Core types and coordinate conversion (tests 1 to 3).
4. Capture adapter, menu bar item, shortcuts, area selector.
5. Vision adapter and block grouping (tests 4 to 9).
6. Language resolver (tests 10 to 15).
7. Engine protocol, contract suite, Apple engine and language downloads.
8. Coordinator (tests 21 to 23).
9. Layout planner and overlay, simple version, including right-to-left text and measured line heights: Arabic, Hebrew and Hindi are Apple languages.
10. Setup flow and error messages.

**Done when** someone given a DMG and a one-page install note can finish setup and translate a Korean dialog into English, and an English one into Korean, without help; the phase 1 reading and language gates pass; a network monitor shows no connections from the app.

**Then share a preview** with a few Korean speakers.

Apple Translation and llama.cpp tests need downloads a hosted CI machine probably can't approve. They run on your Mac with `make test-mac` before each merge. Don't attach a self-hosted runner to a public repository: it would run strangers' code.

### Status of phase 1

The code for F1 to F9 is written. A phase counts as done when its tests pass and the points below are checked on a real Mac.

**Checked on GitHub's hosted Mac (macOS 26.7)**, by `swift test` and the app's `--self-test`:

- Vision reads our Korean and English interface lines, and eight more languages, within the 2% limit, in light and dark mode.
- Languages are right for all lines of the test set. Titles, paragraphs, columns, menus and dialogs are grouped as intended.
- The whole path on a real screen: Korean text in a TextEdit window is captured, read, and covered in place by the overlay. `Esc` closes it. The translations in this test are prepared ones.
- The app builds, is signed ad hoc, runs in its sandbox, and reads our sample dialogs there.
- Every screen of setup, settings and the toolbar draws its text in light and dark mode.
- The whole app with posted keys and clicks (`LiveTests.swift`): both shortcuts, dragging an area, menus and tooltips in front of the overlay, `⌘C`, `Esc`, and macOS's own question before a download. The CI log holds pictures of every setup step, every settings page and nine kinds of overlay.

**Not checked by anyone yet.** These need a person at a real Mac:

- [ ] A translation by Apple. Hosted Macs have no language packs. `make test-mac` runs the full contract once Korean and English are downloaded
- [ ] Downloading a language from setup or from the overlay
- [ ] The Screen Recording question, and what happens when the user says no
- [ ] The shortcuts and the mouse in a person's hands; the tests post them
- [ ] Two displays, a Retina display, a full-screen app
- [ ] VoiceOver
- [ ] `scripts/make-signing-cert.sh`, and the permission surviving an update ([S1](spikes/S1.md))
- [ ] A network monitor shows no connections, apart from a model download the user started
- [ ] Text in real app windows, instead of text we drew

**Known limits:** Korean words split in the middle of a longer word get a space. The app speaks English only.

## Phase 2a: translate into more languages (L)

*Everything Apple can't translate.* Features F13 and F14.

1. Egress gateway and model downloads: list, resume, disk-space check, checksum, removal.
2. Helper process with llama.cpp: loading, unloading, cancelling, partial text.
3. Prompts, output checks and the contract suite.
4. Automatic choice between Apple and Hy-MT3 (tests 16 to 20).
5. Setup and settings for languages that need the AI model; manual source override.
6. Check line heights for Bengali, Khmer, Burmese and Urdu.

**Done when** an English dialog appears in Bengali with the network off, within the limit S4 set, and the contract suite passes.

**Then share a preview** with 5 to 10 people who speak these languages. Fluent testers are the scarcest thing this project needs, so find them early.

### Status of phase 2a

The code for F13 and F14 is written, and the contract suite passes with the real 1.8B.

**Checked on GitHub's hosted Mac (macOS 26.7)**, with the built and signed app (`scripts/test-local-ai.sh`):

- The app downloaded the 1.8B (1.9 GB) from huggingface.co itself, paused and resumed on the way, and accepted it by its SHA-256.
- The helper loaded it from the app's open file, in its own sandbox. A program signed with the helper's rights can't connect, one with the app's rights can (`scripts/test-sandbox.sh`).
- An English dialog of another program was read from the screen and covered in place in Bengali and in Korean, with partial text on the way: "Do you want to keep the changes you made to this document?" became "আপনি কি এই নথিতে আপনার করা পরিবর্তনগুলো রাখতে চান?" and "이 문서에 적용한 변경 사항을 유지하시겠습니까?". The CI log holds the pictures.
- A killed helper starts again, a cancelled request stops within 2 seconds, and the model can be released.
- About 40 tokens a second on the processor. The hosted Mac has no real GPU.
- Bengali, Khmer, Burmese and Urdu lines stay inside their boxes and apart from each other.

**Checked on Linux:** the rules for downloads against a local server, the choice of engine and model, prompts, answer checks, and llama.cpp with a tiny model. The *Local AI* workflow adds the real 1.8B.

**Not checked by anyone yet.** These need a person at a real Mac:

- [ ] Quality: 30 strings rated by a Bengali speaker and by a speaker of one more language ([S4](spikes/S4.md#still-open-for-the-owner))
- [ ] Speed on a real GPU, cold and warm, and whether the numbers behind "offer the 7B" fit
- [ ] The 7B and the 30B. Their sizes and checksums come from the publisher's site; nobody has loaded them in the app
- [ ] The buttons for download, pause, resume and remove under a real mouse, and a download over a bad connection
- [ ] A translation with the network off, after the model is there
- [ ] Automatic choice next to real Apple languages: the hosted Mac has none

**Known limits:** Text that is only partly covered or cut by another window is translated as far as it is visible. The model has small mistakes that no check finds, such as "free of charge" for a room that is free; S4 lists some. A wrong weekday or month is caught only when the system's own names for it can be found in the answer.

## Phase 2b: read more scripts (L)

*Everything Apple can't read.* Feature F19.

1. Tesseract in the helper process, with its model downloads.
2. A line finder for areas Vision leaves empty, measured with S6b before the rest is built.
3. OCR router (tests 24 to 30).
4. "Languages I read" in setup and settings, with support levels.
5. `scripts` fixtures and the first report per language.

**Done when** a Bengali dialog containing English and numbers is read and translated with the network off; and 10 languages Apple lacks each have a recorded error rate, a number check and a 30-item speaker rating with hard failures counted, whatever level results.

### Status of phase 2b

The code for F19 is written: line finder, script choice, Tesseract in the helper, language data as downloads, and the reading languages in setup and settings.

**Checked on GitHub's hosted Mac (macOS 26.7)**:

- 22 languages measured on drawn screens, with English, numbers and dates in them, light and dark, 1× and 2× ([S7](spikes/S7.md)). 21 are offered.
- The built and sandboxed app read a Bengali and a Hebrew window on the screen and translated them into English with the real 1.8B, over the whole path (`--self-test-ai`).
- A line is read while the helper is writing a translation, in 0.2 s.

**Not checked by anyone yet:**

- [ ] The 30-item rating by a fluent speaker, for every language
- [ ] Real app windows, instead of screens we drew
- [ ] Downloading language data by hand from setup, from settings and from the overlay
- [ ] macOS 27, whose Vision may read more

**Known limits:** a wrong language can't be repaired with *All of this is …* if that language isn't ticked: the picture is then translated again, not read again. If Tesseract or llama.cpp crashes, the other one's work in the helper is lost with it and has to start again.

## Phase 3: better overlay (M)

Features F10 to F12.

1. Window capture.
2. Colour matching, text fitting, vertical text.
3. Side panel, peek key, per-app rules (including "Always for this app").
4. Overlay snapshot tests and the accessibility pass.

**Done when**, across all fixtures, no translated boxes overlap, no text is under 9 pt, and contrast is at least 4.5:1.

### Status of phase 3

The code for F10 to F12 is written. The "done when" line holds for all 20 made-up screens in light and dark, among them a menu bar, a dense table, narrow buttons, columns in both directions, and Bengali, Khmer, Burmese and Urdu, whose letters need more height. It holds on Linux with estimated letter widths and on a Mac with the real fonts.

**Checked on GitHub's hosted Mac (macOS 26.7, one display at 1x):**

- The overlay over all 20 screens, compared with approved pictures.
- With posted keys and clicks over TextEdit: the front window by its shortcut, a window chosen with `Space` and a click, holding `⌥`, the list opened with `⌘F`, searched by typing, reached with `↓` and `Tab`, copied from with `⌘C` and left with `Esc`, and "never translate this app".
- Bold and normal text told apart in the samples of eight scripts and Urdu, and normal text never taken for bold in five more, at 11 to 56 pixels, light and dark.
- Vision reads our vertical Japanese, and it comes out as columns.
- VoiceOver's list of translations is complete and in reading order, read by a test and not heard by a person.

**Not checked by anyone yet:**

- [ ] The system's content picker with the Screen Recording permission refused. Apple says it needs none ([platform notes](03-macos-platform.md#the-screen-recording-permission))
- [ ] VoiceOver, Increase Contrast, Reduce Motion and Reduce Transparency with a person at the Mac
- [ ] Two displays, a Retina display, a full-screen app
- [ ] Vertical text, buttons and tables in real apps, instead of ones we drew

**Known limits:** text over a busy picture gets a plain patch, not a blurred one. When there is no room beside the area, the side panel covers part of it. Semibold text of 13 pixels can be taken for normal text. A word that is too long for its button even at 9 pt is drawn over the button's edge.

## Phase 4: release

1. A disk image with a checksum, built on GitHub from a tag, and GitHub's statement of where it comes from.
2. *Report a problem*.
3. Setup guide, UI guide, and all docs checked against the code.
4. Korean lines that break between words.

**The first release is 0.9.0, not 1.0**, because nobody had used it on a real Mac when it was made.

**1.0 needs:**

- the [checklist for your Mac](12-check-on-your-mac.md), passed on two versions of macOS;
- a beta with 10 to 20 people across several languages, who report no unresolved crash or privacy bug over 14 days of use;
- a new decision on the Apple Developer Program, using what the beta shows about install problems.

**Left out, compared with the plan:**

| Planned | Why not |
|---|---|
| A check for new versions, if the user agreed | The app makes no request that nobody asked for. People can watch the releases on GitHub ([D52](04-architecture.md#changes-made-for-the-release)) |
| Our own Homebrew tap | It needs a repository of its own and an update with every release ([D53](04-architecture.md#changes-made-for-the-release)) |
| Releases signed by hand with the certificate | GitHub builds them, and the certificate must never be there. The [platform notes](03-macos-platform.md#release-steps) say what it takes if the owner wants to sign |
| Finding the macOS crash report for the user | The sandbox keeps the app out of that folder. The [setup guide](11-setup.md#troubleshooting) says where it is |
| Pictures of the Gatekeeper steps | Hosted Macs can't show them. The setup guide has the words |

### Status of phase 4

The four points are written.

**Checked on GitHub's hosted Mac (macOS 26.7):**

- The disk image: made, mounted, and the copy inside checked for its checksum, signature, versions, entitlements, licences, a helper without a network right, and no path of the Mac that built it. The copy passes the app's self-test. The image has 3.8 MB.
- Korean lines: drawn at many widths and compared with the lines that whole words would give, in the overlay and in the lists.
- The page for reporting a problem, in light and dark mode.
- What the app leaves on a Mac, for the list in the [setup guide](11-setup.md#remove-everything).

**Published on 24 December 2026:** [0.9.0](https://github.com/s96Work/overgloss/releases/tag/v0.9.0), by its tag. The two files were downloaded again afterwards: the checksum is right, and GitHub's statement names this file, `release.yml` and the tagged commit.

**Checked on Linux:** the steps that publish, with a stand-in for GitHub: a first run, a second run after a broken one, a run for a release that is out already, a damaged upload, and an error at each step. The commands also ran once with the real `gh` against a made-up GitHub.

**Not checked by anyone yet:**

- [ ] The [checklist for your Mac](12-check-on-your-mac.md), item by item. The owner had a first look at the app on a real Mac on 24 December 2026, and it was fine. No single item is recorded yet

**Known limits:** the disk image is signed ad hoc, so an update loses the Screen Recording permission. Hyphenated Latin words beside Korean, such as Wi-Fi, can still break at the hyphen.

## Phase 5: live mode (L)

Feature F18. It was planned for after 1.0 and moved before the release ([D13](04-architecture.md#changes-made-after-review)).

1. Frame stream, change detection, settling.
2. Near-match cache and flicker control.
3. Click-through overlay and controls.
4. Battery and heat measurements.

**Done when**, over a 10-minute clip with subtitles, no block is redrawn while its source text is unchanged, the overlay never translates itself, and CPU use while nothing changes is under 3% (*target*).

### Status of phase 5

The code for F18 is written. The "done when" line holds in the simulated clip and on the hosted Mac, with the limits below.

**Checked in a simulated clip of ten minutes** (test 42, on Linux and on a Mac): 178 subtitles, 126 chat messages, and the same chat with its lines close together, read by a stand-in that misreads about one line in twelve. Nothing was drawn twice while its text was the same, and nothing of ours was translated. Half of the subtitles were covered within 0.75 s, not counting the time a real reader and engine need.

**Checked once more by somebody else**, with other made-up clips, which are not in the repository: ten minutes each, some with a new subtitle every one to two seconds, one to three lines, three kinds of background.

| | Reader without mistakes | One line in twelve misread | More than one in four |
|---|---|---|---|
| Subtitles drawn again, six clips | 0 of 2,262 | 2 of 2,259 | 12 of 2,187 |
| Old numbers left on the screen, four clips. This reader never gets a digit wrong | 0 | 0 | 0 |

The 2, and about half of the 12, are lines that were missed at first, so that the sentence became a longer one. The others are letters corrected over a moving picture. In a chat with its lines close together, almost half of the messages were drawn again before blocks were kept steady. Twelve simulated hours took no more than 50 MB and grew no list.

**Checked on GitHub's hosted Mac (one display at 1x)**, over the changing subtitles of another program:

- 36 subtitles over a still and a moving picture were each drawn once, with prepared translations. None of our own text was read. They were covered after 1.0 to 3.1 s, half of them within 1.8 s.
- Clicks reach the program below. The badge and the menu pause, resume and stop. Live mode pauses for sleep; the test posts that message, the Mac didn't sleep.
- The built and signed app did the same with the real local AI (`scripts/test-live.sh`): 12 subtitles in 48 s. It drew 9, each once. The first 3 were gone before the model had loaded.

**What it costs there**, in percent of one processor core, measured with the built app and the local AI:

| | Our app | WindowServer, which draws all windows for macOS |
|---|---|---|
| Nothing changes, 30 s | **0.09%** (target: under 3%) | 6.6% |
| A new subtitle every 4 s | 24% | 22% |
| Paused | 0.03% | 0.0% |

The helper with the local AI takes another 119% while subtitles change, because this Mac has no real GPU. WindowServer's 6.6% comes with any capture: one without our windows takes 5.8%. It was about 31% until the badge lost its glass and its shadow ([platform notes](03-macos-platform.md)).

**Not checked by anyone yet:**

- [ ] Any of this on a real Mac: a GPU, a Retina display, two displays, a video in full screen, a browser
- [ ] Battery and heat over an hour. Step 4 above is only done for processor time
- [ ] Real sleep, a real lock screen, and ending the capture in the menu bar
- [ ] Apple Translation in live mode: hosted Macs have no language packs
- [ ] A language that Tesseract reads, in live mode on a Mac. Only the logic is tested, with a stand-in (test 44)
- [ ] A protected video. It should show as black, so nothing is translated, and no message says why
- [ ] VoiceOver with a person

**Known limits:**

- Short subtitles can be missed: up to 3 of 178 in the simulation, more on a slow Mac or while the AI model loads.
- A line keeps the words of its first reading while its letters stay, so that nothing flickers. If that reading was wrong in a letter, it stays wrong, except over a moving picture, where it can be corrected once and is then drawn again. A wrong number is corrected by the next reading.
- Two chat messages that come within 2 seconds of each other and stand close together can be taken for one. They then stay one.
- Text that scrolls all the time, such as the credits of a film, is followed only every half to one and a half seconds, and what comes in at the edge may be drawn twice.
- A subtitle that is read once more while it fades out can come back for a moment, with a wrong letter. In the runs on GitHub's Mac this happened to at most 1 of 36 subtitles.
- When the reader misses one line of two at first, the sentence is drawn again once both are found. A long translation that had grown over a free place is laid out again when text appears there.
- Over a video, a ticked language that needs Tesseract makes every reading slower. How much isn't measured.
- There is one area at a time. It stays at its place when a window moves, on purpose ([D72](04-architecture.md#changes-made-after-090)).
- Until 0.9.0 the translations of one window stayed over the next one for a second or more; since then they go with the next frame, up to 250 ms later, and since 0.9.1 within about 80 ms. How this looks while macOS slides from one Space to another hasn't been checked on a real Mac.

## Phase 6: glossary, history, read aloud, cloud (L)

Glossary (F16), local history (F20), read aloud (F21), and a cloud engine with the user's own key, a list of apps and redaction (F15, F17).

**Later, not planned in detail:** better reading for scripts still at Beta; Azure, DeepL and other cloud engines; automatic updates with Sparkle, once there is a Developer ID; Windows, reusing the core's rules, prompts and fixtures.

### Status of phase 6

The code for F15, F16, F17, F20 and F21 is written.

**Checked:**

- The glossary with the real 1.8B on Linux, in five languages: it uses the wished words, and also where they don't fit ([measurements](06-technical-design.md#glossary)). An entry can be limited to whole texts for that reason.
- On GitHub's hosted Mac (macOS 26.7): the glossary answers a button that Vision read; the system finds words in Japanese and Thai; the history writes no file while it is off, and an app that is left out stays out, over the whole path from a picture to the file; the file and its folder are left out of backups; `⌘R`, `⇧⌘R`, `Esc` and a block's own menu start and stop reading; one of the Mac's own voices speaks two words and says when it is done.
- An independent test on Linux and on the hosted Mac: the history file cut off after every byte, damaged at random, and compared with a simple model over thousands of random steps; glossary files with random characters out and back; a history of 20,000 entries (half a second to read or to expire, away from the main thread). What that found is fixed and has tests.
- Live mode uses the glossary, also when an entry changes while an area is followed, and leaves nothing in the history.

**Not checked by anyone yet:**

- [ ] A glossary with Apple Translation on a Mac that has its languages, and whether hiding terms behind markers would work there
- [ ] The glossary with the 7B, and its sentences by speakers of the languages
- [ ] Voices with a person listening, a Mac with downloaded voices, and the way to System Settings on other versions of macOS
- [ ] Time Machine and Spotlight on a real Mac. The file is marked and its folder has the ending both leave alone
- [ ] Importing and exporting through Apple's file panels in the sandboxed app
- [ ] VoiceOver in the glossary and the history window

**The cloud engine (F15, F17), checked with stand-ins only:** the request, the answers, every failure we know of, redaction, the list of apps, the gateway over a connection on the same computer, and on the hosted Mac the Keychain (also from the sandboxed app) and the pages in light and dark.

**Not checked by anyone yet, for the cloud engine:**

- [ ] **Anything with a real key.** No request was ever sent to Anthropic. Quality, speed, real cost, and whether effort `low` is enough are unknown
- [ ] What an organisation with zero data retention really gets back
- [ ] The Keychain across an update, with the self-signed certificate and with an ad hoc signature
- [ ] Which windows macOS lists on a normal desktop with many menu bar apps. A window of an unknown app keeps every capture it touches on the Mac
- [ ] A real notification of Messages over another app, and widgets on the desktop. Both should keep the capture on the Mac. **Not proven yet:** no banner appears on GitHub's Mac, so nobody has seen which window macOS draws it in
- [ ] VoiceOver through the consent step

**Known limits of the cloud engine:** redaction misses about a third of the secrets in our last [test set](07-test-plan.md#redaction-measured), and never finds names or postal addresses. Text on the screen can give Claude orders and make a translation misleading. The icons in the menu bar don't count, also not one of a listed app that shows words. Areas chosen in Apple's picker as a whole display stay on the Mac, because it doesn't say whose windows are in them. A page with several languages takes several requests. It doesn't work behind a proxy, or with a key for a whole organisation. The cost shown is an estimate.

**Known limits:** a glossary entry inside a sentence does nothing with Apple Translation. Korean endings other than particles, and plurals in any language, don't match. A Korean suffix that looks like a particle still does: 경기도, the province, counts as 경기. The history doesn't encrypt its file, and can't recognise passwords. While the app isn't running, nothing expires.

## Phase 7: easier to use every day

What users of similar apps ask for most, from a look at the market in December 2026. One release, 0.10.0.

1. Translate the last area again, with one shortcut (F22).
2. Shortcuts to start, pause and stop the live area (F23).
3. The interface in Korean (F24). The first draft of the texts is by an AI, and says so in the release notes until a person has read them.

**Done when** all three work on the hosted Mac, and a Korean speaker has read every Korean text.

### Status of phase 7

All three are written and work on the hosted Mac: 673 tests pass, and pictures of every window in Korean show no text that is cut off. **Open:** a Korean speaker has not read the texts yet, and nobody has tried the new shortcuts on a real Mac.

## Risks

| Risk | Likelihood | Impact | Response |
|---|---|---|---|
| Hardly anybody has used it on a real Mac | Certain today | High | 0.9.0 instead of 1.0; the [checklist](12-check-on-your-mac.md) first, then a few testers |
| Hy-MT3 is weak on less common languages | Medium | High | S4 and per-language checks; support levels; engines are swappable |
| The 7B is too slow on a base 16 GB Mac | High | High | S4; choose the model by measured speed; show partial text |
| Tesseract does much worse on real screens | Medium | High | 6 of 22 languages pass on drawn screens, and 7 more miss only on one or two numbers or on English in the line ([S7](spikes/S7.md)); real windows are still to be tried; PaddleOCR-VL as backup |
| We can't find the lines Vision misses | Low | High | Our line finder finds 97% or more on drawn screens. Photos, games and handwriting are untried |
| Many languages, few fluent testers | High | Medium | Preview after 2a; honest support levels |
| Updates lose the permission | Certain with the disk image from GitHub, not tested with the certificate | High | Item 7 of the checklist; build and sign it yourself; the Developer Program is the way out |
| Signing certificate expires | Certain if left at the default | High | Create it with 10 years or more and note the date |
| People abandon setup at the Gatekeeper warning | High for the public | High | Clear guide; notarize before a wide launch |
| A macOS update changes capture prompts | Medium | High | Test each beta; keep the system-picker fallback |
| Translated text does not fit | High | Medium | Fitting rules, side panel |
| A change at Anthropic (prices, models, how long text is kept) makes our words wrong | Medium | High | The app links to their page; check all three before each release |
| Free rivals already do most of this | High | Medium | Lead with language coverage |

## Definition of done for any task

- Tests written first where the test plan asks for it, and all pass.
- No new network use outside the gateway, no user text in logs.
- Docs updated when behaviour or a decision changes.
- Works in light and dark mode, and from the keyboard.

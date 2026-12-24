# 4. Architecture

## Principles

1. **Private by structure.** Translating makes no network request, because the network code is not in its path and the helper process has no network right.
2. **A pure core with thin adapters.** Logic has no Apple imports, so it can be tested without a Mac and reused elsewhere.
3. **Swappable engines.** OCR and translation sit behind protocols.
4. **Show something early.** Blocks appear as they are translated.

## Components

```mermaid
flowchart TB
    subgraph UI["App layer: SwiftUI and AppKit"]
        Menu[Menu bar and shortcuts]
        Select[Area selector]
        Overlay[Overlay and side panel]
        Settings[Settings and setup]
    end
    subgraph Core["OverglossCore: pure Swift, no Apple UI or OS imports"]
        Coord[Translation coordinator]
        Group[Block grouper]
        Lang[Language resolver]
        Cache[Translation cache]
        Route[Engine router and privacy policy]
        Fit[Layout planner]
    end
    subgraph Mac["OverglossMac: adapters"]
        Cap[ScreenCaptureKit]
        OCR[OCR router: Vision, then Tesseract]
        NL[Language identifier]
    end
    subgraph Engines["Translation engines"]
        Apple[Apple Translation]
        Claude[Claude, only if turned on]
    end
    subgraph Helper["Helper process: no network"]
        Llama[Hy-MT3 through llama.cpp]
        Tess[Tesseract]
    end
    Down[Downloader and version check]
    Gate[Egress gateway: the only network code]
    Net((Internet))

    Menu --> Coord
    Select --> Coord
    Settings --> Route
    Coord --> Cap
    Coord --> OCR
    Coord --> Group
    Coord --> Lang
    Lang --> NL
    Coord --> Cache
    Coord --> Route
    Coord --> Fit
    Fit --> Overlay
    Route --> Apple
    Route --> Llama
    Route -. selected by the user .-> Claude
    Claude --> Gate
    OCR --> Tess
    Settings --> Down
    Down --> Gate
    Gate --> Net
```

The cloud engine is one more translation engine behind the same gateway. The router doesn't know it until the user has turned it on and selected it. The coordinator depends on protocols; the arrows to adapters show who is called at run time, not an import.

| Component | Responsibility | Must not |
|---|---|---|
| Coordinator | Runs one job from capture to overlay; cancels it when a new one starts | Know which engine is used |
| Block grouper | Turns OCR lines into paragraphs, labels and columns | Call OCR |
| Language resolver | Picks a source language per block | Translate |
| Cache | Avoids translating the same text twice; in memory only | Write to disk |
| Glossary | Finds the user's own terms in a text, answers whole blocks | Change a sentence after it was translated |
| History store | The only type that writes screen text to the disk, and only while the history is on | Keep text in memory, or see pictures |
| OCR router | Reads with Vision, then Tesseract where Vision failed or can't be trusted | Run models that no ticked language needs |
| Engine router | Apple if it supports the pair, else the local AI | Move to a less private tier |
| Layout planner | Works out font size, weight, alignment, colour and box for each translation | Draw |
| Local AI engine | Writes the prompts, checks the answers, tries again once | Know how the model runs, or use the network |
| Helper process | Loads a model, runs one request at a time, stops it, frees memory | Open files, use the network, know about languages |
| Egress gateway | Every HTTP request, against a fixed host list | Be bypassed (enforced in CI) |

## One translation, start to finish

```mermaid
sequenceDiagram
    actor User
    participant App
    participant Capture
    participant OCR
    participant Core
    participant Engine
    participant Overlay
    User->>App: Shortcut
    App->>Capture: Freeze all displays
    Capture-->>App: Images
    App->>User: Selection layer
    User->>App: Drags an area
    App->>OCR: Cropped image, native pixels
    OCR-->>Core: Vision's lines and boxes
    Core->>Core: Group, detect language, check cache
    Core->>Overlay: Placeholders on each block
    Core->>Engine: Blocks grouped by language
    loop As results arrive
        Engine-->>Core: Block ID and translation
        Core->>Overlay: Draw this block
    end
    opt A ticked language needs Tesseract
        OCR-->>Core: Second batch, new and replaced lines
        Core->>Engine: Only the blocks that changed
        Engine-->>Core: Translations
        Core->>Overlay: Redraw those blocks
    end
    User->>Overlay: Esc, click outside or scroll
    Overlay->>Core: Discard images and text
```

## Inside the local AI

```mermaid
flowchart LR
    subgraph App["Overgloss: sandbox, outgoing network"]
        E["EngineLlama<br/>prompts, checks, retry"] --> S["ModelSession<br/>load, crash recovery, speed"]
        S --> X[XPCHelper]
        L["LocalAI<br/>which models are here"] --> D["Egress<br/>download, checksum"]
        D --> F[(Model files)]
        S -. opens .-> F
    end
    subgraph Proc["Helper process: sandbox, no network, no files"]
        H["ModelHost<br/>queue, cancel, idle release"] --> C["llama.cpp"]
    end
    X -- "XPC: open file, prompt" --> H
    H -- "text so far, answer" --> X
```

1. The engine router picks Hy-MT3 for a block group. The engine writes one prompt for each block.
2. The session sends it. If the helper says that no model is loaded, the session opens the model file, passes the **open file**, and asks again.
3. The helper runs requests one after the other, and sends the text written so far about 16 times a second.
4. The engine shows that text unless it looks wrong, checks the finished answer, and tries once more if a check fails. After that the original stays.
5. If the helper crashes, macOS starts a new one and the request is repeated once. If it says nothing for 60 seconds, the app ends it.
6. After 5 minutes without a request, or on a memory warning, the helper frees the model.

## Privacy boundary

```mermaid
flowchart LR
    subgraph Local["On the Mac"]
        Shot[Screenshot] --> Text[Recognised text]
        Text --> AppleT[Apple Translation]
        Text --> HyT[Hy-MT3]
    end
    Text -. "only if turned on, after blocklist and redaction" .-> CloudT[Anthropic]
```

| Data | Where it lives | How long |
|---|---|---|
| Screenshot | Memory | Until OCR ends, or the overlay closes if the background is reused. In live mode until the next frame |
| Text and translations | Memory | Until the overlay closes, or live mode pauses or stops; the cache is cleared on quit |
| Copied text | Clipboard, marked for this Mac only so it is not sent to the user's other devices | Until something else is copied. Clipboard managers can see it |
| Settings and glossary | App preferences | Until changed |
| The user's Claude key | Login keychain; in memory after its first use | Until removed, which turns the engine off |
| Text sent to Claude, only if turned on | At Anthropic | Up to 30 days. Only with Haiku 5.5 and a special agreement less. Longer by law, up to 2 years when flagged |
| What was sent this month: requests, characters, tokens | App preferences, numbers only | Until the next month |
| History | Nowhere by default. If switched on: text only, in `History.noindex/history.jsonl` in the app's container, mode 0600, left out of backups and Spotlight | 1, 7, 30 or 90 days, as the user sets |
| Diagnostics | Local log: timings, counts and error codes, **never content** | 7 days |

macOS may move any memory to its swap file. We can't prevent that.

### Network requests the app can ever make

| Request | When |
|---|---|
| Model download (AI models, and language data for reading) | User clicks Download or Resume; file verified by SHA-256 |
| New-version check | Only if the user agrees during setup |
| `api.anthropic.com`, `POST /v1/messages` | The cloud engine is on and selected, and the user translates an area or tries a key |

Apple's language downloads are made by macOS, not by us. Apple may also collect our bundle ID and the language pair, never the text. [P]

### Threats considered

| Threat | Defence |
|---|---|
| Screen text contains instructions for the local AI | No tools. Screen text can never become a control token. Background text comes only from the same window. Output length is limited and drawn as plain text. **What remains**: a hostile page could make its own translation misleading |
| Crafted text or a bad model file exploits Tesseract or llama.cpp | Helper process with no network and no file access beyond its models; raw pixels only; pinned versions, updated when advisories appear. The model reaches it as a file the app has already opened |
| Secrets on screen sent to the cloud | Off by default; a list of apps whose windows keep a capture on the Mac; unknown windows, notifications and widgets do too; redaction of emails, phone, card and account numbers, keys and codes; a clear cloud badge. **What remains**: redaction can't find names or postal addresses, and misses about a third of other secrets ([measured](07-test-plan.md#redaction-measured)) |
| Text goes to the cloud without the user noticing | Consent before the engine can be turned on, and again for a model that needs retention; every request looks at the settings right before it leaves (`CloudRules`), and a running one ends when they forbid it; never a fallback; a cloud in the menu bar and on the toolbar; live mode can't reach it |
| Screen text gives orders to Claude | It has no tools, the text is data in the message and never in the instructions, the answer has a fixed shape, and it passes the same checks as the local AI's. It is drawn as plain text. **What remains**: a hostile page can still make the translation of a capture misleading, also of other text in the same capture. Nothing stops that for certain |
| A large bill | At most 10,000 characters a request, one repeat at most, a count and an estimate in Settings, advice to set a limit at Anthropic |
| Tampered model file | Pinned address and checksum |
| Fake new version | Certificate kept offline, releases signed by hand. The app never installs anything itself |
| The key leaks through logs, errors or settings | A key type that prints as `<redacted>`, has no parts to look into and can't be encoded, plus tests. Error texts of the service are never shown or logged |
| Somebody reads the history file | Off by default, a file only this user can read, inside the app's container, expiry, text only. The settings say that passwords can't be recognised. **What remains**: anyone who can use the account can read it; it is not encrypted, because the key would have to lie beside it |
| A bug writes screen text while the history is off | One type writes, it checks the switch with every entry, and tests look for the file and for writing code anywhere else |
| A voice sends the text somewhere | Only Apple's own voices. Apple allows speech extensions of other apps no network, but the text would still pass through somebody else's code |
| Another app reads our overlay | Not preventable: anything with screen permission sees the screen |

## Privacy anyone can check

The app is open source so that its privacy claims can be tested, not just believed.

| What we publish | What it lets people check |
|---|---|
| All source code, and the exact commit of each release | What the app does |
| Build steps that need only Xcode and a free certificate | They can run their own copy, and skip the Gatekeeper warning |
| `PRIVACY.md`: every request the app can make, and what is stored | Our promise, in plain words |
| The CI check that finds network code outside one folder | The promise is enforced |
| "Check it yourself" steps with a network monitor and Wi-Fi off | Translating works with no connection |
| `SECURITY.md` | How to report a problem privately |
| Exact versions, addresses and checksums of every model and library | Nothing was swapped |

- No analytics and no crash uploads, ever. Users may choose to attach a report themselves.
- We don't promise that a self-built copy matches the released one byte for byte, because signatures differ.
- Issue templates warn people **not to post screenshots of private content**.
- The signing certificate is never in the repository, its secrets or CI.

## Repository layout

```text
overgloss/
  docs/
  Package.swift           everything is a Swift package; there is no Xcode project
  Resources/              Info.plist, entitlements, icon
  scripts/                build and sign the app, make the certificate, network check
  Sources/
    OverglossCore/        pure logic, builds on Linux
    OverglossMac/         capture, Vision, language tools, shortcuts, clipboard
    OverglossApp/         menu bar item, area selector, overlay, setup, settings
    EngineApple/
    OverglossTestSupport/ fakes and the engine contract, used by tests only
    EngineLlama/          the local AI, seen from the app: models, prompts, answer checks, XPC client
    HelperCore/           what app and helper say to each other, and the helper's work without llama.cpp
    LlamaNative/          the C++ around llama.cpp
    LlamaRuntime/         the same as a Swift class
    Helper/               the no-network process; llama.cpp and Tesseract run here
    Egress/               the only network code: downloads, and requests to Claude
    OCRTesseract/         language data and the way to the helper's Tesseract
    EngineCloud/          Claude: the request, its answer, errors. No network code
  Tests/
    SubtitlePlayer/       a window with changing subtitles, for the tests of live mode
    CoreTests/            fast, run on Linux and macOS
    MacTests/             need a Mac; fixtures are drawn when the tests run
    EgressTests/          downloads from a small server on this computer
    HelperTests/          the helper's work, and llama.cpp with a tiny model made by the test
    EngineLlamaTests/     prompts, checks, the engine contract; the real model when it is there
  tools/
    spikes/               throwaway experiments
    quality/              Python scripts for accuracy reports
```

## Decision log

| # | Decision | Alternatives | Why | Revisit if |
|---|---|---|---|---|
| D1 | Native Swift app | Tauri or Electron with Vue | See below | Windows becomes the priority |
| D2 | macOS 26 or later | macOS 15 with a hidden SwiftUI view | Headless translation removes a fragile workaround | Many users are on macOS 15 |
| D3 | Apple silicon only | Universal build | Local AI needs it; halves the testing | Real demand from Intel users |
| D4 | OCR first, then translate text | Send the image to a vision model | Private, faster, gives exact positions, any engine works | Vision models give reliable positions locally |
| D5 | Apple Translation as default | Local AI as default | Owner's decision. No large download | Tests show a large quality gap |
| D5a | Hy-MT3 automatically where Apple lacks the pair | Ask every time | Both are on-device, so privacy does not change | Users find mixed engines confusing |
| D5b | Tesseract where Vision can't read | PaddleOCR-VL, cloud vision | Small, and 17 of 20 languages passed on plain text. [S6](spikes/S6.md): Bengali, Tamil and Hebrew also hold up with macOS fonts; Urdu doesn't | Real windows read much worse |
| D6 | Hy-MT3 as the local AI | TranslateGemma, Hy-MT2 | Licence, 102 languages. [S4](spikes/S4.md): the 1.8B runs in our helper; quality is not rated yet | Speakers rate it badly |
| D6a | 7B where measured speed allows, otherwise 1.8B | Choose by memory alone | The 7B is far better, but may be too slow on a base chip | S4 results |
| D7 | llama.cpp, linked statically | Its ready-made XCFramework, Ollama, MLX | One install; a self-signed app can't rely on loading the XCFramework ([S5](spikes/S5.md#why-static-libraries)) | MLX gains support and is much faster |
| D8 | No server. Cloud engines wait until after 1.0, with the user's own keys | Our own proxy; cloud in 1.0 | We never see user text; on-device meets the goal | Users ask for cloud quality. Phase 6 added one: D43 |
| D8a | MIT licence | Apache 2.0, GPL-3.0 | Short, well known, compatible with our dependencies. Unlike Apache 2.0 it has no explicit patent grant; unlike GPL it allows closed copies | Closed copies become a problem |
| D9 | Never fall back to a less private engine | Silent fallback | A surprise upload breaks trust | Never |

### Changes made after review

Five reviewers with different specialities read this plan. These are the decisions their findings changed.

| # | Decision | Why |
|---|---|---|
| D10 | No automatic updates before a Developer ID | Sparkle needs library checks turned off, an extra sandbox exception and its own network code, and by default a leaked certificate alone could push an update |
| D11 | llama.cpp and Tesseract run in a helper process with no network | They are C and C++ code reading untrusted pixels, in an app that can see the screen |
| D12 | Phase 2 is split: translate into more languages first, then read more scripts | The first half is smaller and useful alone; testers can start sooner |
| D13 | Live mode moves after 1.0. **Changed later: it is part of 1.0 again** | It adds no language and delayed all outside testing. Once phases 1 to 3 were written, nothing had to wait for it any more |
| D14 | English is added to Tesseract only for lines that contain Latin letters or digits | Without it, mixed lines were 16% to 30% wrong; with it everywhere, plain text got worse. D34 says how it is added |
| D15 | An Apple-supported pair waits for Apple's pack, even if Hy-MT3 is ready | Otherwise the default engine could be skipped without telling anyone |

### Changes made while building phase 1

| # | Decision | Why |
|---|---|---|
| D16 | A Swift package and a build script, no Xcode project | The whole build is readable text, and works the same by hand and in CI |
| D17 | Our own small shortcut wrapper instead of the KeyboardShortcuts package | About 100 lines around a system call. The first version has no third-party code to trust |
| D18 | The overlay shows the frozen picture under the translations | Menus and tooltips close when a shortcut is used, and videos move on. Without the picture, translations would float over something else |
| D19 | No network right in the sandbox until a feature needs it | Phase 1 has no network code, so the app can prove it |

### Changes made after phase 0

From the [spikes](spikes/README.md), run on GitHub's hosted Mac, macOS 26.7.

| # | Decision | Why |
|---|---|---|
| D20 | Vision always detects the language itself | With detection off, only the first language in the list counts, and Korean came out 85% wrong |
| D21 | The language comes from the script, the detector and the user, never from Vision | Vision's text request gave no language for any line |
| D22 | Phase 2b gets its own line finder for areas Vision leaves empty | Vision's rectangles and text boxes together found 12 of 18 Bengali lines |
| D23 | Persian, Nepali and Assamese are told apart by letters and by what the user ticked | The detector never recognised them, and was sure of its wrong answers |
| D24 | The app opens model files and passes them to the helper as open files | Works in the sandbox, stays memory-mapped, and the helper needs no file access |
| D25 | We build Hy-MT3's chat format ourselves | llama.cpp picks the wrong one for the 1.8B |
| D26 | Short blocks use the vendor's **Chinese** background prompt | The English one ended up in the translation in 9 of 20 tries, the Chinese one in none |
| D27 | Dark images are inverted before Tesseract | Bengali with English went from 9.0% wrong to 1.2%, Hebrew from 7.7% to 0 |

### Changes made while building phase 2a

| # | Decision | Why |
|---|---|---|
| D28 | The helper gets finished prompts and returns raw text. All rules about languages, prompts and checks stay in the app | They can be tested on Linux, and the process that runs C++ stays small |
| D29 | llama.cpp is optional in `Package.swift`: without the built library, everything but the helper builds | `swift test` keeps working on a fresh checkout |
| D30 | A model's ID holds its revision | A new file can't inherit the old one's speed or cached translations |
| D31 | Marks such as `<think>` in screen text are taken apart before the model sees them | llama.cpp leaves out control tokens in plain text, but not tokens a model's makers added themselves |
| D32 | "Use local AI now" counts for one translation | The order of the engines stays what the user set |
| D33 | Lines are found by our own code, from the pixels alone | Finds 95% or more in 22 languages; Vision missed a third of the Bengali lines ([S7](spikes/S7.md)) |
| D34 | The language's model and the English one read a line separately, and we merge the words | Tesseract's own "ben+eng" mode replaced words of the other language with English ones, and plain lines got worse |
| D35 | Reading and translating share one helper process, with separate threads | One process to sandbox and watch, and reading never waits for a long translation. The price: a crash in one also ends the other, which is then started again |
| D36 | Tesseract gets its data from memory | The helper then needs no right to open files. The app sends an open file, as for the AI models |
| D37 | Language data comes from `raw.githubusercontent.com`, pinned to a commit | The makers publish it only on GitHub. It is the one host added to the fixed list |

### Changes made while building phase 6

| # | Decision | Why |
|---|---|---|
| D38 | With Apple Translation, a glossary entry counts only when it is the whole block | Apple has no way to pass terms. Putting them in afterwards breaks endings, particles and word order, and a wrong word inside a sentence is worse than none |
| D39 | The local AI gets terms through its makers' own prompt, and may ignore them | See the [measurements](06-technical-design.md#glossary). An answer without the term is kept: the word may only have changed its ending. It uses a term also where the word means something else, so an entry can be for whole texts only |
| D40 | The history is a plain JSON text file, not a database | Reading all of a full file takes half a second, away from the main thread, so it needs no index, and anyone can check what is in it |
| D41 | The history has its own window, not a place in the overlay | The overlay goes away with a click, and holds one capture |
| D42 | Only Apple's voices read aloud, and never the Personal Voice | The text stays with the system |
| D43 | One cloud engine, Claude, with Opus 5.6 and Haiku 5.5. No Azure, DeepL or others in this release | The owner's choice. One service can be explained, checked and tested properly |
| D44 | A window of a listed app keeps the capture on the Mac even when another window covers it | Nobody knows whether the one in front can be seen through. When in doubt, nothing is sent |
| D45 | Password managers are recognised by words in their identifier and can't be taken off the list | Makers change identifiers with new versions, and there is no good reason to send one |
| D46 | The key is in the login keychain, not the newer data protection one | The newer one refuses apps without a developer account. The login keychain isn't synced by iCloud either |
| D47 | Live mode has no cloud engine: the app gives it a router without one, and `LiveSession` removes one it is given | A stream of text would cost money and send whatever comes by. What it doesn't have, it can't use by mistake |
| D48 | `EngineCloud` writes requests but can't send them; `CloudAccess` in the app hands them to the gateway | The rule stays: only `Egress` has network code, and only the app imports it |
| D49 | No fallback to another Claude model when one declines | The user chose the model, its price and how long it keeps text |
| D60 | Whether text may leave is asked twice: when a capture starts, and right before the request does | A capture keeps the settings it started with. For its target that is right; for "off" it isn't. The second look is in the gateway, after the key was read, which can take as long as macOS asks the user |
| D61 | Any notification or widget in the area keeps the capture on the Mac | Its window belongs to Notification Center, so nobody knows whether Messages wrote it |
| D62 | Redaction is wide rather than narrow | What is replaced by mistake comes back unchanged; what is missed is gone |

### D1: why not Vue and Tauri, given your stack?

It is a fair question, since a Vue interface would be faster for you to write. But nearly all the difficult work here (capture, OCR, translation, click-through overlays) is macOS API work. With Tauri you would still write that in Swift, then add a bridge and a web view on top. The remaining UI is one menu, one settings window and a setup flow.

Pick Tauri instead if Windows must ship soon after macOS, or if you would rather not maintain SwiftUI. Core, adapters and engines keep the same boundaries either way.

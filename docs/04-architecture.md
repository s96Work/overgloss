# 4. Architecture

How Overgloss is built, checked against the code of version 0.9.0. The reasons are in the [decision log](#decision-log), the algorithms in the [technical design](06-technical-design.md), and what the user sees in the [app flow](05-app-flow.md) and the [UI guide](10-ui-ux.md).

- [Principles](#principles)
- [Targets, and who may import whom](#targets-and-who-may-import-whom)
- [Processes and their rights](#processes-and-their-rights)
- [Components](#components)
- [One translation, start to finish](#one-translation-start-to-finish)
- [Live mode](#live-mode)
- [Choosing the reader](#choosing-the-reader) and [choosing the engine](#choosing-the-engine)
- [Inside the local AI](#inside-the-local-ai)
- [Privacy boundary](#privacy-boundary)
- [What is stored](#what-is-stored)
- [Concurrency](#concurrency)
- [When something fails](#when-something-fails)
- [How to add an engine, or a language](#how-to-add-an-engine-or-a-language)
- [Privacy anyone can check](#privacy-anyone-can-check)
- [Building and releasing](#building-and-releasing)
- [Repository layout](#repository-layout)
- [Decision log](#decision-log)

## Principles

1. **Private by structure.** Translating on the Mac makes no network request, because the network code is not in its path and the helper process has no network right.
2. **A pure core with thin adapters.** Logic has no Apple UI or system imports, so it can be tested without a Mac and reused elsewhere.
3. **Swappable engines.** Reading and translating sit behind protocols.
4. **Show something early.** Blocks appear as they are translated.
5. **Never change where text goes without being asked.** No fallback leads to the cloud.

## Targets, and who may import whom

Everything is one Swift package. An arrow means "imports".

```mermaid
flowchart LR
    App["OverglossApp<br/>windows, menu, overlay"]
    Mac["OverglossMac<br/>capture, Vision, Keychain, shortcuts"]
    Apple["EngineApple"]
    Cloud["EngineCloud<br/>Claude: requests and answers"]
    Llama["EngineLlama<br/>local AI: prompts, checks, XPC client"]
    Tess["OCRTesseract<br/>language data, lines to read"]
    Egress["Egress<br/>the only network code"]
    Core["OverglossCore<br/>pure logic"]
    HCore["HelperCore<br/>messages, queue, memory"]
    Helper["Helper<br/>the second process"]
    LR["LlamaRuntime"] --> LN["LlamaNative, C++"]
    TR["TesseractRuntime"] --> TN["TesseractNative, C++"]

    App --> Mac & Apple & Cloud & Llama & Tess & Egress & Core & HCore
    Mac --> Core
    Apple --> Core
    Cloud --> Core
    Llama --> Core & HCore
    Tess --> Core & HCore
    Helper --> HCore & LR & TR
    LR --> HCore
    TR --> HCore
```

| Target | What it holds | May import | Builds on Linux |
|---|---|---|---|
| `OverglossCore` | All rules: grouping, languages, routing, layout, live mode, glossary, history file, redaction | Foundation, CoreGraphics types | Yes |
| `HelperCore` | What app and helper say to each other, and the helper's queue, cancelling and memory rules | Foundation | Yes |
| `Egress` | Downloads, and the one request to Claude | Foundation, CryptoKit | Yes |
| `EngineCloud` | Writes requests for Claude and reads the answers. It can't send anything | Core | Yes |
| `EngineLlama` | Models, prompts, answer checks, crash recovery, the XPC client | Core, HelperCore | Yes, without XPC |
| `OCRTesseract` | The list of reading languages, and the way to the helper's Tesseract | Core, HelperCore | Yes |
| `EngineApple` | Apple Translation | Core, Translation | No |
| `OverglossMac` | ScreenCaptureKit, Vision, NaturalLanguage, shortcuts, clipboard, Keychain, voices, text measuring | Core, Apple's frameworks | No |
| `OverglossApp` | Menu, selector, overlay, live badge, settings, setup, history window. **The only target that imports `Egress`** | Everything but the C++ targets | No |
| `LlamaNative`, `LlamaRuntime`, `TesseractNative`, `TesseractRuntime` | Our C++ around the two libraries, and the same as Swift classes | HelperCore | Yes, once the libraries are built |
| `Helper` | `main.swift` of the helper process, and its XPC listener | HelperCore, the two runtimes | No |
| `OverglossTestSupport` | Fakes, made-up screens and the engine contract. For tests only | Core | Yes |

llama.cpp and Tesseract are optional in `Package.swift`: until `scripts/deps` has built them, everything but the helper builds.

## Processes and their rights

```mermaid
flowchart LR
    subgraph A["Overgloss.app, bundle ID app.overgloss.mac"]
        UI["UI, capture, Vision,<br/>Apple Translation, Keychain,<br/>downloads, cloud requests"]
    end
    subgraph H["app.overgloss.mac.helper.xpc"]
        C["llama.cpp and Tesseract"]
    end
    UI -- "XPC: prompts, one line as gray pixels,<br/>open model files" --> C
    C -- "XPC: text" --> UI
    UI -- "HTTPS, fixed hosts" --> Net((Internet))
    C -. "refused by the sandbox" .-x Net
```

| | App | Helper |
|---|---|---|
| App Sandbox | Yes | Yes |
| Hardened runtime | Yes | Yes |
| Outgoing network (`network.client`) | Yes, for downloads and the cloud engine | **No** |
| Incoming network | No | No |
| Files | Its own container, and files the user picks in a panel (glossary import and export) | None. The app hands over model files that are already open |
| Screen Recording | Asked for by macOS, given by the user | No |
| Who can talk to it | Nobody | Only the app it is in |
| Started by | The user, or at login if switched on | macOS, with the first message. Again after a crash |

`scripts/check-network.sh` checks these rights in every built app. `scripts/test-sandbox.sh` signs a small program with each of the two sets of rights and shows that the helper's can't open a connection.

## Components

```mermaid
flowchart LR
    subgraph UI["OverglossApp"]
        Menu["StatusMenu, HotKeyCenter"]
        Flow["TranslationController"]
        LiveC["LiveController"]
        Select["AreaSelector"]
        Overlay["OverlayController, TranslationCanvas, SidePanel"]
        Model["AppModel: settings, router, cache"]
    end
    subgraph Core["OverglossCore"]
        Coord["TranslationCoordinator"]
        Session["LiveSession"]
        Group["BlockGrouper"]
        Lang["LanguageResolver"]
        Route["EngineRouter, CloudGuard"]
        Gloss["GlossaryIndex"]
        Cache["TranslationCache"]
        Fit["OverlayLayout, LayoutPlanner"]
        Hist["HistoryStore"]
    end
    Read["OCRRouter: Vision, then Tesseract"]
    Engines["Engines: Apple, Hy-MT3, Claude"]

    Menu --> Flow & LiveC
    Flow --> Select
    Flow --> Coord
    LiveC --> Session
    Model --> Coord & Session
    Coord --> Read & Group & Lang & Gloss & Cache & Route
    Session --> Read & Group & Lang & Gloss & Cache & Route
    Route --> Engines
    Flow --> Overlay --> Fit
    Flow --> Hist
```

| Component | Responsibility | Must not |
|---|---|---|
| `TranslationController` | From a shortcut to the overlay, and everything its buttons do | Know which engine is used |
| `TranslationCoordinator` | Runs one job: read, group, find languages, translate. Ends it when a new one starts | Draw, or capture by itself |
| `LiveSession` | The same for one area that keeps changing | Have a cloud engine |
| `BlockGrouper` | Turns lines into paragraphs, labels and columns | Read pictures |
| `LanguageResolver` | Picks a source language for each block | Translate |
| `TranslationCache` | Avoids translating the same text twice. 2,000 entries, in memory only | Write to disk |
| `GlossaryIndex` | Finds the user's own terms in a text, and answers whole blocks | Change a sentence after it was translated |
| `HistoryStore` | The only type that writes screen text to the disk, and only while the history is on | Keep text in memory, or see pictures |
| `OCRRouter` | Reads with Vision, then with Tesseract where Vision failed or can't be trusted | Run models that no ticked language needs |
| `EngineRouter` | The first engine, in the user's order, that supports the pair | Move to a less private engine |
| `CloudGuard` | Keeps a whole capture on the Mac when a listed app, a notification, a widget or an unknown window is in it | Guess in favour of sending |
| `CloudRules` | Holds what the user allows at this moment. Every request looks at it right before it leaves, and a running one ends when it forbids it | Keep the settings a capture started with |
| `LayoutPlanner` | Works out font size, weight, alignment, colour and box for each translation | Draw |
| `LlamaEngine` | Writes the prompts, checks the answers, tries again once | Know how the model runs, or use the network |
| `CloudAccess` | Hands a finished request to the gateway. The only user of `CloudGateway` | See text before secrets were taken out |
| `Downloader`, `CloudGateway` | Every HTTP request, against fixed lists | Be bypassed (checked in CI) |

## One translation, start to finish

```mermaid
sequenceDiagram
    actor User
    participant Flow as TranslationController
    participant Capture
    participant Coord as Coordinator
    participant OCR as OCRRouter
    participant Engine
    participant Overlay
    User->>Flow: Shortcut or menu
    Flow->>Flow: End the job before, close its overlay
    Flow->>Capture: Take a picture of all displays
    Capture-->>Flow: Pictures, with the windows in them
    Flow->>User: Selector over the frozen picture
    User->>Flow: Drags an area, or picks a window
    Flow->>Overlay: Open, with the frozen picture
    Flow->>Coord: Start with the cut-out picture
    Coord->>OCR: Read
    OCR-->>Coord: Vision's lines
    Coord->>Coord: App rules, groups, languages, glossary
    Coord-->>Overlay: Blocks that wait
    Coord->>Coord: Cloud allowed? Then route, then cache
    Coord->>Engine: Blocks of one language pair
    loop As results arrive
        Engine-->>Coord: Block and its translation
        Coord-->>Overlay: Draw this block
    end
    opt A ticked language needs Tesseract
        OCR-->>Coord: Second batch: new and replaced lines
        Coord->>Engine: Only the blocks that changed
    end
    Coord-->>Flow: Finished
    Flow->>Flow: Into the history, if it is on
    User->>Overlay: Esc, click outside or scroll
    Overlay->>Coord: Forget pictures and text
```

*Translate Last Area Again* has no selector either: `TranslationController` keeps the place of the last choice (`LastArea`), captures anew and cuts the same place out. The display shortcut has no selector, and the window shortcut captures one window. A change of target or source language, and a finished download of a translation language, translate the text that was read before again. A new *reading* language reads the picture again.

## Live mode

```mermaid
flowchart LR
    S["SCStream, one area,<br/>our own windows left out"] -->|"at most 4 a second,<br/>more when a window moved"| C{"Pixels look<br/>different?"}
    C -- No --> S
    C -- Yes --> W["Wait until it is quiet,<br/>or long enough"]
    W --> R["Read only the parts<br/>that changed"]
    R --> M["LiveText: same line as before?<br/>Then keep its words and block"]
    M --> T["Glossary, cache,<br/>engine on the Mac"]
    T --> D["Draw finished blocks<br/>in a click-through panel"]
```

- `LiveController` owns the area, the badge and the reasons to pause: the user, a sleeping display, a locked screen, another user. Pausing ends the capture and forgets the picture and the text.
- Capture starts only after our panels are on the screen, so that macOS can leave them out. When it can't, the stream throws and nothing is captured.
- With nothing due, no timer runs. While nothing on the screen changes, the app took 0.09% of a processor core on GitHub's hosted Mac.
- The app gives `LiveSession` a router without the cloud engine, and `LiveSession` removes one if it gets it.
- The cache is shared with one-shot translations. The history is not used.

The rules for settling, matching lines and flicker are in the [technical design](06-technical-design.md#live-mode).

## Choosing the reader

```mermaid
flowchart TD
    P["Picture"] --> V["Vision reads all of it"]
    P --> L["LineFinder: where are lines?"]
    V --> Q{"A ticked language that<br/>Vision doesn't know?"}
    Q -- No --> G["Use Vision's lines"]
    Q -- "Yes, data is here" --> X["Lines Vision missed,<br/>wasn't sure of, or can't be trusted with"]
    L --> X
    X --> T["Tesseract, line by line:<br/>the language's model and the English one"]
    T --> K["Merge the words, keep only<br/>what is sure enough"]
    K --> G
    Q -- "Yes, data is missing" --> H{"Several lines<br/>still unread?"}
    H -- Yes --> O["Offer the download"]
    H -- No --> G
```

The first results of Tesseract are sent after 2 seconds, and what isn't read after 15 seconds stays unread (both are start values). If more lines stay unread than were read, and no ticked language explains it, the overlay offers *Add a Language*.

## Choosing the engine

```mermaid
flowchart TD
    B["Blocks of one language pair"] --> C0{"Cloud engine on<br/>and selected?"}
    C0 -- No --> L["The Mac's engines"]
    C0 -- Yes --> C1{"CloudGuard: a listed app, a notification,<br/>a widget or an unknown window in the<br/>picture, or Translate on This Mac?"}
    C1 -- Yes --> L
    C1 -- No --> CL["Claude"]
    L --> O{"Order"}
    O -- "Automatic" --> A["Apple, then Hy-MT3.<br/>For Chinese, Hy-MT3 first if it is ready"]
    O -- "AI for everything" --> HF["Hy-MT3, then Apple"]
    A & HF --> R{"First engine that<br/>supports the pair"}
    R -- Ready --> E["Translate"]
    R -- "Needs a download" --> D["Offer it. If the other engine<br/>is ready: Use it now, for this capture"]
    R -- None --> N["Say that the pair isn't possible"]
```

An engine that lacks only a download still comes first ([D15](#changes-made-after-review)): skipping it would change the engine without telling anyone. A failure of Claude never leads to another engine by itself.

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
        Shot[Picture of the screen] --> Text[Recognised text]
        Text --> AppleT[Apple Translation]
        Text --> HyT[Hy-MT3 in the helper]
        Text --> CG{"CloudGuard"}
        CG --> Red["Redactor takes out emails, keys,<br/>phone, card and account numbers"]
        Red --> Rules{"CloudRules: still<br/>allowed right now?"}
    end
    Rules -. "only if turned on and selected" .-> CloudT["api.anthropic.com"]
```

### Network requests the app can ever make

| What | To | When | What goes out |
|---|---|---|---|
| AI model | `huggingface.co`, which may pass on to `*.hf.co` or `*.huggingface.co` | The user presses *Download* or *Resume* | The address of the file |
| Data for a reading language | `raw.githubusercontent.com` | The same | The address of the file, so also which language |
| Translation with Claude | `api.anthropic.com`, `POST /v1/messages` only | The cloud engine is on and selected, and the user translates or tries a key | The text of the capture without the secrets we find, matching glossary entries, both languages, the key |

- `Sources/Egress/EgressPolicy.swift` holds the hosts. A redirect can't add one. Every download has a fixed SHA-256 checksum.
- Three files of the app use `Egress`: `LocalAI.swift` and `ReadingLibrary.swift` for downloads, and `CloudAccess.swift` for Claude.
- Links open in the browser, and only when clicked: the source code and *Report a Problem* on `github.com`, and two pages on `platform.claude.com`. No link carries any data in its address.
- macOS downloads Apple's translation languages itself. Apple may collect our bundle ID and the language pair, never the text. [P]
- **There is no check for new versions**, no analytics and no crash upload.

## What is stored

| Data | Where | Rights and protection | How long |
|---|---|---|---|
| Picture of the screen | Memory of the app; single lines in the helper | | Until the overlay closes. In live mode until the next one |
| Text and translations | Memory | | Until the overlay closes, or live mode pauses or stops |
| Finished translations (cache) | Memory, up to 2,000 | | Until the app quits, or *Forget Now* |
| Place of the last area, for *Translate Last Area Again* | Memory. Numbers only, nothing that was there | | Until the app quits |
| Copied text | Clipboard, marked for this Mac only | Clipboard managers can see it | Until something else is copied |
| Settings, glossary, app rules, count of cloud use | App preferences, under the key `settings` | In the app's container | Until changed |
| The user's Claude key | Login keychain, service `app.overgloss.mac.claude` | Never synced. macOS lets the app read it by its signature | Until removed, which turns the engine off |
| History, only when on | `Application Support/Overgloss/History.noindex/history.jsonl` | Mode 0600, left out of backups and Spotlight, not encrypted by us | 1, 7, 30 or 90 days, at most 5 MB |
| AI models | `Application Support/Overgloss/Models` | Checked by SHA-256, left out of backups | Until removed |
| Reading languages | `Application Support/Overgloss/Reading` | The same | Until removed |
| Diagnostics | The macOS log (subsystem `app.overgloss.mac`), and the last 200 lines in memory | Counts, times and codes. The type has no room for text | macOS decides, usually some days |
| Text sent to Claude | At Anthropic | | Up to 30 days. Only with Haiku 5.5 and a special agreement less. Longer by law, up to 2 years when flagged |

`Application Support` is the one in the app's container: `~/Library/Containers/app.overgloss.mac/Data/Library/Application Support`. macOS may move any memory to its swap file. We can't prevent that. The [setup guide](11-setup.md#remove-everything) says how to delete all of it.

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
| Fake new version | The app never looks for, loads or installs a new version. Each disk image has a checksum and GitHub's signed statement of which commit it was built from. A certificate, if the owner uses one, never leaves their Mac |
| The key leaks through logs, errors or settings | A key type that prints as `<redacted>`, has no parts to look into and can't be encoded, plus tests. Error texts of the service are never shown or logged |
| Somebody reads the history file | Off by default, a file only this user can read, inside the app's container, expiry, text only. The settings say that passwords can't be recognised. **What remains**: anyone who can use the account can read it; it is not encrypted, because the key would have to lie beside it |
| A bug writes screen text while the history is off | One type writes, it checks the switch with every entry, and tests look for the file and for writing code anywhere else |
| A voice sends the text somewhere | Only Apple's own voices. Apple allows speech extensions of other apps no network, but the text would still pass through somebody else's code |
| Another app reads our overlay | Not preventable: anything with screen permission sees the screen |

## Concurrency

| Who | Runs on | Guards |
|---|---|---|
| Windows, menu, overlay, `AppModel` | The main actor | Everything the user sees |
| `TranslationCoordinator` | An actor of its own | The current job. Each has a number, and results of an older number are dropped |
| `LiveSession` | An actor | The text of the live area. Its `age` goes up when everything is forgotten, so a late reading knows that it is late |
| `TranslationCache`, `ModelSession`, `ReadingSession`, `AppleSessions` | Actors | The cache, the helper's model, the reading data, Apple's sessions |
| `HistoryStore` | A lock, called away from the main thread | The file, also against a second copy of the app |
| `ModelHost` in the helper | One queue | One request to the model at a time |
| `ReadingHost` in the helper | Up to four threads | Lines are read at the same time, also while the model writes |

**Cancelling.** Closing the overlay cancels the job's task. That ends the streams of the reader and of the engine: Vision and Apple stop when they next look, the helper is told and stops at its next word, and a request to Claude is closed. The coordinator doesn't wait for any of them, because a late result has an old number.

**Time limits.** An engine that gives no sign of life for 60 seconds counts as failed. The helper is ended when it says nothing for 60 seconds, or needs more than 120 seconds to load a model.

## When something fails

- Every problem is an `OverglossError`. It has a sentence for the user, at most one suggested action, and a code for the log. It never holds the text of another error, because that could quote the screen.
- **One block fails:** the original stays, the others are shown, and the toolbar says so.
- **A whole step fails:** the message is shown with its action. The [app flow](05-app-flow.md#when-something-goes-wrong) lists all of them.
- **The helper crashes:** macOS starts a new one, and the request is repeated once. A second crash is probably caused by this text, so it counts as failed.
- **Little memory:** at a warning the helper frees the model after 5 seconds without work. In an emergency it stops and frees it at once, and the app offers the smaller model if it has one.
- **Apple Translation fails for one text of a batch:** the rest are tried one at a time.
- **Claude fails:** the reason is shown, always with *Translate on This Mac*.

## How to add an engine, or a language

**A translation engine**

1. Make a target that imports `OverglossCore`, with a type that follows `TranslationEngine`: its ID, `privacy`, a `version` that changes when results may change, `support` and `translate`.
2. Run `EngineContract` from `OverglossTestSupport` against it. It holds the rules every engine follows, such as leaving out a block that fails, and stopping when nobody listens.
3. Add its ID and name to `EngineID`, and put it into the order in `AppModel`.
4. If it needs the network: it may only *write* requests. Sending goes through `Egress`, with a policy of its own, a line in `scripts/check-network.sh`, a row in [PRIVACY.md](../PRIVACY.md) and in the table above, consent before it can be turned on, and `privacy` set to `.cloud`. Live mode must not get it.

**A language to translate**

- Apple's languages are asked from macOS while the app runs, so a new one appears by itself.
- For the local AI, add the code and the name the model knows to `HyLanguages.swift`.
- Check that its letters have room: `OverlayText.extraRoom` and the test "what is drawn stays inside what was measured".

**A language for the interface**

1. Copy the table in `Korean.swift` in `OverglossCore`, translate the right side of each line, and add the language and its table to `InterfaceLanguage`. `{1}` and `{2}` are values, such as a name; they may change places.
2. Add its code to `CFBundleLocalizations` in `Resources/Info.plist`, add a folder such as `Resources/ko.lproj`, and name that folder in `scripts/build-app.sh` and the language in `scripts/check-dmg.sh`.
3. Let tests 164 and 167 go through the new table too: today they know only the Korean one. Test 164 says what is missing, but not whether two values changed places. Test 167 makes pictures of every window; look at them for text that is cut off.

New text in the code is written as `tr("Text with \(value)")`. Without it, or without a Korean line, test 164 or 165 fails.

**A language to read**

- Vision's languages are asked from macOS too.
- For Tesseract, add an entry to `ReadingCatalog.measured` with the file's size and checksum, sentences in `Tests/Fixtures/scripts.tsv` and `scripts-check.tsv`, and the script to `TextScript` if it is new. Measure it on drawn screens. It is offered only if it reaches a level. The steps are in [language support](09-language-support.md#adding-a-language).

## Privacy anyone can check

The app is open source so that its privacy claims can be tested, not just believed.

| What we publish | What it lets people check |
|---|---|
| All source code, and the exact commit of each release | What the app does |
| GitHub's signed statement about each disk image (`gh attestation verify`) | That this file was made by our workflow from that commit |
| Build steps that need only Xcode and a free certificate | They can run their own copy, and skip the Gatekeeper warning |
| `PRIVACY.md`: every request the app can make, and what is stored | Our promise, in plain words |
| The CI check that finds network code outside one folder | The promise is enforced |
| "Check it yourself" steps with a network monitor and Wi-Fi off | Translating works with no connection |
| `SECURITY.md` | How to report a problem privately |
| Exact versions, addresses and checksums of every model and library | Nothing was swapped |

- No analytics and no crash uploads, ever. *Report a Problem* shows a report to copy, and sends nothing.
- We don't promise that a self-built copy matches the released one byte for byte, because signatures differ.
- The issue template warns people **not to post pictures of private content**.
- A signing certificate is never in the repository, its secrets or CI.

## Building and releasing

```mermaid
flowchart LR
    Tag["Tag v0.9.0 on main"] --> Check["Check, on Linux:<br/>tag = VERSION, commit on main,<br/>notes and changelog exist"]
    Check --> Build["Build, on macOS:<br/>app, self-test, sandbox test,<br/>disk image, checks of the copy inside"]
    Build --> Pub["Publish, on Linux:<br/>attestation, draft release,<br/>upload, compare, publish"]
```

- `.github/workflows/release.yml` does this. Only the last job may write, and it runs none of our build scripts. Actions are pinned to full commit IDs, and there are no secrets.
- Everything that isn't a pushed tag is a dry run that ends before *Publish*.
- A run can be started again at any time. A draft left by an earlier run is replaced; a published release is never changed.
- The app built there has only an ad-hoc signature. What that means, and how the owner can sign with a certificate, is in the [platform notes](03-macos-platform.md#release-steps).

## Repository layout

```text
overgloss/
  README.md, PRIVACY.md, SECURITY.md, CHANGELOG.md, VERSION
  Package.swift           everything is a Swift package; there is no Xcode project
  Resources/              Info.plist files, entitlements, icon, licence texts
  scripts/                build and sign the app, disk image, certificate, checks
    deps/                 build llama.cpp and Tesseract from pinned sources
  Sources/                see the table of targets above
  Tests/
    CoreTests/            the rules; fast, run on Linux and macOS
    EgressTests/          downloads and the gateway, against a small server on this computer
    EngineCloudTests/     Claude's requests and answers, with a stand-in
    EngineContractTests/  the rules every engine follows
    EngineLlamaTests/     prompts and checks; the real model when it is there
    HelperTests/          the helper's work, and llama.cpp with a tiny model made by the test
    ReadingTests/         Tesseract, the line finder, the measurements in 22 languages
    MacTests/             need a Mac: real windows, keys, pictures, capture
    SubtitlePlayer/       a window with changing subtitles, for the tests of live mode
    Fixtures/             sentences and made-up screens
  docs/                   these pages, release notes, pictures of our own test windows
  tools/
    spikes/               the experiments of phase 0
    quality/              Python scripts for accuracy reports
  .github/                workflows and the issue template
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
| D15 | An Apple-supported pair waits for Apple's pack, even if Hy-MT3 is ready | Otherwise the default engine could be skipped without telling anyone. Chinese is the exception ([D73](#changes-made-after-090)) |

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

### Changes made after 0.9.0

| # | Decision | Why |
|---|---|---|
| D70 | A live translation goes as soon as the windows at its place change, not when the area is read next | The owner saw glitches on a real Mac when switching windows under a live area. Translations of one window stayed over the next, because reading takes a second or more. The list of windows is there with every frame. The price: a translation is away for a moment when its window is moved, and sometimes over a bright moving picture when a window comes or goes there |
| D71 | A changed list of windows alone removes nothing: the letters must be gone from the picture as well | macOS also lists windows nobody can see. A transparent one that comes and goes, or a window that is resized, would make every translation at its place blink, and with one that comes and goes all the time the text would never be translated |
| D72 | A live area belongs to its place on the screen, not to a window | The owner's choice, 25 December 2026. It translates whatever is there, so switching windows or moving one under it needs no new area. The other way, hiding while another window is in front and following the window when it moves, was not built |
| D73 | Chinese, from or into it, goes to Hy-MT3 as soon as its model is on the Mac | The owner's choice, 25 December 2026. Without the model, Apple translates Chinese as before. A selected cloud engine still comes first, and live mode still has none |
| D74 | A line that a window in front cuts off, which ends within half a letter of it, keeps its original | Half a sentence is translated wrongly, and the translation would grow over that window. The price: a whole line that happens to end right at that window stays as it is too |
| D75 | The last area is a place on the screen, kept only until the app quits | It works like a live area: whatever is there now is translated, also where a window was clicked. Only the place is remembered, never the picture or the text. When one of its displays went or changed, nobody knows what is there, so the selector opens instead of translating the wrong place |
| D76 | One shortcut starts, pauses and resumes the live area, and a second one stops it | Pausing is what people need most often, for example to see the original. One shortcut for everything would need a long press or a double press, which nobody finds |
| D77 | After an update, a new action gets its default shortcut only if the user didn't choose those keys for something else | What the user set up must go on working. The new action then has no shortcut until it gets one in Settings |
| D78 | The texts of the interface are translated by our own table in Core (`tr`, `Korean`), not by macOS's `.strings` files | A Linux test can then check in minutes that every text in the code has a Korean one with the same values, and that none is left over. macOS's lookup would also not work in our tests, where the main bundle isn't the app. The price: a translator edits a Swift file |
| D79 | The app follows macOS: its first language, or the one chosen for Overgloss in System Settings. There is no switch of our own | People look for it there, and every Mac app does it this way |
| D80 | Problem reports, logs and the name of the key in the keychain stay English | Whoever reads a report must understand it, and a renamed keychain item would be lost |

### Changes made for the release

| # | Decision | Why |
|---|---|---|
| D50 | The first release is 0.9.0, not 1.0 | Nobody had used it on a real Mac when it was made. 1.0 needs 10 to 20 testers over 14 days ([plan](08-implementation-plan.md#phase-4-release)) |
| D51 | Releases are built on GitHub from a tag, with an ad-hoc signature and a build attestation | Anyone can check which commit a file came from, and no secret is kept anywhere. The price: macOS forgets the Screen Recording permission with every update. A certificate would fix that, but whoever has it can make an app that inherits the permission, so it never goes to GitHub ([ways out](03-macos-platform.md#release-steps)) |
| D52 | No check for new versions | The app makes no request that nobody asked for. GitHub can tell people about releases |
| D53 | No Homebrew tap for now | It needs a repository of its own, and an update of it with every release. The official Homebrew refuses apps that aren't notarized |
| D54 | *Report a Problem* shows a report to copy, and opens a fixed page. Nothing is filled in for the user | An address with the report in it would send it to GitHub before the user has decided to |
| D55 | Korean lines break at spaces, by word joiners in what is drawn | macOS breaks between any two Korean letters by default, which reads badly. Its own setting still breaks next to brackets, and SwiftUI doesn't have it |

### D1: why not Vue and Tauri, given your stack?

It is a fair question, since a Vue interface would be faster for you to write. But nearly all the difficult work here (capture, OCR, translation, click-through overlays) is macOS API work. With Tauri you would still write that in Swift, then add a bridge and a web view on top. The remaining UI is one menu, one settings window and a setup flow.

Pick Tauri instead if Windows must ship soon after macOS, or if you would rather not maintain SwiftUI. Core, adapters and engines keep the same boundaries either way.

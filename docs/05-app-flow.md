# 5. App flow

## First run

```mermaid
flowchart TD
    A[Open app] --> B[Welcome: what it does, what stays on your Mac]
    B --> C[Choose target language]
    C --> D[Explain Screen Recording, then request it]
    D --> E{Granted?}
    E -- Yes --> G[Pick languages you often read]
    E -- No --> F[Show Settings button and steps]
    F --> R[Check again when the app regains focus]
    R --> E
    F --> P[Continue without: Apple's window picker]
    P --> G
    G --> H[Download what those languages need, with sizes shown]
    H --> I[Set the shortcut]
    I --> U[Ask about checking for new versions]
    U --> J[Try it on a sample image]
    J --> K[Done: lives in the menu bar]
```

- **Downloads depend on both the target and the languages read.** Someone who reads only English but translates into Bengali still needs the AI model.
- Reading and translating are checked separately. A language may need Apple's pack, a small reading model, the AI model, or a mix.
- Setup shows the AI model's row when Apple lacks the target or a language the user reads, or when the user prefers the AI. The size stands beside the button.
- Large downloads continue in the background, and setup can finish without them. The sample then uses a language that is ready, or waits and offers itself when the download ends.
- Setup asks once whether the app may check for new versions. *Not in phase 1, which has no network code; the question comes with the check in phase 4.*
- *Continue without:* someone who skips the permission can finish setup and try the sample. *Pick a Window…* in the menu then opens Apple's own picker. Apple says that needs no permission; it still has to be tried ([platform notes](03-macos-platform.md#the-screen-recording-permission)).
- Every step can be skipped and reopened from Settings.
- macOS may ask to quit and reopen the app after permission is granted. Setup resumes at the same step.
- The sample image makes the first success independent of what is on screen.

## Everyday use

### Translate an area

1. Press the shortcut (suggested `⌃⌥T`, changeable). The screen freezes and dims.
2. Drag over the text. `Esc` cancels. `Return` takes the whole display. With the keyboard, an arrow key places an area, arrows move it, `⇧` with arrows resizes it (add `⌥` for single points) and `Return` translates it. `Space` switches to picking a window and back.
3. Blocks show a light shimmer, then the translation, in reading order.
4. A small toolbar shows: *Japanese to English*, *Hy-MT3 · On-device* (the engine's name), show the original, side panel, copy (`⌘C`, or `⇧⌘C` for the original), change language, rules for this app, close.
5. Close with `Esc`, a click outside, or by scrolling or switching apps or Spaces. After translating a whole display, any click outside the toolbar closes it.

The overlay keeps the frozen picture under the translations. A menu that was open when the shortcut was pressed has closed by then, and the translations would otherwise float over something else.

### Translate the display

A second shortcut (suggested `⌃⌥F`) skips the selection. It uses the display under the pointer. The Dock is left out: its icons aren't text to read.

The local AI writes word by word, and the overlay shows the words as they come.

### Translate one window

- A third shortcut (suggested `⌃⌥W`), or *Translate Window* in the menu, takes the front window of the app you are in.
- Or press `Space` in the area selector. The window under the pointer is tinted; a click translates it. With the keyboard, arrows or `Tab` go through the windows, front first, and `Return` translates.
- A window behind others is shown whole, over whatever covers it.

### Read the original again

Hold `⌥` to hide all translations. Release to bring them back. `⌥` counts only when no other modifier is held, and after the shortcut's own `⌥` was let go. The eye in the toolbar does the same with a click, and stays.

### Side panel

A list with every translation and its original, in reading order. It opens

- by itself, when a translation has no room on the screen even at 9 pt,
- with its toolbar button or `⌘F`,
- always, if you choose *In a side panel* in settings, for everything or for one app. The screen then keeps showing the original.

`⌘F` goes to the search field. It searches both languages and ignores case, accents and full-width forms. `↓` or `Tab` leads from there into the rows. Arrow keys move through them, `⇧` and `⌘` choose several, and the chosen blocks get a frame on the screen. `⌘C` copies the chosen rows, else the ones the search found, else everything; while text in the search field is marked, it copies that. The first `Esc` clears the search, the next closes the overlay. While an input method composes a word, `Esc` and `↓` belong to it.

### Read aloud

The speaker button in the toolbar and in the side panel reads the translation; its menu also offers the original. `⌘R` reads the translation and `⇧⌘R` the original. In the side panel, chosen or found rows are read, as with copying. A right click on one block, on the screen or in the list, reads only that one.

While it reads, the button is a stop button. It, `⌘R` or the first `Esc` stops. So does closing the overlay, changing the language, or opening a download window.

### Always for this app

The window button in the toolbar names the app under the translated area and remembers for it:

- the **source language**. It counts only for text in a script that language uses, so a Korean name in a Japanese app stays Korean. A correction in the toolbar still wins.
- **where translations are shown**
- **keep out of history**: translated, but not saved. Shown while the history is on. It also takes the current translation out again.
- **never translate this app**. Its text is dropped before grouping and never reaches an engine, also when it is part of a larger area. With the window shortcut nothing is captured at all.

Only the app's bundle identifier and these choices are saved. Settings, Overlay lists the rules and removes them.

### Wrong language detected

Open the languages menu in the toolbar. *Translate from* sets one language for everything, or goes back to *Detect Automatically*. *Korean is wrong* changes only the blocks taken for Korean. Only the affected blocks are translated again. The choice lasts for this capture. For longer, use *Always for this app*.

### Glossary

Settings, *Glossary* lists the user's own translations. Each entry has a term, its translation or *Keep as it is*, and one target language or every language. *Also use inside sentences* can be turned off for words with several meanings, such as "run". *Import…* adds the rows of a CSV or TSV file; *Export* writes one. A toolbar that names *Your Glossary* shows that an entry was used for a whole block.

The page says what to expect: Apple Translation uses an entry only when it is the whole text, such as a button. The local AI also uses it inside sentences, most of the time.

### History

Off until it is turned on in Settings, *Privacy*. Then the menu has *History…*, a window with every translation, newest first. It searches both languages, copies, and deletes one entry or all. Turning the history off asks *Delete All* or *Keep Until It Expires*. The menu entry stays for as long as there is something to show. Live areas are never saved.

### Live mode

1. Choose *Live Area…* in the menu, then drag over subtitles or a chat. `Space` and a click take a window's place instead, and `Return` without a selection the whole display. The area stays where it is when the window moves.
2. A thin border marks the area. Clicks and keys go to the app below. The menu bar icon is filled.
3. New text is translated once it stops changing. Until then the original shows, without a shimmer. Only finished translations appear, never half-written ones, because each new word would be a flicker.
4. A translation stays exactly as it is until its text changes. When the text moves, as in a chat, the translation moves along. There is one exception: a long translation that had grown over a free place is laid out again when text appears there.
5. The badge beside the area names the languages, or says that it waits for text, translates, or finds nothing to translate. Its buttons, and two items in the menu, pause and stop. Pausing ends the capture, removes the translations and forgets the text. Live mode also pauses while the display sleeps, the screen is locked or another user is active, and goes on by itself afterwards, unless the user had paused it.
6. It stops when the display changes or goes away, when the user ends the capture in the menu bar, and with *Forget Now* in Settings.

One area at a time. An area across two displays keeps the part on the display that has more of it. A one-shot translation can be made meanwhile; its overlay is on top.

What differs from a one-shot translation:

- There is no shortcut, and holding `⌥` does nothing: a panel that lets clicks through gets no keys.
- Unread text brings no hint to add a language. A missing download for a ticked language is offered in the badge.
- The glossary counts, and an entry changed meanwhile counts at once. Nothing goes into the history.
- The cloud engine is never used, also while it is on.
- *Never translate this app* and an app's source language count. *In a side panel* doesn't.
- The badge shows a problem only when nothing can be translated, or when a language or the AI model is missing. An area without text is not a problem, and nor is a black one, because the bars beside a film are black too.

## States of one job

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Capturing: any shortcut
    Capturing --> Selecting: area shortcut
    Capturing --> Recognising: display shortcut
    Selecting --> Idle: Esc
    Selecting --> Recognising: area chosen
    Recognising --> Translating: text found
    Recognising --> Empty: no text
    Translating --> Showing: first block ready
    Showing --> Complete: all blocks done
    Translating --> Failed: engine error
    Showing --> Partial: some blocks failed
    Capturing --> Failed: capture error
    Complete --> Idle: dismissed
    Partial --> Idle: dismissed
    Empty --> Idle: dismissed
    Failed --> Idle: dismissed
    Partial --> Translating: retry
    Failed --> Capturing: retry
```

A new shortcut press in any state cancels the current job and starts again.

## When something goes wrong

| Situation | Message | Action offered |
|---|---|---|
| No permission | "Overgloss needs Screen Recording to read this area." | Open Settings; *Pick a Window…* |
| No text found | "No text found here." | Try again |
| Only the desktop is open (window shortcut) | "There’s no open window to translate." | Try again |
| The app has the rule "never" | "You chose never to translate this app." | Change, which opens the rules |
| All black | "This content is protected and can't be captured." | None |
| Already in the target language | "This is already in English." | Change target |
| Language pack missing | "Japanese isn't downloaded yet." | Download; *Use local AI now* if it is ready |
| Apple lacks the language, AI model installed | None: the local AI is used and the toolbar says so | |
| Apple lacks the language, AI model missing | "English to Bengali needs the AI model (1.9 GB)." | Download: a window with the progress. The translation follows by itself |
| Reading language missing | "To read Bengali, Overgloss needs a small download (15 MB)." | Download |
| Text in no language that is set up | "This text is in a language Overgloss isn’t set up to read." | Add a Language, which opens the settings |
| No voice for the language | "This Mac has no voice for Nepali. To look for one, open System Settings, Accessibility, Read & Speak, and click ⓘ next to “System voice”." The rest is read | None |
| The history file can't be changed | "The history couldn’t be changed. Check that the disk isn’t full, then try again.", in its window and in Settings | None |
| Imported file isn't a list of terms | What is wrong with it, or how many rows were added, replaced and skipped | None |
| Low memory, a smaller model exists | "Not enough free memory for this AI model." | Use the smaller model |
| Low memory, already the smallest | "Not enough free memory. Close some apps and try again." | Try again |
| Not enough disk space | "The AI model needs 5.6 GB of free space. You have 3.1 GB." That is what is missing, and 500 MB to spare | Try again |
| Download interrupted | "Download paused at 40%", and "The download was interrupted. Check your connection, then resume." | Resume, or delete |
| Two copies of the app download the same model | "Another copy of Overgloss is downloading this file." | Try again |
| Downloaded file is wrong | "The downloaded file was damaged and has been deleted. Try again." | Try again |
| The AI crashed, or its answer failed the checks twice | "The translation failed." for those blocks; the rest is shown | Try again |
| No engine can read this language | "Overgloss can translate into this language but can't read it yet." | None |
| Cloud: offline | "You’re offline, so Claude can’t be reached." | Translate on This Mac |
| Cloud: key rejected (401) | "Your Claude key was rejected. It may have been deleted or have expired." | Open Settings |
| Cloud: key without the right (403), or without the model (404) | "Your Claude key isn’t allowed to do this. Check its rights in the Claude Console." | Open Settings |
| Cloud: refused request with Opus 5.6 (400) | "Anthropic didn’t accept this. With zero data retention, Claude Opus 5.6 isn’t available, but Claude Haiku 5.5 is. …" | Use Haiku 5.5 |
| Cloud: no credit, or a spending limit | "Your Claude account has reached its spending limit. You can change it in the Claude Console." | Translate on This Mac |
| Cloud: rate limit (429) | "Too many requests to Claude. Try again in 20 s." | Try Again |
| Cloud: busy (529), broken (5xx), too slow | "Claude is very busy right now. Try again in a minute." | Try Again |
| Cloud: declined | "Claude declined to translate this text." | Translate on This Mac |
| Cloud: cut off | "Claude’s answer was cut off. Choose a smaller area." | Translate on This Mac |
| Cloud: an answer that fails our checks | "A part of Claude’s answer looked wrong, so the original is shown." | Try Again |
| Cloud: more than 10,000 characters | "This is too much text for one request (more than 10,000 characters). Nothing was sent. Choose a smaller area." | Translate on This Mac |
| Cloud: macOS doesn't give us the key | "macOS didn’t let Overgloss read your Claude key. Try again and choose Allow, or enter the key again." | Try Again |
| Cloud: turned off, another model, or the app put on the list before the text left | "The cloud settings changed, so this wasn’t sent." | Try Again |
| Cloud: the same while Claude was answering | "The cloud settings changed, so this was stopped. Text that was already sent can’t be called back." | Try Again |

Every cloud failure also offers *Translate on This Mac*, which then counts until the overlay closes. Nothing happens by itself, and no failure switches to another provider or model.

## Turning on the cloud engine

1. Settings, *Engines*, *Cloud engine*, *Set Up…*. A sheet states what is sent (the text, never the picture), to whom, how long Anthropic keeps it, what it costs and what stays on the Mac, with a link to Anthropic's own page. What it says about keeping text changes with the chosen model.
2. Choose the model: Claude Opus 5.6, or Claude Haiku 5.5, which is cheaper.
3. Paste a key and tick *I want the text of areas I translate to be sent to Anthropic*. Without both, the button stays off.
4. *Test Key and Turn On* sends one fixed test sentence, never screen content. Only a key that works is saved. The sheet shows the translated sentence.

While it is on:

- The menu bar icon has a small cloud, and the menu has *Send Text to Claude*, which switches to the Mac's own engines and back. They are used in the order chosen before: *Local AI for everything* stays that, also for live areas while the cloud is on.
- The toolbar shows a **cloud badge**: *Claude · Sent to Anthropic*.
- When a window of a listed app is in the area, all of it is translated on the Mac, and the toolbar says why: "Messages is in this area, so nothing was sent to the cloud. This was done on your Mac." *Never Send to the Cloud* in the toolbar's app menu adds an app. A notification or a widget in the area does the same: "A notification or a widget is in this area, …"
- Turning it off, choosing another model or adding an app counts at once, also for a capture that is just being read. What Claude is answering at that moment is ended; only a change of model lets it finish.
- A live area is never sent. It uses the Mac's own engines, and Settings says so.
- Settings, *Engines* shows the model, how much was sent this month with an estimate of the cost, and the list of apps. *Remove and Turn Off…* deletes the key.

## Settings

| Section | Contents |
|---|---|
| General | Start at login, new-version check, app language |
| Languages | Target, languages I read, support level of each, downloads, per-app choices |
| Engines | Automatic (Apple, or local AI where Apple lacks the pair) or AI for everything. For each model: download, pause, resume, remove, size, speed on this Mac, and which one is used. The [cloud engine](#turning-on-the-cloud-engine): set up, model, key, what was sent this month, apps never sent |
| Glossary | The user's own translations: search, add, edit, remove, import, export |
| Overlay | In place or side panel; the rules for single apps, each with *Remove* |
| Shortcuts | Area, display, window |
| Privacy | What stays on the Mac, forget what is in memory; history: on or off, days, show, delete all |
| About | Version, licences, copy diagnostics (shown before copying) |

## Accessibility

- Overlay text can be read by VoiceOver, block by block in reading order: the translation, then the original.
- Contrast of at least 4.5:1 is enforced when picking overlay colours. With Increase Contrast it is 7:1, or the best the background allows, and panels get a clear border.
- Reduce Motion replaces the shimmer with a static tint. Nothing else moves.
- Reduce Transparency gives the toolbar, the side panel and the hints a solid background.
- Every action works from the keyboard; area and window selection also take arrow keys, and `Tab` reaches the toolbar and the side panel.

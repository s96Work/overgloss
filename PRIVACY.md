# Privacy

Overgloss reads and translates text on your Mac, with Apple's tools or a local AI model. It doesn't send your screen, your text or your translations anywhere, **unless you turn on the [cloud engine](#the-cloud-engine)**, which is off. Pictures of your screen never leave the Mac, whatever you turn on. It keeps nothing you translate on the disk, unless you turn the history on.

## What the app can see

macOS asks you to allow **Screen Recording**. Overgloss uses it only when you press a shortcut or choose a command in its menu. It takes one picture of your displays, reads the text in the part you choose, and stops. It asks for no other permission.

**Live Area** is the one exception. It takes a picture of the area you choose up to four times a second, for as long as it is on. The area has a border, the menu bar icon is filled, and macOS shows that the screen is being captured. Only the newest pictures are in memory, and each one is dropped when the next comes. No video is ever recorded. It stops when you say so, and pauses while the display sleeps or the screen is locked.

## What is kept, and for how long

| Data | Where | How long |
|---|---|---|
| The picture of your screen | Memory | Until you close the translation. In a live area until the next picture, or until you pause or stop |
| The text and its translation | Memory | Until you close the translation, or pause or stop the live area |
| In a live area: the last 200 lines that went away, to recognise them when they come back | Memory | Until you pause or stop |
| Finished translations, so the same text isn't translated twice | Memory | Until you quit, or press *Forget Now* in Settings |
| Text you copy | The clipboard, marked so that it isn't sent to your other devices | Until you copy something else. Clipboard managers can see it |
| Your settings: languages, shortcuts, engine, setup progress, how fast an AI model ran here | The app's preferences | Until you change them |
| Your glossary, which you type or import yourself | The app's preferences | Until you remove the entries |
| **History, only if you turn it on**: the text, its translation, both languages and the time | A file in the app's own folder | 1, 7, 30 or 90 days, as you choose, or until you delete it. Sooner if the file grows past 5 MB: then the oldest go |
| **Your Claude key, only if you add one** | The login keychain of this Mac. It isn't synced, but it is in backups of your Mac, encrypted | Until you remove it in Settings, *Engines*, which also turns the engine off |
| How many requests and characters went to Claude this month | The app's preferences. Numbers only | Until the next month |
| AI models you downloaded | The app's own folder, left out of backups | Until you remove them in Settings, *Engines* |
| Reading languages you downloaded | The same | Until you remove them in Settings, *Languages* |
| Diagnostics: times, counts and error codes | The macOS log, and memory | macOS decides, usually some days |

Apart from the history, nothing on your screen, no text and no translation is ever written to a file or to a log. macOS itself can move any app's memory to its swap file, and it writes its own crash reports. We can't prevent either.

## The history

It is **off** until you turn it on in Settings, *Privacy*. Until then, no history file exists.

- It holds text only. Pictures and live areas are never saved, nor the name of the app you were in.
- It holds the text and translation of **everything you translate**. Overgloss can't recognise passwords, private windows or confidential messages: if you translate one, it is saved too. To leave an app out, use the window button in the toolbar and choose *Keep Out of History* or *Never Translate This App*. This takes out the translation on the screen too, but not earlier ones.
- The file is not encrypted by Overgloss. Other user accounts can't open it, except an administrator's. macOS asks before another app may look into the folder, and it is left out of Time Machine backups and Spotlight. Someone who can use your account can read it.
- Entries are deleted when they reach the age you chose: when the app starts, and every 15 minutes while it runs. While the app isn't running, nothing is deleted.
- You can search, copy and delete entries in the *History* window. Turning the history off stops it at once, and asks whether to delete what is there. What you keep still expires.
- Deleting removes the file or the entry from it. As with any file, special tools may still find traces on the disk, and copies that other software made are not affected.

## The cloud engine

Overgloss can translate with Claude, a cloud service of the company Anthropic, using **your own key and your own account there**. It is **off** until you read what it does, agree, and enter a key. The app is complete without it.

**What is sent**, each time you translate an area while it is on:

- the text that was read in the area, with secrets taken out as described below;
- the glossary entries that are in that text;
- the language of the text and the language you want.

The key goes along, as proof that you may use the service. After an update, macOS may ask you whether the new version of Overgloss may read it from the keychain. When you enter a key, the app sends one fixed sentence to try it: "Save your changes before closing."

**What is never sent:** pictures, the history, and anything from a [live area](docs/05-app-flow.md#live-area). Overgloss doesn't say which app or window the text is from. The text itself can show it, when a name is written in the area.

**Who gets it:** only Anthropic, at `api.anthropic.com`, over an encrypted connection. We have no server and see nothing.

**How long they keep it**, according to [Anthropic's documentation](https://platform.claude.com/docs/en/manage-claude/api-and-data-retention) of December 2026:

- Claude Opus 5.6: up to 30 days. This can't be turned off for this model.
- Claude Haiku 5.5: count on up to 30 days too. The page says that text isn't kept by default, but also that an ordinary account has "standard data retention (30-day retention)". Only an organisation with a special agreement (zero data retention) can be sure of less.
- With both, text can be kept longer where the law requires it, and up to 2 years when their checks flag it as misuse.
- It isn't used to train models without your permission.

**What stays on the Mac anyway.** An area is translated on the Mac when a window of one of these apps is in it, even behind another window: password managers (always), Messages, and the apps you add in Settings, *Engines*. The same happens with a notification or a widget in the area, because it can show a message from any app, and when macOS doesn't tell us whose windows are there. The toolbar then says so. The list knows apps, not what they show: messages on a web page count as the browser, and messages of your iPhone in *iPhone Mirroring* as that app. Add those apps if you use them for private things.

**Turning it off counts at once.** So do another model, a new app on the list, and a removed key. Every request looks at your settings right before it leaves, and one that is out already is ended. Text that was sent before that can't be called back.

**Secrets in the text.** Email addresses, phone and card numbers, many bank account and identity numbers, private keys, common kinds of access keys, and passwords and codes written after a word such as "password:" are replaced by a number before sending, and put back into the answer on your Mac. **This can't find everything**: names and postal addresses never, and about a third of the secrets in our last test set got through. Many passwords look like any other text. Don't translate confidential things with the cloud engine on.

**You can always tell.** The menu bar icon has a small cloud for as long as the engine is on, and the toolbar says *Sent to Anthropic*. If Claude fails, nothing else happens until you choose *Translate on This Mac*. Overgloss never switches to the cloud by itself.

It costs money, which Anthropic charges to your account. Settings shows an estimate for the month.

## Reading aloud

Your Mac's own voices read the text, on the Mac. Overgloss uses only voices made by Apple. It never uses voices from other apps, although macOS offers them, and never asks for your Personal Voice. Anyone near you can hear what is read.

## Requests the app makes

Translating makes none, unless the cloud engine is on. There are three requests, and only you can start them:

| Request | When | To | What the other side sees |
|---|---|---|---|
| Download of an AI model | You press *Download* or *Resume* | `huggingface.co`, which passes it on to its file servers (`*.hf.co`, `*.huggingface.co`) | Your internet address, the time, the name "Overgloss", which file it is and, after a pause, where to go on |
| Download of a reading language, such as Bengali | The same | `raw.githubusercontent.com`, the file server of GitHub | The same, so also which language you read |
| Translation with Claude, **only if you turned the cloud engine on** | You translate an area, or try a key | `api.anthropic.com` | Your internet address, the time, your key, the name "Overgloss", and [the text](#the-cloud-engine) |

- The addresses are fixed in the app. It accepts no others, sends no cookies, and keeps a file only if its checksum is the one built into the app.
- The code for this is in one folder, `Sources/Egress`. Three files of the app call it: two that manage downloads and never see your text, and one that hands over a finished request to Claude. A test checks this on every change.
- The AI and the reader for these languages run in a **separate helper process that has no permission to use the network**. The app sends it the text, or a picture of one line, and gets the result back.

macOS downloads Apple's translation languages when you ask for them. Apple says that it may collect the app's identifier and the language pair, but not the text.

There are no analytics, accounts or automatic crash reports.

Overgloss doesn't look for new versions. A few links, such as *New Issue on GitHub* and *Get a key*, open a page in your browser when you click them. Their addresses are fixed and hold nothing about you or your screen.

## When you report a problem

*Report a Problem…* shows a text to copy: the versions of Overgloss and macOS, your Mac's chip and memory, and times, counts and codes of what the app did since it was opened. There is no text from your screen in it. The app doesn't send it. If you paste it into an issue on GitHub, everyone can read it there.

## Check it yourself

1. Turn Wi-Fi off. With the languages or the AI model downloaded, everything works.
2. Look at the helper's permissions: `codesign -d --entitlements - /Applications/Overgloss.app/Contents/XPCServices/app.overgloss.mac.helper.xpc`. The sandbox is on, and there is no `com.apple.security.network` entry. The app itself has one, `network.client`, for the downloads and the cloud engine.
3. Run `scripts/check-network.sh /Applications/Overgloss.app` from the source folder. It fails if there is network code outside `Sources/Egress`, or any in the helper. The same check runs on every change.
4. Watch the app with a network monitor while you translate. With the cloud engine off there is nothing to see.
5. If you never turned the history on, look for its folder: `ls ~/Library/Containers/app.overgloss.mac/Data/Library/Application\ Support/Overgloss/`. There is no `History.noindex`.
6. Settings, *About*, *Show Report…* shows everything the app has noted, each request included, with its size but never its content.

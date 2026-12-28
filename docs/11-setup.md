# 11. Setup guide

From the download to a complete removal, for version 0.10.0. Steps marked [T] were written from Apple's documentation or from the code, and nobody has tried them on a real Mac yet. If one is wrong, please [tell us](../.github/ISSUE_TEMPLATE/problem.md).

- [What you need](#what-you-need)
- [Which way to install](#which-way-to-install)
- [Way A: download it](#way-a-download-it)
- [Way B: build and sign it yourself](#way-b-build-and-sign-it-yourself)
- [First start](#first-start)
- [Languages](#languages)
- [The AI model](#the-ai-model)
- [Glossary and history](#glossary-and-history)
- [Claude, with your own key](#claude-with-your-own-key)
- [Updating](#updating)
- [Remove everything](#remove-everything)
- [Troubleshooting](#troubleshooting)

## What you need

| | |
|---|---|
| Mac | Apple silicon (M1 or later) |
| macOS | 26 or later. Tested on 26.7 only |
| Memory | 8 GB for the small AI model, 16 GB for the 7B. Without an AI model no special amount |
| Disk | The app, plus what you choose: Apple's languages, an AI model (1.9 GB or 5.1 GB), reading languages (at most 13.5 MB each) |
| For building only | Xcode 26 or later, and [CMake](https://cmake.org) |

No account is needed.

## Which way to install

| | A: download the disk image | B: build and sign it yourself |
|---|---|---|
| Effort | A few minutes | Longer once, then one command for each update |
| macOS warns at the first start | Yes, for each downloaded version | No [T] |
| Screen Recording permission after an update | **Lost. You allow it again** | Kept, if the same certificate signs it [T] |
| Good for | A quick look | Everyday use. **Recommended if you have Xcode** |

The reason is the signature. We have no paid Apple developer account, so the disk image has only an "ad-hoc" signature: it says that the app is complete, but not who made it. macOS then takes each new version for a new app. With your own certificate, each version you build has the same identity.

## Way A: download it

1. Download `Overgloss-0.10.0.dmg` and `Overgloss-0.10.0.dmg.sha256` from [Releases](https://github.com/s96Work/overgloss/releases).
2. Check the file, if you like:

   ```bash
   cd ~/Downloads
   shasum -a 256 -c Overgloss-0.10.0.dmg.sha256
   ```

   It should print `Overgloss-0.10.0.dmg: OK`. This shows that the download is complete. To check where it comes from, use GitHub's own tool, [gh](https://cli.github.com). It wants you to sign in to GitHub first (`gh auth login`):

   ```bash
   gh attestation verify Overgloss-0.10.0.dmg -R s96Work/overgloss
   ```

   It succeeds only if a workflow of our repository made exactly this file on GitHub, and it names that workflow. It should be `.github/workflows/release.yml@refs/tags/v0.9.0`.
3. Open the disk image and drag **Overgloss** onto **Applications**. Eject the disk image.
4. Open Overgloss from Applications. macOS says that it couldn't check the app. Close the message, and don't move the app to the Trash.
5. Open **System Settings**, **Privacy & Security**, scroll down to the message about Overgloss, and click **Open Anyway**. Confirm with your password or Touch ID, then click **Open**. ([Apple's page about this](https://support.apple.com/en-us/102445)) [T]

Do this only for an app you trust and whose file you have checked.

## Way B: build and sign it yourself

1. Install Xcode from the App Store and open it once. Install CMake, for example with `brew install cmake`.
2. Get the code of the release:

   ```bash
   git clone --branch v0.10.0 https://github.com/s96Work/overgloss.git
   cd overgloss
   ```

3. Make the certificate. **Once only**, and never on somebody else's Mac:

   ```bash
   scripts/make-signing-cert.sh
   ```

   It asks for a password for a backup file. The certificate is valid for 20 years and stays in your login keychain. Move the backup, `overgloss-signing.p12` on your desktop, to a disk that isn't connected all the time, and delete it from the desktop. Never put it on GitHub or in a cloud folder: with it, somebody could make an app that macOS takes for yours, with the permission to see your screen.
4. Build, sign and install:

   ```bash
   OVERGLOSS_IDENTITY="Overgloss Signing" scripts/build-app.sh
   cp -R dist/Overgloss.app /Applications/
   open /Applications/Overgloss.app
   ```

   The first build also builds llama.cpp and Tesseract, which takes a few minutes. When macOS asks whether `codesign` may use the key, choose **Always Allow**.

To see how it is signed: `codesign -dvv /Applications/Overgloss.app`. With your certificate there is a line `Authority=Overgloss Signing`. A disk image from us shows `Signature=adhoc`.

## First start

Overgloss has no Dock icon. Look for the speech bubble in the menu bar. If the menu bar is full, macOS may hide it; quit another menu bar app then.

The setup guide opens by itself. *Setup Guide…* in the menu opens it again.

![The step about the permission](images/setup-permission.jpg)

**The Screen Recording permission.** macOS lets no app see the screen without it.

1. In the guide, click **Allow Screen Recording…**. macOS shows a message with a button to System Settings.
2. In **System Settings**, **Privacy & Security**, **Screen & System Audio Recording**, turn on **Overgloss**. If it isn't in the list, click **+** and choose it in Applications.
3. If macOS wants to quit and reopen the app, let it. Or click **Quit and Reopen Overgloss** in the guide. The guide goes on at the same step.

macOS asks from time to time whether Overgloss may keep the permission. That is normal.

**The app's own language** is English, or Korean if that comes first on your Mac. To choose it for Overgloss alone: **System Settings**, **General**, **Language & Region**, **Applications** [T].

**Without the permission** you can still finish the guide and try the sample. *Pick a Window…* in the menu then uses Apple's own window picker [T].

## Languages

Two things need a language: **reading** the text and **translating** it. Setup, and Settings, *Languages*, *On this Mac*, list what your choice needs.

**Korean and English**, as an example:

1. Choose the language you want to read under *Translate into*, and tick the other one under *Languages I read*.
2. Under *On this Mac*, click **Download…** beside *Korean to English*. macOS shows its own sheet with the size. Click its download button. [T]
3. When the row says that it is ready, translating works without a connection. Reading Korean needs no download.

macOS shares its translation languages between apps. To see or delete them: System Settings, General, Language & Region, Translation Languages. [T]

**Languages that macOS can't read**, such as Bengali, Hindi (on macOS 26) or Hebrew, need a small file each, from 0.4 to 13.5 MB, and once the English one, 4.1 MB. Six are good: Hindi, Hebrew, Marathi, Kannada, Georgian and Armenian. The other 15 are marked *Beta* and make more mistakes, above all with numbers. The [measurements](09-language-support.md#what-we-measured) are in the docs.

Tick only what you really meet. Each ticked language of this kind can make reading slower.

## The AI model

Needed only for languages that Apple Translation doesn't have, such as Bengali, or if you choose *Local AI for everything*. Settings, *Engines* downloads, pauses and removes the models.

| Model | Download | Mac needs | Notes |
|---|---|---|---|
| Hy-MT3 1.8B | 1.9 GB | 8 GB of memory | Start with this one. The app then measures how fast it is here |
| Hy-MT3 7B | 5.1 GB | 16 GB | Translates better. Offered when this Mac is expected to be fast enough. Not tested in the app yet |
| Hy-MT3 30B | 19.5 GB | 32 GB | Listed only on Macs with enough memory, never suggested. Not tested in the app yet |

**On a Mac with 16 GB:** take the 1.8B first. If Settings then says that this Mac is fast enough for the 7B, try it with your usual apps open. A model is in memory only while it is used and for five minutes after. If memory is short, the app frees it and offers the smaller one.

The download needs 500 MB more free space than the model's size. It can be paused, and goes on where it stopped.

## Glossary and history

**Glossary.** Settings, *Glossary*. Add terms by hand or import a CSV or TSV file: term, translation, language code, one entry in each row. With Apple Translation an entry counts only when it is the whole text, such as a button.

**History.** Off. Settings, *Privacy*, *Keep a history of translations* turns it on. Read [what is stored](../PRIVACY.md#the-history) first: the file isn't encrypted, and Overgloss can't recognise passwords.

## Claude, with your own key

Optional. **It sends the text of what you translate to Anthropic and costs money.** Count on Anthropic keeping it for up to 30 days, with both models. It has never been tried with a real key.

1. Make a key in the [Claude Console](https://platform.claude.com/keys/api-keys), and set a spending limit there.
2. Settings, *Engines*, *Cloud engine*, **Set Up…**. Read the page, choose a model, paste the key, tick the box, and click **Test Key and Turn On**.
3. If macOS asks later whether Overgloss may use the key in your keychain, choose **Always Allow**. After an update of an ad-hoc signed copy it can ask again. [T]

To switch between Claude and the Mac's own engines, use *Send Text to Claude* in the menu. Turning it off counts at once. Areas with Messages, a password manager, a notification, a widget or an app on your list stay on the Mac. Emails, phone, card and many account numbers are replaced before sending, but [about a third got through in our last test](07-test-plan.md#redaction-measured), and names and postal addresses are never found.

The list knows apps, not what they show. Messages on a web page count as the browser, and messages in *iPhone Mirroring* as that app. Add those apps to the list if you use them for private things.

*Remove and Turn Off…* deletes the key from the Mac. Delete it in the Claude Console too.

## Updating

Overgloss doesn't look for new versions, because it makes no request that you didn't ask for. To hear about them, choose *Watch*, *Custom*, *Releases* on the [GitHub page](https://github.com/s96Work/overgloss).

**Downloaded copy (way A)**

1. Quit Overgloss, and replace it in Applications with the new version.
2. Open it as the first time, with **Open Anyway**. macOS may also say that the app differs from the version opened before. [T]
3. Allow Screen Recording again. If the switch looks on already but nothing works, macOS still has the old version in its list. Remove Overgloss there with **−** and add it again, or run:

   ```bash
   tccutil reset ScreenCapture app.overgloss.mac
   ```

**Your own build (way B)**

```bash
git fetch --tags
git checkout v<new version>
OVERGLOSS_IDENTITY="Overgloss Signing" scripts/build-app.sh
```

Quit Overgloss, delete the old copy in Applications, and copy `dist/Overgloss.app` there. The permission should stay. [T]

Settings, glossary, history and downloads stay in both ways.

**From A to B:** macOS sees a new app once, so allow Screen Recording again once.

## Remove everything

Do it in this order.

1. In Settings: *General*, turn off **Start at login**. *Engines*, **Remove and Turn Off…**, if you had set up Claude. This deletes the key.
2. Quit Overgloss, and move it from Applications to the Trash.
3. Delete its folders. In the Finder, *Go*, *Go to Folder…*, enter `~/Library/Containers` and move these to the Trash. The Finder may show the first as "Overgloss":

   | Folder | What is in it |
   |---|---|
   | `app.overgloss.mac` | Everything: settings and glossary, AI models, reading languages, history |
   | `app.overgloss.mac.helper` | The helper's own folder. It holds nothing of yours |

   In `~/Library/Application Scripts` macOS makes two empty folders with the same names. Delete them too.

4. Take back the permission:

   ```bash
   tccutil reset ScreenCapture app.overgloss.mac
   ```

5. If you skipped step 1 and had set up Claude: open **Keychain Access**, search for `Overgloss: Claude API key`, and delete it. Or run `security delete-generic-password -s app.overgloss.mac.claude`.
6. If you built it yourself and never want to build it again: delete **Overgloss Signing** in Keychain Access (the certificate and its key), the backup file, and the `overgloss` source folder. If you also ran the tests, delete `app.overgloss.tests.*` in `~/Library/Preferences` and `app.overgloss.probe.*` in the two folders of step 3.
7. Apple's translation languages belong to macOS and other apps use them too. Delete them in System Settings if you want to. [T]

Only this is left: lines in the macOS log with times and codes, which macOS deletes by itself.

The files inside the first folder, below `Data/Library`, if you want to look or to delete only a part:

| Path | What |
|---|---|
| `Preferences/app.overgloss.mac.plist` | Settings, glossary, rules for apps, how much went to Claude this month |
| `Application Support/Overgloss/Models` | AI models |
| `Application Support/Overgloss/Reading` | Reading languages |
| `Application Support/Overgloss/History.noindex` | The history. Only there if it was ever on |

## Troubleshooting

| Problem | Try |
|---|---|
| macOS says the app is damaged or can't be checked | Compare the [checksum](#way-a-download-it), then *Open Anyway* |
| Nothing happens after the shortcut | Another app may use the same keys. Change them in Settings, *Shortcuts*. Does *Translate Area* in the menu work? |
| "Overgloss needs Screen Recording", although it is on | See step 3 of [updating](#updating), then quit and reopen Overgloss |
| "No text found here." | Choose a larger area, or make the text larger. Very small, handwritten or decorated text may not be read |
| "This text is in a language Overgloss isn’t set up to read." | Tick the language in Settings, *Languages*, and download what it needs |
| Wrong language detected | The globe in the toolbar, *Translate from*. For one app for good: the window button, *Source Language* |
| "This content is protected" | The app or the film doesn't allow pictures of itself. Overgloss can't change that |
| Apple's language download doesn't start or fails | Check the connection, then *Try Again*. Or download it in System Settings, General, Language & Region, Translation Languages [T] |
| "Not enough free memory for this AI model." | Close some apps, or use the smaller model |
| The AI is slow | Settings, *Engines* shows its speed. Use the 1.8B, and *Automatic* instead of *Local AI for everything* |
| A translation is wrong | Hold `⌥` to see the original. A glossary entry fixes a term that comes again |
| Claude: a message about the key, credit or limits | The message names the reason. *Translate on This Mac* always works |
| A live area shows nothing | Text is translated once it stops changing. Text that changes faster can be missed |
| It crashed | Open **Console**, *Crash Reports*, and look for Overgloss. Read the report before you share it |

**Report a problem.** *Report a Problem…* in the menu shows a text with versions, times and codes. *Copy* it, click **New Issue on GitHub**, and paste it there. Issues are public: don't add pictures or text from your own screen. Report security problems as [SECURITY.md](../SECURITY.md) says.

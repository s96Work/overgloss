# Privacy

Overgloss reads and translates text on your Mac. It doesn't send your screen, your text or your translations anywhere.

## What the app can see

macOS asks you to allow **Screen Recording**. Overgloss uses it only when you press a shortcut or choose a command in its menu. It takes one picture of your displays, reads the text in the part you choose, and stops. It never records video. It asks for no other permission.

## What is kept, and for how long

| Data | Where | How long |
|---|---|---|
| The picture of your screen | Memory | Until you close the translation |
| The text and its translation | Memory | Until you close the translation |
| Finished translations, so the same text isn't translated twice | Memory | Until you quit, or press *Forget Now* in Settings |
| Text you copy | The clipboard, marked so that it isn't sent to your other devices | Until you copy something else. Clipboard managers can see it |
| Your settings: languages, shortcuts, setup progress | The app's preferences | Until you change them |
| Diagnostics: times, counts and error codes | The macOS log, and memory | macOS decides, usually some days |

Nothing on your screen, no text and no translation is ever written to a file or to a log. macOS itself can move any app's memory to its swap file, and it writes its own crash reports. We can't prevent either.

## Requests the app makes

**None.** This version contains no network code, and its sandbox has no permission to use the network.

macOS downloads Apple's translation languages when you ask for them. Apple says that it may collect the app's identifier and the language pair, but not the text.

There are no analytics, accounts or automatic crash reports.

A later version will be able to download other language models and look for a new version, only after you agree. This page will list each request first.

## Check it yourself

1. Turn Wi-Fi off. With the languages downloaded, everything works.
2. Run `codesign -d --entitlements - /Applications/Overgloss.app`. The sandbox is on, and there is no `com.apple.security.network` entry.
3. Run `scripts/check-network.sh /Applications/Overgloss.app` from the source folder. It fails if the source or the app contains network code. The same check runs on every change.
4. Watch the app with a network monitor while you translate.
5. Settings, *About*, *Diagnostics* shows everything the app has noted.

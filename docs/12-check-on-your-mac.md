# 12. Check it on your Mac

Overgloss 0.9.0 was built and tested on GitHub's hosted Macs. 0.9.1 was also used on one real Mac, for comics, live areas and switching windows. 0.10.0 ran only on hosted ones so far. The hosted ones have no real graphics processor, no Apple translation languages, one display at normal resolution, and nobody sitting in front of them. This list is what only a person at a real Mac can find out. It collects the "not checked" lists of the [plan](08-implementation-plan.md).

**How to use it.** Go from top to bottom. Part 1 is the most important: it takes the first evening. The others can wait, and you can stop after any item. For each one, write down *works*, or what happened instead.

**What to send back.** The number of the item and one sentence, in a new [*Test result*](https://github.com/s96Work/overgloss/issues/new?template=test-result.md) on GitHub. Issues are public. If something fails, add the text from *Report a Problem…*, which never holds text from your screen. If you add a picture, make it of a page without anything private. [Install it](11-setup.md) first, preferably with way B.

## Part 1: does it work at all?

| # | Do this | This should happen | Send back |
|---|---|---|---|
| 1 | Way A: download the disk image **in a browser**, install it and open it | macOS blocks it once. *Open Anyway* in System Settings opens it | The words macOS uses, if they differ from the [setup guide](11-setup.md#way-a-download-it) |
| 2 | Go through the setup guide up to the permission. Click *Don't Allow* first, press `⌃⌥T`, then allow it | Without it: a clear message with two buttons. After allowing it: the guide notices, at the latest after a reopen | Every step where you didn't know what to do |
| 3 | Without the permission: *Pick a Window…* in the menu | Apple's picker opens, and the window you choose is translated | Whether macOS asked for a permission all the same |
| 4 | In setup, download Apple's Korean to English, and English to Korean | macOS asks, shows the size, and the row says ready | Whether both directions came with one download |
| 5 | Translate a Korean web page into English with `⌃⌥T`, then an English dialog into Korean | The translation covers the text | How it looks, and anything that is unreadable or in the wrong place |
| 6 | In the source folder: `make test-mac` | It ends with `self-test passed`. Here Apple's own translations are tested for the first time. Test windows open and close by themselves, so don't use the Mac meanwhile | The last 30 lines, and lines with ✘. They come from our test sentences; read them before you send them |
| 7 | Way B: build with your certificate, allow Screen Recording, change nothing, build again and install that | **The permission is still there.** The details are in [S1](spikes/S1.md) | Yes or no. This decides how we recommend installing it |

## Part 2: everyday use

| # | Do this | This should happen | Send back |
|---|---|---|---|
| 8 | Use it for a day in real apps: browser, chat, PDF, a game, System Settings | Paragraphs stay together, buttons keep their place, nothing overlaps | The app and what went wrong |
| 9 | Rate 30 Korean translations in each direction, or ask someone who speaks both. For the local AI, a speaker of Bengali or another of its languages rates 30 ([S4](spikes/S4.md#still-open-for-the-owner)) | At least 24 of 30 are usable | The count, and the bad ones if they aren't private |
| 10 | Look at Korean text over several lines | Lines break between words | One example, if a word is broken although it would fit |
| 11 | Hold `⌥`, use the side panel (`⌘F`), copy (`⌘C`), and close with `Esc`, a click and scrolling | As in the [UI guide](10-ui-ux.md#keyboard) | Keys that do nothing, or that another app takes |
| 12 | Type Korean or Japanese with an input method into the search field of the side panel | `Esc` and `↓` belong to the input method while a word is being composed | What happened instead |
| 13 | Read a translation aloud with `⌘R`, in Korean and in English. Also after downloading a better voice in System Settings | You hear it, and `Esc` stops it | A language without a voice |
| 36 | Set Overgloss to Korean in System Settings, *General*, *Language & Region*, *Applications*, and open it again. A Korean speaker goes through setup, menu and settings | Everything is Korean, natural, and nothing is cut off | Each text that sounds wrong, and what it should be |

## Part 3: the local AI

| # | Do this | This should happen | Send back |
|---|---|---|---|
| 14 | Settings, *Engines*: download the 1.8B. Pause it, resume it, and turn Wi-Fi off and on in between | It goes on where it stopped and ends with *ready* | The tokens a second that Settings shows, and your chip |
| 15 | Turn Wi-Fi off. Translate an English page into Bengali | It works, and words appear while it is still writing | The time until the first words, cold and again |
| 16 | On 16 GB: does Settings suggest the 7B? Download it, and use it with your usual apps open | The Mac stays usable. If memory is short, the app says so | Tokens a second, and whether the Mac became slow |
| 17 | Download a reading language by hand, for example Hindi. Translate a page in it | The page is read. Beta languages make mistakes | A picture of a public page that is read badly |

## Part 4: displays and live area

| # | Do this | This should happen | Send back |
|---|---|---|---|
| 18 | A Retina display | Text is sharp and as large as the original | A picture, if it looks blurred or moved |
| 19 | Two displays with different resolutions: one area on each, one across both | Each part is translated where it is | Which arrangement goes wrong |
| 20 | A video in full screen with subtitles: `⌃⌥T`, then *Live Area…* | The overlay is over the video, and subtitles are translated as they change | The browser or player, and how late they come |
| 21 | A protected film (a streaming service) | It is black for us, so nothing is translated | What the app shows |
| 22 | A live area for an hour on battery | Nobody knows yet: this is a measurement | The battery level before and after, whether the fan runs, and *Overgloss* in Activity Monitor, *Energy* |
| 23 | With a live area on: `⌃⌥L` twice, close the lid, lock the screen, switch users, and end the capture in the menu bar | It pauses and goes on, after the lid, the lock and the switch by itself. Ended in the menu bar, it stops | Which of them doesn't |

## Part 5: accessibility

System Settings, *Accessibility*, has all of these.

| # | Do this | This should happen | Send back |
|---|---|---|---|
| 24 | VoiceOver (`⌘F5`): translate, go through the blocks, use the toolbar, the settings and the glossary | Each block is read with its original, each button has a name | Everything that is silent or read twice |
| 25 | *Display*, *Increase Contrast* | Darker selector, clear borders, readable text | A picture |
| 26 | *Motion*, *Reduce Motion* | Waiting blocks have a still tint | Anything that still moves |
| 27 | *Display*, *Reduce Transparency* | The toolbar and the panel are solid | A picture |

## Part 6: privacy, files and the rest

| # | Do this | This should happen | Send back |
|---|---|---|---|
| 28 | Translate with a network monitor open, such as Little Snitch or `nettop -p Overgloss` | No connection, apart from downloads you started | Any address you see |
| 29 | Turn the history on, translate something, and search for it with Spotlight. Look for `History.noindex` in Time Machine | Neither has it | Where you found it |
| 30 | Glossary: import and export a CSV file | The file panels open, and the rows arrive | The first lines of a file that fails |
| 31 | Only if you want the cloud engine. It was never tried with a real key. Turn it on with a real key and a low spending limit. Translate a page you don't mind sending | It works, the badge says *Sent to Anthropic*, and the cost fits the estimate | The message, if there is one. **Never the key** |
| 32 | With the cloud engine on: translate an area while a notification covers part of it, then one with a widget in it | Both stay on the Mac, and the toolbar says why. A real notification was never tested | Which of the two was sent |
| 33 | After an update: does macOS ask about the key in the keychain? | Not with your certificate | Yes or no, and with which way of installing |
| 34 | On macOS 27, if you have it: items 2, 4, 5 and `make test-mac` | The same as on 26 | What differs |
| 35 | [Remove everything](11-setup.md#remove-everything) | Nothing is left | What you found |

## After that

If parts 1 and 2 work, others can try it. Version 1.0 needs 10 to 20 people who use it for 14 days without an unresolved crash or privacy bug ([plan](08-implementation-plan.md#phase-4-release)).

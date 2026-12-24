# 3. macOS platform analysis

## Checklist: what the app needs

| Need | What we use | Paid account needed? |
|---|---|---|
| Capture the screen | ScreenCaptureKit | No |
| Read text | Vision `RecognizeTextRequest`; Tesseract for other scripts | No |
| Detect language | The script, plus NaturalLanguage `NLLanguageRecognizer` | No |
| Translate | Translation framework; llama.cpp | No |
| Draw over other apps | AppKit `NSPanel` | No |
| Global shortcut | The system hot-key API, `RegisterEventHotKey`, through a small wrapper of our own | No |
| Start at login | `SMAppService.mainApp` | No [T] |
| Tell the user about a new version | Nothing: the app doesn't look ([D52](04-architecture.md#changes-made-for-the-release)) | No |
| Automatic updates | Sparkle | **In practice yes**: see below |
| Store the key for the cloud engine | [Login keychain](06-technical-design.md#the-key) | No |
| Private Cloud Compute | | **Yes**: ruled out |
| Persistent capture without re-prompts | Entitlement meant for VNC apps, granted by Apple [P] | **Yes**: ruled out |
| Open without a Gatekeeper warning | Developer ID and notarization [P] | **Yes**: see below |

To build it you need an Apple silicon Mac and Xcode 26 or later, and for a permission that lasts a free self-signed certificate.

**Minimum version: macOS 26.0**, for headless translation. Better translation needs 26.4. Apple's Hindi OCR needs 27; Tesseract covers it on 26.

## Screen capture

ScreenCaptureKit covers every mode:

| Mode | API |
|---|---|
| Area or display, once | `SCScreenshotManager.captureImage(contentFilter:configuration:)` |
| Window, once | `SCContentFilter(desktopIndependentWindow:)`, without the shadow. It also shows what other windows cover. A window that nothing covers is cut out of the frozen picture instead, so its open menus stay |
| Live | `SCStream` with `sourceRect` and `minimumFrameInterval` |

Findings that shape the design:

- **Our overlay must not capture itself.** [Tested on GitHub's hosted Mac](spikes/S3.md), macOS 26.7: excluding our own app shows what is underneath. The old trick, `NSWindow.sharingType = .none`, is now "a legacy constant that macOS no longer uses". [P] The filter is `SCContentFilter(display:excludingApplications:exceptingWindows:)`.
- **Live frames report what was redrawn** through `SCStreamFrameInfo.dirtyRects`. [P] That is not the same as what looks different: an app that draws the same page again is reported too. So we compare the pixels ourselves ([technical design](06-technical-design.md#live-mode)). While nothing is redrawn, macOS sends frames without a picture, which cost nothing.
- **Glass and shadows near a captured area are expensive.** On the hosted Mac, macOS drew our badge's glass and shadow again for every captured frame, although our windows are left out, and reported that part of the area as redrawn. With a plain badge and no shadow the frames had no picture any more while nothing changed.
- **A running stream shows in the menu bar**, where the user can stop it. Then live mode ends.
- **Capture at native pixels.** Use the filter's `pointPixelScale`; half-resolution captures hurt OCR.
- **Protected video captures as black.** We detect it and say so.
- **Freeze first.** Capture before showing the selection layer, so open menus and tooltips survive.

## The Screen Recording permission

The only permission we ask for. It is also the biggest source of friction.

| Situation | Handling |
|---|---|
| First use | Explain first, then `CGRequestScreenCaptureAccess()`, then open the right Settings pane |
| macOS 27.3 beta 2 | A developer reports the request shows no prompt and does not list the app (FB25646769). [S] Always offer the Settings button and "add with +" instructions |
| Periodic re-approval | macOS asks people from time to time whether an app should keep access, reportedly monthly. [S] We cannot suppress it, so we explain it in setup |
| macOS 27 "bypass the window picker" panel | May appear on full-screen capture; the grant stays. [S][T] |
| User refuses | Setup and the overlay explain how to allow it. *Pick a Window…* in the message and in the menu opens Apple's own `SCContentSharingPicker`, where the user hands us one window or display. Apple says that an app using it "is not required to obtain separate permission to capture the screen" ([What’s new in privacy, WWDC 2023](https://developer.apple.com/videos/play/wwdc2023/10053/)). Apple says it about streams. We take a single picture with the picker's filter, and nobody has tried that without the permission yet [T] |

**Not needed: Accessibility.** Shortcuts use the hot-key API. Watching scrolls and clicks to dismiss the overlay uses mouse monitors, which do not need it. [T] Watching *keys* in other apps would need it [P], so `Esc` and hold-`⌥` work only while our own panel receives keys.

## OCR

`RecognizeTextRequest` returns text, position and a confidence, which is only ever 0.3, 0.5 or 1.0. Its fields for language, direction and "the line continues" exist [P] but were always empty on macOS 26.7 ([spike S2](spikes/S2.md#what-vision-doesnt-say)).

| Script | Apple Vision | Plan |
|---|---|---|
| Latin, Russian and Ukrainian, Chinese, Japanese, Korean, Thai, Arabic | macOS 26.7: 30 languages and variants ([list](spikes/S2.md#languages)) | Works in version 1 |
| Hindi, Marathi, Finnish | Added in macOS 27 [S] | Works on macOS 27 |
| **Bengali**, Tamil, Telugu, Hebrew, Greek and others | Not on the list of macOS 26.7 | Tesseract, with our own line finder ([levels](09-language-support.md#what-we-measured)) |

The app reads the real list at run time from the API and never hard-codes it. Apple's own Live Text lists disagree: the macOS 27 page omits Japanese, Korean and Spanish, which the iOS 27 page includes. [P] On macOS 26.7 the API lists all three, and [reads Korean well](spikes/S2.md#reading-korean).

**Source and target differ.** Translating *into* Bengali needs only a font, and macOS has one. Translating *from* Bengali needs OCR that Apple does not appear to provide. We chose **Tesseract**: it is small, and it did well in [our first measurements](09-language-support.md#what-we-measured).

| Engine | Licence | Notes |
|---|---|---|
| **Tesseract** (chosen) | Apache 2.0 [P] | Bengali model is 0.9 MB (fast) or 11 MB (best). [P] Built as a static library with Leptonica, by `scripts/deps/build-tesseract.sh` |
| PaddleOCR-VL 1.5 | Apache 2.0 [P] | 0.9B model, 1.9 GB, [P] 111 languages including Bengali. [V] Heavier; the backup for scripts Tesseract reads badly |
| PP-OCRv5 | Apache 2.0 project [P] | Dedicated models for Devanagari and Tamil; none seen for Bengali [P] |

`RecognizeDocumentsRequest` (macOS 26) groups text into paragraphs and tables. [P] In S2 it read Korean lines about as well, and only this one says whether a line continues. Someone else's test found it weaker on small text [S]. We start with `RecognizeTextRequest` and our own grouping; if grouping is too weak, this request is the next thing to try.

**Settings we must choose ourselves:** Vision has `automaticallyDetectsLanguage` and `recognitionLanguages`. [P] **The first must be on.** With it off, only the first language in the list counts: with English first, 85% of Korean characters were wrong. With it on, one image with 12 languages was read perfectly, whatever the order. Give the user's languages as the second.

## Overlay window

| Property | Value |
|---|---|
| Type | Borderless, transparent, non-activating `NSPanel`, so the app underneath keeps focus |
| Level | Above normal windows and full-screen apps |
| Spaces | Joins all Spaces, allowed beside full-screen apps |
| Mouse | Clicks pass through in live mode; receives clicks in one-shot mode |
| Keyboard | A borderless window refuses keys by default [P], so one-shot mode needs a panel subclass that accepts them. On GitHub's hosted Mac it got `Esc` and `⌥` while the full-screen app stayed in front ([S3](spikes/S3.md)) |
| Displays | One panel per display, since each has its own scale factor |

## Living without a developer account

### What breaks, and what we do

| Problem | Consequence | Mitigation |
|---|---|---|
| Unsigned or ad-hoc builds change identity every build | macOS forgets the Screen Recording grant after **each update** | Sign every build with **one self-signed certificate** and a fixed bundle ID. This is what the owner does on their own Mac. The disk image on GitHub is ad-hoc signed, so there the grant is lost ([release steps](#release-steps)) |
| Not notarized | A downloaded app is blocked on first open | User goes to System Settings, Privacy & Security, **Open Anyway**, then *Open*. [P] Expect this **once per downloaded version**, not once ever. [T] The [setup guide](11-setup.md#way-a-download-it) has the steps |
| Official Homebrew refuses it | Casks must pass Gatekeeper checks [P]. Alacritty was disabled on 1 September 2026 for this reason [P] | GitHub Releases. Our own Homebrew tap would work too, but needs a repository of its own, so it is left out for now |
| No team ID | The hardened runtime loads only libraries signed by Apple or by the same team [P]. We have no team. In [S5](spikes/S5.md#why-static-libraries) a library signed with **the app's own certificate** was refused once this check was on. llama.cpp's ready-made XCFramework is such a library [P] | llama.cpp and Tesseract are **static** libraries inside our own binary. This works |
| Sparkle does not fit | It is a dynamic framework, needs an extra sandbox exception, and by default accepts an update if **either** its own key or the code signature is valid [P] | No automatic updates until there is a Developer ID, and no check for new versions |
| Leaked certificate cannot be revoked | Someone could sign a fake Overgloss that inherits the Screen Recording grant | Keep it offline, never in CI. So releases made on GitHub don't have it |
| Certificate expires | A replacement is a new identity, so **every user loses the grant** | Make it valid for 10 years or more. Certificate Assistant's default is believed to be one year [T] |

Several projects report that a self-signed certificate keeps the permission across updates, but most had **not confirmed it** on two installed releases. [S] [S1](spikes/S1.md) showed that two builds signed with the same certificate have the same identity for macOS, and a build with another certificate doesn't. That the permission really stays needs a test on a real Mac; the steps are on that page. If it fails, users re-grant permission after every update.

### Is skipping notarization a good idea?

For you, colleagues and developers: yes. Building from source avoids the warning entirely.

For the public: it costs trust. A screen-reading app that macOS warns about is a hard sell, and teaching people to click past the warning is a poor habit. Plan to join the Apple Developer Program before a wide launch. Nothing in the design has to change, but moving to a new signing identity will ask every user for permission once more.

### Release steps

**What we do now.** GitHub builds each release from a tag. Nobody's Mac and no secret is needed.

1. On `main`: set the number in `VERSION`, add it to `CHANGELOG.md`, and write `docs/releases/<version>.md`, which becomes the text of the release.
2. Try it without publishing: *Actions*, *Release*, *Run workflow*. The disk image is attached to the run for 7 days.
3. Before the first release: turn on *Private vulnerability reporting* in the settings of the repository on GitHub. [SECURITY.md](../SECURITY.md) sends people to that button, and without the setting it isn't there.
4. Push the tag, from an up-to-date `main`: `git tag v0.9.0 && git push origin v0.9.0`. Don't make the release on GitHub's web page: the workflow would take it for a published one and add no files. The message of the tagged commit must not contain `[skip ci]`, or GitHub doesn't start the workflow at all; watch out for this when a pull request is squashed.
5. `.github/workflows/release.yml` checks that the tag, the number and the branch fit together, builds the app, tests it, makes the disk image with `scripts/make-dmg.sh`, and runs `scripts/check-dmg.sh` on the copy inside. Then it publishes the disk image, its SHA-256 checksum, and GitHub's signed statement of which commit it was made from.
6. Download the disk image **in a browser** and open it. A local copy skips Gatekeeper and hides problems.

If a run fails, start it again. A draft from the earlier run is replaced; a published release is never changed. For a fix, use a new number.

**What this signature means.** The build on GitHub is signed *ad hoc*: macOS can see that the app is complete, but not who made it.

| | Ad hoc, from GitHub (now) | Our certificate, on the owner's Mac | Developer ID and notarization |
|---|---|---|---|
| First start | *Open Anyway* | *Open Anyway* if downloaded, nothing if built there [T] | A normal question |
| Permission after an update | Lost | Stays [T] | Stays |
| Who can check where it came from | Anyone, with `gh attestation verify` | Nobody but the owner | macOS |
| Cost | None | None, but the certificate must be kept safe for 20 years | A paid account |

**If the owner wants to sign releases.** Then the permission would survive updates for everyone who downloads them. It takes:

1. The certificate, made once with `scripts/make-signing-cert.sh` on the owner's Mac. It is valid for 20 years. Move the backup it makes to an offline disk and write down the expiry date. **It never goes to GitHub**, also not as a secret: whoever has it can make an app that inherits the permission, and it can't be revoked.
2. On that Mac, from the tagged commit: `OVERGLOSS_IDENTITY="Overgloss Signing" scripts/build-app.sh`, then `scripts/make-dmg.sh` and `scripts/check-dmg.sh dist/Overgloss-<version>.dmg`.
3. Publishing that disk image by hand instead of the one from the workflow. It then has no statement from GitHub, because GitHub didn't build it. The release text has to say so.
4. Doing this for **every** release from then on. Changing between the two ways costs everyone the permission once more.

## Security settings

- **App Sandbox on**, so the app cannot read the user's files. Outgoing network is the only extra right it will ever have. It came with the downloader in phase 2a. `scripts/check-network.sh` checks that the helper doesn't have it.
- **A helper process (XPC service) with no network right** runs llama.cpp and Tesseract. Both are C and C++ code reading whatever is on screen, so a bug there must not be able to send anything out. It receives raw pixels or text, never image files.
- Both work with a self-signed certificate on GitHub's hosted Mac, macOS 26.7 ([S5](spikes/S5.md)): the app had network access, the helper was refused every connection and every file of the user. The app opens the model file and hands the open file to the helper.
- **Hardened runtime on.**
- We never write screenshots, recognised text or translations to disk or to logs. The [history](06-technical-design.md#history) is the one exception, for text, and only when the user turns it on. macOS itself may move memory to its swap file, and writes its own crash reports.

## Future platforms

Capture, OCR and overlays have no shared API across systems. What carries over is the logic, the engine contracts, the prompts and the test data.

| Platform | Capture | OCR | Main limit |
|---|---|---|---|
| Windows | Windows.Graphics.Capture | Windows OCR or PaddleOCR | Best second target |
| Linux | Desktop portal with PipeWire | PaddleOCR or Tesseract | Wayland limits overlays and global shortcuts |
| Android | MediaProjection | ML Kit | Permission asked per session |
| iPhone, iPad | No drawing over other apps | Vision | Share sheet or screenshot import only |

## Sources

- Apple: [SCContentFilter](https://developer.apple.com/documentation/screencapturekit/sccontentfilter), [SCScreenshotManager](https://developer.apple.com/documentation/screencapturekit/scscreenshotmanager), [SCStreamFrameInfo](https://developer.apple.com/documentation/screencapturekit/scstreamframeinfo), [SCContentSharingPicker](https://developer.apple.com/documentation/screencapturekit/sccontentsharingpicker), [NSWindow.SharingType](https://developer.apple.com/documentation/appkit/nswindow/sharingtype-swift.enum), [RecognizeTextRequest](https://developer.apple.com/documentation/vision/recognizetextrequest), [Persistent Content Capture](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.persistent-content-capture), [Notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
- Apple: [opening an app that isn't notarized](https://support.apple.com/en-us/102445)
- [Homebrew: Acceptable Casks](https://github.com/Homebrew/brew/blob/main/docs/Acceptable-Casks.md), [Alacritty cask](https://github.com/Homebrew/homebrew-cask/blob/main/Casks/a/alacritty.rb)
- [Tesseract models](https://github.com/tesseract-ocr/tessdata_best), [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR)
- Secondary: [Vision languages on macOS 26](https://unpixel.tech/blog/ocr-languages/), [languages added in macOS 27](https://pypi.org/project/ocrmypdf-appleocr/), [small-text OCR comparison](https://github.com/FinickyPrune/flash-cards/issues/3), [ScreenCaptureKit forum](https://developer.apple.com/forums/tags/screencapturekit), [self-signed certificates and permissions](https://github.com/almang45/nakhoda/issues/114), [re-prompts on macOS 27](https://www.macworld.info/article/macos-27-apps-keep-asking-permissions/)

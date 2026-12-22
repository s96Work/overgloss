# 3. macOS platform analysis

## Checklist: what the app needs

| Need | What we use | Paid account needed? |
|---|---|---|
| Capture the screen | ScreenCaptureKit | No |
| Read text | Vision `RecognizeTextRequest`; Tesseract for other scripts | No |
| Detect language | Vision, plus NaturalLanguage `NLLanguageRecognizer` | No |
| Translate | Translation framework; llama.cpp | No |
| Draw over other apps | AppKit `NSPanel` | No |
| Global shortcut | The system hot-key API, `RegisterEventHotKey`, through a small wrapper of our own | No |
| Start at login | `SMAppService.mainApp` | No [T] |
| Tell the user about a new version | One request to our release feed | No |
| Automatic updates | Sparkle | **In practice yes**: see below |
| Store API keys (cloud, after 1.0) | Login keychain | No [T] |
| Private Cloud Compute | | **Yes**: ruled out |
| Persistent capture without re-prompts | Entitlement meant for VNC apps, granted by Apple [P] | **Yes**: ruled out |
| Open without a Gatekeeper warning | Developer ID and notarization [P] | **Yes**: see below |

To build it you need an Apple silicon Mac, Xcode 26 or later, and a free self-signed certificate.

**Minimum version: macOS 26.0**, for headless translation. Better translation needs 26.4. Apple's Hindi OCR needs 27; Tesseract covers it on 26.

## Screen capture

ScreenCaptureKit covers every mode:

| Mode | API |
|---|---|
| Area or display, once | `SCScreenshotManager.captureImage(contentFilter:configuration:)` |
| Window, once | `SCContentFilter(desktopIndependentWindow:)` |
| Live | `SCStream` with `sourceRect` and `minimumFrameInterval` |

Findings that shape the design:

- **Our overlay must not capture itself.** The old trick, `NSWindow.sharingType = .none`, is now "a legacy constant that macOS no longer uses". [P] Exclude our own app with `SCContentFilter(display:excludingApplications:exceptingWindows:)` instead.
- **Live frames report what changed** through `SCStreamFrameInfo.dirtyRects`, so unchanged regions need no OCR. [P]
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
| User refuses | Setup and the overlay explain how to allow it. A fallback with Apple's own `SCContentSharingPicker`, where the user hands us one window or display [T], comes with window capture in phase 3 |

**Not needed: Accessibility.** Shortcuts use the hot-key API. Watching scrolls and clicks to dismiss the overlay uses mouse monitors, which do not need it. [T] Watching *keys* in other apps would need it [P], so `Esc` and hold-`⌥` work only while our own panel receives keys.

## OCR

`RecognizeTextRequest` returns text, position, the recognised language, direction and whether the line continues. [P] It can detect the language itself. [P]

| Script | Apple Vision | Plan |
|---|---|---|
| Latin, Cyrillic, Chinese, Japanese, Korean, Thai, Arabic | macOS 26: about 30 languages and variants [S] | Works in version 1 |
| Hindi, Marathi, Finnish | Added in macOS 27 [S] | Works on macOS 27 |
| **Bengali**, Tamil, Telugu, Hebrew, Greek and others | Not found in what we could read [S] | Tesseract, phase 2b |

The app reads the real list at run time from the API and never hard-codes it. Apple's own Live Text lists disagree: the macOS 27 page omits Japanese, Korean and Spanish, which the iOS 27 page includes. [P] Spike S2 settles it.

**Source and target differ.** Translating *into* Bengali needs only a font, and macOS has one. Translating *from* Bengali needs OCR that Apple does not appear to provide. We chose **Tesseract**: it is small, and it did well in [our first measurements](09-language-support.md#what-we-measured).

| Engine | Licence | Notes |
|---|---|---|
| **Tesseract** (chosen) | Apache 2.0 [P] | Bengali model is 0.9 MB (fast) or 11 MB (best). [P] Must be built as a static library for our app, with Leptonica [T] |
| PaddleOCR-VL 1.5 | Apache 2.0 [P] | 0.9B model, 1.9 GB, [P] 111 languages including Bengali. [V] Heavier; the backup for scripts Tesseract reads badly |
| PP-OCRv5 | Apache 2.0 project [P] | Dedicated models for Devanagari and Tamil; none seen for Bengali [P] |

`RecognizeDocumentsRequest` (macOS 26) groups text into paragraphs and tables. [P] One test found it weaker on small text [S], so we start with `RecognizeTextRequest` and do our own grouping.

**Settings we must choose ourselves:** Vision has `automaticallyDetectsLanguage` and `recognitionLanguages`. [P] Turn the first on, and give the user's languages as the second. Spike S2 checks how this behaves with several languages in one image.

## Overlay window

| Property | Value |
|---|---|
| Type | Borderless, transparent, non-activating `NSPanel`, so the app underneath keeps focus |
| Level | Above normal windows and full-screen apps |
| Spaces | Joins all Spaces, allowed beside full-screen apps |
| Mouse | Clicks pass through in live mode; receives clicks in one-shot mode |
| Keyboard | A borderless window refuses keys by default [P], so one-shot mode needs a panel subclass that accepts them |
| Displays | One panel per display, since each has its own scale factor |

## Living without a developer account

### What breaks, and what we do

| Problem | Consequence | Mitigation |
|---|---|---|
| Unsigned or ad-hoc builds change identity every build | macOS forgets the Screen Recording grant after **each update** | Sign every build with **one self-signed certificate** and a fixed bundle ID |
| Not notarized | A downloaded app is blocked on first open | User goes to System Settings, Privacy & Security, **Open Anyway**, then *Open*. [P] Expect this **once per downloaded version**, not once ever. [T] We document it with pictures |
| Official Homebrew refuses it | Casks must pass Gatekeeper checks [P]. Alacritty was disabled on 1 September 2026 for this reason [P] | GitHub Releases, or our own Homebrew tap |
| No team ID | The hardened runtime loads only libraries signed by Apple or by the same team [P]. We have no team, so it should refuse llama.cpp's ready-made XCFramework, which is a dynamic library [P] | Build llama.cpp and Tesseract as **static** libraries inside our own binary [T] |
| Sparkle does not fit | It is a dynamic framework, needs an extra sandbox exception, and by default accepts an update if **either** its own key or the code signature is valid [P] | No automatic updates until there is a Developer ID. The app only says that a new version exists |
| Leaked certificate cannot be revoked | Someone could sign a fake Overgloss that inherits the Screen Recording grant | Keep it offline, never in CI. Sign releases by hand |
| Certificate expires | A replacement is a new identity, so **every user loses the grant** | Make it valid for 10 years or more. Certificate Assistant's default is believed to be one year [T] |

Several projects report that a self-signed certificate keeps the permission across updates, but most had **not confirmed it** on two installed releases. [S] That makes it **spike S1**, the first thing to test. If it fails, users re-grant permission after every update.

### Is skipping notarization a good idea?

For you, colleagues and developers: yes. Building from source avoids the warning entirely.

For the public: it costs trust. A screen-reading app that macOS warns about is a hard sell, and teaching people to click past the warning is a poor habit. Plan to join the Apple Developer Program before a wide launch. Nothing in the design has to change, but moving to a new signing identity will ask every user for permission once more.

### Release steps

1. Create the certificate once with `scripts/make-signing-cert.sh`. It is valid for 20 years. Move the backup it makes to an offline disk and write down the expiry date. By hand it is Keychain Access, *Certificate Assistant*, *Create a Certificate*, type *Code Signing*, *Let me override defaults*, with a validity of at least 3,650 days.
2. Build and sign on your own Mac: `OVERGLOSS_IDENTITY="Overgloss Signing" scripts/build-app.sh`. The script turns on the hardened runtime and the sandbox.
3. Package as a DMG. Publish SHA-256 checksums with the release.
4. Test the DMG by **downloading it in a browser** on a second Mac. A local copy skips Gatekeeper and hides problems.

## Security settings

- **App Sandbox on**, so the app cannot read the user's files. Outgoing network is the only extra right it will ever have. Phase 1 has no network code, so it leaves that right out too; phase 2a adds it with the downloader.
- **A helper process (XPC service) with no network right** runs llama.cpp and Tesseract. Both are C and C++ code reading whatever is on screen, so a bug there must not be able to send anything out. It receives raw pixels or text, never image files.
- Both are to be proven with our signing setup in spike S5.
- **Hardened runtime on.**
- We never write screenshots, recognised text or translations to disk or to logs. macOS itself may move memory to its swap file, and writes its own crash reports.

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

import AppKit
@testable import OverglossCore
import OverglossTestSupport
import SwiftUI
import Testing

@testable import OverglossApp
@testable import OverglossMac

/// Runs the app's event loop for the rest of the test run. Without it, a posted key or click stops the outer
/// run loop, and Swift then ends the process with status 0 in the middle of the tests.
@MainActor
enum TestApp {
    private static let start: Void = {
        NSApplication.shared.setActivationPolicy(.accessory)
        // Not from a task or the main queue: the queue would be blocked for as long as the app runs.
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated { NSApp.run() }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }()

    static func run() { _ = start }
}

/// The app as a user meets it: real shortcuts, a real mouse and real windows. Runs where `ScreenTests` runs.
@MainActor
extension WindowTests.ScreenTests {
    // MARK: - Keys, mouse and events

    /// The app's own event loop runs meanwhile, also while a menu is open.
    private func pump(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    /// A plain page behind everything we photograph, so that no picture shows the machine's desktop.
    private func makeBackdrop(isDark: Bool = false) throws -> NSWindow {
        let screen = try #require(NSScreen.screens.first)
        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        window.backgroundColor = NSColor(white: isDark ? 0.25 : 0.8, alpha: 1)
        window.orderFrontRegardless()
        return window
    }

    @discardableResult
    private func wait(_ seconds: Double = 8, until isDone: () -> Bool) async -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            if isDone() { return true }
            await pump(0.05)
        }
        return isDone()
    }

    private func press(_ key: CGKeyCode, _ flags: CGEventFlags = []) {
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: isDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    private func modifier(_ key: CGKeyCode, _ flags: CGEventFlags) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: !flags.isEmpty)
        event?.type = .flagsChanged
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
    }

    /// `point` counts from the top left of the main display.
    private func mouse(_ kind: CGEventType, _ point: CGPoint) {
        CGEvent(
            mouseEventSource: nil, mouseType: kind, mouseCursorPosition: point,
            mouseButton: kind == .rightMouseDown || kind == .rightMouseUp ? .right : .left)?.post(tap: .cghidEventTap)
    }

    private var overlayPanels: [OverlayPanel] { NSApp.windows.compactMap { $0 as? OverlayPanel }.filter(\.isVisible) }

    /// Our windows from front to back, with their levels.
    private func ownWindows() -> [(level: Int, frame: CGRect)] {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return all.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == ProcessInfo.processInfo.processIdentifier }
            .map { info in
                let bounds = info[kCGWindowBounds as String] as? NSDictionary
                return (
                    info[kCGWindowLayer as String] as? Int ?? 0,
                    bounds.flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .zero
                )
            }
    }

    /// Keeps the part of the main display around `area`, in points from its top left.
    private func photograph(_ area: CGRect, _ name: String) throws {
        let image = try screenshot()
        let scale = NSScreen.screens.first?.backingScaleFactor ?? 1
        let part = CGRect(
            x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale
        ).intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height)).integral
        try keep(try #require(image.cropping(to: part)), name)
    }

    /// One of our own windows with its real title bar and materials.
    private func photograph(_ window: NSWindow, _ name: String) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("overgloss-window.png")
        defer { try? FileManager.default.removeItem(at: file) }
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        tool.arguments = ["-x", "-o", "-l\(window.windowNumber)", file.path]
        try tool.run()
        tool.waitUntilExit()
        let source = try #require(CGImageSourceCreateWithData(try Data(contentsOf: file) as CFData, nil))
        try keep(try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)), name)
    }

    private func makeModel(_ engine: (any TranslationEngine)?, isPermitted: Bool = true) async throws -> AppModel {
        let name = "app.overgloss.tests.live"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let store = SettingsStore(defaults: defaults)
        let model =
            engine.map { AppModel(store: store, engine: $0, checkPermission: { isPermitted }) }
            ?? AppModel(store: store, checkPermission: { isPermitted })
        model.settings.target = .english
        model.settings.reads = [.korean]
        await model.refresh()
        return model
    }

    /// Prepared answers. Anything else gets its own text back, twice as long, with a mark.
    private static func engine(_ answers: [String: String], support: PairSupport = .ready) -> FakeEngine {
        FakeEngine(support: support) { job, output in
            for segment in job.segments {
                // The longest one: "이름" is also part of "다른 이름으로 저장".
                let answer = answers.filter { segment.text.contains($0.key) }.max { $0.key.count < $1.key.count }?.value
                output.yield(TranslatedBlock(id: segment.id, text: answer ?? "?? \(segment.text) \(segment.text)"))
            }
        }
    }

    // MARK: - The whole app

    @Test("shortcut, drag, translation, menus, Escape: with real keys and a real mouse")
    func everydayUse() async throws {
        print("LIVE may post events: \(CGPreflightPostEventAccess())")
        guard CGPreflightPostEventAccess() else { return }
        TestApp.run()
        let backdrop = try makeBackdrop()
        defer { backdrop.close() }
        let display = try #require(NSScreen.screens.first?.displayNumber)
        let (textEdit, file) = try await openTextEdit()
        defer {
            textEdit.forceTerminate()
            try? FileManager.default.removeItem(at: file)
        }
        let (shot, originals) = try await captureText(display)
        let text = originals.dropFirst().reduce(originals[0].box) { $0.union($1.box) }
        let area = shot.placement.local(text).insetBy(dx: -14, dy: -10)

        let model = try await makeModel(Self.engine(Self.answers))
        let controller = TranslationController(model: model, windows: AppWindows(model: model))
        model.shortcutActions = (
            { controller.translateArea() }, { controller.translateDisplay() }, { controller.translateWindow() })
        model.registerShortcuts()
        defer {
            model.pauseShortcuts()
            controller.overlay.close()
            // After a failure the selector may still cover the screen.
            overlayPanels.forEach { $0.onCancel() }
        }
        #expect(model.shortcutProblems.isEmpty)
        let shortcut: CGEventFlags = [.maskControl, .maskAlternate]

        press(0x11, shortcut)
        let isSelecting = await wait(20) { self.overlayPanels.contains { $0.contentView is AreaSelectionView } }
        try #require(isSelecting, "the shortcut did nothing")
        // AppKit calls a panel visible before the window server shows it. Until then a click still goes to
        // the app below, faster than any hand.
        await pump(0.7)
        var arrived: [String] = []
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { event in
            MainActor.assumeIsolated { arrived.append("\(event.type.rawValue) in \(event.window.map { "\(type(of: $0))" } ?? "none")") }
            return event
        }
        mouse(.mouseMoved, area.origin)
        mouse(.leftMouseDown, area.origin)
        await pump(0.2)
        mouse(.leftMouseDragged, CGPoint(x: area.midX, y: area.midY))
        await pump(0.2)
        mouse(.leftMouseDragged, CGPoint(x: area.maxX, y: area.maxY))
        await pump(0.4)
        // The selector shows what it captured, so keep to TextEdit's window here.
        try photograph(area.insetBy(dx: -14, dy: -24), "live-selecting")
        mouse(.leftMouseUp, CGPoint(x: area.maxX, y: area.maxY))
        await pump(0.3)
        monitor.map(NSEvent.removeMonitor)
        let top = NSWindow.windowNumber(
            at: CGPoint(x: area.midX, y: (NSScreen.screens.first?.frame.height ?? 0) - area.midY), belowWindowWithWindowNumber: 0)
        print("LIVE drag: \(arrived), on top \(top), panels \(overlayPanels.map(\.windowNumber)), windows \(ownWindows().map(\.level))")

        let toolbar = controller.overlay.toolbar
        #expect(await wait(20) { !self.overlayPanels.isEmpty && !toolbar.isWorking && toolbar.canCopy })
        await pump(0.5)
        #expect(toolbar.problem == nil)
        let bar = try #require(controller.overlay.toolbarView)
        #expect(abs(bar.frame.width - bar.fittingSize.width) < 1 && abs(bar.frame.height - bar.fittingSize.height) < 1)
        let around = area.union(bar.frame).insetBy(dx: -40, dy: -40)
        try photograph(around, "live-translated")

        // Menus have to be in front of the overlay. The language button is found by trying: its place depends
        // on the font.
        let distances: [CGFloat] = [84, 92, 76, 100]
        let buttons = distances.map { CGPoint(x: bar.frame.maxX - $0, y: bar.frame.midY) }
        let targets: [(name: String, isRight: Bool, points: [CGPoint])] = [
            ("live-context-menu", true, [CGPoint(x: area.minX + 60, y: area.minY + 20)]),
            ("live-language-menu", false, buttons),
        ]
        for (name, isRight, points) in targets {
            var menu: Int?, windows: [(level: Int, frame: CGRect)] = []
            for point in points where menu == nil {
                mouse(.mouseMoved, point)
                mouse(isRight ? .rightMouseDown : .leftMouseDown, point)
                mouse(isRight ? .rightMouseUp : .leftMouseUp, point)
                await pump(1)
                windows = ownWindows()
                menu = windows.firstIndex { $0.frame.width < 600 && $0.level >= NSWindow.Level.popUpMenu.rawValue }
            }
            print("LIVE \(name) windows, front first: \(windows.map { "\($0.level) \($0.frame.rounded)" })")
            try photograph(around.insetBy(dx: -160, dy: -160), name)
            let overlay = windows.firstIndex { $0.level == NSWindow.Level.popUpMenu.rawValue - 1 }
            #expect(menu != nil && overlay != nil)
            if let menu, let overlay { #expect(menu < overlay, "\(name) is behind the overlay") }
            if menu != nil { press(53) }
            await pump(0.7)
            #expect(controller.overlay.isVisible, "closing a menu closed the overlay")
        }
        for offset in 0..<5 {
            mouse(.mouseMoved, CGPoint(x: bar.frame.maxX - 22 + CGFloat(offset), y: bar.frame.midY))
            await pump(0.05)
        }
        await pump(3)
        print("LIVE tooltip windows, front first: \(ownWindows().map { "\($0.level) \($0.frame.rounded)" })")
        try photograph(around, "live-tooltip")

        press(8, .maskCommand)
        await pump(0.4)
        #expect(NSPasteboard.general.string(forType: .string)?.contains("Enter your password again") == true)
        press(53)
        #expect(await wait(3) { self.overlayPanels.isEmpty })

        // The whole display; a click anywhere closes it.
        press(0x03, shortcut)
        #expect(await wait(30) { !self.overlayPanels.isEmpty && toolbar.canCopy && !toolbar.isWorking })
        mouse(.leftMouseDown, CGPoint(x: 5, y: 400))
        mouse(.leftMouseUp, CGPoint(x: 5, y: 400))
        #expect(await wait(3) { self.overlayPanels.isEmpty })

        // The front window, by its own shortcut. TextEdit is the app the user is in.
        textEdit.activate()
        await pump(1)
        press(0x0D, shortcut)
        #expect(await wait(20) { !self.overlayPanels.isEmpty && toolbar.canCopy && !toolbar.isWorking })
        #expect(controller.overlay.toolbar.appRule.app == "com.apple.TextEdit")
        await pump(0.5)
        if let screen = NSScreen.screens.first?.frame { try photograph(CGRect(origin: .zero, size: screen.size), "live-window") }
        // Holding Option shows the original, letting go the translation.
        let canvas = try #require(overlayPanels.first?.contentView?.subviews.compactMap { $0 as? TranslationCanvas }.first)
        // Nobody let go of the shortcut's own Control and Option yet, and the app waits for that.
        modifier(0x3A, [])
        await pump(0.3)
        var flags: [UInt] = []
        let watcher = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            MainActor.assumeIsolated { flags.append(event.modifierFlags.rawValue) }
            return event
        }
        modifier(0x3A, .maskAlternate)
        #expect(await wait(2) { canvas.isPeeking })
        watcher.map(NSEvent.removeMonitor)
        print("LIVE option: \(flags), now \(NSEvent.modifierFlags.rawValue)")
        modifier(0x3A, [])
        #expect(await wait(2) { !canvas.isPeeking })
        // The list, by keyboard: search, then Escape twice.
        press(0x03, .maskCommand)
        #expect(await wait(2) { controller.overlay.sidePanelView != nil })
        await pump(0.5)
        for key: CGKeyCode in [0x23, 0x00, 0x01, 0x01] { press(key) }  // "pass"
        #expect(await wait(3) { controller.overlay.sidePanel.query == "pass" })
        #expect(controller.overlay.sidePanel.visible.count == 1)
        if let screen = NSScreen.screens.first?.frame { try photograph(CGRect(origin: .zero, size: screen.size), "live-side-panel") }
        press(53)
        #expect(await wait(3) { controller.overlay.sidePanel.query.isEmpty })
        #expect(controller.overlay.isVisible)
        press(53)
        #expect(await wait(3) { self.overlayPanels.isEmpty })

        // The same window through the area selector: Space, then a click.
        press(0x11, shortcut)
        #expect(await wait(20) { self.overlayPanels.contains { $0.contentView is AreaSelectionView } })
        press(0x31)
        await pump(0.3)
        mouse(.mouseMoved, CGPoint(x: area.midX, y: area.midY))
        mouse(.mouseMoved, CGPoint(x: area.midX + 1, y: area.midY))
        await pump(0.5)
        if let screen = NSScreen.screens.first?.frame { try photograph(CGRect(origin: .zero, size: screen.size), "live-window-selecting") }
        mouse(.leftMouseDown, CGPoint(x: area.midX, y: area.midY))
        mouse(.leftMouseUp, CGPoint(x: area.midX, y: area.midY))
        #expect(await wait(20) { toolbar.canCopy && !toolbar.isWorking })
        #expect(controller.overlay.toolbar.appRule.app == "com.apple.TextEdit")

        // Never again in this app: the overlay goes, and the next try says why.
        controller.overlay.toolbar.appRule.set { $0.isNeverTranslated = true }
        #expect(await wait(3) { self.overlayPanels.isEmpty })
        press(0x0D, shortcut)
        #expect(await wait(10) { toolbar.problem == .appExcluded })
        model.settings.appRules = []
        press(53)
        #expect(await wait(3) { self.overlayPanels.isEmpty })

        // An impatient user, who then gives up.
        for _ in 0..<4 { press(0x11, shortcut) }
        #expect(await wait(20) { self.overlayPanels.contains { $0.contentView is AreaSelectionView } })
        await pump(1)
        #expect(overlayPanels.count == NSScreen.screens.count)
        press(53)
        #expect(await wait(3) { self.overlayPanels.isEmpty })
        await pump(1)
        #expect(overlayPanels.isEmpty)
    }

    // MARK: - Pictures of the real windows

    @Test("every step of setup and every page of settings", arguments: [false, true])
    func realWindows(isDark: Bool) async throws {
        TestApp.run()
        NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        defer { NSApp.appearance = nil }
        let look = isDark ? "dark" : "light"
        func show(_ view: some View, _ title: String, _ name: String) async throws {
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = title
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            await pump(0.7)
            try photograph(window, "window-\(name)-\(look)")
            window.close()
        }
        let model = try await makeModel(Self.engine([:], support: .needsDownload))
        for step in SetupStep.allCases where step != .done {
            model.settings.setupStep = step
            try await show(SetupView(model: model, close: {}), "Welcome to Overgloss", "setup-\(step.rawValue)")
        }
        for page in SettingsView.Page.allCases {
            try await show(SettingsView(model: model, page: page, openSetup: {}), "Overgloss Settings", "settings-\(page)")
        }
        model.settings.appRules = [
            AppRule(app: "com.apple.TextEdit", source: .japanese, style: .sidePanel), AppRule(app: "com.apple.Safari", isNeverTranslated: true),
        ]
        try await show(SettingsView(model: model, page: .overlay, openSetup: {}), "Overgloss Settings", "settings-rules")
        let refused = try await makeModel(Self.engine([:]), isPermitted: false)
        refused.settings.setupStep = .permission
        try await show(SetupView(model: refused, close: {}), "Welcome to Overgloss", "setup-permission-missing")
        refused.settings.target = LanguageTag(bcp47: "bn")
        refused.settings.setupStep = .target
        try await show(SetupView(model: refused, close: {}), "Welcome to Overgloss", "setup-target-unsupported")
        refused.settings.setupStep = .downloads
        refused.settings.target = .english
        await refused.refresh()
        try await show(SetupView(model: refused, close: {}), "Welcome to Overgloss", "setup-downloads-ready")
        let pair = LanguagePair(source: .korean, target: .english)
        for outcome in [DownloadOutcome.failed, .running] {
            try await show(
                DownloadWindowView(pair: pair, outcome: outcome, finished: { _ in }), "Download Languages", "download-\(outcome)")
        }
    }

    @Test("asking macOS for a language that isn't there")
    func realDownload() async throws {
        TestApp.run()
        let backdrop = try makeBackdrop()
        defer { backdrop.close() }
        var answers: [Bool] = []
        let model = try await makeModel(nil)
        let windows = AppWindows(model: model)
        windows.showDownload(LanguagePair(source: .korean, target: .english)) { answers.append($0) }
        await pump(6)
        let window = try #require(NSApp.windows.first { $0.title == "Download Languages" && $0.isVisible })
        print("LIVE download: sheets \(window.sheets.count), answers \(answers), windows \(ownWindows().map { "\($0.level) \($0.frame.rounded)" })")
        let screen = try #require(NSScreen.screens.first).frame
        let frame = window.frame
        try photograph(
            CGRect(x: frame.minX, y: screen.maxY - frame.maxY, width: frame.width, height: frame.height)
                .insetBy(dx: -60, dy: -60), "live-download")
        window.close()
        await pump(0.3)
        #expect(answers == [false])
    }

    // MARK: - Overlays on pages we drew

    private struct Scene {
        let name: String
        let page: Page
        let engine: FakeEngine
        var target = LanguageTag.english
    }

    private static func article(isDark: Bool) -> Page {
        func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 13, bold: Bool = false) -> Page.Line {
            Page.Line(text: text, origin: CGPoint(x: x, y: y), font: bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size))
        }
        let body = [
            "오버글로스는 화면에 보이는 글자를 읽어서 바로 번역해 주는", "프로그램입니다. 모든 작업은 이 기기에서 이루어지며 어떤 내용도",
            "밖으로 보내지 않습니다. 처음 사용할 때에는 언어 파일을 한 번", "내려받아야 합니다.",
        ]
        let menu = ["개인정보", "알림설정", "언어설정", "화면설정"]
        let table = [["이름", "크기", "날짜"], ["예산", "12 MB", "어제"], ["편지", "3 MB", "오늘"]]
        return Page(
            size: CGSize(width: 720, height: 400),
            lines: menu.enumerated().map { line($0.element, 24, 30 + CGFloat($0.offset) * 24) }
                + [line("시작하기 전에", 170, 26, 22, bold: true)]
                + body.enumerated().map { line($0.element, 170, 74 + CGFloat($0.offset) * 27, 15) }
                + table.enumerated().flatMap { row, cells in
                    cells.enumerated().map { line($0.element, 170 + CGFloat($0.offset) * 160, 216 + CGFloat(row) * 26) }
                }
                + [line("OK", 170, 330), line("다른 이름으로 저장", 260, 330)],
            isDark: isDark)
    }

    private nonisolated static let articleAnswers = [
        "개인정보": "Privacy", "알림설정": "Notification settings", "언어설정": "Language settings", "화면설정": "Display settings",
        "시작하기 전에": "Before you get started",
        "오버글로스는":
            "Overgloss reads the text that is visible on your screen and translates it right away. All of the work happens on this device, and nothing is ever sent anywhere else. You need to download the language files once, the first time you use it.",
        "이름": "Name", "크기": "Size", "날짜": "Date", "예산": "Budget", "어제": "Yesterday", "편지": "Letter", "오늘": "Today",
        "다른 이름으로 저장": "Save under a different name",
    ]

    @Test("overlays on a page: translated, very long, right to left, and each kind of problem", arguments: [false, true])
    func overlays(isDark: Bool) async throws {
        TestApp.run()
        NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        let backdrop = try makeBackdrop(isDark: isDark)
        defer {
            backdrop.close()
            NSApp.appearance = nil
        }
        let screen = try #require(NSScreen.screens.first), id = try #require(screen.displayNumber)
        let article = Self.article(isDark: isDark)
        let arabic = [
            "개인정보": "الخصوصية", "알림설정": "إعدادات الإشعارات", "시작하기 전에": "قبل أن تبدأ",
            "오버글로스는": "يقرأ Overgloss النص الظاهر على شاشتك ويترجمه على الفور. يتم كل العمل على هذا الجهاز ولا يُرسل أي شيء إلى أي مكان آخر.",
        ]
        let half = FakeEngine { job, output in
            for segment in job.segments.prefix(6) {
                let answer = Self.articleAnswers.first { segment.text.contains($0.key) }?.value
                output.yield(TranslatedBlock(id: segment.id, text: answer ?? segment.text))
            }
        }
        let scenes = [
            Scene(name: "article", page: article, engine: Self.engine(Self.articleAnswers)),
            Scene(name: "arabic", page: article, engine: Self.engine(arabic), target: LanguageTag(bcp47: "ar")),
            Scene(name: "long", page: article, engine: Self.engine([:])),
            Scene(name: "panel", page: article, engine: Self.engine(Self.articleAnswers)),
            Scene(name: "partial", page: article, engine: half),
            Scene(name: "download", page: article, engine: Self.engine([:], support: .needsDownload)),
            Scene(name: "unsupported", page: article, engine: Self.engine([:], support: .unsupported)),
            Scene(name: "notext", page: Page(size: CGSize(width: 420, height: 160), lines: [], isDark: isDark), engine: half),
        ]
        let model = try await makeModel(Self.engine([:]))
        let overlay = OverlayController(
            actions: OverlayController.Actions(
                retry: {}, download: { _ in }, correctSource: { _ in }, changeTarget: { _ in }, openPermission: {},
                dismissed: {}))
        defer { overlay.close() }
        let origin = CGPoint(x: 120, y: 80)
        for scene in scenes {
            let geometry = DisplayGeometry(id: id, frame: screen.frame, scale: 2)
            let drawn = scene.page.image()
            let page = NSImageView(
                frame: CGRect(
                    x: origin.x, y: screen.frame.height - origin.y - scene.page.size.height,
                    width: scene.page.size.width, height: scene.page.size.height))
            page.image = NSImage(cgImage: try #require(drawn.source as? CGImagePixels).image, size: scene.page.size)
            backdrop.contentView?.subviews = [page]
            let image = CapturedImage(
                source: drawn.source,
                placement: ImagePlacement(display: geometry, origin: CGPoint(x: origin.x * 2, y: origin.y * 2)))
            overlay.toolbar.sourceChoices = model.sourceChoices
            overlay.toolbar.targetChoices = model.translatable
            overlay.open([image], isWholeDisplay: false, style: scene.name == "panel" ? .sidePanel : .inPlace)
            let coordinator = AppModel.makeCoordinator(engine: scene.engine, recognizer: VisionTextRecognizer(), log: NoLog())
            var last: JobSnapshot?
            for await next in await coordinator.start(
                preferences: LanguagePreferences(target: scene.target, reads: [.korean]), capture: { [image] })
            {
                overlay.show(next)
                last = next
                if scene.name == "article", next.phase == .translating {
                    await pump(0.3)
                    try photograph(CGRect(origin: origin, size: scene.page.size).insetBy(dx: -20, dy: -70), "overlay-waiting-\(isDark ? "dark" : "light")")
                }
            }
            if scene.name == "panel" { overlay.sidePanel.selection = Set(overlay.sidePanel.list.rows.prefix(5).suffix(1).map(\.id)) }
            await pump(0.5)
            let bar = try #require(overlay.toolbarView)
            #expect(abs(bar.frame.width - bar.fittingSize.width) < 1 && abs(bar.frame.height - bar.fittingSize.height) < 1)
            if scene.name == "panel" { #expect(overlay.sidePanelView != nil) }
            if let canvas = overlayPanels.first?.contentView?.subviews.compactMap({ $0 as? TranslationCanvas }).first {
                for block in canvas.plan {
                    let original = last?.blocks.first { $0.id == block.id }?.block
                    print(
                        "PLAN \(scene.name) \(block.text.prefix(14)) \(block.alignment) \(String(format: "%.1f of %.1f", block.fontSize, (original?.fontSize ?? 0) / 2)) \(block.style.isBold ? "bold" : "") \(block.frame.rounded) from \(original.map { image.placement.local($0.box).rounded } ?? "-")")
                }
            }
            print("OVERLAY \(scene.name): \(last?.blocks.map { "\($0.block.lines.count):\($0.block.text.prefix(12))" } ?? [])")
            if scene.name == "article" {
                let blocks = last?.blocks ?? []
                #expect(last?.problem == nil)
                // Four menu items, a title and nine cells stay apart; only the paragraph has several lines.
                #expect(blocks.filter { $0.block.lines.count > 1 }.map(\.block.lines.count) == [4])
                let answers = Set(blocks.compactMap(\.translation))
                for expected in ["Privacy", "Display settings", "Name", "Before you get started"] {
                    #expect(answers.contains(expected))
                }
                // Black text on white, or nearly white on dark grey, whatever the length of the line.
                for color in blocks.compactMap(\.block.colors?.text) {
                    #expect(isDark ? color.red > 0.8 : color.red < 0.2, "\(color)")
                }
            }
            try photograph(
                CGRect(origin: origin, size: scene.page.size).union(bar.frame).union(overlay.sidePanelView?.frame ?? bar.frame)
                    .insetBy(dx: -20, dy: -20),
                "overlay-\(scene.name)-\(isDark ? "dark" : "light")")
        }
        for problem in [OverglossError.permissionMissing, .protectedContent] {
            overlay.open(message: problem)
            await pump(0.5)
            let bar = try #require(overlay.toolbarView)
            try photograph(bar.frame.insetBy(dx: -30, dy: -30), "overlay-\(problem.logCode)-\(isDark ? "dark" : "light")")
        }
    }
}

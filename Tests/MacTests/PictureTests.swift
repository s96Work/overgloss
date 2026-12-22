import AppKit
import OverglossCore
import OverglossTestSupport
import SwiftUI
import Testing

@testable import OverglossApp
@testable import OverglossMac

/// Draws our own views with our own text. Set OVERGLOSS_PICTURES to a folder to keep the pictures.
@Suite("Pictures", .serialized)
@MainActor
struct PictureTests {
    private static let folder = ProcessInfo.processInfo.environment["OVERGLOSS_PICTURES"]

    private func save(_ view: NSView, _ name: String, dark: Bool = false) throws -> NSBitmapImageRep {
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: view.frame.size), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        let content = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: content)
        // The picture has no window background of its own.
        let context = try #require(
            CGContext(
                data: nil, width: content.pixelsWide, height: content.pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let whole = CGRect(x: 0, y: 0, width: content.pixelsWide, height: content.pixelsHigh)
        context.setFillColor(CGColor(gray: dark ? 0.15 : 0.95, alpha: 1))
        context.fill(whole)
        context.draw(try #require(content.cgImage), in: whole)
        let picture = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
        picture.size = view.bounds.size
        if let folder = Self.folder {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try picture.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return picture
    }

    /// What a person would read in the picture. It is printed, because it holds only our own words.
    private func text(in picture: NSBitmapImageRep, _ name: String) async throws -> String {
        let image = try #require(picture.cgImage)
        let scale = CGFloat(picture.pixelsWide) / picture.size.width
        let lines = try await readBack(image, scale: scale, hint: [.english, .korean])
        let seen = lines.map(\.text).joined(separator: " | ").replacingOccurrences(of: "’", with: "'")
        print("SEEN \(name) \(Int(picture.size.width))x\(Int(picture.size.height)): \(seen)")
        return seen
    }

    /// Prepared answers, so the picture shows real sentences without Apple's languages.
    private static let answers = [
        "변경한 내용을 저장할까요?": "Do you want to save the changes?",
        "저장하지 않으면 마지막으로 저장한 뒤에 바꾼 내용이 모두 사라집니다.":
            "If you don’t save, everything you changed since the last save will be lost.",
        "저장 안 함": "Don’t Save", "취소": "Cancel", "저장": "Save",
    ]

    private func finish(_ image: CapturedImage, into target: LanguageTag, reads: [LanguageTag]) async -> JobSnapshot? {
        let engine = FakeEngine { job, output in
            for segment in job.segments {
                output.yield(TranslatedBlock(id: segment.id, text: await Self.answers[segment.text] ?? "?? \(segment.text)"))
            }
        }
        let coordinator = AppModel.makeCoordinator(engine: engine, recognizer: VisionTextRecognizer(), log: NoLog())
        var last: JobSnapshot?
        for await next in await coordinator.start(
            preferences: LanguagePreferences(target: target, reads: reads), capture: { [image] })
        { last = next }
        return last
    }

    @Test("the Korean sample dialog is read, translated and drawn in place", arguments: [false, true])
    func canvas(isDark: Bool) async throws {
        let image = try #require(SampleImage.make(SampleText.all[0], dark: isDark))
        _ = try save(TranslationCanvas(image: image, index: 0), "sample-original-\(isDark ? "dark" : "light")")
        let snapshot = try #require(await finish(image, into: .english, reads: [.korean]))
        #expect(snapshot.phase == .complete)
        #expect(snapshot.blocks.map(\.translation).filter { $0?.hasPrefix("??") == true } == [])
        #expect(snapshot.blocks.count == 5)
        let canvas = TranslationCanvas(image: image, index: 0)
        canvas.show(snapshot)
        #expect(canvas.accessibilityChildren()?.count == snapshot.blocks.count)
        #expect(canvas.usedArea.width <= SampleImage.size.width + 1)
        let picture = try save(canvas, "sample-translated-\(isDark ? "dark" : "light")")
        let seen = try await text(in: picture, "sample-translated-\(isDark)").replacingOccurrences(of: " | ", with: " ")
        for expected in ["Do you want to save the changes?", "since the last save", "Cancel"] {
            #expect(seen.contains(expected))
        }
        // Nothing of the original shines through.
        #expect(!seen.unicodeScalars.contains { TextScript(letter: $0) == .hangul })
    }

    @Test("every sample we ship is read in its own language", arguments: SampleText.all.map(\.language))
    func samples(language: LanguageTag) async throws {
        let sample = try #require(SampleText.all.first { $0.language == language })
        let image = try #require(SampleImage.make(sample))
        let snapshot = try #require(await finish(image, into: language == .english ? .korean : .english, reads: [language]))
        let sources = snapshot.blocks.map { $0.block.source.language?.bcp47 ?? "unknown" }
        print("SAMPLE \(language.bcp47): \(sources) \(snapshot.blocks.map(\.block.lines.count))")
        for line in snapshot.blocks.flatMap(\.block.lines) { print("  \(line.box.rounded) \(line.text)") }
        #expect(snapshot.blocks.count == 5)
        #expect(snapshot.blocks.allSatisfy { $0.block.source.language?.isSameLanguage(as: language) == true })
    }

    @Test("toolbar", arguments: [false, true])
    func toolbar(isDark: Bool) async throws {
        let image = try #require(SampleImage.make(SampleText.all[0]))
        let model = ToolbarModel()
        model.sourceChoices = [.korean, .japanese]
        model.targetChoices = [.english, .korean]
        model.show(try #require(await finish(image, into: .english, reads: [.korean])))
        #expect(model.title == "Korean to English")
        #expect(model.canCopy)
        #expect(model.spokenResult == "Korean to English. 5 blocks translated.")
        let done = try await show(ToolbarView(model: model, perform: { _ in }), "toolbar-done-\(isDark)", dark: isDark)
        #expect(done.contains("Korean to English"))
        #expect(done.contains("On-device"))
        for problem in [
            OverglossError.permissionMissing, .noText, .pairNotDownloaded(from: .korean, to: .english), .unknownSource,
            .alreadyInTarget(.english),
        ] {
            model.show(problem)
            let seen = try await show(
                ToolbarView(model: model, perform: { _ in }), "toolbar-\(problem.logCode)-\(isDark)", dark: isDark)
            let message = problem.userMessage.replacingOccurrences(of: "’", with: "'")
            #expect(seen.contains(message.split(separator: " ").prefix(3).joined(separator: " ")))
        }
    }

    @discardableResult
    private func show(_ view: some View, _ name: String, dark: Bool = false) async throws -> String {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        #expect(host.frame.width > 20 && host.frame.height > 20)
        let seen = try await text(in: try save(host, name, dark: dark), name)
        #expect(!seen.isEmpty)
        return seen
    }

    @Test("setup and settings", arguments: [false, true])
    func windows(isDark: Bool) async throws {
        let name = "app.overgloss.tests.pictures"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = AppModel(store: SettingsStore(defaults: defaults))
        await model.refresh()
        #expect(!model.translatable.isEmpty)
        #expect(model.sourceChoices.count > 5)
        for step in SetupStep.allCases {
            model.settings.setupStep = step
            try await show(SetupView(model: model, close: {}), "setup-\(step.rawValue)-\(isDark)", dark: isDark)
        }
        try await show(SettingsView(model: model, openSetup: {}), "settings-\(isDark)", dark: isDark)
        HotKeyCenter.shared.removeAll()
    }

    @Test("the area selector dims everything but the area")
    func selector() async throws {
        let page = Page.list(Array(FixtureText.koreanUI.prefix(8)))
        let image = try #require(page.image().source as? CGImagePixels).image
        let display = DisplayGeometry(id: 0, frame: CGRect(origin: CGPoint(x: -100, y: 50), size: page.size), scale: 2)
        let selector = AreaSelector()
        let view = AreaSelectionView(image: image, display: display, selector: selector)
        view.show(CGRect(x: -90, y: 100, width: 300, height: 120))
        let picture = try save(view, "selector")
        let pixels = CGImagePixels(try #require(picture.cgImage))
        let scale = CGFloat(picture.pixelsWide) / picture.size.width
        // The area is at x 10, y 50 from the bottom left of the view.
        func color(x: CGFloat, fromTop y: CGFloat) -> PixelColor? {
            pixels.patch(in: CGRect(x: x * scale, y: y * scale, width: 4, height: 4), maxSide: 4)?[1, 1]
        }
        let inside = try #require(color(x: 300, fromTop: page.size.height - 60))
        let outside = try #require(color(x: 500, fromTop: page.size.height - 60))
        print("SELECTOR inside \(inside.luminance), outside \(outside.luminance)")
        #expect(inside.luminance > 0.95)
        #expect(outside.luminance < 0.6)
        #expect(view.acceptsFirstResponder)
    }

    @Test("dragging and arrow keys make an area")
    func selecting() {
        let selector = AreaSelector()
        selector.began(at: CGPoint(x: 100, y: 100))
        selector.moved(to: CGPoint(x: 40, y: 160))
        #expect(selector.selection == CGRect(x: 40, y: 100, width: 60, height: 60))
        selector.moved(to: CGPoint(x: 101, y: 101))
        selector.ended()
        #expect(selector.selection == nil)
    }

    /// The real panel on the real screen, seen from outside. Only on GitHub's Macs, where nobody is watching.
    @Test(
        "the overlay covers the original on the screen, and Escape closes it",
        .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" && ScreenPermission.isGranted))
    func overlayOnScreen() async throws {
        _ = NSApplication.shared
        let id = try #require(NSScreen.screens.first?.displayNumber)
        let shot = try #require(try await ScreenCaptureService().snapshot(.display(id)).first)
        let scale = shot.placement.display.scale
        // A piece in the middle of the screen, in points from the top left.
        let area = CGRect(x: 200, y: 260, width: 420, height: 90)
        let pixels = CGRect(
            x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale)
        let piece = try #require(shot.cropped(to: pixels))
        let box = CGRect(x: 40 * scale, y: 30 * scale, width: 300 * scale, height: 26 * scale)
        let engine = FakeEngine { job, output in
            for segment in job.segments { output.yield(TranslatedBlock(id: segment.id, text: "Hello from the overlay")) }
        }
        let recognizer = FakeRecognizer(lines: [TextLine(text: "오버레이에서 보내는 인사말입니다", box: box)])
        let coordinator = AppModel.makeCoordinator(engine: engine, recognizer: recognizer, log: NoLog())
        var last: JobSnapshot?
        for await next in await coordinator.start(
            preferences: LanguagePreferences(target: .english, reads: [.korean]), capture: { [piece] })
        { last = next }

        var dismissals = 0
        let overlay = OverlayController(
            actions: OverlayController.Actions(
                retry: {}, download: { _ in }, correctSource: { _ in }, changeTarget: { _ in }, openPermission: {},
                dismissed: { dismissals += 1 }))
        overlay.open([piece], isWholeDisplay: false)
        overlay.show(try #require(last))
        defer { overlay.close() }
        try await Task.sleep(for: .seconds(1))
        #expect(overlay.isVisible)
        let panel = try #require(NSApp.windows.compactMap { $0 as? OverlayPanel }.first { $0.isVisible })
        print("OVERLAY key \(panel.isKeyWindow), app active \(NSApp.isActive), frame \(panel.frame.rounded)")
        #expect(panel.frame == NSScreen.screens.first?.frame)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("overgloss-overlay-test.png")
        defer { try? FileManager.default.removeItem(at: file) }
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        tool.arguments = ["-x", "-m", file.path]
        try tool.run()
        tool.waitUntilExit()
        let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        let screen = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let lines = try await readBack(screen, scale: scale)
        let hello = try #require(lines.first { $0.text.contains("Hello from the overlay") })
        let place = CGRect(
            x: hello.box.minX / scale, y: hello.box.minY / scale, width: hello.box.width / scale,
            height: hello.box.height / scale)
        print("OVERLAY text at \(place.rounded), original at x 240 y 290")
        #expect(abs(place.minX - 240) < 12)
        #expect(abs(place.midY - 303) < 12)
        let title = try #require(lines.first { $0.text.contains("Korean to English") })
        print("OVERLAY toolbar title at \(title.box.rounded)")
        #expect(title.box.minY / scale > area.maxY)

        let escape = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
        panel.sendEvent(escape)
        #expect(!overlay.isVisible)
        #expect(dismissals == 1)
    }
}

import AppKit
import OverglossCore
import OverglossTestSupport
import SwiftUI
import Testing

@testable import OverglossApp
@testable import OverglossMac

/// Tests that show windows or post keys and clicks. One at a time, or a click meant for one lands in another.
@Suite("Windows", .serialized)
@MainActor
enum WindowTests {}

extension WindowTests {
    /// Draws our own views with our own text. Set OVERGLOSS_PICTURES to a folder to keep the pictures.
    @Suite("Pictures", .serialized)
    @MainActor
    struct PictureTests {
        private static let folder = ProcessInfo.processInfo.environment["OVERGLOSS_PICTURES"]

        private func save(_ view: NSView, _ name: String, dark: Bool = false, margin: CGFloat = 0) throws -> NSBitmapImageRep {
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
            let edge = Int(margin * CGFloat(content.pixelsWide) / view.bounds.width)
            let context = try #require(
                CGContext(
                    data: nil, width: content.pixelsWide + 2 * edge, height: content.pixelsHigh + 2 * edge, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let place = CGRect(x: edge, y: edge, width: content.pixelsWide, height: content.pixelsHigh)
            context.setFillColor(CGColor(gray: dark ? 0.15 : 0.95, alpha: 1))
            context.fill(place.insetBy(dx: CGFloat(-edge), dy: CGFloat(-edge)))
            context.draw(try #require(content.cgImage), in: place)
            let picture = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
            picture.size = view.bounds.insetBy(dx: -margin, dy: -margin).size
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
                .alreadyInTarget(.english), .lowMemory(canUseSmallerModel: true),
                .aiModelMissing(from: .english, to: LanguageTag(bcp47: "bn"), bytes: 1_908_528_448),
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
            var seen = try await text(in: try save(host, name, dark: dark), name)
            // Vision sometimes finds nothing in a picture that is little more than one line. More page around it helps.
            if seen.isEmpty { seen = try await text(in: try save(host, name, dark: dark, margin: 40), name) }
            #expect(!seen.isEmpty)
            return seen
        }

        @Test("setup and settings", arguments: [false, true])
        func windows(isDark: Bool) async throws {
            let name = "app.overgloss.tests.pictures"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let model = AppModel(store: SettingsStore(defaults: defaults))
            // Not the languages of the Mac the tests run on.
            model.settings.target = .korean
            model.settings.reads = [.english, .korean]
            await model.refresh()
            #expect(!model.translatable.isEmpty)
            #expect(model.sourceChoices.count > 5)
            for step in SetupStep.allCases {
                model.settings.setupStep = step
                try await show(SetupView(model: model, close: {}), "setup-\(step.rawValue)-\(isDark)", dark: isDark)
            }
            try await show(SettingsView(model: model, openSetup: {}), "settings-\(isDark)", dark: isDark)
            #expect(model.canTranslateIntoTarget)
            #expect(!model.needsAI)
            model.settings.target = LanguageTag(bcp47: "bn")
            #expect(model.canTranslateIntoTarget)
            #expect(model.needsAI)
            // 131: the local AI is loaded early for Chinese too.
            model.settings.target = .korean
            model.settings.reads = [LanguageTag(bcp47: "zh-Hans")]
            #expect(model.usesAI)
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
    }
}

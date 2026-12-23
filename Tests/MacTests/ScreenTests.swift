import AppKit
import OverglossCore
import OverglossTestSupport
import Testing

@testable import OverglossApp
@testable import OverglossMac

extension WindowTests {
    /// The whole path on a real screen: another app's window, capture, Vision, grouping, languages, and the
    /// overlay on top. Only the translations are prepared, because hosted Macs have no Apple languages.
    ///
    /// It opens TextEdit, posts keys and clicks and takes screenshots, so it runs only on GitHub's Macs,
    /// where nobody is watching and screen recording is allowed.
    @Suite(
        "On a real screen", .serialized,
        .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" && ScreenPermission.isGranted))
    @MainActor
    struct ScreenTests {
        static let answers = [
            "파일을 저장할 수 없습니다": "The file could not be saved",
            "비밀번호를 다시 입력하세요": "Enter your password again",
            "인터넷에 연결되어 있지 않습니다": "You are not connected to the internet",
        ]
        static let questions = ["파일을 저장할 수 없습니다", "비밀번호를 다시 입력하세요", "인터넷에 연결되어 있지 않습니다"]

        func openTextEdit() async throws -> (app: NSRunningApplication, file: URL) {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("overgloss-screen-test.rtf")
            let page = NSAttributedString(
                string: Self.questions.joined(separator: "\n\n\n"), attributes: [.font: NSFont.systemFont(ofSize: 18)])
            try page.data(
                from: NSRange(location: 0, length: page.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            ).write(to: file)
            let program = try #require(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit"))
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            let app = try await NSWorkspace.shared.open([file], withApplicationAt: program, configuration: configuration)
            return (app, file)
        }

        private func read(_ image: CapturedImage) async throws -> [TextLine] {
            var lines: [TextLine] = []
            for try await batch in VisionTextRecognizer().recognize(image, hint: [.korean, .english]) { lines += batch.added }
            return lines
        }

        /// Captures until TextEdit has drawn all three lines and they stay where they are: on a slow Mac its toolbar
        /// comes later and moves the text down.
        func captureText(_ display: UInt32) async throws -> (shot: CapturedImage, lines: [TextLine]) {
            var latest: (CapturedImage, [TextLine])?
            for _ in 0..<20 {
                try await Task.sleep(for: .seconds(1))
                let shot = try #require(try await ScreenCaptureService().snapshot(.display(display)).first)
                let geometry = shot.placement.display
                #expect(shot.size.width == (geometry.frame.width * geometry.scale).rounded())
                #expect(shot.size.height == (geometry.frame.height * geometry.scale).rounded())
                let lines = try await read(shot).filter { line in Self.questions.contains { line.text.contains($0) } }
                let old = latest?.1 ?? []
                latest = (shot, lines)
                let isStill = old.count == lines.count && zip(old, lines).allSatisfy { abs($0.box.minY - $1.box.minY) < 2 && abs($0.box.minX - $1.box.minX) < 2 }
                if lines.count == Self.questions.count, isStill { break }
            }
            let found = try #require(latest)
            try #require(found.1.count == Self.questions.count)
            return found
        }

        /// Our own windows are left out of our captures, so this uses the system's tool.
        func screenshot() throws -> CGImage {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("overgloss-screen-test.png")
            defer { try? FileManager.default.removeItem(at: file) }
            let tool = Process()
            tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            tool.arguments = ["-x", "-m", file.path]
            try tool.run()
            tool.waitUntilExit()
            // Read it all now: an image made from a file is decoded later, when the file is gone.
            let source = try #require(CGImageSourceCreateWithData(try Data(contentsOf: file) as CFData, nil))
            return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        }

        func keep(_ image: CGImage, _ name: String) throws {
            guard let folder = ProcessInfo.processInfo.environment["OVERGLOSS_PICTURES"] else { return }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }

        @Test("Korean in another app's window is captured, read and covered in place, and Escape closes it")
        func wholePath() async throws {
            TestApp.run()
            let display = try #require(NSScreen.screens.first?.displayNumber)
            let (textEdit, file) = try await openTextEdit()
            defer {
                textEdit.forceTerminate()
                try? FileManager.default.removeItem(at: file)
            }
            let (shot, originals) = try await captureText(display)
            let scale = shot.placement.display.scale

            // What the user would drag over: the three lines and a little around them.
            let around = originals.dropFirst().reduce(originals[0].box) { $0.union($1.box) }
            let area = around.insetBy(dx: -16 * scale, dy: -12 * scale)
                .intersection(CGRect(origin: .zero, size: shot.size)).integral
            let piece = try #require(shot.cropped(to: area))
            let engine = FakeEngine { job, output in
                for segment in job.segments {
                    let answer = await Self.answers.first { segment.text.contains($0.key) }?.value
                    output.yield(TranslatedBlock(id: segment.id, text: answer ?? "?? \(segment.text)"))
                }
            }
            let coordinator = AppModel.makeCoordinator(engine: engine, recognizer: VisionTextRecognizer(), log: NoLog())
            var last: JobSnapshot?
            for await next in await coordinator.start(
                preferences: LanguagePreferences(target: .english, reads: [.korean]), capture: { [piece] })
            { last = next }
            let snapshot = try #require(last)
            #expect(snapshot.phase == .complete)
            // The area also holds two numbers from TextEdit's ruler, which stay as they are.
            #expect(snapshot.blocks.compactMap(\.translation).sorted() == Self.answers.values.sorted())

            var dismissals = 0
            let overlay = OverlayController(
                actions: OverlayController.Actions(
                    retry: {}, download: { _ in }, correctSource: { _ in }, changeTarget: { _ in }, openPermission: {},
                    dismissed: { dismissals += 1 }))
            overlay.open([piece], isWholeDisplay: false)
            overlay.show(snapshot)
            defer { overlay.close() }
            try await Task.sleep(for: .seconds(1))
            #expect(overlay.isVisible)
            let panel = try #require(NSApp.windows.compactMap { $0 as? OverlayPanel }.first { $0.isVisible })
            #expect(panel.isKeyWindow)
            #expect(panel.frame == NSScreen.screens.first?.frame)
            // TextEdit was opened by us and stays the app the user is in.
            print("SCREEN front app: \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")")

            let screen = try screenshot()
            let seen = try await readBack(screen, scale: scale)
            print("SCREEN sees \(seen.filter { $0.box.intersects(area) }.map(\.text)), \(seen.count) lines in all")
            for (question, answer) in Self.answers {
                // A translation may need two lines, so look for its beginning.
                let start = answer.split(separator: " ").prefix(2).joined(separator: " ")
                let original = try #require(originals.first { $0.text.contains(question) }).box
                let translation = try #require(seen.first { $0.text.hasPrefix(start) }, "\(start) is not on the screen").box
                print("SCREEN \(question) at \(original.rounded), \(answer) at \(translation.rounded)")
                #expect(abs(translation.minX - original.minX) < 12 * scale)
                #expect(abs(translation.midY - original.midY) < 16 * scale)
            }
            let title = try #require(seen.first { $0.text.contains("Korean to English") }).box
            #expect(!title.intersects(area))
            // Only the part of the screen that shows our own test text and our own overlay.
            let ours = area.union(title).insetBy(dx: -30 * scale, dy: -30 * scale)
                .intersection(CGRect(x: 0, y: 0, width: screen.width, height: screen.height)).integral
            try keep(try #require(screen.cropping(to: ours)), "screen-overlay")

            // The next capture shows what is under the overlay.
            let again = try #require(try await ScreenCaptureService().snapshot(.display(display)).first)
            let under = try await read(again).map(\.text).joined(separator: "\n")
            #expect(under.contains(Self.questions[0]))
            #expect(!under.contains("Korean to English"))

            let escape = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                    context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
            panel.sendEvent(escape)
            #expect(!overlay.isVisible)
            #expect(dismissals == 1)
        }
    }
}

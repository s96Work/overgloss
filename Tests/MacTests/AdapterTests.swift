import AppKit
import EngineApple
import OverglossCore
import OverglossMac
import OverglossTestSupport
import Testing

@Suite("Adapters")
struct AdapterTests {
    private func image() -> CGImagePixels {
        let context = CGContext(
            data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        // Core Graphics counts from the bottom, so this is the top left corner of the picture.
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 10, width: 10, height: 10))
        return CGImagePixels(context.makeImage()!)
    }

    @Test("pixels are read from the top left, also after cropping and shrinking")
    func pixels() throws {
        let source = image()
        let whole = try #require(source.patch(in: CGRect(x: 0, y: 0, width: 40, height: 20), maxSide: 100))
        #expect(whole.width == 40 && whole.height == 20)
        #expect(whole[0, 0] == PixelColor(red: 1, green: 0, blue: 0))
        #expect(whole[0, 19] == .white)
        #expect(whole[20, 0] == .white)
        let crop = try #require(source.cropped(to: CGRect(x: 5, y: 5, width: 10, height: 10)))
        #expect(crop.size == CGSize(width: 10, height: 10))
        let part = try #require(crop.patch(in: CGRect(x: 0, y: 0, width: 10, height: 10), maxSide: 100))
        #expect(part[0, 0] == PixelColor(red: 1, green: 0, blue: 0))
        #expect(part[9, 9] == .white)
        let small = try #require(source.patch(in: CGRect(x: 0, y: 0, width: 40, height: 20), maxSide: 20))
        #expect(small.width == 20 && small.height == 10)
        #expect(source.patch(in: CGRect(x: 100, y: 100, width: 5, height: 5), maxSide: 10) == nil)
    }

    @Test("text and background colours are read off drawn text")
    func colors() throws {
        let page = Page(size: CGSize(width: 200, height: 40), lines: [Page.Line(text: "Settings", origin: CGPoint(x: 20, y: 10))])
        let colors = try #require(ColorSampler.colors(of: CGRect(x: 40, y: 22, width: 104, height: 30), in: page.image().source))
        #expect(colors.background == .white)
        #expect(colors.text.luminance < 0.05)
    }

    /// The rows and columns that hold ink when a text is drawn like the overlay draws it, relative to
    /// the measured box.
    private func ink(of text: String, fontSize: CGFloat, size: CGSize) throws -> CGRect {
        let margin: CGFloat = 40
        let width = Int(size.width + margin * 2), height = Int(size.height + margin * 2)
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        let attributes = OverlayText.attributes(for: text, fontSize: fontSize, color: .black)
        NSAttributedString(string: text, attributes: attributes).draw(
            with: CGRect(origin: CGPoint(x: margin, y: margin), size: size), options: OverlayText.drawingOptions, context: nil)
        NSGraphicsContext.restoreGraphicsState()
        let pixels = CGImagePixels(try #require(context.makeImage()))
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        let patch = try #require(pixels.patch(in: all, maxSide: max(width, height)))
        var found = CGRect.null
        for y in 0..<height {
            for x in 0..<width where patch[x, y].luminance < 0.6 {
                found = found.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return found.offsetBy(dx: -margin, dy: -margin)
    }

    @Test("what is drawn stays inside what was measured, in every script")
    func measuring() throws {
        let measurer = SystemTextMeasurer()
        for text in [
            "Settings", "ÅÇÊỆ Ấgjy", "설정", "การตั้งค่า ที่นี่ ผู้ใช้", "الإعدادات", "सेटिंग्स र्कीं", "ဆက်တင်", "ការកំណត់", "اردو ترتیبات", "সেটিংস",
            "設定、変更",
        ] {
            for width: CGFloat in [500, 70] {
                let size = measurer.size(of: text, fontSize: 20, width: width)
                let ink = try ink(of: text, fontSize: 20, size: CGSize(width: max(width, size.width), height: size.height))
                print("MEASURE \(text) in \(Int(width)): \(Int(size.width)) x \(Int(size.height)), ink \(ink.rounded)")
                #expect(!ink.isNull)
                // The overlay leaves one point around the text.
                #expect(ink.minY >= -1)
                #expect(ink.maxY <= size.height + 1)
            }
        }
        #expect(measurer.size(of: "Configuration", fontSize: 20, width: 30).width > 100)
        let one = measurer.size(of: "Settings", fontSize: 20, width: 500)
        let two = measurer.size(of: "Save the file to the disk", fontSize: 20, width: 130)
        #expect(two.height >= one.height * 2 - 1)
    }

    @Test("copying puts the text on the pasteboard")
    @MainActor func pasteboard() {
        let board = NSPasteboard(name: NSPasteboard.Name("app.overgloss.tests"))
        defer { board.releaseGlobally() }
        #expect(LocalPasteboard.copy("저장", to: board))
        #expect(board.string(forType: .string) == "저장")
        #expect(LocalPasteboard.copy("Save", to: board))
        #expect(board.string(forType: .string) == "Save")
        #expect(board.pasteboardItems?.count == 1)
    }

    @Test("shortcuts can be set, replaced and removed, and have names")
    @MainActor func hotKeys() throws {
        let odd = Shortcut(keyCode: 0x40, modifiers: [.control, .option, .shift, .command])
        try HotKeyCenter.shared.set(odd, slot: 90) {}
        try HotKeyCenter.shared.set(odd, slot: 90) {}
        try HotKeyCenter.shared.set(nil, slot: 90) {}
        HotKeyCenter.shared.removeAll()
        #expect(Shortcut.translateArea.displayText == "⌃⌥T")
        #expect(Shortcut.translateDisplay.menuKey == "f")
        #expect(odd.displayText == "⌃⌥⇧⌘F17")
    }

    @Test("without the permission, capturing says so")
    func capturing() async {
        guard !ScreenPermission.isGranted else { return }
        await #expect(throws: OverglossError.permissionMissing) {
            try await ScreenCaptureService().snapshot(.allDisplays)
        }
    }

    /// GitHub's Macs allow screen recording. Skipped elsewhere, because it opens a TextEdit window.
    @Test(
        "text in another app's window is captured and read",
        .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" && ScreenPermission.isGranted))
    @MainActor func capturesAnotherApp() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("overgloss-capture-test.rtf")
        let sentences = ["파일을 저장할 수 없습니다", "The file could not be saved"]
        let page = NSAttributedString(
            string: sentences.joined(separator: "\n\n"), attributes: [.font: NSFont.systemFont(ofSize: 16)])
        try page.data(
            from: NSRange(location: 0, length: page.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        ).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let textEdit = try #require(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit"))
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        let app = try await NSWorkspace.shared.open([file], withApplicationAt: textEdit, configuration: configuration)
        defer { app.forceTerminate() }

        var found: Set<String> = []
        for _ in 0..<15 where found.count < sentences.count {
            try await Task.sleep(for: .seconds(1))
            let shots = try await ScreenCaptureService().snapshot(.allDisplays)
            #expect(shots.count == NSScreen.screens.count)
            for shot in shots {
                let display = shot.placement.display
                #expect(shot.source.size.width == (display.frame.width * display.scale).rounded())
                for try await batch in VisionTextRecognizer().recognize(shot, hint: [.korean, .english]) {
                    for sentence in sentences where batch.added.contains(where: { $0.text.contains(sentence) }) {
                        found.insert(sentence)
                    }
                }
            }
        }
        print("CAPTURE found \(found.sorted())")
        #expect(found.count == sentences.count)
    }
}

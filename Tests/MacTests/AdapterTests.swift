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

    @Test("scripts with tall lines get taller measurements, and long words are reported as too wide")
    func measuring() {
        let measurer = SystemTextMeasurer()
        let latin = measurer.size(of: "Settings", fontSize: 20, width: 500)
        for text in ["설정", "การตั้งค่า", "الإعدادات", "सेटिंग", "ဆက်တင်"] {
            let size = measurer.size(of: text, fontSize: 20, width: 500)
            print("MEASURE \(text): \(size.height) (Latin \(latin.height))")
            #expect(size.height >= latin.height)
        }
        #expect(measurer.size(of: "Configuration", fontSize: 20, width: 30).width > 100)
        let two = measurer.size(of: "Save the file to the disk", fontSize: 20, width: 130)
        #expect(two.height >= latin.height * 2 - 1)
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
}

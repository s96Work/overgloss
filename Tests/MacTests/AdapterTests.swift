import AppKit
import EngineApple
import OverglossCore
import OverglossMac
import OverglossTestSupport
import Testing

@testable import OverglossApp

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
            // Sentences with stacked marks, for the languages only the local AI translates into.
            "আপনি কি পরিবর্তনগুলি সংরক্ষণ করতে চান? স্ত্রী ক্ষ্ম র্ক্ষ্য", "তূর্য ঊর্ধ্ব দুঃখিত",
            "តើអ្នកចង់រក្សាទុកការផ្លាស់ប្តូរទេ? ស្ត្រី ញ៉ាំ ក្រុមគ្រួសារ", "ပြောင်းလဲမှုများကို သိမ်းဆည်းလိုပါသလား။ မြို့ ညွှန်ကြား က္ကြို",
            "کیا آپ تبدیلیاں محفوظ کرنا چاہتے ہیں؟ ٹُھہرِیے", "آپ کی فائل محفوظ نہیں ہو سکی۔ دوبارہ کوشش کریں۔",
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
        // The lines of one text must not touch each other either: the ink of two lines is one line height apart.
        for (language, line) in [("bn", "স্ত্রী ক্ষ্ম র্ক্ষ্য তূর্য"), ("km", "ស្ត្រី ញ៉ាំ ក្រុម ផ្លាស់"), ("my", "မြို့ ညွှန်ကြား က္ကြို"), ("ur", "ٹُھہرِیے کوشش ہیں؟")] {
            let one = measurer.size(of: line, fontSize: 20, width: 900), two = measurer.size(of: "\(line)\n\(line)", fontSize: 20, width: 900)
            let ink = try ink(of: line, fontSize: 20, size: CGSize(width: 900, height: one.height))
            print("LINES \(language): one \(Int(one.height)), two \(Int(two.height)), ink \(ink.rounded)")
            #expect(ink.height <= two.height - one.height + 1, "\(language): lines overlap")
        }
        #expect(measurer.size(of: "Configuration", fontSize: 20, width: 30).width > 100)
        let one = measurer.size(of: "Settings", fontSize: 20, width: 500)
        let two = measurer.size(of: "Save the file to the disk", fontSize: 20, width: 130)
        #expect(two.height >= one.height * 2 - 1)
    }

    @Test("145. text that was wrapped to a width fits into it, whatever the fraction of a point")
    func measuredWidth() {
        let measurer = SystemTextMeasurer(), text = "Somebody left a note, and it says to wait here"
        for step in 0..<40 {
            let width = 70 + CGFloat(step) * 0.27
            for size in [9, 10.2, 12] as [CGFloat] {
                #expect(measurer.size(of: text, style: TextStyle(fontSize: size), width: width).width <= width, "\(size) in \(width)")
            }
        }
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
        #expect(Shortcut.translateArea.displayText == "⌃⌥T")
        #expect(Shortcut.translateDisplay.menuKey == "f")
        #expect(odd.displayText == "⌃⌥⇧⌘F17")
    }

    @Test("leaving the window ends the recording of a shortcut, so the global ones work again")
    @MainActor func recording() {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 200, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let button = ShortcutField.RecorderButton()
        window.contentView?.addSubview(button)
        var began = 0, ended: [Bool] = []
        button.began = { began += 1 }
        button.ended = { ended.append($1) }
        button.start()
        #expect(button.isRecording && began == 1)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        #expect(!button.isRecording)
        #expect(ended == [false])
        // Later news about the window means nothing any more.
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        #expect(ended.count == 1)
    }

    @Test("the overlay lies over everything except menus, and shows tooltips in an app that is never active")
    @MainActor func panel() throws {
        let panel = OverlayPanel(screen: try #require(NSScreen.screens.first), content: NSView())
        let level = panel.level.rawValue
        #expect(level > NSWindow.Level.statusBar.rawValue && level > NSWindow.Level.modalPanel.rawValue)
        #expect(level < NSWindow.Level.popUpMenu.rawValue)
        #expect(panel.allowsToolTipsWhenApplicationIsInactive)
        #expect(!panel.isRestorable)
        #expect(panel.canBecomeKey && !panel.canBecomeMain)
    }

    @Test("156. the font size of the original is known in scripts whose letters join or stack too")
    func originalSize() {
        // One after the other: asked for many fonts at once, macOS's font service stopped answering.
        let texts = [
            "The library opens at nine", "図書館は九時に開きます", "도서관은 아홉 시에 엽니다", "تفتح المكتبة في التاسعة", "لائبریری نو بجے کھلتی ہے",
            "הספרייה נפתחת בתשע", "पुस्तकालय नौ बजे खुलता है", "গ্রন্থাগার নয়টায় খোলে", "ਲਾਇਬ੍ਰੇਰੀ ਨੌਂ ਵਜੇ ਖੁੱਲ੍ਹਦੀ ਹੈ", "પુસ્તકાલય નવ વાગ્યે ખુલે છે",
            "நூலகம் ஒன்பது மணிக்கு திறக்கும்", "గ్రంథాలయం తొమ్మిదికి తెరుస్తారు", "ಗ್ರಂಥಾಲಯ ಒಂಬತ್ತಕ್ಕೆ ತೆರೆಯುತ್ತದೆ", "വായനശാല ഒൻപതിന് തുറക്കും",
            "පුස්තකාලය නවයට විවෘත වේ", "ห้องสมุดเปิดเก้าโมงเช้า", "ຫໍສະໝຸດເປີດເກົ້າໂມງ", "បណ្ណាល័យបើកម៉ោងប្រាំបួន", "စာကြည့်တိုက် ကိုးနာရီဖွင့်သည်",
        ]
        for (text, size) in texts.flatMap({ text in [CGFloat(26), 40, 72].map { (text, $0) } }) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size)]))
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            // Readers leave a little room around the letters.
            let box = CGRect(x: 100, y: 100, width: ink.width + size * 0.1, height: ink.height + size * 0.1)
            let block = TextBlock(id: 1, image: 0, lines: [TextLine(text: text, box: box)], text: text, box: box)
            let placement = ImagePlacement(display: DisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), scale: 2))
            let found = OverlayLayout.original(block, placement, measurer: SystemTextMeasurer()).fontSize * 2
            // Large letters of the system font stand closer together.
            #expect(abs(found / size - 1) < 0.12, "\(text) \(size): \(found)")
        }
    }

    @Test("asking for a download and having it are different things")
    func downloadOutcome() {
        #expect(DownloadOutcome(support: .ready, wasRefused: false) == .ready)
        // Returns at once while macOS is still downloading.
        #expect(DownloadOutcome(support: .needsDownload, wasRefused: false) == .running)
        #expect(DownloadOutcome(support: .needsDownload, wasRefused: true) == .failed)
        // The progress window was closed, but the download had finished.
        #expect(DownloadOutcome(support: .ready, wasRefused: true) == .ready)
    }

    @Test("without the permission, capturing says so")
    func capturing() async {
        guard !ScreenPermission.isGranted else { return }
        await #expect(throws: OverglossError.permissionMissing) {
            try await ScreenCaptureService().snapshot(.allDisplays)
        }
    }
}

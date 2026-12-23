import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossTestSupport
import Testing

@testable import OverglossCore

@Suite("Finding lines and putting them together")
struct LineTests {
    private func word(_ text: String, _ confidence: Int, _ left: Int, _ right: Int) -> ReadWord {
        ReadWord(text, confidence: confidence, left: left, right: right)
    }

    @Test("rows are found one by one, light or dark, close together or not", arguments: [false, true])
    func rows(isDark: Bool) {
        let boxes = (0..<6).map { CGRect(x: 30, y: 20 + 26 * CGFloat($0), width: 160 + 20 * CGFloat($0), height: 14) }
        let image = DrawnLines(width: 400, height: 200, lines: boxes, ink: isDark ? 230 : 20, paper: isDark ? 30 : 250).image
        let found = LineFinder().lines(in: image).sorted { $0.minY < $1.minY }
        #expect(found.count == 6)
        for (one, other) in zip(found, boxes) { #expect(abs(one.midY - other.midY) < 3 && one.minX - other.minX < 4) }
    }

    @Test("nothing is found on an empty picture, a block of colour or a frame")
    func nothing() {
        #expect(LineFinder().lines(in: DrawnLines(width: 300, height: 200, lines: []).image).isEmpty)
        var pixels = [UInt8](repeating: 255, count: 60_000)
        for y in 40..<140 { for x in 50..<250 { pixels[y * 300 + x] = 90 } }
        #expect(LineFinder().lines(in: GrayImage(width: 300, height: 200, pixels: pixels)).isEmpty)
        for y in 42..<138 { for x in 52..<248 { pixels[y * 300 + x] = 255 } }
        #expect(LineFinder().lines(in: GrayImage(width: 300, height: 200, pixels: pixels)).isEmpty)
        #expect(LineFinder().lines(in: GrayImage(width: 1, height: 1, pixels: [0])).isEmpty)
    }

    @Test("a large picture full of specks takes longer in step with its size, not with its square")
    func specks() {
        func time(_ width: Int, _ height: Int) -> Duration {
            var state: UInt64 = 7, pixels = [UInt8](repeating: 240, count: width * height)
            for index in pixels.indices {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                if (state >> 33) % 60 == 0 { pixels[index] = 0 }
            }
            let image = GrayImage(width: width, height: height, pixels: pixels)
            return (0..<2).map { _ in ContinuousClock().measure { _ = LineFinder().lines(in: image) } }.min() ?? .zero
        }
        // Nine times as many pixels. When every speck was compared with every line, it took about 80 times as long.
        let ratio = time(2400, 1500) / time(800, 500)
        #expect(ratio < 30)
    }

    @Test("an icon in front of a line is left out, also when the line is much taller than its letters")
    func iconBeside() {
        // An open square, a gap of 13, then letters of which one goes far down, as in Khmer.
        let letters = CGRect(x: 71, y: 30, width: 110, height: 18), icon = CGRect(x: 34, y: 29, width: 26, height: 20)
        var pixels = DrawnLines(width: 240, height: 90, lines: [letters]).image.pixels
        for y in 0..<20 { for x in 0..<26 where x < 3 || x > 22 || y < 3 || y > 16 || (9...16).contains(x) && (7...12).contains(y) { pixels[(Int(icon.minY) + y) * 240 + Int(icon.minX) + x] = 90 } }
        for y in 48..<63 { for x in 71..<74 { pixels[y * 240 + x] = 0 } }
        let found = LineFinder().lines(in: GrayImage(width: 240, height: 90, pixels: pixels))
        #expect(found.count == 1)
        #expect((found.first?.minX ?? 0) > 65 && (found.first?.maxY ?? 0) >= 60)
    }

    @Test("a line for a reader is dark on white and has the height the reader wants")
    func picture() throws {
        let box = CGRect(x: 30, y: 30, width: 200, height: 16)
        let image = DrawnLines(width: 300, height: 80, lines: [box], ink: 200, paper: 40).image
        let line = try #require(image.line(at: box))
        #expect(line.height == 92 && line.width == 644)
        #expect(line.background > 240 && (line.pixels.min() ?? 255) < 20)
        let large = try #require(image.line(at: CGRect(x: 0, y: 0, width: 300, height: 80)))
        #expect(large.height <= 72)
        #expect(image.line(at: box, height: 32)?.height == 68)
        #expect(image.line(at: CGRect(x: 900, y: 0, width: 20, height: 20)) == nil)
    }

    @Test("Latin words take the place of junk, and nothing else")
    func merging() {
        let own = [word("5ে0", 30, 0, 60), word("খুলুন", 95, 70, 120)]
        #expect(LineMerger.merge(own: own, english: [word("PDF", 90, 0, 58), word("FF", 61, 72, 118)], isRightToLeft: false).map(\.text) == ["PDF", "খুলুন"])
        // English makes up short words where a proper word stands.
        let persian = [word("پیام", 44, 60, 90), word("شد", 92, 0, 50)]
        #expect(LineMerger.merge(own: persian, english: [word("aly", 95, 60, 90)], isRightToLeft: true) == persian)
        // A hole is filled at the right place.
        let hole = [word("ব্যাটারি", 95, 0, 80), word("বাকি", 95, 140, 180)]
        #expect(LineMerger.merge(own: hole, english: [word("85%", 95, 90, 130)], isRightToLeft: false).map(\.text) == ["ব্যাটারি", "85%", "বাকি"])
    }

    @Test("English takes the place of what can't be a word, not of a weak but proper one", arguments: [
        // own, its mark, English, its mark, who wins. All seen on the Mac.
        ("০৪", 92, "GB", 59, true), ("ΡΌΕ", 42, "PDF", 95, true), ("ԲՕՒ", 60, "PDF", 95, true), ("סק", 67, "PDF", 93, true),
        ("৪5%", 83, "85%", 95, true), ("ጊ540", 86, "1,540", 91, true), ("6ഠാഠില", 0, "Google", 96, true), ("۷۷۱-۳1", 66, "Wi-Fi", 51, true),
        ("Εἰγθίοχ", 63, "Firefox", 96, true), ("עוד", 91, "TIY", 86, false), ("60006", 11, "Google", 96, true), ("κλικ", 40, "Dropbox", 91, true),
        ("ફોલ્ક2", 36, "sicse", 87, false), ("ਚੁਣੋ", 30, "ve", 90, false), ("કાઢી", 15, "Sid)", 80, false), ("ફેરફારો", 14, "Sesi2l", 53, false),
        ("ಇಂಟರ್ನೆಟ್", 35, "QOBSEES", 63, false), ("કો", 0, "sel", 85, false), ("ጠቅላላ", 19, "MPAA", 91, false), ("μπαταρίας", 29, "uratapiac", 60, false),
        ("ഇന്റർനെറ്റ്", 0, "soahbamd", 41, false),
    ] as [(String, Int, String, Int, Bool)])
    func plausible(own: String, mark: Int, english: String, englishMark: Int, wins: Bool) {
        let merged = LineMerger.merge(own: [word(own, mark, 0, 50)], english: [word(english, englishMark, 2, 48)], isRightToLeft: false)
        #expect(merged.map(\.text) == [wins ? english : own])
    }

    @Test("a first word with a box as wide as the line doesn't keep the others from being replaced")
    func wideBox() {
        let own = [word("বেটাৰী", 91, 20, 477), word("৪5%", 65, 171, 245), word("বাকী", 96, 269, 368)]
        let english = [word("brat", 60, 20, 477), word("85%", 93, 170, 248)]
        #expect(LineMerger.merge(own: own, english: english, isRightToLeft: false).map(\.text) == ["বেটাৰী", "85%", "বাকী"])
        let hebrew = [word("נותרו", 91, 10, 400), word("8S%", 40, 210, 280), word("בסוללה", 90, 10, 200)]
        #expect(LineMerger.merge(own: hebrew, english: [word("85%", 93, 208, 281)], isRightToLeft: true).map(\.text) == ["נותרו", "85%", "בסוללה"])
    }

    @Test("Latin words in a right-to-left line keep their own order")
    func rightToLeft() {
        let own = [word("פתיחת", 95, 200, 260), word("0£", 10, 60, 190), word("עכשיו", 95, 0, 50)]
        let english = [word("Visual", 95, 60, 120), word("Studio", 95, 126, 190)]
        #expect(LineMerger.merge(own: own, english: english, isRightToLeft: true).map(\.text) == ["פתיחת", "Visual", "Studio", "עכשיו"])
    }

    @Test("two readings of the same Latin words are told from made-up ones")
    func sameText() {
        #expect(LineMerger.isSameText("• Paramètres réseau", "Parametres reseau."))
        #expect(LineMerger.isSameText("Water the plants", "Water tbe plants"))
        #expect(!LineMerger.isSameText("Rumongos Wi-Fi", "Bsfongor Wi-Fi"))
        #expect(LineMerger.confirms([word("Open", 95, 0, 40), word("Firefox", 96, 50, 90)], "Open Firefox"))
        #expect(!LineMerger.confirms([word("Avolyua", 41, 0, 40), word("Firefox", 96, 50, 90)], "Avolyua Firefox"))
        #expect(!LineMerger.isSameText("", "") && !LineMerger.isSameText("PDF", ""))
    }

    @Test("a question mark at the wrong end of a right-to-left line goes to the end")
    func mark() {
        func moved(_ texts: [String]) -> [String] { LineMerger.withMarkAtEnd(texts.map { word($0, 90, 0, 1) }).map(\.text) }
        #expect(moved(["?האם", "לשמור"]) == ["האם", "לשמור?"])
        #expect(moved(["?", "האם", "לשמור"]) == ["האם", "לשמור?"])
        #expect(moved(["האם", "לשמור?"]) == ["האם", "לשמור?"])
        #expect(moved(["?האם", "לשמור?"]) == ["?האם", "לשמור?"])
        #expect(moved(["?"]) == ["?"] && moved([]) == [])
    }

    @Test("old letter forms and invisible marks are repaired")
    func repair() {
        #expect(ReadTextRepair.repaired("നല്\u{200D}കുക") == "നൽകുക")
        #expect(ReadTextRepair.repaired("\u{200F}שלום\u{200E}") == "שלום")
        #expect(ReadTextRepair.repaired("µήνυµα") == "μήνυμα")
        #expect(ReadTextRepair.repaired("കണക്ഷ൯ ഇന്റ൪നെറ്റ് ൯൪") == "കണക്ഷൻ ഇന്റർനെറ്റ് ൯൪")
        #expect(ReadTextRepair.repaired("مى خواهيد كار", as: LanguageTag(bcp47: "fa")) == "می خواهید کار")
        #expect(ReadTextRepair.repaired("আ্যাকাউন্ট") == "অ্যাকাউন্ট")
        #expect(ReadTextRepair.repaired("Αλλαγἡ γλὠσσας ὁλων", as: LanguageTag(bcp47: "el")) == "Αλλαγή γλώσσας όλων")
        #expect(LineMerger.finished([word("بیٹری", 90, 60, 90), word("%85", 90, 0, 50)], as: LanguageTag(bcp47: "ur")).map(\.text) == ["بیٹری", "85%"])
        #expect(ReadTextRepair.repaired("كتاب على", as: LanguageTag(bcp47: "ar")) == "كتاب على")
        #expect(ReadTextRepair.repaired("ທັງຫມົດ ກະທໍານີ້", as: LanguageTag(bcp47: "lo")) == "ທັງໝົດ ກະທຳນີ້")
        // The joiners inside Persian and Sinhala words belong there.
        #expect(ReadTextRepair.repaired("می\u{200C}خواهید") == "می\u{200C}خواهید")
    }

    @Test("of several ticked languages the detector doesn't know, the reader's choice counts")
    func hint() {
        let box = CGRect(x: 0, y: 0, width: 10, height: 10)
        func block(_ hint: String?) -> TextBlock {
            let line = TextLine(text: "फ़ाइल सहेजें", box: box, languageHint: hint.map { LanguageTag(bcp47: $0) })
            return TextBlock(id: 0, lines: [line], text: line.text, box: box)
        }
        let resolver = LanguageResolver(detector: FakeDetector(knows: ["en", "hi"]))
        let both = LanguagePreferences(target: .english, reads: [LanguageTag(bcp47: "hi"), LanguageTag(bcp47: "ne")])
        #expect(resolver.resolve([block("ne")], preferences: both)[0].source.language == LanguageTag(bcp47: "ne"))
        #expect(resolver.resolve([block(nil)], preferences: both)[0].source.language == nil)
    }
}

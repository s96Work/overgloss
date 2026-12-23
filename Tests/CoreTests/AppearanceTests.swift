import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import OverglossCore
import OverglossTestSupport
import Testing

@Suite("Appearance")
struct AppearanceTests {
    private let gray = PixelColor(red: 0.85, green: 0.85, blue: 0.85)
    private let text = CGRect(x: 100, y: 60, width: 80, height: 24)

    private func read(_ patches: [(CGRect, PixelColor)], background: PixelColor = .white) -> TextAppearance {
        AppearanceReader.read(
            text, colors: TextColors(text: .black, background: background),
            in: FakePixels(width: 1200, height: 400, patches: patches))
    }

    @Test("a button around the text is found, with its size")
    func plate() {
        let button = CGRect(x: 70, y: 48, width: 140, height: 48)
        let found = read([(button, gray)], background: gray)
        #expect(found.isOnPlate)
        #expect(abs(found.plain.minX - 70) < 2 && abs(found.plain.maxX - 210) < 2)
        #expect(abs(found.plain.minY - 48) < 2 && abs(found.plain.maxY - 96) < 2)
    }

    @Test("a thin outline is a button too")
    func outline() {
        let edges = [
            CGRect(x: 70, y: 48, width: 140, height: 2), CGRect(x: 70, y: 94, width: 140, height: 2),
            CGRect(x: 70, y: 48, width: 2, height: 48), CGRect(x: 208, y: 48, width: 2, height: 48),
        ]
        #expect(read(edges.map { ($0, gray) }).isOnPlate)
    }

    @Test("other text around it is not a button, but ends the plain area")
    func otherText() {
        func word(_ box: CGRect) -> [(CGRect, PixelColor)] {
            stride(from: box.minX, to: box.maxX, by: 9).map { (CGRect(x: $0, y: box.minY + 5, width: 3, height: box.height - 9), .black) }
        }
        let around = [
            CGRect(x: 0, y: 60, width: 70, height: 24), CGRect(x: 220, y: 60, width: 90, height: 24),
            CGRect(x: 100, y: 16, width: 80, height: 24), CGRect(x: 100, y: 104, width: 80, height: 24),
        ].flatMap(word)
        let found = read(around)
        #expect(!found.isOnPlate)
        #expect(found.plain.minX > 60 && found.plain.minX < 75)
        #expect(abs(found.plain.maxX - 220) < 3)
        #expect(found.plain.maxY < 115)
    }

    @Test("an empty page is plain far beyond the text")
    func empty() {
        let found = read([])
        #expect(!found.isOnPlate)
        #expect(found.plain.minX == 0 && found.plain.maxX > 1000)
        #expect(found.strokeWidth == nil)
    }

    @Test("thick strokes are bold, also when their edges are blurred", arguments: [1, 1.7])
    func strokes(shift: CGFloat) throws {
        func width(_ stroke: CGFloat) throws -> CGFloat {
            let strokes = stride(from: text.minX + 2, to: text.maxX - 6, by: 13).flatMap { x in
                // Half of the edge pixels' colour stands in for a blurred edge.
                [
                    (CGRect(x: x, y: 62, width: stroke, height: 20), PixelColor.black),
                    (CGRect(x: x - 1, y: 62, width: 1, height: 20), PixelColor(red: 0.5, green: 0.5, blue: 0.5)),
                    (CGRect(x: x + stroke, y: 62, width: 1, height: 20), PixelColor(red: 0.5, green: 0.5, blue: 0.5)),
                ]
            }
            return try #require(read(strokes).strokeWidth)
        }
        let thin = try width(shift.rounded() + 1), thick = try width(shift.rounded() + 3)
        #expect(thick > thin * 1.35)
        #expect(!FontEstimate.isBold(strokeWidth: 2.4, fontSize: 26, text: "Save"))
        #expect(FontEstimate.isBold(strokeWidth: 3.9, fontSize: 26, text: "Save"))
    }

    /// Boxes that Vision really returned, at two pixels a point.
    @Test("the font size comes from the letters, not from the height of the box", arguments: [
        ("Save", 63, 24, 26), ("Cancel", 85, 22, 26), ("Don't Save", 129, 24, 26), ("Do you want to save the changes?", 493, 31, 30),
        ("If you don't save, everything you changed", 509, 36, 26), ("since the last save will be lost.", 368, 24, 26),
        ("저장", 52, 28, 26), ("변경한 내용을 저장할까요?", 324, 40, 30), ("저장하지 않으면 마지막으로 저장한 뒤에", 414, 28, 26),
        ("変更内容を保存しますか？", 344, 37, 30), ("保存しない", 132, 32, 26), ("¿Quieres guardar los cambios?", 454, 40, 30),
        ("Möchten Sie die Änderungen sichern?", 556, 36, 30), ("Enregistrer", 138, 30, 26),
    ] as [(String, CGFloat, CGFloat, CGFloat)])
    func fontSize(text: String, width: CGFloat, height: CGFloat, expected: CGFloat) {
        let size = FontEstimate.size(of: text, box: CGRect(x: 0, y: 0, width: width, height: height))
        #expect(abs(size - expected) <= expected * 0.12, "\(size)")
    }

    /// Strokes that a Mac really measured, as shares of the font size in pixels.
    @Test("normal and medium text is not bold, semibold and bold text is", arguments: [
        ("Save the file", 11, 0.108, 0.121, 0.131), ("Save the file", 26, 0.085, 0.100, 0.110), ("ÜBERSICHT", 26, 0.089, 0.106, 0.117),
        ("저장하지 않으면", 11, 0.113, 0.120, 0.127), ("저장하지 않으면", 26, 0.077, 0.087, 0.097), ("変更を保存", 13, 0.109, 0.120, 0.129),
        ("ファイルを開く", 26, 0.087, 0.097, 0.107), ("Сохранить", 26, 0.087, 0.104, 0.116), ("الإعدادات", 26, 0.081, 0.092, 0.103),
    ] as [(String, CGFloat, CGFloat, CGFloat, CGFloat)])
    func bold(text: String, size: CGFloat, regular: CGFloat, medium: CGFloat, semibold: CGFloat) {
        #expect(!FontEstimate.isBold(strokeWidth: regular * size, fontSize: size, text: text))
        #expect(!FontEstimate.isBold(strokeWidth: medium * size, fontSize: size, text: text))
        #expect(FontEstimate.isBold(strokeWidth: semibold * size, fontSize: size, text: text))
    }

    /// Takes whole pixels only, as the Mac's pictures do, and notes when a piece would have to be shrunk.
    private final class WholePixels: PixelSource, @unchecked Sendable {
        let base: FakePixels
        private(set) var shrunk: [CGRect] = []
        init(_ base: FakePixels) { self.base = base }
        var size: CGSize { base.size }
        func cropped(to rect: CGRect) -> (any PixelSource)? { nil }
        func patch(in rect: CGRect, maxSide: Int) -> PixelPatch? {
            let whole = rect.integral.intersection(CGRect(origin: .zero, size: size))
            if max(whole.width, whole.height) > CGFloat(maxSide) { shrunk.append(whole) }
            return base.patch(in: whole, maxSide: maxSide)
        }
    }

    @Test("strokes are measured on the picture's own pixels, also when the box starts between two of them")
    func fractionalBox() throws {
        // Vision's boxes are never whole pixels. Shrinking by half a percent blurs normal text into bold text.
        let strokes = stride(from: CGFloat(30), to: 210, by: 7).map { (CGRect(x: $0, y: 40, width: 2, height: 16), PixelColor.black) }
        let source = WholePixels(FakePixels(width: 400, height: 100, patches: strokes))
        for shift in stride(from: CGFloat(0), to: 1, by: 0.2) {
            let box = CGRect(x: 28 + shift, y: 38 + shift, width: 184.3, height: 20.4)
            let found = AppearanceReader.read(box, colors: TextColors(text: .black, background: .white), in: source)
            #expect(abs(try #require(found.strokeWidth) - 1.8) < 0.15)
        }
        #expect(source.shrunk.filter { $0.width < 215 && $0.height < 30 && $0.minX > 20 }.isEmpty)
    }

    @Test("a line right above the text doesn't end the free space beside it")
    func lineAbove() {
        // The ruler in TextEdit: its edge runs along the top of the first line's box.
        let ink = stride(from: CGFloat(30), to: 120, by: 7).map { (CGRect(x: $0, y: 43, width: 2, height: 14), PixelColor.black) }
        let ruler = (CGRect(x: 0, y: 39, width: 400, height: 2), PixelColor(red: 0.7, green: 0.7, blue: 0.7))
        let source = FakePixels(width: 400, height: 100, patches: ink + [ruler])
        let found = AppearanceReader.read(
            CGRect(x: 29, y: 40, width: 94, height: 20), colors: TextColors(text: .black, background: .white), in: source)
        #expect(found.plain.maxX > 350)
    }

    @Test("light text on dark looks thicker, and a word of a few letters needs clearer signs")
    func boldOnDark() {
        // Normal text of 14 and 26 pixels, and a semibold title.
        #expect(!FontEstimate.isBold(strokeWidth: 0.110 * 14, fontSize: 14, text: "개인정보 처리 방침", isLightOnDark: true))
        #expect(!FontEstimate.isBold(strokeWidth: 0.111 * 26, fontSize: 26, text: "12 MB", isLightOnDark: true))
        #expect(FontEstimate.isBold(strokeWidth: 0.121 * 26, fontSize: 26, text: "Save", isLightOnDark: true))
        // Normal Urdu is nearly as thick as bold Arabic.
        for (size, urdu, arabic) in [(11, 0.132, 0.143), (13, 0.121, 0.135), (22, 0.108, 0.129), (28, 0.107, 0.133), (56, 0.093, 0.120)]
            as [(CGFloat, CGFloat, CGFloat)]
        {
            #expect(!FontEstimate.isBold(strokeWidth: urdu * size, fontSize: size, text: "محفوظ کریں", isLightOnDark: true))
            #expect(FontEstimate.isBold(strokeWidth: arabic * size, fontSize: size, text: "الإعدادات", isLightOnDark: true))
        }
        // Thai has thin loops, which fill up most.
        for (size, normal, bold) in [(13, 0.127, 0.144), (18, 0.112, 0.132), (26, 0.099, 0.119), (56, 0.081, 0.097)] as [(CGFloat, CGFloat, CGFloat)] {
            #expect(!FontEstimate.isBold(strokeWidth: normal * size, fontSize: size, text: "การตั้งค่า", isLightOnDark: true))
            #expect(FontEstimate.isBold(strokeWidth: bold * size, fontSize: size, text: "การตั้งค่า", isLightOnDark: true))
        }
        #expect(FontEstimate.isBold(strokeWidth: 0.113 * 42, fontSize: 42, text: "Before you get started", isLightOnDark: true))
    }

    @Test("a tall box with several Chinese, Japanese or Korean letters is a column", arguments: [
        ("春の一日", 68, 196, true), ("行くことにしました。", 46, 341, true), ("保存", 26, 56, true), ("保存", 52, 28, false),
        ("日", 26, 28, false), ("I", 4, 26, false), ("Save", 63, 24, false),
    ] as [(String, CGFloat, CGFloat, Bool)])
    func columns(text: String, width: CGFloat, height: CGFloat, expected: Bool) {
        #expect(VerticalText.isColumn(text, CGRect(x: 0, y: 0, width: width, height: height)) == expected)
    }
}

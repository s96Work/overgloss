import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import OverglossCore
import OverglossTestSupport
import Testing

@Suite("Labels read as one line")
struct WideGapTests {
    /// A line drawn as one stroke a letter, with `gaps` in points after the words, at 2x.
    private func parts(_ words: [String], gaps: [CGFloat], size: CGFloat = 13, isRightToLeft: Bool = false) -> [(text: String, box: CGRect)] {
        let scale: CGFloat = 2, em = size * scale
        var x: CGFloat = 200, patches: [(CGRect, PixelColor)] = []
        for (index, word) in (isRightToLeft ? words.reversed() : words).enumerated() {
            for letter in word {
                let width = (FontEstimate.width(of: String(letter)) ?? 0.45) * em
                patches.append((CGRect(x: x + 1, y: 20, width: max(2, width * 0.8), height: em * 0.7), .black))
                x += width
            }
            if index < words.count - 1 { x += gaps[index] * scale }
        }
        let line = TextLine(
            text: words.joined(separator: " "), box: CGRect(x: 199, y: 18, width: x - 199, height: em * 0.9),
            colors: TextColors(text: .black, background: .white))
        return WideGaps.split(
            line, colors: TextColors(text: .black, background: .white), in: FakePixels(width: 3000, height: 100, patches: patches)
        ).map { ($0.text, $0.box) }
    }

    @Test("titles in a menu bar come apart, words of one title stay together")
    func menuBar() throws {
        let two = parts(["File", "Edit"], gaps: [21])
        #expect(two.map(\.text) == ["File", "Edit"])
        let first = try #require(two.first).box, second = try #require(two.last).box
        #expect(abs(first.minX - 201) < 3 && second.minX - first.maxX > 36)
        #expect(parts(["Window", "Help"], gaps: [21]).map(\.text) == ["Window", "Help"])
        #expect(parts(["파일", "편집", "보기"], gaps: [20, 20]).map(\.text) == ["파일", "편집", "보기"])
        #expect(parts(["Browser", "Window", "Tab", "Help"], gaps: [4, 21, 21]).map(\.text) == ["Browser Window", "Tab", "Help"])
        #expect(parts(["Name", "Date", "Modified", "Size"], gaps: [90, 4, 60]).map(\.text) == ["Name", "Date Modified", "Size"])
        #expect(parts(["ملف", "تحرير", "عرض"], gaps: [21, 21], isRightToLeft: true).map(\.text) == ["ملف", "تحرير", "عرض"])
    }

    @Test("ordinary, loosely set and justified text stays whole, and so do a clock and an item with its number")
    func wholes() {
        for (words, gaps, size) in [
            (["Save", "the", "file"], [4, 4], 13), (["Wed", "Dec", "23", "12:56", "AM"], [4, 4, 9, 4], 13),
            (["a", "narrow", "justified", "column"], [13, 14, 13], 13), (["one", "two", "three", "four"], [7, 17, 8], 13),
            (["1.", "Open", "the", "door"], [30, 4, 4], 13), (["•", "문을", "여세요"], [24, 4], 13), (["A", "B"], [3], 13),
        ] as [([String], [CGFloat], CGFloat)] {
            #expect(parts(words, gaps: gaps, size: size).map(\.text) == [words.joined(separator: " ")])
        }
    }
}

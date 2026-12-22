import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossCore
import OverglossTestSupport
import Testing

@Suite("Grouping")
struct GroupingTests {
    private func texts(
        _ lines: [TextLine], words: any WordChecking = NoWordCheck()
    ) async -> [String] {
        await BlockGrouper(words: words).group(lines).map(\.text)
    }

    @Test("4: two close lines in one column become one block")
    func twoLines() async {
        let blocks = await BlockGrouper().group([
            line("The file could not be saved", y: 0, width: 270),
            line("because the disk is full.", y: 26, width: 250),
        ])
        #expect(blocks.map(\.text) == ["The file could not be saved because the disk is full."])
        #expect(blocks.first?.box == CGRect(x: 0, y: 0, width: 270, height: 46))
        #expect(blocks.first?.lines.count == 2)
    }

    @Test("4: lines far apart stay separate")
    func farApart() async {
        let result = await texts([
            line("The file could not be saved", y: 0, width: 270),
            line("because the disk is full.", y: 40, width: 250),
        ])
        #expect(result.count == 2)
    }

    @Test("5: two columns stay separate")
    func columns() async {
        let result = await texts([
            line("Left column first line", x: 0, y: 0, width: 220),
            line("Right column first line", x: 300, y: 1, width: 230),
            line("left column second line", x: 0, y: 26, width: 225),
            line("right column second one", x: 300, y: 27, width: 228),
        ])
        #expect(result == [
            "Left column first line left column second line",
            "Right column first line right column second one",
        ])
    }

    @Test("6: a heading and its paragraph stay separate")
    func heading() async {
        let result = await texts([
            line("Privacy and security", y: 0, width: 300, height: 30),
            line("Your screen never leaves this Mac and", y: 38, width: 370),
            line("nothing is saved to the disk.", y: 64, width: 280),
        ])
        #expect(result == [
            "Privacy and security",
            "Your screen never leaves this Mac and nothing is saved to the disk.",
        ])
    }

    @Test("6: a heading in another colour stays separate")
    func coloredHeading() async {
        let blue = TextColors(text: PixelColor(red: 0, green: 0.3, blue: 1), background: .white)
        let black = TextColors(text: .black, background: .white)
        let result = await texts([
            line("Read the whole release note here", y: 0, width: 320, colors: blue),
            line("Version two has many changes.", y: 26, width: 290, colors: black),
        ])
        #expect(result.count == 2)
    }

    @Test("7: list items stay separate", arguments: ["• ", "- ", "1. ", "12) ", "가. ", "① "])
    func listItems(marker: String) async {
        let result = await texts([
            line(marker + "Choose the folder to share", y: 0, width: 280),
            line(marker + "Choose who can open it", y: 26, width: 260),
            line(marker + "Send them the link to it", y: 52, width: 270),
        ])
        #expect(result.count == 3)
    }

    @Test("7: a list item keeps the lines set in under it, and text after the list is its own block")
    func listItemWithTwoLines() async {
        let result = await texts([
            line("• Choose the folder that you want", y: 0, width: 330),
            line("to share with your team", x: 20, y: 26, width: 230),
            line("After that, wait for the others.", y: 52, width: 320),
        ])
        #expect(result == [
            "• Choose the folder that you want to share with your team", "After that, wait for the others.",
        ])
    }

    @Test("a number inside a sentence is not a list marker")
    func numberIsNotAList() async {
        let result = await texts([
            line("The new version was released in", y: 0, width: 310),
            line("2024 and has been updated since.", y: 26, width: 320),
        ])
        #expect(result.count == 1)
    }

    @Test("menu items stay separate although they are close")
    func menu() async {
        let result = await texts([
            line("New Window", y: 0, width: 88),
            line("Open…", y: 28, width: 44),
            line("Save As…", y: 56, width: 66),
            line("Print", y: 84, width: 38),
        ])
        #expect(result == ["New Window", "Open…", "Save As…", "Print"])
    }

    // MARK: - 8: joining

    @Test("8: Japanese lines join with no space")
    func japanese() async {
        let result = await texts([
            line("設定を変更するには、もう一度", y: 0, width: 280),
            line("ログインしてください。", y: 26, width: 220),
        ])
        #expect(result == ["設定を変更するには、もう一度ログインしてください。"])
    }

    @Test("8: English words at a Japanese line break keep their space")
    func japaneseWithEnglish() async {
        let result = await texts([
            line("このアプリを使うにはMac OS", y: 0, width: 250),
            line("Sequoiaが必要になります。", y: 26, width: 245),
        ])
        #expect(result == ["このアプリを使うにはMac OS Sequoiaが必要になります。"])
    }

    @Test("8: English lines join with one space")
    func english() async {
        let result = await texts([
            line("Your changes will be lost ", y: 0, width: 260),
            line(" if you don't save them.", y: 26, width: 240),
        ])
        #expect(result == ["Your changes will be lost if you don't save them."])
    }

    @Test("8: Korean joins with a space when it wraps at words")
    func koreanWordWrap() async {
        // The first line ends well before the edge, so the wrap was at a space.
        let result = await texts(
            [
                line("변경한 내용을 저장하지 않으면", y: 0, width: 250),
                line("사라지게 되므로 지금 바로 저장하세요", y: 26, width: 310),
                line("그리고 다시 시도하세요", y: 52, width: 190),
            ], words: FakeWords(["않으면사라지게"]))
        #expect(result == ["변경한 내용을 저장하지 않으면 사라지게 되므로 지금 바로 저장하세요 그리고 다시 시도하세요"])
    }

    @Test("8: Korean joins with no space when a word is split")
    func koreanSplitWord() async {
        let result = await texts(
            [
                line("변경한 내용이 있으면 저장하", y: 0, width: 260),
                line("세요. 저장하지 않으면 사라집", y: 26, width: 262),
                line("니다.", y: 52, width: 45),
            ], words: FakeWords(["저장하세요", "사라집니다"]))
        #expect(result == ["변경한 내용이 있으면 저장하세요. 저장하지 않으면 사라집니다."])
    }

    @Test("8: full Korean lines still get a space where two whole words meet")
    func koreanFullLinesAtWords() async {
        let result = await texts(
            [
                line("변경한 내용을 모두 저장", y: 0, width: 230),
                line("파일 이름을 입력하세요", y: 26, width: 228),
            ], words: FakeWords(["저장", "파일", "저장파일"]))
        #expect(result == ["변경한 내용을 모두 저장 파일 이름을 입력하세요"])
    }

    @Test("8: without a dictionary Korean joins with a space")
    func koreanWithoutDictionary() async {
        let result = await texts([
            line("변경한 내용을 모두 저장", y: 0, width: 230), line("하고 창을 닫습니다", y: 26, width: 190),
        ])
        #expect(result == ["변경한 내용을 모두 저장 하고 창을 닫습니다"])
    }

    // MARK: - 9: hyphens

    @Test("9: a word broken by a hyphen is repaired, a real hyphen stays")
    func hyphens() async {
        let words = FakeWords(["example", "well", "known"])
        #expect(
            await texts(
                [line("This is only one exam-", y: 0, width: 220), line("ple of the problem.", y: 26, width: 190)],
                words: words) == ["This is only one example of the problem."])
        #expect(
            await texts(
                [line("The problem is well-", y: 0, width: 200), line("known to the team.", y: 26, width: 180)],
                words: words) == ["The problem is well-known to the team."])
    }

    @Test("9: the same without a dictionary")
    func hyphensWithoutDictionary() async {
        #expect(
            await texts([line("This is an exam-", y: 0, width: 160), line("ple of it.", y: 26, width: 100)])
                == ["This is an example of it."])
        #expect(
            await texts([line("The issue is well-", y: 0, width: 180), line("known to all.", y: 26, width: 130)])
                == ["The issue is well-known to all."])
        #expect(
            await texts([line("Nothing found -", y: 0, width: 150), line("try it again.", y: 26, width: 130)])
                == ["Nothing found - try it again."])
    }

    // MARK: - What the OCR engine says

    @Test("the OCR engine's word on line breaks overrides the geometry")
    func continuationHint() async {
        #expect(
            await texts([
                line("Short", y: 0, width: 50, continues: true),
                line("but this one goes on for longer", y: 32, width: 310),
            ]).count == 1)
        #expect(
            await texts([
                line("The file could not be saved", y: 0, width: 270, continues: false),
                line("because the disk is full.", y: 26, width: 250),
            ]).count == 2)
    }

    @Test("vertical Japanese columns are read from right to left")
    func vertical() async {
        let blocks = await BlockGrouper().group([
            line("今日はとても", x: 100, y: 0, width: 20, height: 120, vertical: true),
            line("いい天気です", x: 74, y: 0, width: 20, height: 118, vertical: true),
        ])
        #expect(blocks.map(\.text) == ["今日はとてもいい天気です"])
        #expect(blocks.first?.isVertical == true)
        #expect(blocks.first?.lineHeight == 20)
    }

    @Test("right-to-left lines align on their right edge")
    func arabic() async {
        let result = await texts([
            line("تعذر حفظ الملف لأن القرص", x: 100, y: 0, width: 240),
            line("ممتلئ", x: 285, y: 26, width: 55),
        ])
        #expect(result == ["تعذر حفظ الملف لأن القرص ممتلئ"])
    }

    @Test("blocks come in reading order, numbered from zero, and blank lines are dropped")
    func order() async {
        let blocks = await BlockGrouper().group([
            line("Cancel", x: 300, y: 201, width: 60), line("  ", y: 100, width: 40),
            line("Delete", x: 200, y: 200, width: 60), line("Delete this file?", y: 0, width: 170),
        ])
        #expect(blocks.map(\.text) == ["Delete this file?", "Delete", "Cancel"])
        #expect(blocks.map(\.id) == [0, 1, 2])
    }

    @Test("nothing in, nothing out")
    func empty() async { #expect(await texts([]).isEmpty) }
}

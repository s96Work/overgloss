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
        let result = await texts([
            line("변경한 내용을 저장하지 않으면", y: 0, width: 250),
            line("사라지게 되므로 지금 바로 저장하세요", y: 26, width: 310),
            line("그리고 다시 시도하세요", y: 52, width: 190),
        ])
        #expect(result == ["변경한 내용을 저장하지 않으면 사라지게 되므로 지금 바로 저장하세요 그리고 다시 시도하세요"])
    }

    @Test("8: Korean joins with no space when the next line starts with an ending")
    func koreanSplitWord() async {
        let result = await texts([
            line("변경한 내용이 있으면 저장하", y: 0, width: 260),
            line("세요. 저장하지 않으면 사라집", y: 26, width: 262),
            line("니다.", y: 52, width: 45),
        ])
        #expect(result == ["변경한 내용이 있으면 저장하세요. 저장하지 않으면 사라집니다."])
    }

    @Test("8: full Korean lines get a space when the next line starts with a word")
    func koreanFullLinesAtWords() async {
        for next in ["파일 이름을 입력하세요", "이 이름을 입력하세요", "합니다 그리고 다시 하세요"] {
            let result = await texts([
                line("변경한 내용을 모두 저장", y: 0, width: 230), line(next, y: 26, width: 228),
            ])
            #expect(result == ["변경한 내용을 모두 저장 \(next)"])
        }
    }

    @Test("6: a title close to its text stays separate, because its line distance is different")
    func titleWithSmallGap() async {
        // Laid out like our sample dialog, a 15 pt title over 13 pt text at 2x, in boxes as tall as Vision's.
        for (title, first, second, titleWidth) in [
            ("Do you want to save the changes?", "If you don’t save, everything you changed", "since the last save will be lost.", 494),
            ("¿Quieres guardar los cambios?", "Si no los guardas, perderás todo lo que", "cambiaste desde la última vez.", 500),
        ] {
            let result = await texts([
                line(title, y: 38, width: CGFloat(titleWidth), height: 48),
                line(first, y: 105, width: 520, height: 40),
                line(second, y: 143, width: 392, height: 40),
            ])
            #expect(result == [title, first + " " + second])
        }
    }

    @Test("4: a line without tall letters has a flatter box, but still belongs to its paragraph")
    func flatLine() async {
        let result = await texts([
            line("If you don’t save, everything you changed", y: 105, width: 520, height: 40),
            line("since our last server room was", y: 150, width: 380, height: 27),
        ])
        #expect(result.count == 1)
        // The same boxes around letters of another size.
        let other = await texts([
            line("If you don’t save, everything you changed", y: 105, width: 520, height: 40),
            line("since our last server room was", y: 150, width: 300, height: 27),
        ])
        #expect(other.count == 2)
    }

    @Test("4: uneven boxes from the reader don't break a paragraph")
    func unevenBoxes() async {
        // Measured with Vision on evenly spaced lines.
        let boxes: [(CGFloat, CGFloat, CGFloat)] = [(30, 695, 31), (55, 672, 40), (89, 712, 45), (132, 639, 37)]
        let lines = [
            "When this is on, you can translate the text on your screen",
            "right away. All of the work happens on this device, and",
            "nothing is ever sent anywhere else. The first time you use",
            "a language, some files have to be downloaded once.",
        ]
        let result = await texts(
            zip(lines, boxes).map { line($0, y: $1.0, width: $1.1, height: $1.2) })
        #expect(result == [lines.joined(separator: " ")])
    }

    /// 15 pt text at 2x, 27 pt from line to line. The boxes are measured on rendered text; the last line of the
    /// English and Bengali ones has no tall letters, so it is much flatter.
    static let shortLastLines: [(language: String, lines: [(text: String, box: CGRect)])] = [
        ("ko", [
            ("오버글로스는 화면에 보이는 글자를 읽어서 바로 번역해 주는", CGRect(x: 340, y: 49, width: 749, height: 30)),
            ("프로그램입니다. 모든 작업은 이 기기에서 이루어지며 어떤 내용도", CGRect(x: 340, y: 104, width: 811, height: 29)),
            ("밖으로 보내지 않습니다. 처음 사용할 때에는 언어 파일을 한 번", CGRect(x: 340, y: 157, width: 772, height: 30)),
            ("내려받아야 합니다.", CGRect(x: 340, y: 211, width: 238, height: 30)),
        ]),
        ("ja", [
            ("このアプリは画面に見えている文字を読み取り、その場で翻訳し", CGRect(x: 340, y: 49, width: 867, height: 30)),
            ("ます。すべての処理はこの端末の中で行われ、内容が外に送られ", CGRect(x: 340, y: 103, width: 863, height: 30)),
            ("ることはありません。初めて使うときだけ、言語のファイルを一度", CGRect(x: 340, y: 157, width: 898, height: 30)),
            ("ダウンロードします。", CGRect(x: 340, y: 211, width: 297, height: 29)),
        ]),
        ("en", [
            ("This app reads the text on your screen and translates it right", CGRect(x: 340, y: 46, width: 799, height: 28)),
            ("away. Everything happens on this device, and nothing is ever", CGRect(x: 340, y: 100, width: 812, height: 28)),
            ("sent anywhere else. The first time you use a language, its files", CGRect(x: 340, y: 154, width: 827, height: 28)),
            ("are on a server.", CGRect(x: 340, y: 214, width: 208, height: 16)),
        ]),
        ("bn", [
            ("এই অ্যাপ আপনার পর্দায় দেখা যায় এমন লেখা পড়ে এবং সঙ্গে সঙ্গে", CGRect(x: 340, y: 40, width: 792, height: 33)),
            ("অনুবাদ করে। সব কাজ এই যন্ত্রেই হয় এবং কোনো কিছু কখনও বাইরে", CGRect(x: 339, y: 94, width: 819, height: 37)),
            ("পাঠানো হয় না। প্রথমবার ব্যবহারের সময় ভাষার ফাইল একবার", CGRect(x: 340, y: 147, width: 739, height: 31)),
            ("নামাতে হবে।", CGRect(x: 339, y: 209, width: 149, height: 23)),
        ]),
    ]

    /// `padding`: Vision's boxes are a little larger than the letters.
    @Test("4: the short last line of a paragraph stays with it", arguments: [0, 3], ["ko", "ja", "en", "bn"])
    func shortLastLine(padding: CGFloat, language: String) async throws {
        let page = try #require(Self.shortLastLines.first { $0.language == language }).lines
        let strokes = page.flatMap { line in
            stride(from: line.box.minX + 2, to: line.box.maxX - 2, by: 8).map {
                (CGRect(x: $0, y: line.box.minY, width: 2, height: line.box.height), PixelColor.black)
            }
        }
        let source = FakePixels(width: 1440, height: 400, patches: strokes)
        // As the coordinator does it: the colours come from the picture.
        let lines = page.map { text, box in
            let box = box.insetBy(dx: -padding, dy: -padding)
            return TextLine(text: text, box: box, colors: ColorSampler.colors(of: box, in: source))
        }
        let blocks = await BlockGrouper().group(lines)
        #expect(blocks.map(\.lines.count) == [4])
        #expect(blocks.first?.colors?.text == .black)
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

    // MARK: - Found by attacking the rules

    /// Lines as Vision boxes them: letters about half as wide as they are high, Korean ones almost as wide.
    private func typeset(
        _ lines: [String], y: CGFloat = 0, size: CGFloat = 26, spacing: CGFloat, center: CGFloat? = nil
    ) -> [TextLine] {
        lines.enumerated().map { index, text in
            let width = text.reduce(0) { sum, letter -> CGFloat in
                sum + ((letter.unicodeScalars.first?.value ?? 0) >= 0x1100 ? 0.92 : letter == " " ? 0.27 : 0.52)
            } * size
            return line(
                text, x: center.map { $0 - width / 2 } ?? 0, y: y + CGFloat(index) * size * spacing, width: width,
                height: size * 1.1)
        }
    }

    @Test("4: a paragraph with wide line spacing is still one block", arguments: [1.2, 1.5, 1.8, 2.0])
    func wideSpacing(spacing: Double) async {
        for paragraph in [
            [
                "오버글로스는 화면에 보이는 글자를 읽어서 바로 번역해 주는", "프로그램입니다. 모든 작업은 이 기기에서 이루어지며 어떤 내용도",
                "밖으로 보내지 않습니다. 처음 사용할 때에는 언어 파일을 한 번", "내려받아야 합니다.",
            ],
            ["nothing is ever sent anywhere else. The first time you use", "a language, some files have to be downloaded once."],
        ] {
            #expect(await texts(typeset(paragraph, spacing: spacing)) == [paragraph.joined(separator: " ")])
        }
    }

    @Test("4: with that much room between them, separate sentences stay separate")
    func wideSpacingOfMessages() async {
        for messages in [
            ["Your changes to the file were not saved", "Try again in a few minutes from now"],
            ["변경한 내용이 저장되지 않았습니다", "잠시 후에 다시 한 번 시도하세요", "인터넷에 연결되어 있지 않습니다"],
        ] {
            #expect(await texts(typeset(messages, spacing: 1.9)) == messages)
        }
    }

    @Test("menu items of the same width stay separate", arguments: [
        ["Undo", "Redo", "Find", "Copy"], ["실행 취소", "다시 실행", "잘라내기", "복사", "붙여넣기", "모두 선택"],
        ["개인정보", "알림설정", "언어설정", "화면설정"], ["Show Previous Tab", "Show Next Tab", "Show Tab Bar"],
        ["通知設定", "表示設定", "言語設定"],
    ])
    func evenMenu(items: [String]) async {
        #expect(await texts(typeset(items, spacing: 1.6)) == items)
    }

    @Test("5: the cells of a table stay separate")
    func table() async {
        var cells: [TextLine] = []
        for (row, words) in [["Name", "Size", "Date"], ["Budget", "12 MB", "Sunday"], ["Letter", "3 MB", "Monday"]].enumerated() {
            for (column, word) in words.enumerated() {
                cells.append(line(word, x: CGFloat(column) * 260, y: CGFloat(row) * 32, width: CGFloat(word.count) * 12))
            }
        }
        #expect(await texts(cells) == ["Name", "Size", "Date", "Budget", "12 MB", "Sunday", "Letter", "3 MB", "Monday"])
    }

    @Test("6: a title over two lines, wider than the text below it", arguments: [nil, 300])
    func longTitle(center: Double?) async {
        let middle = center.map { CGFloat($0) }
        let result = await texts(
            typeset(["Are you sure you want to permanently", "delete “Holiday pictures”?"], size: 30, spacing: 1.25, center: middle)
                + typeset(["You can’t undo this action, and the", "files will be gone for everyone."], y: 90, spacing: 1.25, center: middle))
        #expect(result == [
            "Are you sure you want to permanently delete “Holiday pictures”?",
            "You can’t undo this action, and the files will be gone for everyone.",
        ])
    }

    @Test("a narrow column or a speech bubble is still a sentence")
    func narrowText() async {
        #expect(await texts(typeset(["정말로 이 폴더를 완전히", "삭제하시겠습니까?"], spacing: 1.3, center: 300)).count == 1)
        #expect(await texts(typeset(["some text that wraps", "over a few lines."], spacing: 1.3)).count == 1)
        #expect(await texts(typeset(["NEVER GO", "IN THERE", "AGAIN!"], spacing: 1.2, center: 100)).count == 1)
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

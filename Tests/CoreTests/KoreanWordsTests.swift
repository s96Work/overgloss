import Testing

@testable import OverglossCore

@Suite("Korean lines break at spaces")
struct KoreanWordsTests {
    @Test("95: only text with Korean letters asks for it", arguments: [
        ("가서 확인해 봐야겠어.", true), ("Mac에서 열기", true), ("설정", true), ("Save the file", false), ("設定を保存しますか？", false),
        ("要保存更改吗？", false), ("บันทึกการเปลี่ยนแปลง", false), ("", false), ("12:30", false),
    ])
    func isKorean(text: String, expected: Bool) {
        #expect(KoreanWords.areIn(text) == expected)
        if !expected { #expect(KoreanWords.glued(text) == text) }
    }

    @Test("95: the marks hold a word together and leave its spaces alone")
    func glued() {
        #expect(KoreanWords.glued("가서 봐요.") == "가\u{2060}서 봐\u{2060}요\u{2060}.")
        #expect(KoreanWords.glued("Mac에서 3개") == "Mac\u{2060}에\u{2060}서 3\u{2060}개")
        let text = "누군가 길을 잃었을 때만 울린다.\n가서 확인해 봐야겠어."
        #expect(KoreanWords.glued(text).replacing("\u{2060}", with: "") == text)
        #expect(KoreanWords.glued(text).split(separator: " ").count == text.split(separator: " ").count)
    }
}

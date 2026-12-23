import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import OverglossCore
import OverglossTestSupport
import Testing

@Suite("Side panel and peek")
struct BlockListTests {
    private func list() -> BlockList {
        var snapshot = JobSnapshot(generation: 1, target: .english)
        snapshot.blocks = [
            BlockState(block: block(0, "設定を開く"), status: .translated("Open the settings", .apple)),
            BlockState(block: block(1, "42"), status: .original),
            BlockState(block: block(2, "ｶﾌｪ"), status: .translated("Café menu", .apple)),
            BlockState(block: block(3, "保存"), status: .failed(.engineFailed)),
            BlockState(block: block(4, "閉じる"), status: .waiting),
        ]
        return BlockList(snapshot)
    }

    @Test("rows are in reading order, without what stays as it is")
    func rows() {
        #expect(list().rows.map(\.id) == [0, 2, 3, 4])
        #expect(list().rows[2].problem == "The translation failed.")
        #expect(list().rows[3].translation == nil && list().rows[3].problem == nil)
    }

    @Test("search finds words in both languages", arguments: [
        ("", [0, 2, 3, 4]), ("  ", [0, 2, 3, 4]), ("SETTINGS open", [0]), ("cafe", [2]), ("カフェ", [2]), ("保存", [3]), ("open menu", []),
    ] as [(String, [Int])])
    func search(query: String, expected: [Int]) { #expect(list().matching(query).map(\.id) == expected) }

    @Test("copying takes the chosen rows in reading order, or everything shown")
    func copying() {
        #expect(list().text(of: [2, 0]) == "Open the settings\nCafé menu")
        #expect(list().text(of: [0], original: true) == "設定を開く")
        #expect(list().text(of: []) == "Open the settings\nCafé menu\n保存\n閉じる")
        let visible = list().matching("cafe")
        #expect(list().text(of: [], visible: visible) == "Café menu")
        // A chosen row that the search hides is not copied behind the user's back.
        #expect(list().text(of: [0], visible: visible) == "Café menu")
    }

    @Test("VoiceOver gets the translation, then the original")
    func speech() {
        #expect(BlockSpeech.text(translation: "Save", original: "保存") == "Save. Original: 保存")
        #expect(BlockSpeech.text(translation: "Save?", original: "保存") == "Save? Original: 保存")
    }

    @Test("holding Option alone shows the original")
    func peek() {
        var key = PeekKey()
        key.changed(isOptionDown: true, withOthers: false)
        #expect(key.isPeeking)
        key.changed(isOptionDown: true, withOthers: true)
        #expect(!key.isPeeking)
        key.changed(isOptionDown: false, withOthers: false)
        #expect(!key.isPeeking)
    }

    @Test("the shortcut's own Option doesn't count until it was let go")
    func peekAfterShortcut() {
        var key = PeekKey(isOptionDown: true)
        key.changed(isOptionDown: true, withOthers: false)
        #expect(!key.isPeeking)
        key.changed(isOptionDown: false, withOthers: true)
        key.changed(isOptionDown: true, withOthers: false)
        #expect(key.isPeeking)
    }

    @Test("the side panel sits beside the area, on the screen, and leaves the toolbar free", arguments: [
        CGRect(x: 100, y: 100, width: 500, height: 300), CGRect(x: 900, y: 100, width: 500, height: 300),
        CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 300, y: 700, width: 900, height: 150),
        CGRect(x: 1300, y: 850, width: 60, height: 30),
    ])
    func placement(region: CGRect) {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let toolbar = ToolbarPlacement.frame(size: CGSize(width: 420, height: 44), beside: region, in: screen)
        let frame = SidePanelPlacement.frame(beside: region, toolbar: toolbar, in: screen)
        #expect(frame.minX >= 11 && frame.minY >= 11 && frame.maxX <= 1429 && frame.maxY <= 889)
        #expect(!frame.overlaps(toolbar))
        #expect(frame.height >= 240 && frame.width == 380)
        if region.width < 900 { #expect(!frame.overlaps(region)) }
    }
}

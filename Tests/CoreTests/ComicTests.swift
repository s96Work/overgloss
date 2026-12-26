import Foundation
import Testing

#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import OverglossCore
import OverglossTestSupport

/// Comics, and windows that half cover each other. All strings are our own.
@Suite("Comics and covered windows")
struct ComicTests {
    private let size = CGSize(width: 480, height: 320)

    private func text(_ id: Int, _ text: String, x: CGFloat = 40, y: CGFloat) -> ClipText {
        ClipText(id: id, text: text, box: CGRect(x: x, y: y, width: CGFloat(text.count) * 10, height: 20))
    }

    private func texts(_ lines: [TextLine]) async -> [String] { await BlockGrouper().group(lines).map(\.text) }

    // MARK: - Engines

    @Test("131. Chinese goes to the local AI when it is ready, and to Apple when it isn't", arguments: [
        ("zh-Hans", "en"), ("zh-Hant", "en"), ("en", "zh-Hans"),
    ])
    func chinese(_ source: String, _ target: String) async {
        func route(_ apple: PairSupport, _ ai: PairSupport) async -> Route {
            await EngineRouter(order: [FakeEngine(id: .apple, support: apple), FakeEngine(id: .hyMT3, support: ai)])
                .route(from: tag(source), to: tag(target))
        }
        #expect(await route(.needsDownload, .ready) == .engine(.hyMT3))
        #expect(await route(.ready, .ready) == .engine(.hyMT3))
        #expect(await route(.ready, .needsDownload) == .engine(.apple))
        #expect(await route(.needsDownload, .needsDownload) == .offerDownload(.apple, readyNow: nil))
    }

    @Test("131. a selected cloud engine still comes first for Chinese")
    func chineseInTheCloud() async {
        let cloud = EngineID(rawValue: "cloud")
        let router = EngineRouter(
            order: [FakeEngine(id: cloud, privacy: .cloud(provider: "Example")), FakeEngine(id: .apple), FakeEngine(id: .hyMT3)],
            selectedCloudEngine: cloud)
        #expect(await router.route(from: tag("zh-Hans"), to: tag("en")) == .engine(cloud))
    }

    // MARK: - Letters

    /// Letters of a column, one above the other, in black on white.
    private func column(_ marks: Range<Int>, isDark: (Int, Int) -> Bool = { _, _ in false }) -> LumaPlane {
        var bytes = [UInt8](repeating: 255, count: 100 * 400)
        for y in 0..<400 {
            for x in 0..<100 where isDark(x, y) || (marks.contains((y - 20) / 30) && y >= 20 && (30..<54).contains(x) && (x / 4 + y / 5) % 3 == 0) {
                bytes[y * 100 + x] = 0
            }
        }
        return LumaPlane(width: 100, height: 400, bytes: bytes)
    }

    private let ink = TextColors(text: .black, background: .white)

    @Test("132. a column that lost one of its letters isn't the same text")
    func columnLetters() throws {
        let mask = try #require(InkMask(of: CGRect(x: 28, y: 20, width: 28, height: 360), colors: ink, in: column(0..<12)))
        #expect(mask.verdict(column(0..<12)) == .same)
        #expect(mask.verdict(column(0..<11)) != .same)
    }

    @Test("132. letters that a dark drawing swallowed can't be seen; a stroke beside them hides nothing")
    func swallowed() throws {
        let mask = try #require(InkMask(of: CGRect(x: 28, y: 20, width: 28, height: 360), colors: ink, in: column(0..<12)))
        #expect(mask.verdict(column(0..<12) { _, _ in true }) == .hidden)
        #expect(mask.verdict(column(0..<12) { x, _ in x >= 52 }) == .covered)
    }

    // MARK: - Turning the page

    @Test("133. on another page the translations of the last one go with the next frame, and never come back")
    func pageTurn() async {
        let stage = LiveStage(size: size)
        let words = ["Where are you going", "The door is open", "Nobody lives here", "Give me the lamp", "It is dark inside"]
        let first = words.enumerated().map { text($0.offset + 1, $0.element, y: 20 + CGFloat($0.offset) * 50) }
        for _ in 0..<5 { await stage.show(first) }
        #expect(stage.layout.plan.count == 5)
        let second = [text(6, "We found the river", x: 200, y: 70)]
        // The new page is a drawing as bright as the letters were, so nothing says that they are gone.
        func drawing(_ x: Int, _ y: Int) -> UInt8 { y * 8 < 60 || y * 8 > 100 ? 240 : 20 }
        await stage.show(second, shade: drawing)
        await stage.update()
        #expect(stage.layout.plan.isEmpty)
        for _ in 0..<8 { await stage.show(second, shade: drawing) }
        #expect(await stage.session.snapshot.blocks.map(\.block.text) == ["We found the river"])
        // And back, before anybody could read much.
        for _ in 0..<8 { await stage.show(first) }
        #expect(await stage.session.snapshot.blocks.count == 5)
    }

    @Test("134. one translation doesn't stay over a drawing that swallowed its letters")
    func swallowedLine() async {
        let stage = LiveStage(size: size)
        for _ in 0..<5 { await stage.show([text(1, "Where are you going", y: 20)]) }
        #expect(stage.layout.plan.count == 1)
        for _ in 0..<12 { await stage.show([]) { _, y in y * 8 < 60 ? 240 : 20 } }
        #expect(stage.layout.plan.isEmpty)
    }

    // MARK: - Bubbles

    @Test("135. a narrow Chinese bubble that ends in dots is one sentence; menu items stay apart")
    func dots() async {
        func bubble(_ words: [String]) -> [TextLine] {
            words.enumerated().map { line($1, y: CGFloat($0) * 24, width: CGFloat($1.count) * 20) }
        }
        #expect(await texts(bubble(["这是我的钥", "匙……"])) == ["这是我的钥匙……"])
        #expect(await texts(bubble(["如果你不喜欢", "这个地方可以", "去问那边的老", "师傅……"])).count == 1)
        #expect(await texts(bubble(["打开", "保存", "打印…"])).count == 3)
    }

    @Test("139. short Chinese lines set close together around one middle are a bubble, also without a full stop")
    func centredBubble() async {
        func stack(_ words: [String], step: CGFloat, isCentred: Bool = true) -> [TextLine] {
            words.enumerated().map {
                let width = CGFloat($1.count) * 20
                return line($1, x: isCentred ? 200 - width / 2 : 100, y: CGFloat($0) * step, width: width)
            }
        }
        #expect(await texts(stack(["可是那里", "什么都没有"], step: 28)) == ["可是那里什么都没有"])
        #expect(await texts(stack(["不", "我真的不知道"], step: 28)) == ["不我真的不知道"])
        // Equally wide, but the last word ends a sentence.
        #expect(await texts(stack(["那我们明天", "再来一次吧"], step: 28)) == ["那我们明天再来一次吧"])
        // Menus: set against one edge, further apart, or all equally wide.
        #expect(await texts(stack(["打开", "最近使用"], step: 28, isCentred: false)).count == 2)
        #expect(await texts(stack(["首页", "关于我们"], step: 40)).count == 2)
        #expect(await texts(stack(["设置", "帮助"], step: 28)).count == 2)
    }

    @Test("140. two languages below each other are two texts, a few foreign words in a sentence are not")
    func twoLanguages() async {
        func stack(_ words: [String]) -> [TextLine] { words.enumerated().map { line($1, y: CGFloat($0) * 26, width: 300) } }
        #expect(await texts(stack(["비가 그치면 같이 강가를 걸을까", "雨がやんだら川まで歩こうか"])).count == 2)
        #expect(await texts(stack(["비가 그치면 같이 강가를 걸을까", "Shall we walk to the river"])).count == 2)
        #expect(await texts(stack(["설정을 바꾸려면 먼저 이 창에서", "Overgloss Settings", "단추를 누른 다음 언어를 고르세요."])).count == 1)
        // Japanese without any kana is still Japanese.
        #expect(await texts(stack(["傘を持つ人は晴れの日よりも", "歩行速度変化率測定結果報告"])).count == 1)
    }

    @Test("141. the small line below a title of two lines doesn't take the title apart")
    func timeBelowTitle() async {
        let title = [line("새로운 다리가 내년", y: 0, width: 210, height: 34), line("봄에 문을 연다", y: 38, width: 160, height: 34)]
        let time = line("어제", y: 80, width: 35, height: 26)
        #expect(await texts(title + [time]) == ["새로운 다리가 내년 봄에 문을 연다", "어제"])
        // As a Mac draws them: a title of 14 points, a time of 12.
        let drawn = [
            line("새로운 다리가 내년", y: 0, width: 209, height: 33), line("봄에 문을 연다", y: 38, width: 156, height: 33),
            line("어제", y: 84, width: 42, height: 28),
        ]
        #expect(await texts(drawn) == ["새로운 다리가 내년 봄에 문을 연다", "어제"])
    }

    @Test("136. the columns of a bubble belong together however long they are, and bubbles are read from the right")
    func columns() async {
        func column(_ text: String, x: CGFloat, y: CGFloat = 0) -> TextLine {
            line(text, x: x, y: y, width: 20, height: CGFloat(text.count) * 20, vertical: true)
        }
        let left = [column("でも", x: 74), column("これは誰の傘", x: 48)]
        let right = [column("ねえ", x: 374, y: 4), column("春子さん", x: 348, y: 4), column("すごい", x: 322, y: 4)]
        #expect(await texts(left + right) == ["ねえ春子さんすごい", "でもこれは誰の傘"])
    }

    @Test("142. two bubbles that touch are two texts, and dots in the middle of one don't take it apart")
    func touchingBubbles() async {
        // Places and odd dots as Vision returned them for a real comic, with other words.
        let first = [
            line("我把钥匙放", x: 164, y: 821, width: 297, height: 59), line("在厨房的桌", x: 167, y: 881, width: 297, height: 60),
            line("子上面以后", x: 164, y: 940, width: 297, height: 59), line("就走了⋯•", x: 167, y: 1002, width: 302, height: 59),
        ]
        let second = [
            line("昨天晚上下大雨", x: 316, y: 1053, width: 425, height: 70), line("没人听见的…・・・・・", x: 327, y: 1124, width: 421, height: 56),
            line("所以今天早上才", x: 316, y: 1177, width: 425, height: 70), line("发现门是开着的", x: 309, y: 1232, width: 432, height: 77),
        ]
        #expect(await texts(first) == ["我把钥匙放在厨房的桌子上面以后就走了⋯•"])
        #expect(await texts(second) == ["昨天晚上下大雨没人听见的…・・・・・所以今天早上才发现门是开着的"])
        #expect(await texts(first + second).count == 2)
        // A menu with the same shape. Its rows are higher than its letters, by half and more.
        #expect(await texts([
            line("打开最近使用", y: 0, width: 360, height: 60), line("全部重新加载", y: 90, width: 360, height: 60),
            line("显示所有窗口", y: 180, width: 360, height: 60),
        ]).count == 3)
    }

    @Test("148. lines of a bubble with the same edges stay together, whatever the reader makes of their letters", arguments: [
        ["那封信是昨天他", "才交给我的……", "还说一定要我来", "找找爸爸的旧屋"], ["那封信是昨天他", "才交给我的……", "还说定要我来", "找找爸爸的旧屋"],
        ["那封信是昨天他", "才交给我的……", "还说一L定要我来", "找找爸爸的旧屋"], ["那封信是昨天他", "才交给我的…・・・・・", "还说一定要我来", "找找爸爸的旧"],
    ])
    func sameEdges(_ words: [String]) async {
        // The heights Vision gave for lines of one size.
        let heights: [CGFloat] = [56, 60, 70, 77]
        for shift in 0..<4 {
            for order: [CGFloat] in [heights, heights.reversed(), [77, 56, 70, 60]] {
                let lines = words.enumerated().map { index, word in
                    let height = order[(index + shift) % 4], middle = 1088 + 60 * CGFloat(index)
                    return TextLine(
                        text: word, box: CGRect(x: 312 + CGFloat(index % 2) * 6, y: middle - height / 2, width: 425, height: height))
                }
                #expect(await texts(lines).count == 1, "\(words) \(shift) \(order)")
            }
        }
        // A title and the small line below it still differ.
        let title = [
            TextLine(text: "오늘의 소식", box: CGRect(x: 100, y: 20, width: 130, height: 26)),
            TextLine(text: "바닷가 마을에서 온 편지", box: CGRect(x: 90, y: 50, width: 150, height: 15)),
        ]
        #expect(await texts(title).count == 2)
    }

    @Test("150. lines set as tightly as only running text is are one text, also when all are equally wide and end in one dot sign")
    func tight() async {
        func lines(_ words: [String], pitch: CGFloat) -> [TextLine] {
            words.enumerated().map { TextLine(text: $1, box: CGRect(x: 169, y: 839 + CGFloat($0) * pitch, width: 300, height: 63)) }
        }
        let bubble = ["我哥是那个", "从前离开了", "村子再没有", "回来的⋯"]
        #expect(await texts(lines(bubble, pitch: 60)).count == 1)
        #expect(await texts(lines(["这是我的票", "根⋯"], pitch: 60)).count == 1)
        // As far apart as the items of a menu.
        #expect(await texts(lines(["新建文件夹", "打开文件夹", "关闭文件夹", "打印⋯"], pitch: 96)).count == 4)
        // The next bubble starts to the side of the dots.
        let next = lines(["昨天他才把", "钥匙给我了"], pitch: 60).map {
            TextLine(text: $0.text, box: $0.box.offsetBy(dx: 120, dy: 235))
        }
        #expect(await texts(lines(bubble, pitch: 60) + next).count == 2)
    }

    @Test("154. a line with dots doesn't make the letters of its bubble look larger")
    func dotsAndFont() async throws {
        let bubble = [line("她是我的", x: 328, y: 619, width: 237, height: 60), line("姐姐⋯⋯", x: 326, y: 684, width: 245, height: 64)]
        let block = try #require(await BlockGrouper().group(bubble).first)
        #expect(block.lines.count == 2 && abs(block.fontSize() - 59) < 3, "\(block.fontSize())")
        // Nothing else to go by.
        #expect(try #require(await BlockGrouper().group([bubble[1]]).first).fontSize() > 0)
    }

    @Test("155. small letters beside a column tell how to read it and are no text of their own")
    func furigana() async {
        func column(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, vertical: Bool = true) -> TextLine {
            line(text, x: x, y: y, width: width, height: height, vertical: vertical)
        }
        // Places as Vision returned them for a real page, with other words. It takes a short one for a level line.
        let bubble = [column("花屋さんは", 463, 587, 35, 121), column("毎日開店だよ", 418, 581, 38, 191), column("日曜以外休まないの", 374, 584, 31, 249)]
        let small = [column("まいにちかい", 450, 613, 19, 95), column("いがい", 406, 645, 15, 63), column("4", 406, 616, 12, 25, vertical: false)]
        #expect(await texts(bubble + small) == ["花屋さんは毎日開店だよ日曜以外休まないの"])
        // A small column with room beside it, one with Chinese characters and one as large as the rest stay.
        #expect(await texts([bubble[1], column("ちいさなこえ", 520, 613, 19, 95)]).count == 2)
        #expect(await texts([bubble[1], column("東京都", 450, 613, 19, 60)]).count == 2)
        #expect(await texts([bubble[0], bubble[1]]).count == 1)
        // The first column of a bubble whose second one is in larger letters. It doesn't touch it.
        #expect(await texts([column("だったらまず", 83, 434, 29, 220), column("私と走ろう！！", 22, 433, 52, 263)]).joined().contains("だったらまず"))
    }

    @Test("143. a line that ends in a comma goes on")
    func commaAtEnd() async {
        let lines = [line("我昨天刚回来，", y: 0, width: 380, height: 60), line("外面的雪一直下到今天早", y: 62, width: 640, height: 60), line("上才停下来⋯⋯", y: 124, width: 400, height: 60)]
        #expect(await texts(lines).count == 1)
    }

    @Test("144. a column that starts lower, ends in dots or has small letters beside it stays in its bubble")
    func unevenColumns() async {
        func column(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> TextLine {
            line(text, x: x, y: y, width: width, height: height, vertical: true)
        }
        // The reader left out the dash above the first column.
        #expect(await texts([column("こんにちは", 1367, 562, 26, 140), column("春子？", 1331, 520, 29, 78)]).count == 1)
        #expect(await texts([column("ーほら…・", 328, 1053, 22, 90), column("”カギは", 296, 1017, 26, 143), column("机の上", 266, 1017, 26, 74)]).count == 1)
        // Furigana makes the box of the first one wider.
        #expect(await texts([column("雨が降って", 1848, 1146, 41, 160), column("いたのに", 1813, 1147, 29, 110), column("こんなに…・・", 1787, 1147, 22, 136)]).count == 1)
        // The next bubble.
        #expect(await texts([column("もう帰ろう", 400, 100, 29, 150), column("まだ早いよ", 330, 100, 29, 150)]).count == 2)
    }

    // MARK: - Covered windows

    private let front = AppArea(frame: CGRect(x: 200, y: 0, width: 280, height: 320), app: "front", id: 2)
    private let back = AppArea(frame: CGRect(x: 0, y: 0, width: 400, height: 320), app: "back", id: 1)

    @Test("137. a line that the window in front cuts off is known by where it ends")
    func cutLines() {
        let areas = [front, back]
        #expect(AppArea.cuts(line("Where are you go", x: 40, y: 60, width: 155), in: areas))
        #expect(!AppArea.cuts(line("Where", x: 40, y: 60, width: 60), in: areas))
        #expect(!AppArea.cuts(line("In front", x: 205, y: 60, width: 80), in: areas))
        // Nothing of the window behind goes on there.
        let narrow = AppArea(frame: CGRect(x: 0, y: 0, width: 200, height: 320), app: "back", id: 1)
        #expect(!AppArea.cuts(line("Where are you go", x: 40, y: 60, width: 155), in: [front, narrow]))
        // Columns end below.
        let low = AppArea(frame: CGRect(x: 0, y: 200, width: 400, height: 100), app: "front", id: 3)
        #expect(AppArea.cuts(line("今日はとても", x: 40, y: 60, width: 20, height: 135, vertical: true), in: [low, back]))
        #expect(!AppArea.cuts(line("Where are you", x: 40, y: 175, width: 130), in: [low, back]))
        // Large letters in a comic, below the browser's toolbar, which is a window of its own in full screen.
        let toolbar = AppArea(frame: CGRect(x: 0, y: -260, width: 2240, height: 256), app: "browser", id: 4)
        let page = AppArea(frame: CGRect(x: 0, y: -264, width: 2240, height: 2300), app: "browser", id: 5)
        #expect(!AppArea.cuts(line("傘はどこ？", x: 1994, y: 76, width: 103, height: 471, vertical: true), in: [toolbar, page]))
        #expect(AppArea.cuts(line("傘はどこ？", x: 1994, y: 20, width: 103, height: 471, vertical: true), in: [toolbar, page]))
    }

    @Test("137. a line that is cut off keeps its original in a live area, until all of it can be seen")
    func liveCut() async {
        let stage = LiveStage(size: size), whole = text(1, "Where are you going now", y: 60), short = text(2, "Where are you go", y: 60)
        let other = text(3, "The door is open", x: 230, y: 160)
        for _ in 0..<6 { await stage.show([short, other], windows: [front, back]) }
        #expect(await stage.engine.jobs.flatMap(\.segments).map(\.text) == ["The door is open"])
        for _ in 0..<8 { await stage.show([whole], windows: [back]) }
        #expect(await stage.session.snapshot.blocks.compactMap(\.translation).count == 1)
    }

    @Test("137. and in a translated area")
    func shotCut() async {
        let engine = FakeEngine()
        let coordinator = TranslationCoordinator(
            recognizer: FakeRecognizer(lines: [line("Where are you go", x: 40, y: 60, width: 155), line("The door is open", x: 230, y: 160, width: 160)]),
            grouper: BlockGrouper(), resolver: LanguageResolver(detector: FakeDetector(answers: [("o", "en", 0.95)])),
            router: EngineRouter(order: [engine]))
        let image = CapturedImage(
            source: FakePixels(width: 480, height: 320, color: .white), placement: ImagePlacement(display: retina), windows: [front, back])
        for await _ in await coordinator.start(preferences: LanguagePreferences(target: tag("ko")), capture: { [image] }) {}
        #expect(await engine.jobs.flatMap(\.segments).map(\.text) == ["The door is open"])
    }
}

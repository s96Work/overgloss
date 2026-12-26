import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import OverglossCore
import OverglossTestSupport
import Testing

/// The "done when" line of phase 3: across all fixtures no translated boxes overlap, no text is under
/// 9 points, and contrast is at least 4.5 to 1.
@Suite("Layout of whole screens", .serialized)
struct FixtureLayoutTests {
    /// Real fonts differ from the made-up measurer, so several widths and heights stand in for them.
    struct Look: Sendable, CustomTestStringConvertible {
        let fixture: ScreenFixture
        let lineHeight: CGFloat
        var testDescription: String { "\(fixture.name) \(fixture.isDark ? "dark" : "light") \(lineHeight)" }
    }

    static let looks = ScreenFixture.all.flatMap { [$0, $0.dark()] }.flatMap { fixture in
        [1.1, 1.2, 1.6, 1.95].map { Look(fixture: fixture, lineHeight: $0) }
    }

    static func picture(_ fixture: ScreenFixture, _ boxes: [CGRect]) -> CapturedImage {
        func pixels(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX * 2, y: rect.minY * 2, width: rect.width * 2, height: rect.height * 2)
        }
        var patches = fixture.plates.map { (pixels($0.frame), $0.color) }
        for (element, box) in zip(fixture.elements, boxes) {
            // Strokes like those of real letters: thick ones for bold text.
            let box = pixels(box), stroke = max(2, element.size * 2 * (element.isBold ? 0.15 : 0.08))
            for x in stride(from: box.minX + 1, to: box.maxX - stroke, by: element.size) {
                patches.append(
                    (CGRect(x: x, y: box.minY + 4, width: stroke, height: box.height - 8), element.color ?? fixture.ink))
            }
        }
        let source = FakePixels(
            width: fixture.size.width * 2, height: fixture.size.height * 2, color: fixture.background, patches: patches)
        return CapturedImage(source: source, placement: ImagePlacement(display: retina))
    }

    static func boxes(_ fixture: ScreenFixture) -> [CGRect] {
        fixture.boxes { element in
            let length = (FontEstimate.width(of: element.text) ?? CGFloat(element.text.count) * 0.45) * element.size
            let height = element.size * 1.1
            return element.isVertical ? CGSize(width: height, height: length) : CGSize(width: length, height: height)
        }
    }

    /// Reading a screen takes most of the time, and the tests with a clock wait for the same processors.
    private actor Screens {
        private var known: [String: (CapturedImage, JobSnapshot?)] = [:]

        func screen(_ fixture: ScreenFixture) async -> (CapturedImage, JobSnapshot?) {
            let name = "\(fixture.name) \(fixture.isDark)"
            if let screen = known[name] { return screen }
            let boxes = boxes(fixture), image = picture(fixture, boxes)
            let screen = (image, await fixture.run(image, lines: fixture.lines(boxes)))
            known[name] = screen
            return screen
        }
    }
    private static let screens = Screens()

    static func layout(_ look: Look, rules: LayoutPlanner.Rules = .init()) async throws
        -> (plan: [PlannedBlock], blocks: [BlockState], placement: ImagePlacement)
    {
        let (image, result) = await screens.screen(look.fixture)
        let snapshot = try #require(result)
        #expect(snapshot.phase.isFinished && snapshot.blocks.contains { $0.translation != nil })
        let area = CGRect(origin: .zero, size: look.fixture.size)
        let layout = OverlayLayout(measurer: FakeMeasurer(lineHeightFactor: look.lineHeight), rules: rules)
        let plan = layout.plan(
            snapshot.blocks, placement: image.placement, canvas: CGRect(origin: .zero, size: retina.frame.size), area: area)
        return (plan, snapshot.blocks, image.placement)
    }

    static func overlap(_ a: CGRect, _ b: CGRect) -> Bool {
        let shared = a.intersection(b)
        return !shared.isNull && shared.width > 0.02 && shared.height > 0.02
    }

    /// `CGRect.contains` compares without any tolerance for rounding.
    static func holds(_ outer: CGRect, _ inner: CGRect) -> Bool {
        inner.minX > outer.minX - 0.5 && inner.minY > outer.minY - 0.5 && inner.maxX < outer.maxX + 0.5
            && inner.maxY < outer.maxY + 0.5
    }

    @Test("nothing overlaps, nothing is under 9 points, everything is readable", arguments: looks)
    func doneWhen(look: Look) async throws {
        let (plan, blocks, placement) = try await Self.layout(look)
        let translated = blocks.filter { $0.translation != nil }
        #expect(plan.count == translated.count)
        let measurer = FakeMeasurer(lineHeightFactor: look.lineHeight)
        for (index, one) in plan.enumerated() {
            #expect(one.fontSize >= 9)
            #expect(one.colors.text.contrast(with: one.colors.background) >= 4.5)
            for other in plan.dropFirst(index + 1) { #expect(!Self.overlap(one.frame, other.frame), "\(one.text) and \(other.text)") }
            // Originals that stay, such as "12 MB", are not covered either.
            for state in blocks where state.id != one.id {
                #expect(!Self.overlap(one.frame, placement.local(state.block.box)), "\(one.text) over \(state.block.text)")
            }
            // The original is covered, and the text is inside its frame.
            let original = try #require(blocks.first { $0.id == one.id }).block
            #expect(Self.holds(one.frame, placement.local(original.box)), "\(one.text)")
            let room = one.style.isVertical
                ? CGSize(width: one.frame.height, height: one.frame.width) : one.frame.size
            let size = measurer.size(of: one.text, style: one.style, width: room.width - 4)
            #expect(size.width <= room.width - 4 + 0.1 && size.height <= room.height - 2 + 0.1, "\(one.text)")
        }
    }

    @Test("with Increase Contrast, text has at least 7 to 1", arguments: ScreenFixture.all.map(\.name))
    func highContrast(name: String) async throws {
        let fixture = try #require(ScreenFixture.all.first { $0.name == name })
        let plan = try await Self.layout(Look(fixture: fixture, lineHeight: 1.2), rules: .highContrast).plan
        for one in plan {
            // Some middle greens and blues can't reach 7 with any text colour; then it is the best there is.
            let best = max(
                PixelColor.black.contrast(with: one.colors.background), PixelColor.white.contrast(with: one.colors.background))
            #expect(one.colors.text.contrast(with: one.colors.background) >= min(7, best) - 0.01)
        }
    }

    private func plan(_ name: String) async throws -> [String: PlannedBlock] {
        let fixture = try #require(ScreenFixture.all.first { $0.name == name })
        let plan = try await Self.layout(Look(fixture: fixture, lineHeight: 1.2)).plan
        return Dictionary(plan.map { ($0.fullText, $0) }, uniquingKeysWith: { first, _ in first })
    }

    @Test("menu items share one size, and so do the cells of a table")
    func siblings() async throws {
        let menu = try await plan("menu")
        #expect(menu.count == 6)
        #expect(Set(menu.values.map(\.fontSize)).count == 1)
        let article = try await plan("article")
        for group in [["Privacy", "Notification settings", "Display settings"], ["Name", "Budget", "Yesterday", "Today"]] {
            #expect(Set(group.compactMap { article[$0]?.fontSize }).count == 1)
        }
        let title = try #require(article["Before you get started"])
        #expect(title.style.isBold && title.fontSize > 18)
        #expect(article.values.count { $0.style.isBold } == 1)
    }

    @Test("a button's label stays in the middle of its button")
    func centred() async throws {
        let dialog = try await plan("dialog"), fixture = ScreenFixture.dialog
        for (plate, text) in zip(fixture.plates, ["Don’t Save", "Cancel", "Save"]) {
            let block = try #require(dialog[text])
            #expect(block.alignment == .center)
            #expect(abs(block.frame.midX - plate.frame.midX) < 1.5)
            #expect(Self.holds(plate.frame, block.frame))
        }
        #expect(dialog["Do you want to save the changes?"]?.alignment == .left)
        for block in try await plan("poster").values {
            #expect(block.alignment == .center, "\(block.text)")
            #expect(abs(block.frame.midX - 240) < 2)
        }
    }

    @Test("Arabic labels in one column share a right edge")
    func rightToLeft() async throws {
        let article = try await plan("to-arabic")
        let menu = try ["الخصوصية", "إعدادات الإشعارات", "إعدادات اللغة", "إعدادات العرض"].map { try #require(article[$0]) }
        #expect(menu.allSatisfy { $0.alignment == .right })
        #expect(Set(menu.map { ($0.frame.maxX * 2).rounded() }).count == 1)
        #expect(menu.allSatisfy { $0.frame.minX > 15 })
        // The title starts where its paragraph starts.
        let title = try #require(article["قبل أن تبدأ"]), text = try #require(article.values.first { $0.startsAtTop })
        #expect(abs(title.frame.maxX - text.frame.maxX) < 4)
        // Labels set against the right edge stay there in English.
        let source = try await plan("from-arabic")
        #expect(source.values.allSatisfy { $0.alignment == .right && abs($0.frame.maxX - 440) < 4 })
        #expect(try await plan("form")["Phone number"]?.alignment == .right)
        #expect(try await plan("form")["Mobile phone"]?.alignment == .left)
    }

    @Test("even in a tight grid most labels start where the original started")
    func startsInPlace() async throws {
        let fixture = ScreenFixture.crowded
        let (plan, blocks, placement) = try await Self.layout(Look(fixture: fixture, lineHeight: 1.2))
        let moved = plan.count { one in
            blocks.first { $0.id == one.id }.map { placement.local($0.block.box).minX - one.frame.minX > 4 } ?? true
        }
        #expect(moved <= plan.count / 5, "\(moved) of \(plan.count)")
    }

    @Test("vertical Japanese becomes horizontal English, and vertical Chinese")
    func vertical() async throws {
        let english = try await plan("vertical")
        #expect(english.count == 2)
        #expect(english.values.allSatisfy { !$0.style.isVertical && $0.fontSize >= 11 && !$0.isCut })
        let chinese = try await plan("vertical-to-chinese")
        #expect(chinese.count == 2)
        #expect(chinese.values.allSatisfy { $0.style.isVertical && $0.fontSize >= 13 && !$0.isCut })
    }

    @Test("what can't fit is cut, and only then")
    func cuts() async throws {
        #expect(try await plan("crowded").values.contains(where: \.isCut))
        for name in ["article", "menu", "dialog", "form", "poster", "tiny"] {
            #expect(try await plan(name).values.allSatisfy { !$0.isCut }, "\(name)")
        }
    }

    @Test("menu titles stay in the menu bar, and a long date grows to the left instead of hanging below it")
    func menuBar() async throws {
        let bar = try await plan("menubar")
        #expect(bar.count == 7)
        for block in bar.values { #expect(block.frame.maxY <= 26 && !block.isCut, "\(block.text) \(block.frame)") }
        #expect(try #require(bar["Wednesday the 23rd of December"]).fontSize >= 9)
    }

    @Test("a table's rows keep one size a column or row, and nothing leaves its row")
    func denseTable() async throws {
        let table = try await plan("table")
        for (text, row) in [("Pencil", 1), ("Out of stock", 2), ("Delivered", 3), ("Order received", 4), ("Returned", 5)] as [(String, CGFloat)] {
            let block = try #require(table[text])
            #expect(abs(block.frame.midY - (12 + row * 21 + 6.6)) < 4, "\(text) \(block.frame)")
        }
        for text in ["Product", "Order status", "Responsible person"] {
            #expect(try #require(table[text]).alignment == .left, "\(text)")
        }
    }

    @Test("labels of narrow buttons stay inside, and white stays white on blue")
    func narrowButtons() async throws {
        let buttons = try await plan("narrow"), fixture = ScreenFixture.narrow
        for plate in fixture.plates {
            let block = try #require(buttons.values.first { plate.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) })
            // One long word doesn't fit even at 9 points. All of it over the button's edge beats half of it inside.
            let isTooLong = block.text == "Preferences"
            #expect(isTooLong || Self.holds(plate.frame, block.frame), "\(block.text) \(block.frame)")
            #expect(!block.isCut)
        }
        #expect(buttons["Save"]?.colors.text == .white)
    }

    @Test("Arabic beside Arabic: what is already in the target language stays, and nothing covers it")
    func mixedDirections() async throws {
        let mixed = try await plan("mixed")
        #expect(mixed["عام"]?.alignment == .right && mixed["الخصوصية"] != nil)
        #expect(mixed.values.allSatisfy { $0.frame.maxX < 320 })
    }

    @Test("138. comics, subtitles, articles, papers and news: each piece of text is one block, and nothing overlaps in the live area",
        arguments: ScreenFixture.pages.map(\.name))
    func pages(name: String) async throws {
        let fixture = try #require(ScreenFixture.pages.first { $0.name == name })
        let (image, result) = await Self.screens.screen(fixture)
        let blocks = try #require(result).blocks, translated = blocks.filter { $0.translation != nil }
        // Every answer is used once. A piece that was split or joined has none, or takes another's.
        #expect(translated.compactMap(\.translation).sorted() == fixture.answers.values.sorted())

        if name == "subtitles-two-languages" {
            #expect(blocks.contains { $0.translation == nil && $0.block.text == "雨がやんだら川まで歩こうか" })
        }
        // What was in the middle of its bubble stays there.
        if name == "manhua" {
            let plan = try await Self.layout(Look(fixture: fixture, lineHeight: 1.2)).plan
            for one in plan {
                let bubble = try #require(fixture.plates.last { $0.frame.contains(CGPoint(x: one.frame.midX, y: one.frame.midY)) })
                #expect(one.alignment == .center && abs(one.frame.midX - bubble.frame.midX) < 2, "\(one.text) \(one.frame)")
            }
        }

        var snapshot = LiveSnapshot(target: fixture.target)
        snapshot.blocks = blocks
        snapshot.placement = image.placement
        snapshot.size = CGSize(width: fixture.size.width * 2, height: fixture.size.height * 2)
        for lineHeight in [1.1, 1.2, 1.6, 1.95] {
            var layout = LiveLayout(measurer: FakeMeasurer(lineHeightFactor: lineHeight))
            _ = layout.update(snapshot, canvas: CGRect(origin: .zero, size: fixture.size))
            #expect(layout.plan.count == translated.count)
            for (index, one) in layout.plan.enumerated() {
                for other in layout.plan.dropFirst(index + 1) {
                    #expect(!Self.overlap(one.frame, other.frame), "\(one.text) and \(other.text)")
                }
                for state in blocks where state.id != one.id {
                    #expect(!Self.overlap(one.frame, image.placement.local(state.block.box)), "\(one.text) over \(state.block.text)")
                }
            }
        }
    }

    @Test("145. a translation stays inside its speech bubble", arguments: ["manga", "manhua"], [1.1, 1.2, 1.6])
    func insideBubbles(name: String, lineHeight: CGFloat) async throws {
        let fixture = try #require(ScreenFixture.pages.first { $0.name == name })
        let (plan, blocks, placement) = try await Self.layout(Look(fixture: fixture, lineHeight: lineHeight))
        for one in plan {
            let original = try #require(blocks.first { $0.id == one.id }).block, box = placement.local(original.box)
            let bubble = try #require(fixture.plates.last { $0.frame.contains(CGPoint(x: box.midX, y: box.midY)) }).frame
            #expect(Self.holds(bubble, one.frame), "\(one.text) \(one.frame) in \(bubble), \(one.fontSize)")
            #expect(!one.isCut)
        }
    }
}

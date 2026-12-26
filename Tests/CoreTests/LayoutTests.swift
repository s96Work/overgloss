import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import OverglossCore
import OverglossTestSupport
import Testing

@Suite("Layout")
struct LayoutTests {
    private let canvas = CGRect(x: 0, y: 0, width: 1000, height: 600)
    private let planner = LayoutPlanner(measurer: FakeMeasurer())

    private func original(_ id: Int, _ box: CGRect, line: CGFloat? = nil, colors: TextColors? = nil)
        -> LayoutPlanner.Original
    { LayoutPlanner.Original(id: id, box: box, lineHeight: line ?? box.height, colors: colors) }

    /// More than a shared edge.
    private func overlap(_ a: CGRect, _ b: CGRect) -> Bool {
        let shared = a.intersection(b)
        return !shared.isNull && shared.width > 0.02 && shared.height > 0.02
    }

    private func item(_ id: Int, _ text: String) -> LayoutPlanner.Item { LayoutPlanner.Item(id: id, text: text) }

    @Test("a word without any room is cut on its own line and doesn't cover the screen below it")
    func noRoom() throws {
        // A menu title between two others, and nothing but wallpaper under it.
        let boxes = [CGRect(x: 117, y: 8, width: 30, height: 14), CGRect(x: 152, y: 8, width: 22, height: 14), CGRect(x: 178, y: 8, width: 30, height: 14)]
        let originals = boxes.enumerated().map { LayoutPlanner.Original(id: $0, box: $1, lineHeight: 14, fontSize: 13) }
        let plan = LayoutPlanner(measurer: FakeMeasurer())
            .plan(
                [LayoutPlanner.Item(id: 1, text: "Bearbeitungsmenü")], originals: originals,
                canvas: CGRect(x: 0, y: 0, width: 1024, height: 768))
        let block = try #require(plan.first)
        #expect(block.isCut && block.fullText == "Bearbeitungsmenü")
        #expect(block.frame.height < 20, "\(block.frame)")
    }

    @Test("a button's label uses the button's height before it gets smaller")
    func buttonHeight() throws {
        // At 1x, boxes are often lower than a line of the translation.
        let original = LayoutPlanner.Original(
            id: 0, box: CGRect(x: 30, y: 5, width: 40, height: 12), lineHeight: 12, fontSize: 13,
            plain: CGRect(x: 0, y: 0, width: 100, height: 22), isOnPlate: true)
        let plan = LayoutPlanner(measurer: FakeMeasurer())
            .plan([LayoutPlanner.Item(id: 0, text: "Keep")], originals: [original], canvas: CGRect(x: 0, y: 0, width: 200, height: 100))
        #expect(try #require(plan.first).fontSize == 13)
    }

    @Test("a label gets a little smaller before it covers its button's round corners")
    func roundCorners() throws {
        let button = CGRect(x: 20, y: 20, width: 47, height: 26)
        let original = LayoutPlanner.Original(
            id: 0, box: CGRect(x: 31, y: 27, width: 25, height: 12), lineHeight: 12, fontSize: 13, plain: button, isOnPlate: true)
        // 42 points wide at full size, and 38 are left between the corners.
        let plan = LayoutPlanner(measurer: FakeMeasurer())
            .plan([LayoutPlanner.Item(id: 0, text: "Cancel")], originals: [original], canvas: CGRect(x: 0, y: 0, width: 200, height: 100))
        let block = try #require(plan.first)
        #expect(block.fontSize > 10.5 && block.frame.minX > button.minX + 3 && block.frame.maxX < button.maxX - 3, "\(block)")
    }

    @Test("titles in one row share a size, although short words are hard to measure")
    func rowOfTitles() throws {
        let fonts: [CGFloat] = [17, 12.2, 12, 16.5]
        let originals = fonts.enumerated().map {
            LayoutPlanner.Original(id: $0, box: CGRect(x: CGFloat($0) * 45, y: 6, width: 24, height: 14), lineHeight: 14, fontSize: $1)
        }
        let plan = LayoutPlanner(measurer: FakeMeasurer())
            .plan(fonts.indices.map { LayoutPlanner.Item(id: $0, text: "Go") }, originals: originals, canvas: CGRect(x: 0, y: 0, width: 400, height: 100))
        #expect(plan.count == 4 && Set(plan.map { ($0.fontSize * 10).rounded() }).count == 1, "\(plan.map(\.fontSize))")
    }

    @Test("a long clock in the menu bar gets smaller instead of hanging below the bar", arguments: [1.2, 1.46])
    func clock(lineHeight: Double) throws {
        func clock(_ plain: CGRect) throws -> PlannedBlock {
            let originals = [
                LayoutPlanner.Original(id: 0, box: CGRect(x: 829, y: 8, width: 22, height: 14), lineHeight: 14, fontSize: 13),
                LayoutPlanner.Original(id: 1, box: CGRect(x: 870, y: 8, width: 135, height: 13), lineHeight: 13, fontSize: 13.9, plain: plain),
            ]
            let plan = LayoutPlanner(measurer: FakeMeasurer(lineHeightFactor: lineHeight))
                .plan(
                    [LayoutPlanner.Item(id: 1, text: "Wednesday, 23 December, 06:09 a.m.")], originals: originals,
                    canvas: CGRect(x: 0, y: 0, width: 1024, height: 768))
            return try #require(plan.first)
        }
        let inBar = try clock(CGRect(x: 853, y: 0, width: 171, height: 24))
        #expect(!inBar.isCut && inBar.fontSize >= 9 && inBar.frame.maxY <= 25, "\(inBar.frame)")
        // On a page there is room below, and larger text is easier to read.
        let onPage = try clock(CGRect(x: 853, y: 0, width: 171, height: 160))
        #expect(onPage.fontSize > inBar.fontSize)
    }

    @Test("a label in the head of a table keeps its column's edge, although letters next to it look like a button's edges")
    func tableHead() throws {
        func head(_ neighbours: Bool) throws -> TextAlignmentSide {
            var originals = [
                LayoutPlanner.Original(
                    id: 0, box: CGRect(x: 290, y: 12, width: 24, height: 14), lineHeight: 14, fontSize: 12,
                    plain: CGRect(x: 222, y: 8, width: 160, height: 22), isOnPlate: true)
            ]
            for row in 1...3 {
                originals.append(
                    LayoutPlanner.Original(
                        id: row, box: CGRect(x: 290, y: 12 + CGFloat(row) * 21, width: 48, height: 14), lineHeight: 14, fontSize: 12))
            }
            if neighbours {
                for (id, x) in [(4, 198), (5, 382)] as [(Int, CGFloat)] {
                    originals.append(
                        LayoutPlanner.Original(id: id, box: CGRect(x: x, y: 12, width: 24, height: 14), lineHeight: 14, fontSize: 12))
                }
            }
            let plan = LayoutPlanner(measurer: FakeMeasurer())
                .plan(
                    [LayoutPlanner.Item(id: 0, text: "Status")], originals: originals,
                    canvas: CGRect(x: 0, y: 0, width: 480, height: 150))
            return try #require(plan.first).alignment
        }
        #expect(try head(true) == .left)
        #expect(try head(false) == .center)
    }

    @Test("a short translation uses the largest size that fits and covers the original")
    func fitsInPlace() throws {
        let box = CGRect(x: 100, y: 100, width: 200, height: 24)
        let plan = try #require(
            planner.plan([item(1, "Save")], originals: [original(1, box)], canvas: canvas).first)
        #expect(plan.frame.minX <= 100 && plan.frame.maxX >= 300)
        #expect(plan.frame.minY <= 100 && plan.frame.maxY >= 124)
        #expect(plan.frame.height < 32)
        #expect(plan.fontSize > 18 && plan.fontSize <= 24)
        #expect(!plan.isCut)
    }

    @Test("between other text a longer one shrinks, but never under 60% or 9 points")
    func shrinks() throws {
        let box = CGRect(x: 100, y: 100, width: 100, height: 24)
        let around = [
            original(1, box), original(2, CGRect(x: 0, y: 100, width: 95, height: 24)),
            original(3, CGRect(x: 206, y: 100, width: 90, height: 24)), original(4, CGRect(x: 0, y: 128, width: 300, height: 24)),
        ]
        let plan = try #require(planner.plan([item(1, "Save the file")], originals: around, canvas: canvas).first)
        #expect(plan.fontSize < 18 && plan.fontSize >= 14.4)
        let small = CGRect(x: 100, y: 200, width: 40, height: 10)
        let tiny = try #require(
            planner.plan([item(1, "Save the file")], originals: [original(1, small)], canvas: canvas).first)
        #expect(tiny.fontSize == 9)
    }

    @Test("with free space beside it a label stays on one line at a size like the original")
    func labelGrowsAside() throws {
        // A Korean title of 16 points, and its longer English translation.
        let box = CGRect(x: 100, y: 100, width: 160, height: 18)
        let text = "Do you want to save the changes?"
        let plan = try #require(planner.plan([item(1, text)], originals: [original(1, box)], canvas: canvas).first)
        #expect(plan.frame.height < 24)
        #expect(plan.frame.width > 200 && plan.frame.width < 250)
        #expect(plan.fontSize >= 13)
        // The last item of a menu looks like the ones above it.
        let menu = (0..<3).map { original($0, CGRect(x: 40, y: 100 + CGFloat($0) * 24, width: 52, height: 14)) }
        let items = (0..<3).map { item($0, "Save with another name…") }
        let heights = planner.plan(items, originals: menu, canvas: canvas).map(\.frame.height)
        #expect(heights.count == 3 && Set(heights.map { Int($0) }).count == 1)
    }

    @Test("very small text gets a small box, not a bar across the screen")
    func tinyText() throws {
        for size in [5.0, 7, 8, 10] {
            let box = CGRect(x: 400, y: 100, width: 30, height: size)
            let plan = try #require(
                planner.plan([item(1, "Settings and more")], originals: [original(1, box)], canvas: canvas).first)
            #expect(plan.fontSize >= 9)
            #expect(plan.frame.width < 120)
            #expect(!plan.isCut)
        }
    }

    @Test("when it still doesn't fit it grows down, but not over the next block")
    func growsDown() throws {
        let box = CGRect(x: 100, y: 100, width: 120, height: 20)
        let below = CGRect(x: 100, y: 150, width: 120, height: 20)
        let text = "The file could not be saved to the disk because there is no space left on it"
        let free = try #require(
            planner.plan([item(1, text)], originals: [original(1, box)], canvas: canvas).first)
        #expect(free.frame.width < 128)
        #expect(free.frame.height > 40)
        #expect(!free.isCut)
        let limited = try #require(
            planner.plan([item(1, text)], originals: [original(1, box), original(2, below)], canvas: canvas).first)
        #expect(!overlap(limited.frame, below))
        #expect(limited.frame.maxX > free.frame.maxX)
        #expect(!limited.isCut)
    }

    @Test("a word wider than the original grows to the side: right, or left for Arabic")
    func growsSideways() throws {
        let box = CGRect(x: 300, y: 100, width: 30, height: 20)
        let right = try #require(
            planner.plan([item(1, "Configuration")], originals: [original(1, box)], canvas: canvas).first)
        #expect(right.frame.minX > 290 && right.frame.maxX > 370)
        let left = try #require(
            planner.plan([item(1, "الإعداداتالكاملة")], originals: [original(1, box)], canvas: canvas).first)
        #expect(left.direction == .rightToLeft)
        #expect(left.frame.maxX < 340 && left.frame.minX < 270)
    }

    @Test("with no room left it is cut with … and the full text is kept")
    func cuts() throws {
        let box = CGRect(x: 100, y: 100, width: 60, height: 20)
        let walls = [
            original(1, box), original(2, CGRect(x: 0, y: 90, width: 95, height: 60)),
            original(3, CGRect(x: 170, y: 90, width: 100, height: 60)),
            original(4, CGRect(x: 90, y: 126, width: 80, height: 20)),
        ]
        let text = "A very long translation that has nowhere to go"
        let plan = try #require(planner.plan([item(1, text)], originals: walls, canvas: canvas).first)
        #expect(plan.isCut)
        #expect(plan.text.hasSuffix("…"))
        #expect(plan.text.count > 3)
        #expect(plan.fullText == text)
        for wall in walls.dropFirst() { #expect(!overlap(plan.frame, wall.box)) }
    }

    @Test("blocks never overlap each other, whatever the sizes", arguments: 0..<60)
    func neverOverlap(seed: Int) {
        var state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 &+ 1
        func random(_ range: ClosedRange<CGFloat>) -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + CGFloat(state >> 33) / CGFloat(UInt32.max >> 1) * (range.upperBound - range.lowerBound)
        }
        // Boxes may touch or overlap a little, as they do after OCR.
        let originals = (0..<40).map { id in
            original(id, CGRect(x: random(0...950), y: random(0...580), width: random(5...300), height: random(8...40)))
        }
        let words = ["Save", "Configuration", "the", "저장하세요", "file", "لغة", "disk"]
        let items = (0..<40).map { id in
            item(id, (0..<Int(random(1...12))).map { _ in words[Int(random(0...6))] }.joined(separator: " "))
        }
        let plan = planner.plan(items, originals: originals, canvas: canvas)
        #expect(plan.count > 5)
        for (index, one) in plan.enumerated() {
            #expect(one.fontSize >= 9)
            #expect(canvas.insetBy(dx: -0.1, dy: -0.1).contains(one.frame))
            for other in plan.dropFirst(index + 1) {
                #expect(!overlap(one.frame, other.frame))
            }
        }
    }

    @Test("a block already drawn stays where it is when others arrive")
    func stable() {
        let originals = [
            original(1, CGRect(x: 0, y: 0, width: 100, height: 20)),
            original(2, CGRect(x: 0, y: 60, width: 100, height: 20)),
        ]
        let second = planner.plan([item(2, "Second block")], originals: originals, canvas: canvas)
        let both = planner.plan(
            [item(1, "First block with a rather long translation"), item(2, "Second block")],
            originals: originals, canvas: canvas, keeping: second)
        #expect(both.map(\.id) == [1, 2])
        #expect(both.last?.frame == second.first?.frame)
        // Two labels of one column share a size, so the first one may have become smaller.
        #expect(both.first?.fontSize == both.last?.fontSize)
        let changed = planner.plan([item(2, "Other")], originals: originals, canvas: canvas, keeping: second)
        #expect(changed.first?.fullText == "Other")
    }

    @Test("saving the last word doesn't strand a short one in the middle")
    func strandedWord() {
        // Nine letters a line: "decided / to the / park." is better than "decided / to / the park."
        let text = "decided to the park."
        let fitter = Fitter(
            text: text, isBold: false, isVertical: false, alignment: .left, rules: LayoutPlanner.Rules(),
            measurer: CachedMeasurer(FakeMeasurer()))
        #expect(fitter.withoutLoneWord(20, CGRect(x: 0, y: 0, width: 95, height: 90)) == text)
    }

    @Test("a short word is not left alone on the last line")
    func loneWord() throws {
        let box = CGRect(x: 100, y: 100, width: 206, height: 60)
        let text = "You need the files once the first time you use it"
        let plan = try #require(
            planner.plan([item(1, text)], originals: [original(1, box, line: 20)], canvas: canvas).first)
        // 20 letters a line at the largest size: the last line would hold "it" alone.
        #expect(plan.text.hasSuffix("use\u{A0}it"))
        #expect(plan.text.replacingOccurrences(of: "\u{A0}", with: " ") == text)
        #expect(plan.fullText == text && !plan.isCut)
    }

    @Test("a paragraph keeps the original's distance between lines where there is room")
    func lineSpacing() throws {
        let lines = (0..<4).map { CGRect(x: 100, y: 100 + CGFloat($0) * 30, width: 300, height: 18) }
        let box = LayoutPlanner.Original(
            id: 1, box: lines.dropFirst().reduce(lines[0]) { $0.union($1) }, lineHeight: 18, fontSize: 16, lines: lines)
        let text = "The file could not be saved to the disk because there is no space left on it any more"
        let plan = try #require(planner.plan([item(1, text)], originals: [box], canvas: canvas).first)
        #expect(plan.lineSpacing > 5 && plan.lineSpacing <= 11)
        #expect(plan.startsAtTop)
    }

    @Test("a taller font gets a smaller size")
    func measuredLineHeight() throws {
        let box = original(1, CGRect(x: 0, y: 0, width: 400, height: 30))
        let latin = try #require(planner.plan([item(1, "Save")], originals: [box], canvas: canvas).first)
        let tall = try #require(
            LayoutPlanner(measurer: FakeMeasurer(lineHeightFactor: 1.6))
                .plan([item(1, "Save")], originals: [box], canvas: canvas).first)
        #expect(tall.fontSize < latin.fontSize)
    }

    @Test("a translation stays inside the selected area when it fits there, and leaves it when it doesn't")
    func selectedArea() throws {
        // A right-to-left label near the left edge would otherwise grow to the left, over what wasn't selected.
        let area = CGRect(x: 100, y: 50, width: 400, height: 200)
        let box = original(1, CGRect(x: 120, y: 80, width: 60, height: 16))
        let label = item(1, "إعدادات الإشعارات والتنبيهات")
        let free = try #require(planner.plan([label], originals: [box], canvas: canvas).first)
        #expect(free.frame.minX < area.minX)
        let kept = try #require(planner.plan([label], originals: [box], canvas: canvas, area: area).first)
        #expect(area.contains(kept.frame))
        #expect(!kept.isCut && kept.fontSize == free.fontSize)
        let tight = CGRect(x: 115, y: 76, width: 70, height: 24)
        let outside = try #require(planner.plan([label], originals: [box], canvas: canvas, area: tight).first)
        #expect(!outside.isCut && outside.fontSize == free.fontSize)
    }

    @Test("text is always readable on its background", arguments: [
        TextColors(text: PixelColor(red: 0.6, green: 0.6, blue: 0.6), background: .white),
        TextColors(text: PixelColor(red: 0.3, green: 0.3, blue: 0.3), background: .black),
        TextColors(text: PixelColor(red: 0.5, green: 0.5, blue: 0.5), background: PixelColor(red: 0.5, green: 0.5, blue: 0.5)),
        TextColors(text: PixelColor(red: 1, green: 1, blue: 0), background: PixelColor(red: 0.2, green: 0.7, blue: 0.3)),
    ])
    func contrast(colors: TextColors) throws {
        let box = original(1, CGRect(x: 0, y: 0, width: 400, height: 30), colors: colors)
        let plan = try #require(planner.plan([item(1, "Save")], originals: [box], canvas: canvas).first)
        #expect(plan.colors.text.contrast(with: plan.colors.background) >= 4.5)
        #expect(plan.colors.background == colors.background)
    }

    @Test("colours are read off the picture")
    func sampling() throws {
        let blue = PixelColor(red: 0, green: 0.2, blue: 0.9), cream = PixelColor(red: 1, green: 0.97, blue: 0.9)
        let strokes = stride(from: CGFloat(110), to: 200, by: 9).map { (CGRect(x: $0, y: 52, width: 3, height: 16), blue) }
        let source = FakePixels(width: 400, height: 200, color: cream, patches: strokes)
        let colors = try #require(ColorSampler.colors(of: CGRect(x: 105, y: 50, width: 100, height: 20), in: source))
        #expect(colors.background == cream)
        #expect(colors.text == blue)
    }

    @Test("thin strokes keep their colour however long the line is", arguments: [60, 230, 780, 2800])
    func samplingLongLines(length: CGFloat) throws {
        for isVertical in [false, true] {
            // Strokes two pixels wide, as in body text on a Retina display.
            let strokes = stride(from: CGFloat(22), to: 18 + length, by: 8).map {
                (isVertical ? CGRect(x: 22, y: $0, width: 26, height: 2) : CGRect(x: $0, y: 22, width: 2, height: 26), PixelColor.black)
            }
            let source = FakePixels(width: 2900, height: 2900, patches: strokes)
            let box = CGRect(x: 20, y: 20, width: isVertical ? 30 : length, height: isVertical ? length : 30)
            #expect(ColorSampler.colors(of: box, in: source) == TextColors(text: .black, background: .white))
        }
    }

    @Test("149. the lines above and below don't change the background's colour, and it is plain up to the bubble's edge")
    func tightLines() throws {
        // Three lines of a comic. The space between them is lower than the frame that is looked at.
        let grey = PixelColor(red: 0.3, green: 0.3, blue: 0.35)
        var patches: [(CGRect, PixelColor)] = [(CGRect(x: 60, y: 20, width: 480, height: 260), .white)]
        for row in 0..<3 {
            for x in stride(from: CGFloat(150), to: 450, by: 12) {
                // Small letters are mostly edges, half ink and half paper.
                for (step, ink) in [0.75, 0.5, 0, 0, 0, 0.3, 0.6, 0.8].enumerated() {
                    let color = PixelColor(red: ink, green: ink, blue: ink)
                    patches.append((CGRect(x: x + CGFloat(step), y: 60 + CGFloat(row) * 60, width: 1, height: 57), color))
                }
            }
        }
        let source = FakePixels(width: 600, height: 300, color: grey, patches: patches)
        let box = CGRect(x: 149, y: 118, width: 299, height: 62)
        let colors = try #require(ColorSampler.colors(of: box, in: source))
        #expect(colors == TextColors(text: .black, background: .white))
        let plain = AppearanceReader.read(box, colors: colors, in: source).plain
        #expect(abs(plain.minX - 60) < 3 && abs(plain.maxX - 540) < 3)
    }

    @Test("151. where the text only fits in the smallest size, it gets that size and isn't cut to dots across the screen")
    func noLoneDots() throws {
        // Two bubbles that touch, as Vision saw them. Dots make the letters of the line between them look too large.
        let planner = LayoutPlanner(measurer: FakeMeasurer())
        let between = LayoutPlanner.Original(id: 1, box: CGRect(x: 85, y: 210, width: 150, height: 31), lineHeight: 31, fontSize: 42)
        let boxes = [original(2, CGRect(x: 60, y: 181, width: 250, height: 30)), between, original(3, CGRect(x: 60, y: 236, width: 250, height: 130))]
        let plan = planner.plan([item(2, "Somebody left"), item(3, "And then they came back"), item(1, "a letter here")], originals: boxes, canvas: canvas)
        let block = try #require(plan.first { $0.id == 1 })
        #expect(!block.isCut && block.frame.width < 300, "\(block.text) \(block.frame) \(block.fontSize)")
        // Without room for a single line the original stays.
        let low = LayoutPlanner.Original(id: 1, box: CGRect(x: 85, y: 213, width: 150, height: 6), lineHeight: 6, fontSize: 9)
        let rest = planner.plan(
            [item(2, "Above"), item(3, "Below"), item(1, "a letter here")],
            originals: [original(2, CGRect(x: 0, y: 181, width: 1000, height: 32)), low, original(3, CGRect(x: 0, y: 219, width: 1000, height: 130))],
            canvas: canvas)
        #expect(rest.map(\.id).sorted() == [2, 3])
    }

    @Test("152. text along the left edge of its bubble stays inside it too")
    func leftInBubble() throws {
        // The last line is short, so the lines share their left edge and not their middle.
        let bubble = CGRect(x: 380, y: 180, width: 170, height: 130)
        let lines = [(150, 0), (150, 30), (80, 60)].map { CGRect(x: 389, y: 199 + CGFloat($0.1), width: CGFloat($0.0), height: 30) }
        let text = LayoutPlanner.Original(
            id: 1, box: CGRect(x: 389, y: 199, width: 150, height: 90), lineHeight: 30, fontSize: 28, lines: lines, plain: bubble)
        let block = try #require(planner.plan(
            [item(1, "Nobody told me that the last ferry had already left the harbour yesterday")], originals: [text], canvas: canvas).first)
        #expect(!block.isCut && bubble.contains(block.frame), "\(block.frame) \(block.fontSize)")
    }

    @Test("the toolbar sits below the area, above it at the bottom of the screen, and never outside")
    func toolbar() {
        let size = CGSize(width: 300, height: 40)
        let top = ToolbarPlacement.frame(size: size, beside: CGRect(x: 100, y: 100, width: 200, height: 100), in: canvas)
        #expect(top.minY == 210)
        #expect(top.midX == 200)
        let bottom = ToolbarPlacement.frame(size: size, beside: CGRect(x: 0, y: 450, width: 50, height: 140), in: canvas)
        #expect(bottom.maxY == 440)
        #expect(bottom.minX == 10)
        let whole = ToolbarPlacement.frame(size: size, beside: canvas, in: canvas)
        #expect(whole.maxY == 590)
    }

    @Test("white text on macOS's blue stays white, whichever blue it is")
    func defaultButton() {
        // The accent colours of macOS 15 and 26, light and dark, and red and green buttons.
        for (red, green, blue) in [(0, 122, 255), (10, 132, 255), (0, 136, 255), (0, 145, 255), (255, 56, 60)] as [(Double, Double, Double)] {
            let button = PixelColor(red: red / 255, green: green / 255, blue: blue / 255)
            let found = TextColors(text: .white, background: button).readable()
            #expect(found.text == .white && found.background.distance(to: button) < 0.25)
            #expect(found.text.contrast(with: found.background) >= 4.5)
        }
        // White on yellow can't be saved, and where the text alone is enough the background stays.
        let yellow = PixelColor(red: 0.95, green: 0.85, blue: 0.2), deep = PixelColor(red: 0.6, green: 0.2, blue: 0.2)
        #expect(TextColors(text: .white, background: yellow).readable().text.luminance < 0.2)
        let pink = TextColors(text: PixelColor(red: 0.8, green: 0.5, blue: 0.5), background: deep).readable()
        #expect(pink.background == deep && pink.text.luminance > 0.3)
    }

    @Test("something close above a label doesn't stop it from growing to the side")
    func closeAbove() throws {
        // Found with TextEdit: the numbers of its ruler touch the margin of the first line.
        let line = CGRect(x: 80, y: 156, width: 190, height: 20)
        let ruler = [80, 152, 226, 300].enumerated().map { original($0.offset + 2, CGRect(x: $0.element, y: 145, width: 8, height: 10.5)) }
        let plan = try #require(
            planner.plan([item(1, "The file could not be saved")], originals: [original(1, line)] + ruler, canvas: canvas).first)
        #expect(plan.frame.height < 30 && !plan.text.contains("\n"))
        #expect(plan.frame.width > 200)
    }

    @Test("a tie between the middle and the right edge is settled by the rest of the column")
    func tie() {
        // Labels before the fields of a form; the last two are almost equally wide.
        let widths: [CGFloat] = [24, 60, 47, 50]
        let labels = widths.enumerated().map { index, width in
            original(index, CGRect(x: 150 - width, y: 40 + CGFloat(index) * 38, width: width, height: 15))
        }
        #expect(Set(LayoutFamilies(labels).alignment.values) == [.right])
        // Two labels of different columns whose ends happen to meet say nothing.
        let chance = [
            original(1, CGRect(x: 330, y: 100, width: 47, height: 14)), original(2, CGRect(x: 280, y: 156, width: 97, height: 14)),
        ]
        #expect(LayoutFamilies(chance).alignment == [1: .left, 2: .left])
    }

    @Test("one cut off box doesn't make a paragraph small")
    func cutOffBox() {
        let texts = ["오버글로스는 화면에 보이는 글자를 읽어서", "프로그램입니다 모든 작업은 이 기기에서", "밖으로 보내지 않습니다 처음 사용할 때에"]
        let lines = texts.enumerated().map { index, text in
            line(text, y: CGFloat(index) * 54, width: (FontEstimate.width(of: text) ?? 0) * 30, height: index == 0 ? 15 : 30)
        }
        let block = TextBlock(
            id: 0, image: 0, lines: lines, text: texts.joined(separator: " "), box: CGRect(x: 0, y: 0, width: 600, height: 138),
            source: .unknown)
        #expect(abs(block.fontSize() - 30) < 2)
    }
}

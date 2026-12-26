import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import OverglossCore
import OverglossTestSupport
import Testing

/// The same numbers every time.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("Layout of random screens", .serialized)
struct LayoutFuzzTests {
    @Test("whatever the screen, nothing overlaps, nothing is under 9 points, and everything is readable", arguments: 1...120)
    func rules(seed: Int) {
        var dice = Dice(state: UInt64(seed))
        let canvas = CGRect(x: 0, y: 0, width: 700, height: 420)
        let area = CGRect(x: 40, y: 30, width: 560, height: 340)
        var boxes: [CGRect] = [], originals: [LayoutPlanner.Original] = [], items: [LayoutPlanner.Item] = []
        for id in 0..<Int.random(in: 1...40, using: &dice) {
            let size = CGFloat.random(in: 7...26, using: &dice), isVertical = Int.random(in: 0..<8, using: &dice) == 0
            let long = CGFloat.random(in: 12...220, using: &dice), lines = Int.random(in: 0..<5, using: &dice) == 0 ? 3 : 1
            let deep = size * (1.1 + 1.6 * CGFloat(lines - 1))
            let place = CGRect(
                x: area.minX + CGFloat.random(in: 0...440, using: &dice), y: area.minY + CGFloat.random(in: 0...300, using: &dice),
                width: isVertical ? deep : long, height: isVertical ? min(long, 120) : deep
            ).intersection(area)
            // Readers' boxes can touch, but text is never printed over text.
            guard !place.isNull, place.width > 6, place.height > 6, !boxes.contains(where: { $0.overlaps(place) }) else { continue }
            boxes.append(place)
            func color() -> PixelColor {
                PixelColor(
                    red: .random(in: 0...1, using: &dice), green: .random(in: 0...1, using: &dice), blue: .random(in: 0...1, using: &dice))
            }
            let plate = place.insetBy(dx: -CGFloat.random(in: 2...14, using: &dice), dy: -CGFloat.random(in: 1...6, using: &dice))
            let isOnPlate = lines == 1 && !isVertical && Bool.random(using: &dice)
            originals.append(
                LayoutPlanner.Original(
                    id: id, box: place, lineHeight: size * 1.1, fontSize: size, isBold: Bool.random(using: &dice), isVertical: isVertical,
                    plain: Bool.random(using: &dice) || isOnPlate ? plate : nil, isOnPlate: isOnPlate,
                    isRightToLeft: Int.random(in: 0..<5, using: &dice) == 0, colors: TextColors(text: color(), background: color())))
            let words = ["Open", "configuration", "a", "설정", "إعدادات", "ပြင်ဆင်ရန်", "保存する", "the", "12", "Datenschutzeinstellungen"]
            if Int.random(in: 0..<6, using: &dice) > 0 {
                let text = (0...Int.random(in: 0...9, using: &dice)).map { _ in words.randomElement(using: &dice) ?? "" }
                items.append(LayoutPlanner.Item(id: id, text: text.joined(separator: " ")))
            }
        }
        let measurer = FakeMeasurer(lineHeightFactor: [1.2, 1.6, 1.95][seed % 3]), planner = LayoutPlanner(measurer: measurer)
        // Translations come one after another.
        var plan: [PlannedBlock] = []
        for count in [items.count / 2, items.count] {
            plan = planner.plan(Array(items.prefix(count)), originals: originals, canvas: canvas, area: area, keeping: plan)
        }
        // The original only stays where it is lower than one line of the smallest text, never because of a wide translation.
        for item in items where !plan.contains(where: { $0.id == item.id }) {
            guard let original = originals.first(where: { $0.id == item.id }) else { continue }
            let line = measurer.size(of: item.text, style: TextStyle(fontSize: 9), width: 100_000).height + 2
            #expect((original.isVertical ? original.box.width : original.box.height) < line, "\(item.text) has room in \(original.box)")
        }
        #expect(!plan.contains { $0.text == "…" })
        for (index, one) in plan.enumerated() {
            #expect(one.fontSize >= 9 && one.colors.text.contrast(with: one.colors.background) >= 4.49)
            #expect(FixtureLayoutTests.holds(canvas, one.frame))
            for other in plan.dropFirst(index + 1) { #expect(!FixtureLayoutTests.overlap(one.frame, other.frame)) }
            for original in originals where !plan.contains(where: { $0.id == original.id }) {
                #expect(!FixtureLayoutTests.overlap(one.frame, original.box), "\(one) covers \(original.box)")
            }
            // Only what is cut may stick out, when not even one letter has room.
            let frame = one.style.isVertical ? one.frame.turned : one.frame
            let size = measurer.size(of: one.text, style: one.style, width: frame.width - 4)
            #expect(one.isCut || (size.width <= frame.width - 3.9 && size.height <= frame.height - 1.9), "\(one)")
        }
    }
}

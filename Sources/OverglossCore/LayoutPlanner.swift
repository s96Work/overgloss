import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Measures text the way it will be drawn, with the font's own line height.
public protocol TextMeasuring {
    /// The size of `text` wrapped to `width`. The result is wider than `width` when a single
    /// word doesn't fit in it.
    func size(of text: String, fontSize: CGFloat, width: CGFloat) -> CGSize
}

/// Where and how one translation is drawn. All sizes are points, origin top left.
public struct PlannedBlock: Sendable, Equatable, Identifiable {
    public let id: Int
    /// Covers the original text and never overlaps another block.
    public let frame: CGRect
    /// What fits; ends in "…" when cut.
    public let text: String
    public let fullText: String
    public let fontSize: CGFloat
    public let direction: WritingDirection
    public let colors: TextColors

    public var isCut: Bool { text != fullText }
}

/// Fits translations into the space their originals took.
public struct LayoutPlanner {
    /// All start values.
    public struct Rules: Sendable {
        public var smallestFont: CGFloat = 9
        public var smallestShare: CGFloat = 0.6
        /// Text this large, compared with the original line, still looks like the original. The box grows
        /// a little before the text gets smaller than this.
        public var comfortableShare: CGFloat = 0.75
        /// How much larger the box may get for that. More could hide pictures and icons nearby.
        public var comfortableGrowth: CGFloat = 2.5
        public var contrast: Double = 4.5
        /// Space between the edge of the frame and the text.
        public var inset = CGSize(width: 2, height: 1)

        public init() {}
    }

    public struct Item: Sendable {
        public let id: Int
        public let text: String

        public init(id: Int, text: String) {
            self.id = id
            self.text = text
        }
    }

    /// An original block, translated or not. Nothing is ever drawn over another one.
    public struct Original: Sendable {
        public let id: Int
        public let box: CGRect
        public let lineHeight: CGFloat
        public let colors: TextColors?

        public init(id: Int, box: CGRect, lineHeight: CGFloat, colors: TextColors? = nil) {
            self.id = id
            self.box = box
            self.lineHeight = lineHeight
            self.colors = colors
        }
    }

    private let measurer: any TextMeasuring
    private let rules: Rules

    public init(measurer: any TextMeasuring, rules: Rules = Rules()) {
        self.measurer = measurer
        self.rules = rules
    }

    /// Plans `items` inside `canvas`, and inside `area`, the part the user selected, when they fit there.
    ///
    /// Pass the previous result as `keeping`, so that blocks already on the screen
    /// don't move when another one arrives.
    public func plan(
        _ items: [Item], originals: [Original], canvas: CGRect, area: CGRect? = nil, keeping previous: [PlannedBlock] = []
    ) -> [PlannedBlock] {
        let known = Dictionary(originals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let texts = Dictionary(items.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        var placed: [Int: CGRect] = [:]
        var kept: [Int: PlannedBlock] = [:]
        for block in previous where texts[block.id] == block.fullText && known[block.id] != nil {
            // A later OCR batch can put a new block where this one had grown.
            let isInTheWay = originals.contains {
                $0.id != block.id && placed[$0.id] == nil && $0.box.overlaps(block.frame)
            }
            if isInTheWay { continue }
            kept[block.id] = block
            placed[block.id] = block.frame
        }

        var result: [PlannedBlock] = []
        for item in items {
            if let block = kept[item.id] {
                result.append(block)
                continue
            }
            guard let original = known[item.id], placed[item.id] == nil else { continue }
            let taken = Array(placed.values)
            let waiting = originals.filter { $0.id != item.id && placed[$0.id] == nil }.map(\.box)
            // OCR boxes can overlap each other. Then the ones not drawn yet have to give way.
            let block =
                area.flatMap { placeWell(item, original, taken + waiting, $0.intersection(canvas)) }
                ?? place(item, original, taken + waiting, canvas)
                ?? place(item, original, taken + waiting.filter { !$0.overlaps(original.box) }, canvas)
            guard let block else { continue }
            placed[item.id] = block.frame
            result.append(block)
        }
        return result
    }

    /// Only if everything fits in a comfortable size.
    private func placeWell(_ item: Item, _ original: Original, _ obstacles: [CGRect], _ area: CGRect) -> PlannedBlock? {
        guard !area.isNull, let block = place(item, original, obstacles, area), !block.isCut else { return nil }
        return block.fontSize >= original.lineHeight * rules.comfortableShare ? block : nil
    }

    private func place(
        _ item: Item, _ original: Original, _ obstacles: [CGRect], _ canvas: CGRect
    ) -> PlannedBlock? {
        // A little extra, because OCR boxes can cut off the edges of letters.
        let margin = min(3, original.lineHeight * 0.12)
        let wanted = original.box.insetBy(dx: -margin, dy: -margin).intersection(canvas)
        guard let home = clear(wanted, of: obstacles) else { return nil }

        let smallest = max(rules.smallestFont, original.lineHeight * rules.smallestShare)
        let largest = max(smallest, original.lineHeight)
        let direction = WritingDirection(of: item.text)
        let background = original.colors?.background ?? .white
        let text = (original.colors?.text ?? .black).readable(on: background, ratio: rules.contrast)

        func planned(_ frame: CGRect, _ shown: String, _ fontSize: CGFloat) -> PlannedBlock {
            PlannedBlock(
                id: item.id, frame: frame, text: shown, fullText: item.text, fontSize: fontSize,
                direction: direction, colors: TextColors(text: text, background: background))
        }

        // A label grows to the side first, so that it stays one line, unless it would get very long.
        // A paragraph grows down first.
        let isLabel = original.box.height < original.lineHeight * 1.6
        let below = grownDown(home, obstacles, canvas)
        let wide = grownSideways(home, obstacles, canvas, direction)
        let both = grownDown(wide, obstacles, canvas)
        func grown(_ fontSize: CGFloat) -> CGRect? {
            func down() -> CGRect? { shortest(item.text, fontSize, from: home, to: below) }
            func aside() -> CGRect? { narrowest(item.text, fontSize, from: home, to: wide, direction) }
            if isLabel, let frame = aside(), frame.width <= max(home.width * 3, fontSize * 20) { return frame }
            if let frame = down() ?? aside() { return frame }
            // Very small originals are lower than one line of the translation.
            let line = measurer.size(of: item.text, fontSize: fontSize, width: 100_000).height
            let height = min(both.height, max(home.height, line + rules.inset.height * 2))
            func taller(_ frame: CGRect) -> CGRect {
                CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: height)
            }
            return narrowest(item.text, fontSize, from: taller(home), to: taller(wide), direction)
                ?? shortest(item.text, fontSize, from: wide, to: both)
        }

        let comfortable = max(smallest, original.lineHeight * rules.comfortableShare)
        if fits(item.text, comfortable, home) {
            return planned(home, item.text, largestFont(item.text, home, comfortable, largest))
        }
        if let frame = grown(comfortable), frame.area <= home.area * rules.comfortableGrowth {
            return planned(frame, item.text, comfortable)
        }
        if fits(item.text, smallest, home) {
            return planned(home, item.text, largestFont(item.text, home, smallest, comfortable))
        }
        // It has to grow anyway, so keep it easy to read if there is room.
        if let frame = grown(comfortable) { return planned(frame, item.text, comfortable) }
        if let frame = grown(smallest) { return planned(frame, item.text, smallest) }
        let largestFrame = [below, both].max { $0.area < $1.area } ?? home
        return planned(largestFrame, cut(item.text, smallest, largestFrame), smallest)
    }

    // MARK: - Fitting text

    private func fits(_ text: String, _ fontSize: CGFloat, _ frame: CGRect) -> Bool {
        let width = frame.width - rules.inset.width * 2, height = frame.height - rules.inset.height * 2
        guard width > 0, height > 0 else { return false }
        let size = measurer.size(of: text, fontSize: fontSize, width: width)
        return size.width <= width + 0.01 && size.height <= height + 0.01
    }

    private func largestFont(
        _ text: String, _ frame: CGRect, _ smallest: CGFloat, _ largest: CGFloat
    ) -> CGFloat {
        if fits(text, largest, frame) { return largest }
        var low = smallest, high = largest
        while high - low > 0.25 {
            let middle = (low + high) / 2
            if fits(text, middle, frame) { low = middle } else { high = middle }
        }
        return low
    }

    private func shortest(
        _ text: String, _ fontSize: CGFloat, from home: CGRect, to limit: CGRect
    ) -> CGRect? {
        guard fits(text, fontSize, limit) else { return nil }
        let width = limit.width - rules.inset.width * 2
        let needed = measurer.size(of: text, fontSize: fontSize, width: width).height + rules.inset.height * 2
        return CGRect(
            x: limit.minX, y: limit.minY, width: limit.width,
            height: min(limit.height, max(home.height, needed)))
    }

    private func narrowest(
        _ text: String, _ fontSize: CGFloat, from home: CGRect, to limit: CGRect, _ direction: WritingDirection
    ) -> CGRect? {
        guard fits(text, fontSize, limit) else { return nil }
        // Grow away from the side where reading starts, and only cross it when that is not enough.
        func frame(_ extra: CGFloat) -> CGRect {
            let room = (left: home.minX - limit.minX, right: limit.maxX - home.maxX)
            let right = direction == .leftToRight ? min(extra, room.right) : extra - min(extra, room.left)
            let left = extra - right
            return CGRect(x: home.minX - left, y: home.minY, width: home.width + extra, height: home.height)
        }
        var low: CGFloat = 0, high = limit.width - home.width
        while high - low > 0.5 {
            let middle = (low + high) / 2
            if fits(text, fontSize, frame(middle)) { high = middle } else { low = middle }
        }
        return frame(high)
    }

    private func cut(_ text: String, _ fontSize: CGFloat, _ frame: CGRect) -> String {
        let characters = Array(text)
        var low = 0, high = characters.count
        while low < high {
            let middle = (low + high + 1) / 2
            let candidate = String(characters.prefix(middle)).trimmingCharacters(in: .whitespaces) + "…"
            if fits(candidate, fontSize, frame) { low = middle } else { high = middle - 1 }
        }
        return String(characters.prefix(low)).trimmingCharacters(in: .whitespaces) + "…"
    }

    // MARK: - Finding room

    /// Cuts away the smallest strips that make `rect` stop overlapping the others.
    private func clear(_ rect: CGRect, of obstacles: [CGRect]) -> CGRect? {
        var rect = rect
        for obstacle in obstacles where rect.overlaps(obstacle) {
            let choices = [
                CGRect(x: rect.minX, y: rect.minY, width: obstacle.minX - rect.minX, height: rect.height),
                CGRect(x: obstacle.maxX, y: rect.minY, width: rect.maxX - obstacle.maxX, height: rect.height),
                CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: obstacle.minY - rect.minY),
                CGRect(x: rect.minX, y: obstacle.maxY, width: rect.width, height: rect.maxY - obstacle.maxY),
            ].filter { $0.width > 0 && $0.height > 0 && obstacle.intersection($0).area < 0.01 }
            guard let best = choices.max(by: { $0.area < $1.area }) else { return nil }
            rect = best
        }
        return rect.isNull || rect.width < 4 || rect.height < 4 ? nil : rect
    }

    private func grownDown(_ rect: CGRect, _ obstacles: [CGRect], _ canvas: CGRect) -> CGRect {
        var bottom = canvas.maxY
        for obstacle in obstacles
        where obstacle.minX < rect.maxX && obstacle.maxX > rect.minX && obstacle.minY >= rect.maxY - 0.01 {
            bottom = min(bottom, obstacle.minY)
        }
        return CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(rect.height, bottom - rect.minY))
    }

    private func grownSideways(
        _ rect: CGRect, _ obstacles: [CGRect], _ canvas: CGRect, _ direction: WritingDirection
    ) -> CGRect {
        var left = canvas.minX, right = canvas.maxX
        for obstacle in obstacles where obstacle.minY < rect.maxY && obstacle.maxY > rect.minY {
            if obstacle.minX >= rect.maxX - 0.01 { right = min(right, obstacle.minX) }
            if obstacle.maxX <= rect.minX + 0.01 { left = max(left, obstacle.maxX) }
        }
        left = min(left, rect.minX)
        right = max(right, rect.maxX)
        return CGRect(x: left, y: rect.minY, width: right - left, height: rect.height)
    }
}

/// Puts the toolbar next to the translated area without leaving the screen.
public enum ToolbarPlacement {
    public static func frame(size: CGSize, beside region: CGRect, in canvas: CGRect, gap: CGFloat = 10) -> CGRect {
        let usable = canvas.insetBy(dx: gap, dy: gap)
        let x = min(max(region.midX - size.width / 2, usable.minX), max(usable.minX, usable.maxX - size.width))
        let y: CGFloat
        if region.maxY + gap + size.height <= usable.maxY {
            y = region.maxY + gap
        } else if region.minY - gap - size.height >= usable.minY {
            y = region.minY - gap - size.height
        } else {
            y = usable.maxY - size.height
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}

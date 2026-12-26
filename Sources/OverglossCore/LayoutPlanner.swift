import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// How a translation is set, apart from its place and colour.
public struct TextStyle: Sendable, Hashable {
    public var fontSize: CGFloat
    public var isBold: Bool
    /// In columns from right to left, as in Japanese books.
    public var isVertical: Bool

    public init(fontSize: CGFloat, isBold: Bool = false, isVertical: Bool = false) {
        self.fontSize = fontSize
        self.isBold = isBold
        self.isVertical = isVertical
    }
}

/// Measures text the way it will be drawn, with the font's own line height.
public protocol TextMeasuring {
    /// The size of `text` wrapped to `width`. The result is wider than `width` when a single
    /// word doesn't fit in it.
    ///
    /// For vertical text everything is turned: `width` is the length of a column, and the result's
    /// height is the room all columns take beside each other.
    func size(of text: String, style: TextStyle, width: CGFloat) -> CGSize
}

extension TextMeasuring {
    public func size(of text: String, fontSize: CGFloat, width: CGFloat) -> CGSize {
        size(of: text, style: TextStyle(fontSize: fontSize), width: width)
    }
}

/// Where and how one translation is drawn. All sizes are points, origin top left.
public struct PlannedBlock: Sendable, Equatable, Identifiable {
    public let id: Int
    /// Covers the original text and never overlaps another block.
    public let frame: CGRect
    /// What fits; ends in "…" when cut. Can hold no-break spaces the engine didn't write.
    public internal(set) var text: String
    public let fullText: String
    public internal(set) var style: TextStyle
    public let direction: WritingDirection
    public let alignment: TextAlignmentSide
    /// Extra room between lines, so that a paragraph keeps the original's rhythm.
    public internal(set) var lineSpacing: CGFloat = 0
    /// Paragraphs start at the top of their frame; labels sit in the middle.
    public let startsAtTop: Bool
    public let colors: TextColors
    public let isCut: Bool

    public var fontSize: CGFloat { style.fontSize }
}

/// Fits translations into the space their originals took.
public struct LayoutPlanner {
    /// All start values.
    public struct Rules: Sendable {
        public var smallestFont: CGFloat = 9
        public var smallestShare: CGFloat = 0.6
        /// Text this large, compared with the original, still looks like the original. The box grows
        /// a little before the text gets smaller than this.
        public var comfortableShare: CGFloat = 0.75
        /// How much larger the box may get for that. More could hide pictures and icons nearby.
        public var comfortableGrowth: CGFloat = 2.5
        public var contrast: Double = 4.5
        /// Space between the edge of the frame and the text.
        public var inset = CGSize(width: 2, height: 1)

        public init() {}

        /// For people who switched on Increase Contrast.
        public static var highContrast: Rules {
            var rules = Rules()
            rules.contrast = 7
            return rules
        }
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
        /// The size the text was probably drawn in.
        public let fontSize: CGFloat
        /// The box of each line. Empty when only the whole box is known.
        public let lines: [CGRect]
        public let isBold: Bool
        public let isVertical: Bool
        /// The box, extended to where the background around it stops being plain.
        public let plain: CGRect?
        /// The text sits on a button, a tag or in a field.
        public private(set) var isOnPlate: Bool
        public let isRightToLeft: Bool
        public let colors: TextColors?

        public init(
            id: Int, box: CGRect, lineHeight: CGFloat, fontSize: CGFloat? = nil, lines: [CGRect] = [],
            isBold: Bool = false, isVertical: Bool = false, plain: CGRect? = nil, isOnPlate: Bool = false,
            isRightToLeft: Bool = false, colors: TextColors? = nil
        ) {
            self.id = id
            self.box = box
            self.lineHeight = lineHeight
            self.fontSize = fontSize ?? lineHeight
            self.lines = lines
            self.isBold = isBold
            self.isVertical = isVertical
            self.plain = plain
            self.isOnPlate = isOnPlate
            self.isRightToLeft = isRightToLeft
            self.colors = colors
        }

        /// One line.
        var isLabel: Bool { (isVertical ? box.width : box.height) < lineHeight * 1.6 }

        /// The distance from one line to the next.
        var pitch: CGFloat? {
            guard lines.count > 1 else { return nil }
            let steps = zip(lines, lines.dropFirst())
                .map { isVertical ? $0.midX - $1.midX : $1.midY - $0.midY }.sorted()
            return steps[steps.count / 2]
        }

        /// A straight stroke of a letter, such as Korean "ㅣ", looks like a button's edge. So a plate that ends
        /// where other text begins, as in the head of a table, is none.
        fileprivate func checkingPlate(among all: [Original]) -> Original {
            guard isOnPlate, let plain else { return self }
            let near = fontSize * 0.4
            var checked = self
            checked.isOnPlate = !all.contains { other in
                other.id != id && min(other.box.maxY, box.maxY) > max(other.box.minY, box.minY)
                    && (abs(other.box.maxX - plain.minX) < near || abs(other.box.minX - plain.maxX) < near)
            }
            return checked
        }

        fileprivate func turned() -> Original {
            Original(
                id: id, box: box.turned, lineHeight: lineHeight, fontSize: fontSize, lines: lines.map(\.turned),
                isBold: isBold, plain: plain?.turned, isOnPlate: isOnPlate, colors: colors)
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
    /// Pass the previous result as `keeping`, so that blocks already on the screen don't move when another
    /// one arrives. Their text can still get smaller, to match a new sibling.
    public func plan(
        _ items: [Item], originals: [Original], canvas: CGRect, area: CGRect? = nil, keeping previous: [PlannedBlock] = [],
        centred: Set<Int> = []
    ) -> [PlannedBlock] {
        let originals = originals.map { $0.checkingPlate(among: originals) }
        let job = Job(
            items: items, originals: originals, canvas: canvas, area: area, kept: kept(previous, items, originals),
            centred: centred, rules: rules, measurer: CachedMeasurer(measurer))
        var sizes: [Int: CGFloat] = [:]
        var result = job.layout(sizes)
        // Siblings take the smallest size any of them needs. Smaller text can change what fits where,
        // so look again, but not forever.
        for _ in 0..<4 {
            var wanted = sizes, isEven = true
            for block in result {
                guard let family = job.siblings[block.id] else { continue }
                if let size = wanted[family], abs(size - block.fontSize) > 0.01 { isEven = false }
                wanted[family] = min(wanted[family] ?? .infinity, block.fontSize)
            }
            if isEven { break }
            sizes = wanted
            result = job.layout(sizes)
        }
        return result.map { job.finished($0, size: job.siblings[$0.id].flatMap { sizes[$0] }) }
    }

    private func kept(_ previous: [PlannedBlock], _ items: [Item], _ originals: [Original]) -> [Int: PlannedBlock] {
        let known = Set(originals.map(\.id))
        let texts = Dictionary(items.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        var kept: [Int: PlannedBlock] = [:]
        for block in previous where texts[block.id] == block.fullText && known.contains(block.id) {
            // A later OCR batch can put a new block where this one had grown.
            let isInTheWay = originals.contains {
                $0.id != block.id && kept[$0.id] == nil && $0.box.overlaps(block.frame)
            }
            if !isInTheWay { kept[block.id] = block }
        }
        return kept
    }
}

/// Everything known while planning once.
private struct Job {
    let items: [LayoutPlanner.Item]
    let originals: [LayoutPlanner.Original]
    let known: [Int: LayoutPlanner.Original]
    let canvas: CGRect
    let area: CGRect?
    let kept: [Int: PlannedBlock]
    /// These stay in the middle of their original, even where only one side has room.
    let centred: Set<Int>
    let rules: LayoutPlanner.Rules
    let measurer: CachedMeasurer
    private(set) var siblings: [Int: Int] = [:]
    private var alignments: [Int: TextAlignmentSide] = [:]
    private var leftColumns: [[Int]] = []
    /// The usual size among siblings, since every estimate is a little off.
    private var usualSizes: [Int: CGFloat] = [:]

    init(
        items: [LayoutPlanner.Item], originals: [LayoutPlanner.Original], canvas: CGRect, area: CGRect?,
        kept: [Int: PlannedBlock], centred: Set<Int>, rules: LayoutPlanner.Rules, measurer: CachedMeasurer
    ) {
        self.items = items
        self.originals = originals
        known = Dictionary(originals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.canvas = canvas
        self.area = area
        self.kept = kept
        self.centred = centred
        self.rules = rules
        self.measurer = measurer

        let level = LayoutFamilies(originals.filter { !$0.isVertical })
        let turned = LayoutFamilies(originals.filter(\.isVertical).map { $0.turned() })
        leftColumns = level.leftColumns
        alignments = level.alignment.merging(turned.alignment) { first, _ in first }
        for id in centred { alignments[id] = .center }
        siblings = level.siblings.merging(turned.siblings.mapValues { -1 - $0 }) { first, _ in first }
        var sizes: [Int: [CGFloat]] = [:]
        for (id, family) in siblings { if let original = known[id] { sizes[family, default: []].append(original.fontSize) } }
        for (id, family) in siblings {
            if let all = sizes[family]?.sorted() { usualSizes[id] = all[all.count / 2] }
        }
    }

    // MARK: - All blocks

    func layout(_ sizes: [Int: CGFloat]) -> [PlannedBlock] {
        let edges = rightEdges(sizes)
        var placed = kept.mapValues(\.frame)
        var result: [PlannedBlock] = []
        for item in items {
            if let block = kept[item.id] {
                result.append(block)
                continue
            }
            guard let original = known[item.id], placed[item.id] == nil else { continue }
            let taken = Array(placed.values)
            let waiting = originals.filter { $0.id != item.id && placed[$0.id] == nil }.map(\.box)
            let limit = siblings[item.id].flatMap { sizes[$0] } ?? .infinity
            func fitted(_ obstacles: [CGRect], _ canvas: CGRect, isPlain: Bool = false) -> PlannedBlock? {
                place(item, original, obstacles, canvas, Wish(limit: limit, rightEdge: edges[item.id], isPlain: isPlain))
            }
            /// Only if everything fits in a comfortable size.
            func fittedWell(_ part: CGRect?, isPlain: Bool = false) -> PlannedBlock? {
                guard let part, !part.isNull, let block = fitted(taken + waiting, part, isPlain: isPlain), !block.isCut
                else { return nil }
                return block.fontSize >= min(limit, fontSize(original) * rules.comfortableShare) - 0.01 ? block : nil
            }
            // First where the background is plain, so that icons and pictures stay visible.
            func even(_ part: CGRect) -> CGRect {
                guard centred.contains(item.id), !part.isNull else { return part }
                let middle = original.box.midX, half = min(middle - part.minX, part.maxX - middle)
                return half > 0 ? CGRect(x: middle - half, y: part.minY, width: half * 2, height: part.height) : part
            }
            let selected = (area ?? canvas).intersection(canvas)
            let plain = original.plain.map { even($0.insetBy(dx: -3, dy: -3).intersection(selected)) }
            // OCR boxes can overlap each other. Then the ones not drawn yet have to give way.
            let block =
                fittedWell(plain, isPlain: true) ?? fittedWell(area.map { even($0.intersection(canvas)) }) ?? fitted(taken + waiting, canvas)
                ?? fitted(taken + waiting.filter { !$0.overlaps(original.box) }, canvas)
            guard let block else { continue }
            placed[item.id] = block.frame
            result.append(block)
        }
        return result
    }

    private func fontSize(_ original: LayoutPlanner.Original) -> CGFloat {
        usualSizes[original.id] ?? original.fontSize
    }

    /// Arabic or Hebrew below each other starts at one right edge, although the originals started at one left edge.
    private func rightEdges(_ sizes: [Int: CGFloat]) -> [Int: CGFloat] {
        let texts = Dictionary(items.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        var edges: [Int: CGFloat] = [:]
        for column in leftColumns {
            var open = column.compactMap { id -> (original: LayoutPlanner.Original, end: CGFloat, room: CGFloat)? in
                guard kept[id] == nil, let original = known[id], alignments[id] == .left, let text = texts[id],
                    WritingDirection(of: text) == .rightToLeft
                else { return nil }
                let others = originals.filter { $0.id != id }.map { kept[$0.id]?.frame ?? $0.box }
                let limit = (original.plain ?? canvas).intersection(area ?? canvas)
                let room = max(original.box.maxX, grownSideways(original.box, others, limit).maxX)
                var end = original.box.maxX
                if original.isLabel {
                    let size = min(sizes[siblings[id] ?? .min] ?? .infinity, fontSize(original))
                    let style = TextStyle(fontSize: max(rules.smallestFont, size), isBold: original.isBold)
                    let width = measurer.size(of: text, style: style, width: 100_000).width
                    end = max(end, original.box.minX + width + rules.inset.width * 2)
                }
                return (original, end, room)
            }
            // Whoever has something in the way at the common edge gets an edge of their own.
            while !open.isEmpty {
                let widest = open.map(\.original.box.maxX).max() ?? 0
                let free = open.filter { $0.room >= widest - 0.01 }
                let wanted = free.map(\.end).max() ?? widest
                let edge = max(widest, min(wanted, free.map(\.room).min() ?? widest))
                for member in free { edges[member.original.id] = edge }
                open.removeAll { edges[$0.original.id] != nil }
            }
        }
        return edges
    }

    // MARK: - One block

    private struct Wish {
        /// The largest size its siblings allow.
        let limit: CGFloat
        let rightEdge: CGFloat?
        /// Nothing but background is in the way, so growing hides nothing.
        let isPlain: Bool
    }

    private func place(
        _ item: LayoutPlanner.Item, _ original: LayoutPlanner.Original, _ obstacles: [CGRect], _ canvas: CGRect,
        _ wish: Wish
    ) -> PlannedBlock? {
        let script = ScriptProfile(item.text).dominant
        guard original.isVertical, script == .han || script == .kana else {
            return fit(item, original, obstacles, canvas, wish, isTurned: false)
        }
        // Turned a quarter, columns are lines, and every rule for lines holds.
        return fit(item, original.turned(), obstacles.map(\.turned), canvas.turned, wish, isTurned: true)
    }

    /// `isTurned` says that all rectangles are turned, for text drawn in columns.
    private func fit(
        _ item: LayoutPlanner.Item, _ original: LayoutPlanner.Original, _ obstacles: [CGRect], _ canvas: CGRect,
        _ wish: Wish, isTurned: Bool
    ) -> PlannedBlock? {
        // A little extra, because OCR boxes can cut off the edges of letters.
        let margin = min(3, original.lineHeight * 0.12)
        var wanted = original.box.insetBy(dx: -margin, dy: -margin)
        if let rightEdge = wish.rightEdge { wanted.size.width = max(wanted.width, rightEdge + margin - wanted.minX) }
        guard var home = clear(wanted.intersection(canvas), of: obstacles) else { return nil }
        if original.isLabel {
            // Something close above or below may touch the margin, but isn't in the way to the side.
            let row = home.intersection(
                CGRect(x: home.minX, y: original.box.minY, width: home.width, height: original.box.height))
            if !row.isNull, row.height > 4,
                grownSideways(row, obstacles, canvas).width > grownSideways(home, obstacles, canvas).width + 1
            {
                home = row
            }
        }

        let size = fontSize(original)
        let smallest = max(rules.smallestFont, size * rules.smallestShare)
        let largest = max(smallest, min(size, wish.limit))
        let comfortable = min(largest, max(smallest, size * rules.comfortableShare))
        let direction = WritingDirection(of: item.text)
        // A few words beside the column they came from look lost, so they go in its middle.
        let alignment: TextAlignmentSide =
            original.isVertical ? .center : aligned(alignments[original.id] ?? .left, direction)
        let colors = (original.colors ?? TextColors(text: .black, background: .white)).readable(ratio: rules.contrast)

        func planned(_ frame: CGRect, _ fontSize: CGFloat, _ shown: String? = nil) -> PlannedBlock {
            PlannedBlock(
                id: item.id, frame: isTurned ? frame.turnedBack : frame, text: shown ?? item.text, fullText: item.text,
                style: TextStyle(fontSize: fontSize, isBold: original.isBold, isVertical: isTurned),
                direction: direction, alignment: alignment, startsAtTop: !original.isLabel && !original.isVertical,
                colors: colors, isCut: shown != nil)
        }
        let text = Fitter(
            text: item.text, isBold: original.isBold, isVertical: isTurned, alignment: alignment, rules: rules,
            measurer: measurer)

        // A button's label stays inside the button, smaller or on two lines, before it goes over the edge.
        if alignment == .center, original.isOnPlate, let plain = original.plain {
            let inner = plain.insetBy(dx: min(size * 0.35, plain.width * 0.1), dy: 1).intersection(canvas)
            let row = CGRect(x: inner.minX, y: home.minY, width: inner.width, height: home.height)
            // Close to the edge is still better than over it, but it covers round corners, so only if nothing else fits.
            let close = plain.insetBy(dx: 1, dy: 0).intersection(canvas)
            var best: (frame: CGRect, size: CGFloat)?
            for frame in [row, inner, close] where !frame.isNull && frame.width > 4 && frame.height > 4 {
                if frame == close, best != nil { break }
                guard !obstacles.contains(where: { $0.overlaps(frame) }), text.fits(smallest, frame) else { continue }
                let size = text.largest(frame, smallest, largest)
                // The first is in line with the original, so another has to be clearly better.
                if best.map({ size > $0.size + 0.5 }) ?? true { best = (frame, size) }
            }
            if let best { return planned(best.frame, best.size) }
        }

        // In a speech bubble, smaller is better than over the edge.
        if !original.isLabel || original.isVertical, let plain = original.plain, isBubble(plain, around: original) {
            let inner = plain.insetBy(dx: 1, dy: 1).union(home).intersection(canvas)
            // Beside the original even a round bubble is wide enough. Its corners are not, so the full height comes second.
            let row = CGRect(x: inner.minX, y: home.minY, width: inner.width, height: home.height)
            for least in [comfortable, smallest] {
                for limit in [row, inner] where !obstacles.contains(where: { $0.overlaps(limit) }) && text.fits(least, limit) {
                    let size = text.largest(limit, least, largest)
                    let height = min(limit.height, max(home.height, text.height(size, limit) + rules.inset.height * 2))
                    let top = min(max(home.midY - height / 2, limit.minY), limit.maxY - height)
                    func row(_ frame: CGRect) -> CGRect { CGRect(x: frame.minX, y: top, width: frame.width, height: height) }
                    if let frame = text.narrowest(size, from: row(home), to: row(limit)) { return planned(frame, size) }
                }
            }
        }

        // A label grows to the side first, so that it stays one line, unless it would get very long.
        // A paragraph grows down first. A vertical column has all its room beside it.
        let below = grownDown(home, obstacles, canvas)
        let wide = grownSideways(home, obstacles, canvas)
        let both = grownDown(wide, obstacles, canvas)
        // The edge where the text starts should stay where it was.
        var onward = wide
        if alignment == .left { onward = CGRect(x: home.minX, y: wide.minY, width: wide.maxX - home.minX, height: wide.height) }
        if alignment == .right { onward.size.width = home.maxX - wide.minX }
        func grown(_ fontSize: CGFloat) -> CGRect? {
            func down() -> CGRect? { text.shortest(fontSize, from: home, to: below) }
            func aside(_ limit: CGRect) -> CGRect? { text.narrowest(fontSize, from: home, to: limit) }
            // Very small originals are lower than one line of the translation.
            let height = min(both.height, max(home.height, text.lineHeight(fontSize) + rules.inset.height * 2))
            func taller(_ frame: CGRect) -> CGRect {
                CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: height)
            }
            func lower(_ limit: CGRect) -> CGRect? { text.narrowest(fontSize, from: taller(home), to: taller(limit)) }
            if original.isLabel || original.isVertical, let frame = aside(onward) ?? lower(onward),
                frame.width <= max(home.width * 3, fontSize * 20)
            {
                return frame
            }
            if let frame = down() ?? aside(onward) { return frame }
            return lower(onward)
                ?? text.shortest(fontSize, from: onward, to: grownDown(onward, obstacles, canvas)) ?? aside(wide)
                ?? lower(wide)
                ?? text.shortest(fontSize, from: wide, to: both)
        }

        /// A label in a low bar, such as the clock in the menu bar, stays inside it in one line, if it can.
        func inBar(_ frame: CGRect) -> PlannedBlock? {
            guard original.isLabel, let bar = original.plain, frame.maxY > max(bar.maxY, home.maxY) + 1 else { return nil }
            let height = min(both.height, max(home.height, text.lineHeight(smallest) + rules.inset.height * 2))
            guard home.minY + height <= max(bar.maxY, home.maxY) + 1 else { return nil }
            func row(_ frame: CGRect) -> CGRect { CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: height) }
            for limit in [row(onward), row(wide)] where text.fits(smallest, limit) {
                let size = text.largest(limit, smallest, comfortable)
                if let frame = text.narrowest(size, from: row(home), to: limit) { return planned(frame, size) }
            }
            return nil
        }

        let growth = rules.comfortableGrowth * (original.isVertical ? 2 : 1)
        if wish.isPlain {
            for share in [1, 0.75, 0.5, 0.25] {
                let size = comfortable + (largest - comfortable) * share
                if text.fits(size, home) { break }
                if let frame = grown(size), frame.area <= home.area * growth, inBar(frame) == nil { return planned(frame, size) }
            }
        }
        if text.fits(comfortable, home) { return planned(home, text.largest(home, comfortable, largest)) }
        if let frame = grown(comfortable) {
            if let block = inBar(frame) { return block }
            if frame.area <= home.area * growth { return planned(frame, comfortable) }
        }
        if text.fits(smallest, home) { return planned(home, text.largest(home, smallest, comfortable)) }
        // It has to grow anyway, so keep it easy to read if there is room.
        if let frame = grown(comfortable) { return planned(frame, comfortable) }
        if let frame = grown(smallest) { return planned(frame, smallest) }
        // The font size of the original is an estimate, and too large for a line with dots.
        if let frame = grown(rules.smallestFont) { return planned(frame, rules.smallestFont) }
        let largestFrame = [below, both].max { $0.area < $1.area } ?? home
        // No higher than what is left of the text, or one cut word could cover a whole column of the screen.
        var least = smallest, shown = text.cut(least, largestFrame)
        if shown == "…" { (least, shown) = (rules.smallestFont, text.cut(rules.smallestFont, largestFrame)) }
        // The original says more than dots alone.
        if shown == "…" { return nil }
        let height = text.height(least, largestFrame, shown) + rules.inset.height * 2
        return planned(
            CGRect(
                x: largestFrame.minX, y: largestFrame.minY, width: largestFrame.width,
                height: min(largestFrame.height, max(home.height, height))), least, shown)
    }

    /// The plain area ends close to the text on every side.
    private func isBubble(_ plain: CGRect, around original: LayoutPlanner.Original) -> Bool {
        let box = original.box, far = original.fontSize * LayoutFamilies.Rules.bubbleEdge
        return max(box.minX - plain.minX, plain.maxX - box.maxX, box.minY - plain.minY, plain.maxY - box.maxY) < far
    }

    private func aligned(_ original: TextAlignmentSide, _ direction: WritingDirection) -> TextAlignmentSide {
        original == .left && direction == .rightToLeft ? .right : original
    }

    // MARK: - Finishing touches

    /// The same block at the size its siblings have, without a lone word at the end, and with the
    /// original's distance between lines where there is room.
    func finished(_ block: PlannedBlock, size: CGFloat?) -> PlannedBlock {
        guard let original = known[block.id] else { return block }
        let isKept = kept[block.id] != nil
        var block = block
        if let size, size < block.fontSize - 0.01 {
            block.style.fontSize = size
        } else if isKept {
            return block
        }
        let frame = block.style.isVertical ? block.frame.turned : block.frame
        let text = Fitter(
            text: block.text, isBold: block.style.isBold, isVertical: block.style.isVertical,
            alignment: block.alignment, rules: rules, measurer: measurer)
        block.text = text.withoutLoneWord(block.fontSize, frame)
        let line = text.lineHeight(block.fontSize), height = text.height(block.fontSize, frame)
        let count = (height / max(line, 1)).rounded()
        block.lineSpacing = 0
        if count > 1, let pitch = original.pitch {
            let wanted = pitch * block.fontSize / max(1, original.fontSize) - line
            let spare = (frame.height - rules.inset.height * 2 - height) / count
            block.lineSpacing = max(0, min(wanted, spare)).rounded(.down)
        }
        return block
    }

    // MARK: - Finding room

    /// Cuts away the smallest strips that make `rect` stop overlapping the others.
    private func clear(_ rect: CGRect, of obstacles: [CGRect]) -> CGRect? {
        guard !rect.isNull else { return nil }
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
        return rect.width < 4 || rect.height < 4 ? nil : rect
    }

    private func grownDown(_ rect: CGRect, _ obstacles: [CGRect], _ canvas: CGRect) -> CGRect {
        var bottom = canvas.maxY
        for obstacle in obstacles
        where obstacle.minX < rect.maxX && obstacle.maxX > rect.minX && obstacle.minY >= rect.maxY - 0.01 {
            bottom = min(bottom, obstacle.minY)
        }
        return CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(rect.height, bottom - rect.minY))
    }

    private func grownSideways(_ rect: CGRect, _ obstacles: [CGRect], _ canvas: CGRect) -> CGRect {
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

/// One text and the frames it fits in.
struct Fitter {
    let text: String
    let isBold: Bool
    let isVertical: Bool
    let alignment: TextAlignmentSide
    let rules: LayoutPlanner.Rules
    let measurer: CachedMeasurer

    private func size(_ text: String, _ fontSize: CGFloat, _ width: CGFloat) -> CGSize {
        measurer.size(
            of: text, style: TextStyle(fontSize: fontSize, isBold: isBold, isVertical: isVertical), width: width)
    }

    func fits(_ fontSize: CGFloat, _ frame: CGRect, _ other: String? = nil) -> Bool {
        let width = frame.width - rules.inset.width * 2, height = frame.height - rules.inset.height * 2
        guard width > 0, height > 0 else { return false }
        let size = size(other ?? text, fontSize, width)
        return size.width <= width + 0.01 && size.height <= height + 0.01
    }

    func height(_ fontSize: CGFloat, _ frame: CGRect, _ other: String? = nil) -> CGFloat {
        size(other ?? text, fontSize, frame.width - rules.inset.width * 2).height
    }

    func lineHeight(_ fontSize: CGFloat) -> CGFloat { size(text, fontSize, 100_000).height }

    func largest(_ frame: CGRect, _ smallest: CGFloat, _ largest: CGFloat) -> CGFloat {
        if fits(largest, frame) { return largest }
        var low = smallest, high = largest
        while high - low > 0.25 {
            let middle = (low + high) / 2
            if fits(middle, frame) { low = middle } else { high = middle }
        }
        return low
    }

    func shortest(_ fontSize: CGFloat, from home: CGRect, to limit: CGRect) -> CGRect? {
        guard fits(fontSize, limit) else { return nil }
        let needed = height(fontSize, limit) + rules.inset.height * 2
        return CGRect(
            x: limit.minX, y: limit.minY, width: limit.width, height: min(limit.height, max(home.height, needed)))
    }

    func narrowest(_ fontSize: CGFloat, from home: CGRect, to limit: CGRect) -> CGRect? {
        guard fits(fontSize, limit) else { return nil }
        // Grow away from the edge the text keeps to, and only cross it when that is not enough.
        func frame(_ extra: CGFloat) -> CGRect {
            let room = (left: max(0, home.minX - limit.minX), right: max(0, limit.maxX - home.maxX))
            let left: CGFloat
            switch alignment {
            case .left: left = extra - min(extra, room.right)
            case .right: left = min(extra, room.left)
            case .center: left = max(min(extra / 2, room.left), extra - room.right)
            }
            return CGRect(x: home.minX - left, y: home.minY, width: home.width + extra, height: home.height)
        }
        var low: CGFloat = 0, high = max(0, limit.width - home.width)
        while high - low > 0.5 {
            let middle = (low + high) / 2
            if fits(fontSize, frame(middle)) { high = middle } else { low = middle }
        }
        return frame(high)
    }

    func cut(_ fontSize: CGFloat, _ frame: CGRect) -> String {
        let characters = Array(text)
        var low = 0, high = characters.count
        while low < high {
            let middle = (low + high + 1) / 2
            let candidate = String(characters.prefix(middle)).trimmingCharacters(in: .whitespaces) + "…"
            if fits(fontSize, frame, candidate) { low = middle } else { high = middle - 1 }
        }
        return String(characters.prefix(low)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// A single short word on the last line looks like a mistake. A no-break space brings the word
    /// before it down as well.
    func withoutLoneWord(_ fontSize: CGFloat, _ frame: CGRect) -> String {
        guard height(fontSize, frame) > lineHeight(fontSize) * 1.5 else { return text }
        var result = text
        for _ in 0..<3 {
            guard let space = result.lastIndex(of: " ") else { break }
            let last = result[result.index(after: space)...]
            let height = height(fontSize, frame, result)
            guard last.count < 10, self.height(fontSize, frame, String(result[..<space])) < height - 0.5 else { break }
            let candidate = result[..<space] + "\u{A0}" + last
            guard fits(fontSize, frame, String(candidate)), self.height(fontSize, frame, String(candidate)) <= height + 0.5
            else { break }
            // Without the word that moves down, a very short one could be alone on the line above.
            let above = result[..<space].split(separator: " ").dropLast()
            if let short = above.last, short.count < 4, above.count > 1 {
                let rest = above.joined(separator: " "), before = above.dropLast().joined(separator: " ")
                if self.height(fontSize, frame, before) < self.height(fontSize, frame, rest) - 0.5 { break }
            }
            result = String(candidate)
        }
        return result
    }
}

/// Fitting asks for the same sizes again and again, and measuring real fonts is slow.
final class CachedMeasurer {
    private struct Key: Hashable {
        let text: String
        let style: TextStyle
        let width: CGFloat
    }

    private let measurer: any TextMeasuring
    private var known: [Key: CGSize] = [:]

    init(_ measurer: any TextMeasuring) { self.measurer = measurer }

    func size(of text: String, style: TextStyle, width: CGFloat) -> CGSize {
        let key = Key(text: text, style: style, width: width)
        if let size = known[key] { return size }
        let size = measurer.size(of: text, style: style, width: width)
        known[key] = size
        return size
    }
}

extension CGRect {
    /// A quarter turn that puts columns read from right to left into lines read from top to bottom.
    var turned: CGRect { CGRect(x: minY, y: -maxX, width: height, height: width) }
    var turnedBack: CGRect { CGRect(x: -maxY, y: minX, width: height, height: width) }
}

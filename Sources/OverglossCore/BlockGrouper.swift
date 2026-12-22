import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Turns OCR lines into paragraphs, labels and columns, so that whole sentences get translated.
public struct BlockGrouper: Sendable {
    /// All start values, to be tuned against the fixtures.
    public struct Rules: Sendable {
        /// Largest gap between two lines of a block, in line heights.
        public var maxGap: CGFloat = 0.6
        /// Largest gap when the OCR engine says the sentence goes on.
        public var maxGapWhenContinuing: CGFloat = 1.2
        /// Largest difference between two line heights, as a share of the taller one.
        public var maxHeightDifference: CGFloat = 0.25
        /// Lines whose heights differ more still match when their letters are equally wide to within this
        /// share. A line without tall letters has a flatter box at the same font size.
        public var maxLetterWidthDifference: CGFloat = 0.12
        public var minHorizontalOverlap: CGFloat = 0.5
        public var maxColorDistance: Double = 0.25
        /// Stacks narrower than this many full-width characters (about 25 Latin letters) are
        /// probably menu items or labels, so one line that ended on purpose separates them all.
        public var labelWidth: CGFloat = 14
        /// Lines of a paragraph are evenly spaced. A distance this much larger than usual is a break,
        /// for example between a title and its text.
        public var maxPitchRatio: CGFloat = 1.4
        /// The reader sometimes returns one line in pieces. Pieces this close, in full-width characters,
        /// belong together: a space is about a third, while buttons and menus are more than one apart.
        public var maxPieceGap: CGFloat = 0.7

        public init() {}
    }

    private let rules: Rules
    private let joiner: LineJoiner

    public init(words: any WordChecking = NoWordCheck(), rules: Rules = Rules()) {
        self.rules = rules
        joiner = LineJoiner(words: words)
    }

    /// Blocks in reading order, numbered from 0.
    public func group(_ lines: [TextLine], image: Int = 0) async -> [TextBlock] {
        let usable = joinPieces(lines.filter { !$0.text.allSatisfy(\.isWhitespace) })
        var chains: [[Line]] = []
        for vertical in [false, true] {
            let sorted = usable.filter { $0.isVertical == vertical }.map(Line.init)
                .sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
            chains += split(chain(sorted))
        }

        var blocks: [TextBlock] = []
        for chain in readingOrder(chains) {
            let text = await joiner.join(chain.map(\.line.text), fillsWidth: fillsWidth(chain))
            let box = chain.dropFirst().reduce(chain[0].line.box) { $0.union($1.line.box) }
            blocks.append(
                TextBlock(id: blocks.count, image: image, lines: chain.map(\.line), text: text, box: box))
        }
        return blocks
    }

    // MARK: - Lines in a common orientation

    /// A line with its box turned so that text always runs left to right and lines go down.
    private struct Line {
        let line: TextLine
        let rect: CGRect
        /// The width of one full-width character. A Latin letter counts as about half.
        let em: CGFloat
        let isRightToLeft: Bool

        init(_ line: TextLine) {
            self.line = line
            rect =
                line.isVertical
                ? CGRect(x: line.box.minY, y: -line.box.maxX, width: line.box.height, height: line.box.width)
                : line.box
            em = rect.width / max(Line.units(line.text), 1)
            isRightToLeft = WritingDirection(of: line.text) == .rightToLeft
        }

        static func units(_ text: some StringProtocol) -> CGFloat {
            text.reduce(0) { sum, character in
                let script = character.unicodeScalars.first.flatMap { TextScript(letter: $0) }
                switch script {
                case .han, .kana, .hangul: return sum + 1
                default: return sum + 0.55
                }
            }
        }

        /// The room the first word needs, had it been on the line before.
        var firstWordWidth: CGFloat {
            let text = line.text.trimmingCharacters(in: .whitespaces)
            let spaceless = ScriptProfile(text).dominant?.joinsWithoutSpaces == true
            let word = spaceless ? text.prefix(2) : text.prefix { !$0.isWhitespace }
            return (Line.units(word) + 0.3) * em
        }
    }

    // MARK: - Pieces of one row

    private func joinPieces(_ lines: [TextLine]) -> [TextLine] {
        var joined: [TextLine] = []
        for line in lines.sorted(by: { $0.box.minX < $1.box.minX }) {
            if let index = joined.firstIndex(where: { arePieces($0, line) }) {
                joined[index] = join(joined[index], line)
            } else {
                joined.append(line)
            }
        }
        return joined
    }

    /// `right` starts at or after the start of `left`.
    private func arePieces(_ left: TextLine, _ right: TextLine) -> Bool {
        guard !left.isVertical, !right.isVertical else { return false }
        let a = Line(left), b = Line(right)
        let em = min(a.em, b.em), gap = right.box.minX - left.box.maxX
        guard gap < em * rules.maxPieceGap, gap > -em * 0.5 else { return false }
        let shared = min(left.box.maxY, right.box.maxY) - max(left.box.minY, right.box.minY)
        guard shared > min(left.box.height, right.box.height) * 0.7, haveSameSize(a, b) else { return false }
        if let x = left.colors, let y = right.colors, x.text.distance(to: y.text) > rules.maxColorDistance { return false }
        return true
    }

    private func join(_ left: TextLine, _ right: TextLine) -> TextLine {
        let isRightToLeft = WritingDirection(of: left.text + right.text) == .rightToLeft
        let (first, last) = isRightToLeft ? (right, left) : (left, right)
        let isSpaceless = ScriptProfile(left.text + right.text).dominant?.joinsWithoutSpaces == true
        return TextLine(
            text: first.text + (isSpaceless ? "" : " ") + last.text, box: left.box.union(right.box),
            confidence: min(left.confidence, right.confidence), languageHint: first.languageHint,
            isVertical: false, continuesOnNextLine: last.continuesOnNextLine, colors: first.colors)
    }

    private func haveSameSize(_ a: Line, _ b: Line) -> Bool {
        abs(a.rect.height - b.rect.height) <= max(a.rect.height, b.rect.height) * rules.maxHeightDifference
            || abs(a.em - b.em) <= max(a.em, b.em) * rules.maxLetterWidthDifference
    }

    // MARK: - Rules

    /// Follows lines downward while the geometry allows it.
    private func chain(_ lines: [Line]) -> [[Line]] {
        var chains: [[Line]] = []
        for line in lines {
            var best: (index: Int, gap: CGFloat)?
            for (index, chain) in chains.enumerated() {
                guard let gap = joinGap(chain, line) else { continue }
                if best.map({ gap < $0.gap }) ?? true { best = (index, gap) }
            }
            if let best { chains[best.index].append(line) } else { chains.append([line]) }
        }
        return chains
    }

    /// The gap between a chain and the line below it, or nil when they don't belong together.
    private func joinGap(_ chain: [Line], _ next: Line) -> CGFloat? {
        guard let last = chain.last, let first = chain.first else { return nil }
        if last.line.continuesOnNextLine == false { return nil }
        let continues = last.line.continuesOnNextLine == true

        let heights = (chain.map(\.rect.height) + [next.rect.height]).sorted()
        let height = heights[heights.count / 2]
        let gap = next.rect.minY - last.rect.maxY
        guard gap < height * (continues ? rules.maxGapWhenContinuing : rules.maxGap),
            next.rect.midY - last.rect.midY > height * 0.5
        else { return nil }

        guard haveSameSize(last, next) else { return nil }

        let shared = min(last.rect.maxX, next.rect.maxX) - max(last.rect.minX, next.rect.minX)
        let narrower = min(last.rect.width, next.rect.width)
        let em = max(last.em, next.em)
        let edge =
            next.isRightToLeft
            ? abs(last.rect.maxX - next.rect.maxX) : abs(last.rect.minX - next.rect.minX)
        guard shared > narrower * rules.minHorizontalOverlap || edge <= em else { return nil }

        if let a = last.line.colors, let b = next.line.colors, a.text.distance(to: b.text) > rules.maxColorDistance {
            return nil
        }

        if ListItem.starts(next.line.text) { return nil }
        if ListItem.starts(first.line.text), !continues {
            // Only text set in under the bullet belongs to the item.
            let indent =
                next.isRightToLeft
                ? first.rect.maxX - next.rect.maxX : next.rect.minX - first.rect.minX
            guard indent > em * 0.5 else { return nil }
        }
        return gap
    }

    /// Separates lines that only happen to be close, such as the items of a menu.
    ///
    /// Text wraps when the next word no longer fits. If it would have fitted, the line ended on purpose.
    private func split(_ chains: [[Line]]) -> [[Line]] {
        chains.flatMap(splitAtWideGaps).flatMap { chain -> [[Line]] in
            guard chain.count > 1 else { return [chain] }
            let left = chain.map(\.rect.minX).min() ?? 0, right = chain.map(\.rect.maxX).max() ?? 0
            let widest = chain.map(\.rect.width).max() ?? 0
            let ended = zip(chain, chain.dropFirst()).map { line, next -> Bool in
                if line.line.continuesOnNextLine != nil { return false }
                let edge = line.isRightToLeft ? line.rect.minX - left : right - line.rect.maxX
                return min(edge, widest - line.rect.width) > next.firstWordWidth
            }
            let ends = ended.count { $0 }
            let isNarrow = widest < rules.labelWidth * (chain.map(\.em).max() ?? 0)
            if ends * 2 >= ended.count || (ends > 0 && isNarrow) { return chain.map { [$0] } }
            var parts: [[Line]] = [[chain[0]]]
            for (line, startsNew) in zip(chain.dropFirst(), ended) {
                if startsNew { parts.append([line]) } else { parts[parts.count - 1].append(line) }
            }
            return parts
        }
    }

    private func splitAtWideGaps(_ chain: [Line]) -> [[Line]] {
        // Between middles, because the reader's boxes vary in height.
        let pitches = zip(chain, chain.dropFirst()).map { $1.rect.midY - $0.rect.midY }
        guard pitches.count > 1 else { return [chain] }
        let usual = pitches.sorted()[(pitches.count - 1) / 2]
        var parts: [[Line]] = [[chain[0]]]
        for (line, pitch) in zip(chain.dropFirst(), pitches) {
            if pitch > usual * rules.maxPitchRatio {
                parts.append([line])
            } else {
                parts[parts.count - 1].append(line)
            }
        }
        return parts
    }

    /// Whether every line but the last reaches the far edge, to within one character.
    private func fillsWidth(_ chain: [Line]) -> Bool {
        guard chain.count > 1, let em = chain.map(\.em).max() else { return false }
        let right = chain.map(\.rect.maxX).max() ?? 0
        return chain.dropLast().allSatisfy { right - $0.rect.maxX <= em }
    }

    /// Top to bottom, and left to right within a row.
    private func readingOrder(_ chains: [[Line]]) -> [[Line]] {
        let boxed = chains.filter { !$0.isEmpty }.map { chain in
            (chain: chain, first: chain[0].line.box)
        }.sorted { ($0.first.minY, $0.first.minX) < ($1.first.minY, $1.first.minX) }
        var rows: [[(chain: [Line], first: CGRect)]] = []
        for item in boxed {
            if let anchor = rows.last?.first?.first, item.first.midY < anchor.maxY {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
            }
        }
        return rows.flatMap { row in row.sorted { $0.first.minX < $1.first.minX }.map(\.chain) }
    }
}

enum ListItem {
    /// True when a line begins with a bullet or a number such as "1." or "가)".
    static func starts(_ text: String) -> Bool {
        let trimmed = text.drop(while: \.isWhitespace)
        guard let first = trimmed.first else { return false }
        if "•◦▪▫‣●○■□◆◇★☆✓✔·∙".contains(first) { return true }
        if ("①"..."⑳").contains(first) { return true }
        if "-–—*+".contains(first) { return trimmed.dropFirst().first?.isWhitespace == true }
        // "1. ", "12) ", "(3) ", "a. " and "가. "
        let body = first == "(" ? trimmed.dropFirst() : trimmed
        let digits = body.prefix(while: \.isNumber)
        let marker = digits.isEmpty ? body.prefix(1) : digits
        guard marker.count <= 3, digits.isEmpty ? marker.allSatisfy(\.isLetter) : true else { return false }
        let rest = body.dropFirst(marker.count)
        guard let close = rest.first, close == "." || close == ")" else { return false }
        return rest.dropFirst().first?.isWhitespace == true
    }
}

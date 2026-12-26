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
        /// Web pages, Korean ones above all, often space their lines wider. Up to this gap, lines still belong
        /// together when they are evenly spaced and the sentence visibly goes on.
        public var maxLooseGap: CGFloat = 1.0
        /// Largest gap when the OCR engine says the sentence goes on.
        public var maxGapWhenContinuing: CGFloat = 1.2
        /// Largest difference between two line heights, as a share of the taller one.
        public var maxHeightDifference: CGFloat = 0.25
        /// Lines whose heights differ more still match when their letters are equally wide to within this
        /// share. A line without tall letters has a flatter box at the same font size.
        public var maxLetterWidthDifference: CGFloat = 0.12
        public var minHorizontalOverlap: CGFloat = 0.5
        /// Columns of one bubble can start and end anywhere, and small letters beside a column make its box wider.
        public var minVerticalOverlap: CGFloat = 0.3
        public var maxColumnWidthDifference: CGFloat = 0.3
        public var maxColorDistance: Double = 0.25
        /// Stacks narrower than this many full-width characters (about 25 Latin letters) are
        /// probably menu items or labels, so one line that ended on purpose separates them all.
        public var labelWidth: CGFloat = 14
        /// Stacks narrower than this (about 12 Latin letters) hold labels, not wrapped text.
        public var shortLabelWidth: CGFloat = 7
        /// Lines of a paragraph are evenly spaced. A distance this much larger than usual is a break,
        /// for example between a title and its text.
        public var maxPitchRatio: CGFloat = 1.4
        public var maxColumnPitchRatio: CGFloat = 1.6
        /// From one line to the next, in letters. Comics have about 1, menus 1.5 and more.
        public var tightPitch: CGFloat = 1.15
        /// Enough of a difference when the lines also look as if they ended on purpose.
        public var minPitchRatio: CGFloat = 1.2

        public init() {}
    }

    private let rules: Rules
    private let joiner: LineJoiner

    public init(words: any WordChecking = NoWordCheck(), rules: Rules = Rules()) {
        self.rules = rules
        joiner = LineJoiner(words: words)
    }

    /// Lines that were on the screen before, in the blocks they had then. For live mode, where a line that comes
    /// or goes changes what the lines around it look like, although they are the same as ever.
    struct Known: Equatable {
        var lines: [TextLine]
        /// Whether a new line can still belong to it.
        var isOpen: Bool
    }

    /// Blocks in reading order, numbered from 0. Lines in `known` stay together, and apart from each other.
    public func group(_ lines: [TextLine], image: Int = 0) async -> [TextBlock] { await group(lines, image: image, known: []) }

    func group(_ lines: [TextLine], image: Int = 0, known: [Known]) async -> [TextBlock] {
        let columns = lines.filter(\.isVertical)
        let usable = lines.filter { line in
            !line.text.allSatisfy(\.isWhitespace) && !columns.contains { Self.isReading(line, of: $0) }
        }
        var chains: [[Line]] = []
        for vertical in [false, true] {
            let sorted = usable.filter { $0.isVertical == vertical }.map(Line.init)
                .sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
            chains += steady(split(chain(sorted)), known)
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

    /// Small letters close to the right of a column (furigana) say how to pronounce it. The reader takes a short one for
    /// anything, also for a level line. They touch the column; the next column doesn't.
    private static func isReading(_ small: TextLine, of column: TextLine) -> Bool {
        let box = column.box
        return small.box.width < box.width * 0.55 && small.box.height < box.height
            && small.box.minX >= box.midX && small.box.minX < box.maxX + box.width * 0.15
            && small.box.midY > box.minY && small.box.midY < box.maxY
            && ScriptProfile(small.text).count(.han) == 0
    }

    /// Undoes what the rules decided differently about lines that were here before.
    private func steady(_ chains: [[Line]], _ known: [Known]) -> [[Line]] {
        guard !known.isEmpty else { return chains }
        var parts: [Int: [Line]] = [:], result: [[Line]] = []
        for chain in chains {
            // The known block above, as long as it takes new lines.
            var above: Int?, open: [Line] = []
            for line in chain {
                if let index = known.firstIndex(where: { $0.lines.contains(line.line) }) {
                    if known[index].isOpen { parts[index, default: []] += open } else if !open.isEmpty { result.append(open) }
                    open = []
                    parts[index, default: []].append(line)
                    above = known[index].isOpen ? index : nil
                } else if let above {
                    parts[above, default: []].append(line)
                } else {
                    open.append(line)
                }
            }
            if !open.isEmpty { result.append(open) }
        }
        return result + parts.values.map { $0.sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) } }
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
                default:
                    // In Bengali, Hindi and their relatives many vowel signs take room of their own: "না".
                    let signs = character.unicodeScalars.count { $0.properties.generalCategory == .spacingMark }
                    return sum + 0.55 * CGFloat(1 + signs)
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

        /// "…" doesn't count: many menu items end in it. The long "……" of Chinese and Japanese does.
        var endsSentence: Bool {
            let text = line.text.reversed().drop { $0.isWhitespace || "\"'”’»）)」』".contains($0) }
            guard let last = text.first else { return false }
            if ".?!。？！؟।".contains(last) { return true }
            if text.prefix(while: { "…⋯·・•‥".contains($0) }).count > 1 { return true }
            // Chinese words that only end a sentence.
            if "吧吗嗎呢啊呀嘛啦".contains(last) { return true }
            // Korean labels and messages often leave the full stop out.
            let end = String(text.prefix(2).reversed())
            return ["니다", "세요", "니까", "까요", "어요", "아요", "해요", "네요", "시오"].contains(end)
        }

        /// Also a single "…", which is how "……" is read now and then.
        var endsInDots: Bool { line.text.last { !$0.isWhitespace }.map { "…⋯·・•‥".contains($0) } == true }

        /// Starts with a capital, in a line that isn't all capitals.
        var startsCapitalized: Bool {
            line.text.first { $0.isLetter || $0.isNumber }?.isUppercase == true && line.text.contains(where: \.isLowercase)
        }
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
        let gap = Self.gap(last, next, height)
        guard gap < height * (continues ? rules.maxGapWhenContinuing : rules.maxLooseGap),
            next.rect.midY - last.rect.midY > height * 0.5
        else { return nil }

        let isVertical = next.line.isVertical
        let taller = max(last.rect.height, next.rect.height), haveSameEdges = Self.haveSameEdges(last, next)
        guard
            haveSameEdges
                || abs(last.rect.height - next.rect.height) <= taller * rules.maxHeightDifference
                || abs(last.em - next.em) <= max(last.em, next.em) * (isVertical ? rules.maxColumnWidthDifference : rules.maxLetterWidthDifference)
        else { return nil }
        if (!isVertical && !haveSameEdges && Self.areOfTwoSizes(last, next)) || Self.areTwoLanguages(last, next) { return nil }

        let shared = min(last.rect.maxX, next.rect.maxX) - max(last.rect.minX, next.rect.minX)
        let narrower = min(last.rect.width, next.rect.width)
        let em = max(last.em, next.em)
        let edge =
            next.isRightToLeft
            ? abs(last.rect.maxX - next.rect.maxX) : abs(last.rect.minX - next.rect.minX)
        guard shared > narrower * (isVertical ? rules.minVerticalOverlap : rules.minHorizontalOverlap) || edge <= em else { return nil }

        // The next bubble, which touches this one and stands to its side. Nobody knows how wide dots are, so the
        // letters of a line with dots look too wide.
        let steps = [next.rect.minX - last.rect.minX, next.rect.maxX - last.rect.maxX]
        let aside = (chain.map(\.em) + [next.em]).reduce(em, min) * 1.5
        if last.endsSentence || last.endsInDots, steps.allSatisfy({ $0 > aside }) || steps.allSatisfy({ $0 < -aside }) { return nil }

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

    /// Lines of one bubble or paragraph, so their letters are equally large. Vision's boxes for them vary by a third in
    /// height, and one letter too many or too few in a short line makes its letters look narrower or wider.
    private static func haveSameEdges(_ a: Line, _ b: Line) -> Bool {
        let near = min(a.em, b.em) * 0.4
        return !a.line.isVertical && min(a.rect.width, b.rect.width) > max(a.em, b.em) * 4
            && ScriptProfile(a.line.text + b.line.text).dominant?.joinsWithoutSpaces == true
            && abs(a.rect.minX - b.rect.minX) < near && abs(a.rect.maxX - b.rect.maxX) < near
    }

    /// A title and the small line below it. The letters of these scripts are all equally wide, so that and the height
    /// together tell. Either alone can be chance.
    private static func areOfTwoSizes(_ a: Line, _ b: Line) -> Bool {
        guard [a, b].allSatisfy({ [.han, .kana, .hangul].contains(ScriptProfile($0.line.text).dominant) }),
            // The reader returns any number of dots for "……".
            !(a.line.text + b.line.text).contains(where: { "…⋯·・•‥".contains($0) })
        else { return false }
        func size(_ line: Line) -> CGFloat { FontEstimate.size(of: line.line.text, box: line.line.box, isVertical: line.line.isVertical) }
        let (small, large) = size(a) < size(b) ? (a, b) : (b, a)
        return size(small) < size(large) * 0.9 && small.rect.height < large.rect.height * 0.9
    }

    /// Subtitles in two languages have one below the other. A sentence can hold foreign words, but hardly a whole line of them.
    private static func areTwoLanguages(_ a: Line, _ b: Line) -> Bool {
        func script(_ line: Line) -> TextScript? {
            let profile = ScriptProfile(line.line.text)
            guard let script = profile.dominant, profile.letters >= 4 else { return nil }
            // Names of programs and people are often in Latin letters.
            if script == .latin, line.line.text.split(whereSeparator: \.isWhitespace).count < 4 { return nil }
            let isEast = script == .han || script == .kana
            let count = isEast ? profile.count(.han) + profile.count(.kana) : profile.count(script)
            return count * 10 >= profile.letters * 9 ? (isEast ? .han : script) : nil
        }
        guard let one = script(a), let other = script(b) else { return false }
        return one != other
    }

    /// The room between two lines. A line without tall or deep letters has a flat box, which must not
    /// count as more room.
    private static func gap(_ upper: Line, _ lower: Line, _ height: CGFloat) -> CGFloat {
        min(lower.rect.minY - upper.rect.maxY, lower.rect.midY - upper.rect.midY - height)
    }

    /// Separates lines that only happen to be close, such as the items of a menu.
    ///
    /// Text wraps when the next word no longer fits. If it would have fitted, the line ended on purpose.
    private func split(_ chains: [[Line]]) -> [[Line]] {
        chains.flatMap(splitAtWideGaps).flatMap(splitAtLooseGaps).flatMap(splitWhereEnded)
    }

    private func splitWhereEnded(_ chain: [Line]) -> [[Line]] {
        // In the bubbles of a comic, columns end where a phrase does. There are no vertical menus.
        guard chain.count > 1, !chain[0].line.isVertical, !isBubble(chain), !isTight(chain) else { return [chain] }
        let left = chain.map(\.rect.minX).min() ?? 0, right = chain.map(\.rect.maxX).max() ?? 0
        let widest = chain.map(\.rect.width).max() ?? 0
        let ended = zip(chain, chain.dropFirst()).map { line, next -> Bool in
            if line.line.continuesOnNextLine != nil || line.line.text.hasSuffix("，") || line.line.text.hasSuffix("、") { return false }
            let edge = line.isRightToLeft ? line.rect.minX - left : right - line.rect.maxX
            return min(edge, widest - line.rect.width) > next.firstWordWidth
        }
        let ends = ended.count { $0 }
        guard ends * 2 >= ended.count || (isNarrow(chain) && (ends > 0 || areLabels(chain))) else {
            return cut(chain, at: ended)
        }
        // A long title over its text makes the text look as if it ended early. If there is a gap
        // between the two, look at each on its own.
        let pitches = pitches(chain)
        if ends > 0, let widestGap = pitches.max(), widestGap > usual(pitches) * rules.minPitchRatio {
            return cut(chain, at: pitches.map { $0 == widestGap }).flatMap(splitWhereEnded)
        }
        return chain.map { [$0] }
    }

    /// Distances between the middles of lines, because the reader's boxes vary in height.
    private func pitches(_ chain: [Line]) -> [CGFloat] {
        zip(chain, chain.dropFirst()).map { $1.rect.midY - $0.rect.midY }
    }

    private func usual(_ pitches: [CGFloat]) -> CGFloat {
        pitches.isEmpty ? 0 : pitches.sorted()[(pitches.count - 1) / 2]
    }

    private func isNarrow(_ chain: [Line], under width: CGFloat? = nil) -> Bool {
        (chain.map(\.rect.width).max() ?? 0) < (width ?? rules.labelWidth) * (chain.map(\.em).max() ?? 0)
    }

    /// Close lines of different widths around one middle, in a script without spaces: a Chinese speech bubble.
    /// Its lines end where a phrase does, often with no full stop at the end.
    private func isBubble(_ chain: [Line]) -> Bool {
        guard ScriptProfile(chain.map(\.line.text).joined()).dominant?.joinsWithoutSpaces == true else { return false }
        let em = chain.map(\.em).max() ?? 0, middles = chain.map(\.rect.midX), widths = chain.map(\.rect.width)
        return (middles.max() ?? 0) - (middles.min() ?? 0) < em * 0.4 && (widths.max() ?? 0) - (widths.min() ?? 0) > em * 0.8
            && zip(chain, chain.dropFirst()).allSatisfy { Self.gap($0, $1, $1.rect.height) < $1.rect.height * 0.5 }
    }

    /// Lines in a script without spaces, no further apart than their letters are wide. Menus and lists have air between
    /// their items; only the text of a comic is set like this.
    private func isTight(_ chain: [Line]) -> Bool {
        guard ScriptProfile(chain.map(\.line.text).joined()).dominant?.joinsWithoutSpaces == true else { return false }
        // The smallest, because dots make the letters look wider.
        let em = chain.map(\.em).min() ?? 0
        return pitches(chain).allSatisfy { $0 < em * rules.tightPitch }
    }

    /// Menu items, table cells and the like can all be equally wide, so that none of them "ended early".
    /// Then their words give them away.
    private func areLabels(_ chain: [Line]) -> Bool {
        if chain.contains(where: { $0.line.continuesOnNextLine != nil || $0.line.isVertical }) { return false }
        // One sentence that ends in the last line.
        if chain.last?.endsSentence == true, !chain.dropLast().contains(where: \.endsSentence) { return false }
        let isSpaced = ScriptProfile(chain.map(\.line.text).joined()).dominant?.joinsWithoutSpaces != true
        // Chinese and Japanese labels have no full stops. Where some lines have one, the others go on.
        if !isSpaced, chain.contains(where: \.endsSentence), !chain.allSatisfy(\.endsSentence) { return false }
        if isNarrow(chain, under: rules.shortLabelWidth) { return true }
        let words = chain.reduce(0) { $0 + $1.line.text.split(whereSeparator: \.isWhitespace).count }
        if isSpaced, words < chain.count * 2 { return true }
        return chain.dropFirst().allSatisfy(\.startsCapitalized)
    }

    /// Takes lines apart that are further away than usual, unless they are an evenly spaced paragraph.
    private func splitAtLooseGaps(_ chain: [Line]) -> [[Line]] {
        let heights = chain.map(\.rect.height).sorted()
        let height = heights[heights.count / 2], limit = height * rules.maxGap
        let usual = usual(pitches(chain))
        var loose = 0, flowing = 0
        let breaks = zip(chain, chain.dropFirst()).map { line, next -> Bool in
            guard line.line.continuesOnNextLine != true, Self.gap(line, next, height) >= limit else { return false }
            loose += 1
            let isEven = next.rect.midY - line.rect.midY <= usual * 1.15
            if isEven, !line.endsSentence, !next.startsCapitalized { flowing += 1 }
            return true
        }
        if loose == 0 || (flowing * 2 >= loose && !isNarrow(chain)) { return [chain] }
        return cut(chain, at: breaks)
    }

    /// `breaks[i]` says whether line `i + 1` starts a new part.
    private func cut(_ chain: [Line], at breaks: [Bool]) -> [[Line]] {
        var parts: [[Line]] = [[chain[0]]]
        for (line, startsNew) in zip(chain.dropFirst(), breaks) {
            if startsNew { parts.append([line]) } else { parts[parts.count - 1].append(line) }
        }
        return parts
    }

    private func splitAtWideGaps(_ chain: [Line]) -> [[Line]] {
        let pitches = pitches(chain)
        guard pitches.count > 1 else { return [chain] }
        // Small letters beside a column move its middle.
        let ratio = chain[0].line.isVertical ? rules.maxColumnPitchRatio : rules.maxPitchRatio
        return cut(chain, at: pitches.map { $0 > usual(pitches) * ratio })
    }

    /// Whether every line but the last reaches the far edge, to within one character.
    private func fillsWidth(_ chain: [Line]) -> Bool {
        guard chain.count > 1, let em = chain.map(\.em).max() else { return false }
        let right = chain.map(\.rect.maxX).max() ?? 0
        return chain.dropLast().allSatisfy { right - $0.rect.maxX <= em }
    }

    /// Top to bottom, and within a row left to right, or right to left when most of the text runs downward.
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
        let isFromRight = chains.count { $0.first?.line.isVertical == true } * 2 > chains.count
        return rows.flatMap { row in
            row.sorted { isFromRight ? $0.first.minX > $1.first.minX : $0.first.minX < $1.first.minX }.map(\.chain)
        }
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

import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Takes a line apart where the reader took several labels for one, such as "File Edit" in a menu bar or
/// two cells of a table. The room between two words says so, and only the picture shows it.
enum WideGaps {
    /// All start values, in font sizes unless noted.
    enum Rules {
        /// A space takes about 0.3, and titles in a menu bar are 1.6 apart. Justified text stays below this.
        static let gap: CGFloat = 1.25
        /// Where only some spaces are wide, they are this many times as wide as the others.
        static let overOthers: CGFloat = 2.2
        /// How well the words have to fill the pieces between the gaps, as a share of their width.
        static let misfit: CGFloat = 0.35
        static let maxWords = 24
    }

    static func split(_ line: TextLine, colors: TextColors, in source: any PixelSource) -> [TextLine] {
        let words = line.text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !line.isVertical, words.count > 1, words.count <= Rules.maxWords, line.box.height > 4 else { return [line] }
        let isRightToLeft = WritingDirection(of: line.text) == .rightToLeft
        // In a line with both directions nobody knows which word stands where.
        guard words.allSatisfy({ !$0.contains(where: \.isLetter) || (WritingDirection(of: $0) == .rightToLeft) == isRightToLeft })
        else { return [line] }

        let runs = ink(line.box, colors, source)
        guard runs.count > 1 else { return [line] }
        let widths = words.map(width)
        let gaps = zip(runs, runs.dropFirst()).map { $1.lowerBound - $0.upperBound }
        let whole = runs[runs.count - 1].upperBound - runs[0].lowerBound
        /// The font size, when these gaps are no part of the text.
        func size(without wide: [Int]) -> CGFloat {
            (whole - wide.reduce(0) { $0 + gaps[$1] })
                / (widths.reduce(0, +) + 0.3 * CGFloat(max(0, words.count - 1 - wide.count)))
        }
        // At first as if every space were wide, because that gives the letters' own size.
        var wide = Array(gaps.indices.sorted { gaps[$0] > gaps[$1] }.prefix(words.count - 1)).sorted()
        var em = size(without: wide)
        for _ in 0..<6 {
            let next = wide.filter { gaps[$0] > em * Rules.gap }
            if next == wide { break }
            wide = next
            em = size(without: wide)
        }
        guard !wide.isEmpty else { return [line] }
        // The widest of the other gaps is a space, if there is one left.
        if wide.count < words.count - 1, let space = gaps.indices.filter({ !wide.contains($0) }).map({ gaps[$0] }).max(),
            wide.contains(where: { gaps[$0] < space * Rules.overOthers })
        {
            return [line]
        }

        // The pieces from left to right, and the words in the order they stand there.
        var pieces: [ClosedRange<CGFloat>] = [], start = 0
        for end in wide + [runs.count - 1] {
            pieces.append(runs[start].lowerBound...runs[end].upperBound)
            start = end + 1
        }
        let order = isRightToLeft ? Array(words.reversed()) : words
        let room = pieces.map { ($0.upperBound - $0.lowerBound) / em }
        guard var counts = distribute(isRightToLeft ? widths.reversed() : widths, over: room) else { return [line] }
        // A bullet or a number stays with its item, however far away it is.
        if ListItem.starts(line.text) {
            let marker = isRightToLeft ? pieces.count - 1 : 0, item = isRightToLeft ? marker - 1 : 1
            if counts[marker] == 1 {
                let left = min(marker, item)
                pieces[left] = pieces[left].lowerBound...pieces[left + 1].upperBound
                counts[left] += counts[left + 1]
                pieces.remove(at: left + 1)
                counts.remove(at: left + 1)
            }
        }
        guard pieces.count > 1 else { return [line] }
        var first = 0
        let parts = zip(pieces, counts).map { piece, count in
            let own = order[first..<(first + count)]
            first += count
            return line.part(
                (isRightToLeft ? Array(own.reversed()) : Array(own)).joined(separator: " "),
                CGRect(x: piece.lowerBound, y: line.box.minY, width: piece.upperBound - piece.lowerBound, height: line.box.height))
        }
        return isRightToLeft ? parts.reversed() : parts
    }

    /// In font sizes. A guess is enough for scripts whose letters join or stack.
    private static func width(_ word: String) -> CGFloat {
        FontEstimate.width(of: word) ?? 0.45 * CGFloat(word.count)
    }

    /// How many words belong to each piece, so that they fill the pieces best. Nil when they never do.
    private static func distribute(_ words: [CGFloat], over pieces: [CGFloat]) -> [Int]? {
        func misfit(_ range: Range<Int>, _ piece: CGFloat) -> CGFloat {
            abs(words[range].reduce(0, +) + 0.3 * CGFloat(range.count - 1) - piece)
        }
        // best[n] is the best way to put the first n words into the pieces so far.
        var best: [Int: (misfit: CGFloat, counts: [Int])] = [0: (0, [])]
        for piece in pieces {
            var next: [Int: (misfit: CGFloat, counts: [Int])] = [:]
            for (used, state) in best where used < words.count {
                for end in (used + 1)...words.count {
                    let off = misfit(used..<end, piece)
                    guard off <= max(0.8, piece * Rules.misfit) else { continue }
                    let sum = state.misfit + off
                    if next[end].map({ sum < $0.misfit }) ?? true { next[end] = (sum, state.counts + [end - used]) }
                }
            }
            best = next
        }
        return best[words.count]?.counts
    }

    /// The columns of the picture that hold ink, from left to right, in its pixels.
    private static func ink(_ box: CGRect, _ colors: TextColors, _ source: any PixelSource) -> [ClosedRange<CGFloat>] {
        let area = box.insetBy(dx: -1, dy: 0).integral.intersection(CGRect(origin: .zero, size: source.size))
        guard !area.isNull, area.width >= 2, area.height >= 2, let patch = source.patch(in: area, maxSide: 1200) else { return [] }
        let least = max(0.06, colors.text.distance(to: colors.background) * 0.25)
        let step = area.width / CGFloat(patch.width)
        var runs: [ClosedRange<CGFloat>] = [], start: Int?
        for x in 0...patch.width {
            let isInk = x < patch.width && (0..<patch.height).contains { patch[x, $0].distance(to: colors.background) > least }
            if isInk {
                start = start ?? x
            } else if let from = start {
                runs.append((area.minX + CGFloat(from) * step)...(area.minX + CGFloat(x) * step))
                start = nil
            }
        }
        return runs
    }
}

import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Which side of its place a text keeps to.
public enum TextAlignmentSide: Sendable, Equatable {
    case left, center, right
}

/// Finds out which originals belong together: labels of one menu or table share a font size, and
/// text that was centred or set against the right edge stays that way.
///
/// Works on horizontal text. The planner turns vertical text before asking.
struct LayoutFamilies {
    /// All start values, in font sizes unless noted.
    enum Rules {
        /// Smallest ratio of two font sizes that still count as the same.
        static let sameSize: CGFloat = 0.86
        static let sameSizeShort: CGFloat = 0.78
        /// Short words side by side, such as the titles in a menu bar.
        static let sameSizeInRow: CGFloat = 0.68
        /// Two edges this close are the same edge.
        static let sameEdge: CGFloat = 0.45
        static let sameMiddle: CGFloat = 0.35
        /// Text that is centred has edges at least this far apart. Otherwise nobody can tell.
        static let differentEdge: CGFloat = 0.6
        /// The room between text and the edge of its speech bubble is at most this.
        static let bubbleEdge: CGFloat = 5
        static let columnGap: CGFloat = 3.2
        /// Titles and captions line up over a larger distance.
        static let edgeGap: CGFloat = 6
        static let rowGap: CGFloat = 14
    }

    private(set) var alignment: [Int: TextAlignmentSide] = [:]
    /// Labels with the same number are siblings. Only blocks with siblings have one.
    private(set) var siblings: [Int: Int] = [:]
    /// Blocks below each other that start at the same left edge.
    private(set) var leftColumns: [[Int]] = []

    init(_ originals: [LayoutPlanner.Original]) {
        let sorted = originals.sorted { ($0.box.minY, $0.box.minX) < ($1.box.minY, $1.box.minX) }
        var sizes = Groups(count: sorted.count), columns = Groups(count: sorted.count)
        // Text that lines up with other text in any way.
        var lined = Groups(count: sorted.count)
        var votes = Array(repeating: (left: 0, center: 0, right: 0), count: sorted.count)

        for (i, a) in sorted.enumerated() {
            for j in (i + 1)..<max(i + 1, sorted.count) {
                let b = sorted[j], size = max(a.fontSize, b.fontSize)
                let gap = b.box.minY - a.box.maxY
                // Larger text further down could still count, so stop only when nothing can.
                if gap > size * Rules.edgeGap { if gap > size * 40 { break } else { continue } }
                // The size of a word with two or three letters is hard to tell.
                let isShort = min(a.box.width, b.box.width) < size * 3
                let isSameKind = a.isLabel && b.isLabel && a.isBold == b.isBold
                let ratio = min(a.fontSize, b.fontSize) / size
                let isAlike = isSameKind && ratio >= (isShort ? Rules.sameSizeShort : Rules.sameSize)
                if gap > -size * 0.4 {
                    let tolerance = size * Rules.sameEdge
                    let left = abs(a.box.minX - b.box.minX), right = abs(a.box.maxX - b.box.maxX)
                    let middle = abs(a.box.midX - b.box.midX)
                    let overlaps = min(a.box.maxX, b.box.maxX) > max(a.box.minX, b.box.minX)
                    let isLeft = left < tolerance
                    let isRight = right < tolerance
                    let isCentred = middle < size * Rules.sameMiddle
                    guard isLeft || isRight || (isCentred && overlaps) else { continue }
                    for index in [i, j] {
                        if isLeft { votes[index].left += 1 }
                        if isRight { votes[index].right += 1 }
                        if isCentred { votes[index].center += 1 }
                    }
                    lined.join(i, j)
                    if gap > size * Rules.columnGap { continue }
                    if isLeft { columns.join(i, j) }
                    if isAlike { sizes.join(i, j) }
                } else if isAlike || (isSameKind && isShort && ratio >= Rules.sameSizeInRow), abs(a.box.midY - b.box.midY) < size * 0.5 {
                    let apart = max(a.box.minX, b.box.minX) - min(a.box.maxX, b.box.maxX)
                    if apart > 0, apart < size * Rules.rowGap { sizes.join(i, j) }
                }
            }
        }

        for members in lined.all {
            let all = members.reduce(into: (left: 0, center: 0, right: 0)) { sum, member in
                sum.left += votes[member].left
                sum.center += votes[member].center
                sum.right += votes[member].right
            }
            for member in members {
                alignment[sorted[member].id] = Self.alignment(of: sorted[member], votes[member], among: all)
            }
        }
        for members in sizes.all where members.count > 1 {
            for member in members { siblings[sorted[member].id] = members[0] }
        }
        leftColumns = columns.all.filter { $0.count > 1 }.map { $0.map { sorted[$0].id } }
    }

    private typealias Votes = (left: Int, center: Int, right: Int)

    /// `all` are the votes of everything it lines up with, for when its own don't settle it.
    private static func alignment(of original: LayoutPlanner.Original, _ votes: Votes, among all: Votes) -> TextAlignmentSide {
        // Its own lines say most.
        if original.lines.count > 1 {
            func spread(_ edge: (CGRect) -> CGFloat) -> CGFloat {
                let values = original.lines.map(edge)
                return (values.max() ?? 0) - (values.min() ?? 0)
            }
            let size = original.fontSize
            // In a speech bubble. The lines of a paragraph start at one edge and end anywhere.
            if spread(\.midX) < size * Rules.sameMiddle, let plain = original.plain {
                let left = original.box.minX - plain.minX, right = plain.maxX - original.box.maxX
                if max(left, right) < size * Rules.bubbleEdge, abs(left - right) <= size * Rules.sameEdge { return .center }
            }
            if original.isRightToLeft, spread(\.maxX) < size * Rules.differentEdge { return .right }
            if spread(\.minX) < size * Rules.differentEdge { return .left }
            if spread(\.midX) < size * Rules.sameMiddle { return .center }
            return spread(\.maxX) < size * Rules.sameEdge ? .right : .left
        }
        // A label in the middle of its button.
        if original.isOnPlate, let plain = original.plain {
            let left = original.box.minX - plain.minX, right = plain.maxX - original.box.maxX
            if abs(left - right) <= max(original.fontSize * 0.4, (left + right) * 0.12) { return .center }
        }
        // Text of the same width lines up everywhere, and says nothing.
        let most = max(votes.left, votes.center, votes.right)
        guard most > 0 else { return .left }
        if original.isRightToLeft, votes.right == most { return .right }
        var sides: [(side: TextAlignmentSide, all: Int)] = []
        if votes.left == most { sides.append((.left, all.left)) }
        if votes.center == most { sides.append((.center, all.center)) }
        // One other right edge at the same place is often chance.
        if votes.right == most, most > 1 || votes.left + votes.center > 0 { sides.append((.right, all.right)) }
        let best = sides.map(\.all).max()
        return sides.first { $0.all == best }?.side ?? .left
    }
}

/// Things joined pair by pair.
private struct Groups {
    private var parent: [Int]

    init(count: Int) { parent = Array(0..<count) }

    private func root(_ index: Int) -> Int {
        var index = index
        while parent[index] != index { index = parent[index] }
        return index
    }

    mutating func join(_ a: Int, _ b: Int) {
        let first = root(a), second = root(b)
        parent[max(first, second)] = min(first, second)
    }

    /// Each group in order, the groups by their first member.
    var all: [[Int]] {
        var found: [Int: [Int]] = [:]
        for index in parent.indices { found[root(index), default: []].append(index) }
        return found.sorted { $0.key < $1.key }.map(\.value)
    }
}

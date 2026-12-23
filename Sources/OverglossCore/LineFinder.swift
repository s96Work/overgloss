import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Finds lines of text in any script, by their shape alone. Vision misses a third of the Bengali lines
/// and nearly all small Tamil and Hebrew ones.
///
/// Letters have sharp edges on an even background. Edges that touch form a shape, shapes of a similar
/// height beside each other form a line, and small marks above and below join the line they belong to.
/// Frames, separators, icons and photos are left out by their shape.
public struct LineFinder: Sendable {
    /// All start values, tuned on drawn screens (docs/spikes/S7.md).
    public struct Rules: Sendable {
        /// How much brightness has to change within two pixels.
        public var edge = 26
        /// Lower lines can't be read by anything.
        public var minHeight = 6
        public var maxHeight = 160
        /// Shapes this far apart, as part of the line height, belong to one line.
        public var gap = 0.95
        /// A frame around text has no ink further inside than this.
        public var frame = 0.16
        /// A line on a photo or in a drawing has more edges around it than this.
        public var restlessness = 0.30

        public init() {}
    }

    private let rules: Rules
    public init(rules: Rules = Rules()) { self.rules = rules }

    struct Shape {
        var left: Int, top: Int, right: Int, bottom: Int  // all inclusive
        var count = 0
        var width: Int { right - left + 1 }
        var height: Int { bottom - top + 1 }

        mutating func add(_ other: Shape) {
            left = min(left, other.left)
            top = min(top, other.top)
            right = max(right, other.right)
            bottom = max(bottom, other.bottom)
            count += other.count
        }
        func holds(_ other: Shape) -> Bool {
            other.left >= left && other.right <= right && other.top >= top && other.bottom <= bottom
        }
        func overlapY(_ other: Shape) -> Int { min(bottom, other.bottom) - max(top, other.top) + 1 }
        func overlapX(_ other: Shape) -> Int { min(right, other.right) - max(left, other.left) + 1 }
    }

    /// Boxes in the picture's pixels, from top to bottom.
    public func lines(in image: GrayImage) -> [CGRect] {
        guard image.width > 8, image.height > 8 else { return [] }
        var edges = edgeMap(of: image)
        var (shapes, hasSeparator) = self.shapes(edges, width: image.width, height: image.height)
        if !hasSeparator.isEmpty {
            // A separator that touches the marks below a line would join everything along it.
            erase(hasSeparator, from: &edges, width: image.width, height: image.height)
            shapes = self.shapes(edges, width: image.width, height: image.height).shapes
        }
        return rows(of: shapes)
            .flatMap { trimmed($0) }
            .filter { isText($0, edges, width: image.width, height: image.height) }
            // An edge begins one pixel before the ink.
            .map { Self.rect(around: $0.box) }
            .sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
    }

    private static func rect(around shape: Shape) -> CGRect {
        CGRect(x: shape.left + 1, y: shape.top + 1, width: max(1, shape.width - 2), height: max(1, shape.height - 2))
    }

    // MARK: - Shapes

    private func edgeMap(of image: GrayImage) -> [Bool] {
        let width = image.width, height = image.height, limit = rules.edge
        var edges = [Bool](repeating: false, count: width * height)
        image.pixels.withUnsafeBufferPointer { pixels in
            edges.withUnsafeMutableBufferPointer { out in
                for y in 0..<height {
                    let row = y * width, up = max(0, y - 1) * width, down = min(height - 1, y + 1) * width
                    for x in 0..<width {
                        let across = Int(pixels[row + max(0, x - 1)]) - Int(pixels[row + min(width - 1, x + 1)])
                        let along = Int(pixels[up + x]) - Int(pixels[down + x])
                        out[row + x] = abs(across) > limit || abs(along) > limit
                    }
                }
            }
        }
        return edges
    }

    /// Removes long thin lines with nothing along them. The line on top of Hindi or Bengali words has letters below it.
    private func erase(_ areas: [Shape], from edges: inout [Bool], width: Int, height: Int) {
        let shortest = 60
        for area in areas {
            var bare: [(row: Int, from: Int, to: Int)] = []
            for y in area.top...area.bottom {
                var x = area.left
                while x <= area.right {
                    guard edges[y * width + x] else {
                        x += 1
                        continue
                    }
                    let start = x
                    while x <= area.right, edges[y * width + x] { x += 1 }
                    guard x - start >= shortest else { continue }
                    var beside = 0
                    for column in start..<x {
                        for row in [y - 6, y + 6] where row >= 0 && row < height && edges[row * width + column] { beside += 1 }
                    }
                    if beside * 5 <= x - start { bare.append((y, start, x)) }
                }
            }
            for line in bare { for x in line.from..<line.to { edges[line.row * width + x] = false } }
        }
    }

    /// Edges that touch, without frames, separators and anything too large for text. Also the areas where
    /// something is joined by a long line.
    private func shapes(_ edges: [Bool], width: Int, height: Int) -> (shapes: [Shape], joined: [Shape]) {
        struct Run { var start: Int32, end: Int32, y: Int32, id: Int32 }
        var runs: [Run] = [], parent: [Int32] = []
        func root(_ id: Int32) -> Int32 {
            var id = id
            while parent[Int(id)] != id {
                parent[Int(id)] = parent[Int(parent[Int(id)])]
                id = parent[Int(id)]
            }
            return id
        }
        var above = 0..<0
        edges.withUnsafeBufferPointer { edges in
            for y in 0..<height {
                let first = runs.count
                var x = 0, candidate = above.lowerBound
                while x < width {
                    guard edges[y * width + x] else {
                        x += 1
                        continue
                    }
                    let start = x
                    while x < width, edges[y * width + x] { x += 1 }
                    let id = Int32(parent.count)
                    parent.append(id)
                    var run = Run(start: Int32(start), end: Int32(x - 1), y: Int32(y), id: id)
                    while candidate < above.upperBound, Int(runs[candidate].end) < start - 1 { candidate += 1 }
                    var next = candidate
                    while next < above.upperBound, Int(runs[next].start) <= x {
                        let one = root(runs[next].id), other = root(run.id)
                        if one != other { parent[Int(max(one, other))] = min(one, other) }
                        run.id = min(one, other)
                        next += 1
                    }
                    runs.append(run)
                }
                above = first..<runs.count
            }
        }
        var shapes: [Int32: Shape] = [:]
        for index in runs.indices {
            runs[index].id = root(runs[index].id)
            let run = runs[index]
            let piece = Shape(
                left: Int(run.start), top: Int(run.y), right: Int(run.end), bottom: Int(run.y), count: Int(run.end - run.start) + 1)
            if shapes[run.id] == nil { shapes[run.id] = piece } else { shapes[run.id]?.add(piece) }
        }
        // Ink well inside a shape's box tells a letter from a frame.
        var inside: [Int32: Int] = [:]
        for run in runs {
            guard let shape = shapes[run.id], shape.height >= 12 else { continue }
            let border = Int(Double(shape.height) * rules.frame) + 3
            guard Int(run.y) > shape.top + border, Int(run.y) < shape.bottom - border else { continue }
            let side = shape.width > shape.height * 3 / 2 ? shape.height * 6 / 10 : border
            let from = max(Int(run.start), shape.left + side), to = min(Int(run.end), shape.right - side)
            if from <= to { inside[run.id, default: 0] += to - from + 1 }
        }
        var longest: [Int32: Int32] = [:]
        for run in runs where run.end - run.start >= 60 { longest[run.id] = max(longest[run.id] ?? 0, run.end - run.start) }
        var joined: [Shape] = []
        let kept = shapes.compactMap { id, shape -> Shape? in
            guard shape.height <= rules.maxHeight else { return nil }
            // Separators, underlines and carets.
            if shape.height <= 5, shape.width > 24 { return nil }
            if shape.width <= 5, shape.height > 60 { return nil }
            let isFrame = shape.height >= 20 && shape.width > 20 && (inside[id] ?? 0) * 100 < shape.count
            if isFrame, holdsOthers(shape) { return nil }
            if let run = longest[id], Int(run) * 2 > shape.width { joined.append(shape) }
            return shape
        }
        return (kept.sorted { ($0.left, $0.top) < ($1.left, $1.top) }, joined)

        /// "0" and "O" look like frames too, but nothing is in them and they aren't wide.
        func holdsOthers(_ shape: Shape) -> Bool {
            if shape.width > shape.height * 3 / 2 { return true }
            return shapes.values.contains {
                $0.left > shape.left + 2 && $0.right < shape.right - 2 && $0.top > shape.top + 2 && $0.bottom < shape.bottom - 2
                    && $0.width * 3 < shape.width * 2 && $0.count > 8
            }
        }
    }

    // MARK: - Lines

    struct Row {
        var box: Shape
        var members: [Shape]
    }

    private func rows(of shapes: [Shape]) -> [Row] {
        guard !shapes.isEmpty else { return [] }
        // Letters carry a line. Dots, accents and vowel signs are added afterwards.
        let isLetter = shapes.map { $0.height >= rules.minHeight && $0.width >= 2 }
        var parent = Array(shapes.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index {
                parent[index] = parent[parent[index]]
                index = parent[index]
            }
            return index
        }
        for index in shapes.indices where isLetter[index] {
            let one = shapes[index]
            let reach = one.right + Int(Double(rules.maxHeight) * rules.gap)
            var next = index + 1
            while next < shapes.count, shapes[next].left <= reach {
                defer { next += 1 }
                guard isLetter[next] else { continue }
                let other = shapes[next]
                let low = min(one.height, other.height), high = max(one.height, other.height)
                let distance = other.left - one.right
                guard one.overlapY(other) * 10 >= low * 6, Double(distance) <= Double(high) * rules.gap,
                    // A tall shape may stand beside a low letter, but only close by.
                    high <= low * 2 || (high <= low * 4 && distance * 2 <= low)
                else { continue }
                let a = root(index), b = root(next)
                if a != b { parent[max(a, b)] = min(a, b) }
            }
        }
        var rows: [Int: Row] = [:]
        for index in shapes.indices where isLetter[index] {
            let id = root(index)
            if rows[id] == nil { rows[id] = Row(box: shapes[index], members: [shapes[index]]) } else {
                rows[id]?.box.add(shapes[index])
                rows[id]?.members.append(shapes[index])
            }
        }
        return joined(Array(rows.values), marks: shapes.indices.filter { !isLetter[$0] }.map { shapes[$0] })
    }

    /// Adds marks and rows of low letters to the line they belong to.
    private func joined(_ rows: [Row], marks: [Shape]) -> [Row] {
        // Equal rows need an order too, or the same picture would be read differently now and then.
        var lines = rows.sorted { ($1.box.count, $0.box.top, $0.box.left) < ($0.box.count, $1.box.top, $1.box.left) }
        var isGone = [Bool](repeating: false, count: lines.count)
        let right = lines.map(\.box.right).max() ?? 0, bottom = lines.map(\.box.bottom).max() ?? 0
        // Only neighbours are compared: a picture full of specks has thousands of rows.
        var map = Neighbourhood(width: right + 1, height: bottom + 1)
        for index in lines.indices { map.add(index, lines[index].box) }
        for index in lines.indices where !isGone[index] {
            // A line that grew may touch others now.
            var hasGrown = true
            while hasGrown {
                hasGrown = false
                for other in map.near(lines[index].box) where other > index && !isGone[other] && belong(lines[index].box, lines[other].box) {
                    lines[index].box.add(lines[other].box)
                    lines[index].members += lines[other].members
                    isGone[other] = true
                    hasGrown = true
                }
            }
            map.add(index, lines[index].box)
        }
        for mark in marks {
            var closest: (gap: Int, index: Int)?
            map.each(around: mark) { index in
                guard !isGone[index], near(mark, lines[index].box) else { return }
                let gap = gapY(mark, lines[index].box)
                if closest.map({ (gap, index) < $0 }) ?? true { closest = (gap, index) }
            }
            guard let best = closest?.index else { continue }
            let isInside = lines[best].box.holds(mark)
            lines[best].box.add(mark)
            lines[best].members.append(mark)
            if !isInside { map.add(best, lines[best].box) }
        }
        return lines.indices.filter { !isGone[$0] }.map { lines[$0] }
    }

    /// Which boxes are close to a place. A box reaches as far as `belong` and `near` look: its own height.
    private struct Neighbourhood {
        private static let size = 64
        private let columns: Int, rows: Int
        private var cells: [[Int]]

        init(width: Int, height: Int) {
            (columns, rows) = (width / Self.size + 1, height / Self.size + 1)
            cells = Array(repeating: [], count: columns * rows)
        }

        private func cover(_ box: Shape, _ work: (Int) -> Void) {
            let reach = box.height + 2
            func cell(_ place: Int, _ count: Int) -> Int { min(max(place / Self.size, 0), count - 1) }
            for y in cell(box.top - reach, rows)...cell(box.bottom + reach, rows) {
                for x in cell(box.left - reach, columns)...cell(box.right + reach, columns) { work(y * columns + x) }
            }
        }

        mutating func add(_ index: Int, _ box: Shape) {
            var todo: [Int] = []
            cover(box) { todo.append($0) }
            for cell in todo where cells[cell].last != index { cells[cell].append(index) }
        }

        /// Some more than once.
        func each(around box: Shape, _ work: (Int) -> Void) { cover(box) { for index in cells[$0] { work(index) } } }

        /// In rising order.
        func near(_ box: Shape) -> [Int] {
            var found: Set<Int> = []
            each(around: box) { found.insert($0) }
            return found.sorted()
        }
    }

    private func gapY(_ one: Shape, _ other: Shape) -> Int { max(0, -one.overlapY(other) + 1) }

    /// Two parts of one line: beside each other at the same height, or a low part right above or below a taller one.
    private func belong(_ one: Shape, _ other: Shape) -> Bool {
        let low = min(one.height, other.height), high = max(one.height, other.height)
        let distance = -one.overlapX(other) + 1
        if one.overlapY(other) * 10 >= low * 6 { return Double(distance) <= Double(high) * rules.gap && high <= low * 3 }
        return low * 5 <= high * 2 && distance <= 0 && gapY(one, other) * 6 <= high
    }

    private func near(_ mark: Shape, _ line: Shape) -> Bool {
        let reach = line.height / 3
        return mark.top >= line.top - reach && mark.bottom <= line.bottom + reach
            && mark.right >= line.left - reach && mark.left <= line.right + reach
    }

    /// Cuts an icon, a checkbox or a bullet off the ends: one shape, set apart, about as wide as it is high.
    private func trimmed(_ row: Row) -> [Row] {
        var pieces: [Row] = []
        for shape in row.members.sorted(by: { $0.left < $1.left }) {
            let space = row.box.height / 4
            if let last = pieces.last, shape.left - last.box.right <= max(2, space) {
                pieces[pieces.count - 1].box.add(shape)
                pieces[pieces.count - 1].members.append(shape)
            } else {
                pieces.append(Row(box: shape, members: [shape]))
            }
        }
        guard pieces.count > 1 else { return [row] }
        func distance(_ one: Row, _ other: Row) -> Int {
            max(one.box.left, other.box.left) - min(one.box.right, other.box.right)
        }
        // Window buttons and toolbars: single shapes, all far apart.
        let apart = zip(pieces, pieces.dropFirst()).map { distance($0, $1) }
        if pieces.allSatisfy({ $0.members.count <= 4 && $0.box.width * 10 <= $0.box.height * 17 }),
            apart.allSatisfy({ $0 * 10 >= row.box.height * 4 })
        { return [] }
        let heights = pieces.flatMap(\.members).map(\.height).sorted()
        let usual = heights[heights.count / 2]
        func isIcon(_ piece: Row, beside other: Row, isLast: Bool = false) -> Bool {
            let space = distance(piece, other) * 10, height = row.box.height
            // Edges take up a larger part of a small gap.
            // One shape as wide as the whole, or the three bars of a menu icon. A short word has letters beside each other.
            guard space >= height * 3, piece.members.contains(where: { $0.width * 10 >= piece.box.width * 9 }), piece.box.width * 10 <= piece.box.height * 19,
                piece.box.width * 10 >= piece.box.height * 6
            else { return false }
            return piece.box.height * 10 >= usual * 13 
                // More at the end, where a line may close with "a" or "છે". A space between words is about a quarter of the line, and well under half as wide as a letter.
                || (space * 2 >= height * ((height < 24 ? 6 : 7) + (isLast ? 1 : 0)) && space >= piece.box.width * 4 && piece.box.height * 10 >= usual * 6)
        }
        if isIcon(pieces[0], beside: pieces[1]) { pieces.removeFirst() }
        if pieces.count > 1, isIcon(pieces[pieces.count - 1], beside: pieces[pieces.count - 2], isLast: true) { pieces.removeLast() }
        var out = pieces[0]
        for piece in pieces.dropFirst() {
            out.box.add(piece.box)
            out.members += piece.members
        }
        return [out]
    }

    private func isText(_ row: Row, _ edges: [Bool], width: Int, height: Int) -> Bool {
        let box = row.box
        guard box.height - 2 >= rules.minHeight, box.height <= rules.maxHeight else { return false }
        // One square shape is an icon.
        guard box.width * 10 >= box.height * 13 else { return false }
        if row.members.count == 1, box.width * 10 < box.height * 16 { return false }
        // Photos are edges all over, and the bars of a chart have all heights. Large letters are neither.
        let ink = row.members.reduce(0) { $0 + $1.count } * 100 / (box.width * box.height)
        // Small letters are little more than edges.
        if ink > (box.height < 20 ? 92 : 80) || (box.height > 44 && ink > 50) { return false }
        let heights = row.members.map(\.height).sorted()
        if box.height > 64, heights.count > 3, heights[heights.count / 4] * 10 < heights[heights.count * 3 / 4] * 6 { return false }
        // Text stands on something even.
        var busy = 0, total = 0
        for y in [box.top - 3, box.top - 2, box.bottom + 2, box.bottom + 3] where y >= 0 && y < height {
            for x in max(0, box.left)...min(width - 1, box.right) {
                total += 1
                if edges[y * width + x] { busy += 1 }
            }
        }
        for x in [box.left - 3, box.left - 2, box.right + 2, box.right + 3] where x >= 0 && x < width {
            for y in max(0, box.top)...min(height - 1, box.bottom) {
                total += 1
                if edges[y * width + x] { busy += 1 }
            }
        }
        return Double(busy) <= Double(total) * rules.restlessness
    }
}

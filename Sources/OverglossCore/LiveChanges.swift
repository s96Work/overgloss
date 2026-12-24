import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Finds the parts of the picture that look different from when they were last read.
///
/// The system's own list of changed areas isn't enough: it says that a window was drawn again, not that it
/// looks different. A blinking cursor goes back and forth between two looks, so every tile remembers the
/// looks that were read already and held the same text.
struct ChangeDetector {
    /// In pixels.
    static let tile = 16
    /// Smaller differences in brightness are noise. Start value.
    static let tolerance = 12
    static let remembered = 6

    private(set) var newest: LumaPlane?
    private var read: LumaPlane?
    private var known: [Set<UInt64>] = []

    /// Returns whether the picture moved since the frame before.
    mutating func add(_ plane: LumaPlane) -> Bool {
        defer { newest = plane }
        guard let newest, newest.width == plane.width, newest.height == plane.height else {
            read = nil
            known = Array(repeating: [], count: Self.columns(plane) * Self.rows(plane))
            return true
        }
        return Self.tiles(of: plane, unlike: newest, stopAtFirst: true).contains(true)
    }

    /// One entry per tile, row by row: true where the newest frame holds something that nobody has read.
    func unread() -> [Bool] {
        guard let newest else { return [] }
        guard let read else { return Array(repeating: true, count: Self.columns(newest) * Self.rows(newest)) }
        var tiles = Self.tiles(of: newest, unlike: read, stopAtFirst: false)
        for index in tiles.indices where tiles[index] && known[index].contains(Self.hash(newest, tile: index)) {
            tiles[index] = false
        }
        return tiles
    }

    /// `area` of `plane` was read. When it held new text, what the tiles looked like before no longer counts.
    mutating func markRead(_ area: CGRect, of plane: LumaPlane, hadNewText: Bool) {
        guard let newest, newest.width == plane.width, newest.height == plane.height else { return }
        if read == nil { read = plane } else { read?.take(area, from: plane) }
        let columns = Self.columns(plane)
        for index in known.indices {
            let place = CGRect(x: index % columns * Self.tile, y: index / columns * Self.tile, width: Self.tile, height: Self.tile)
                .intersection(plane.bounds)
            guard area.encloses(place) else { continue }
            if hadNewText || known[index].count >= Self.remembered { known[index] = [] }
            known[index].insert(Self.hash(plane, tile: index))
        }
    }

    /// The text at these places was dropped without a reading. What the tiles looked like with it is news again: a
    /// window without any text can come and go, and then nobody would read what was below it.
    mutating func forget(_ boxes: [CGRect]) {
        guard let newest else { return }
        let columns = Self.columns(newest)
        for box in boxes {
            // A reader's boxes are off by a few pixels.
            guard let part = newest.pixels(box.insetBy(dx: -4, dy: -4)) else { continue }
            for row in (part.y.lowerBound / Self.tile)...((part.y.upperBound - 1) / Self.tile) {
                for column in (part.x.lowerBound / Self.tile)...((part.x.upperBound - 1) / Self.tile) { known[row * columns + column] = [] }
            }
        }
    }

    // MARK: - Tiles

    static func columns(_ plane: LumaPlane) -> Int { (plane.width + tile - 1) / tile }
    static func rows(_ plane: LumaPlane) -> Int { (plane.height + tile - 1) / tile }

    private static func tiles(of new: LumaPlane, unlike old: LumaPlane, stopAtFirst: Bool) -> [Bool] {
        let columns = columns(new), width = new.width
        var changed = [Bool](repeating: false, count: columns * rows(new))
        new.bytes.withUnsafeBufferPointer { a in
            old.bytes.withUnsafeBufferPointer { b in
                guard let a = a.baseAddress, let b = b.baseAddress else { return }
                for y in 0..<new.height {
                    let start = y * width
                    // Most rows of most frames are exactly the same.
                    if memcmp(a + start, b + start, width) == 0 { continue }
                    for column in 0..<columns {
                        let index = y / tile * columns + column
                        if changed[index] { continue }
                        let left = start + column * tile, count = min(tile, start + width - left)
                        if memcmp(a + left, b + left, count) == 0 { continue }
                        for x in left..<(left + count) where abs(Int(a[x]) - Int(b[x])) > tolerance {
                            changed[index] = true
                            break
                        }
                        if stopAtFirst, changed[index] { return }
                    }
                }
            }
        }
        return changed
    }

    private static func hash(_ plane: LumaPlane, tile index: Int) -> UInt64 {
        let columns = columns(plane), left = index % columns * tile, top = index / columns * tile
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        plane.bytes.withUnsafeBufferPointer { bytes in
            for y in top..<min(top + tile, plane.height) {
                for x in left..<min(left + tile, plane.width) {
                    hash = (hash ^ UInt64(bytes[y * plane.width + x])) &* 0x100_0000_01b3
                }
            }
        }
        return hash
    }

    // MARK: - What to read

    /// The areas to read again: around everything unread, large enough that no line in `lines` is cut, and few,
    /// because every area costs a fixed amount of time.
    static func areas(
        _ unread: [Bool], in plane: LumaPlane, lines: [CGRect], also extra: [CGRect] = []
    ) -> [CGRect] {
        let columns = columns(plane), rows = rows(plane)
        var open = unread, areas = extra
        // Tiles up to two apart belong together: large letters are plain inside.
        for start in open.indices where open[start] {
            open[start] = false
            var left = start % columns, right = left, top = start / columns, bottom = top
            var queue = [start]
            while let next = queue.popLast() {
                let column = next % columns, row = next / columns
                (left, right, top, bottom) = (min(left, column), max(right, column), min(top, row), max(bottom, row))
                for y in max(0, row - 2)...min(rows - 1, row + 2) {
                    for x in max(0, column - 2)...min(columns - 1, column + 2) where open[y * columns + x] {
                        open[y * columns + x] = false
                        queue.append(y * columns + x)
                    }
                }
            }
            areas.append(
                CGRect(x: left * tile, y: top * tile, width: (right - left + 1) * tile, height: (bottom - top + 1) * tile))
        }
        areas = merged(areas.map { whole($0.insetBy(dx: -CGFloat(tile), dy: -CGFloat(tile)), lines, plane.bounds) }, lines, plane.bounds)
        let total = areas.reduce(0) { $0 + $1.area }
        if total > plane.bounds.area * 0.6 { return [plane.bounds] }
        guard areas.count > 3, let first = areas.first else { return areas }
        return [whole(areas.dropFirst().reduce(first) { $0.union($1) }, lines, plane.bounds)]
    }

    /// Grown until it cuts through none of the lines, and at least as large as the reader needs.
    private static func whole(_ area: CGRect, _ lines: [CGRect], _ bounds: CGRect) -> CGRect {
        let least = CGSize(width: 160, height: 64), side = CGFloat(tile)
        var area = area
        if area.width < least.width { area = area.insetBy(dx: (area.width - least.width) / 2, dy: 0) }
        if area.height < least.height { area = area.insetBy(dx: 0, dy: (area.height - least.height) / 2) }
        area = area.intersection(bounds)
        while let cut = lines.first(where: {
            let line = $0.intersection(bounds)
            return !line.isNull && line.overlaps(area) && !area.encloses(line)
        }) {
            area = area.union(cut.insetBy(dx: -8, dy: -4).intersection(bounds))
        }
        // Whole tiles, so that it is clear which of them were read.
        let left = (area.minX / side).rounded(.down) * side, top = (area.minY / side).rounded(.down) * side
        let right = (area.maxX / side).rounded(.up) * side, bottom = (area.maxY / side).rounded(.up) * side
        return CGRect(x: left, y: top, width: right - left, height: bottom - top).intersection(bounds)
    }

    private static func merged(_ areas: [CGRect], _ lines: [CGRect], _ bounds: CGRect) -> [CGRect] {
        var result: [CGRect] = []
        for area in areas {
            var area = area
            while let index = result.firstIndex(where: { $0.overlaps(area) }) {
                area = whole(area.union(result.remove(at: index)), lines, bounds)
            }
            result.append(area)
        }
        return result
    }
}

/// Decides when to read: once the picture is quiet, or after a while when it never gets quiet.
/// Times count from any fixed moment.
public struct LiveSettler: Sendable, Equatable {
    /// All start values.
    public struct Rules: Sendable, Equatable {
        /// A little more than the time between two frames, so that one frame without a change can tell.
        public var quiet: Duration = .milliseconds(300)
        /// Over a moving picture it never gets quiet.
        public var longest: Duration = .milliseconds(1500)
        /// A picture that has been changing for this long is a moving one.
        public var moving: Duration = .seconds(1)
        /// Before something doubtful is looked at again.
        public var secondLook: Duration = .milliseconds(400)

        public init() {}
    }

    private let rules: Rules
    private var firstChange: Duration?
    private var lastChange: Duration?
    private var secondLook: Duration?
    private var firstLoss: Duration?
    /// Since when it changes without a rest.
    private var movingSince: Duration?
    private var lastMove: Duration?

    public init(rules: Rules = Rules()) { self.rules = rules }

    /// When to read next. Nil while there is nothing to do.
    public var due: Duration? {
        var times: [Duration] = []
        if let firstChange, let lastChange { times.append(min(lastChange + rules.quiet, firstChange + rules.longest)) }
        if let secondLook { times.append(secondLook) }
        if let firstLoss { times.append(firstLoss + rules.quiet) }
        return times.min()
    }

    public mutating func changed(at now: Duration) {
        firstChange = firstChange ?? now
        lastChange = now
        if lastMove.map({ now - $0 > rules.quiet }) ?? true { movingSince = now }
        lastMove = now
    }

    /// Letters we know are gone. A subtitle over a moving picture was replaced, so waiting for quiet is no use.
    /// Otherwise it is better to wait, because the text may still be fading or scrolling.
    public mutating func lostText(at now: Duration) {
        guard let movingSince, now - movingSince >= rules.moving else { return }
        firstLoss = firstLoss ?? now
    }

    public mutating func lookAgain(after now: Duration) { secondLook = now + rules.secondLook }

    /// What was waiting is being read now.
    public mutating func began() {
        firstChange = nil
        lastChange = nil
        secondLook = nil
        firstLoss = nil
    }
}

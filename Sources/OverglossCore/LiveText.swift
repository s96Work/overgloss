import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The lines that are on the picture now, kept steady from one reading to the next.
///
/// A reader sees the same line a little differently every time: a letter, the box, sometimes not at all.
/// What is drawn must not follow that. So a line keeps the words of its first reading for as long as its
/// letters stay where they are, and a small doubt is looked at twice before anything changes.
struct LiveText {
    private struct Entry {
        var line: TextLine
        var mask: InkMask?
        var doubt: Doubt?
        /// When it was first read, and the block it was in after the last reading.
        var since = Duration.zero
        var block: Int?
        /// It was read when it touched the edge of the area, so part of it may have been outside.
        var wasCut = false

        func with(_ line: TextLine? = nil, mask: InkMask?, doubt: Doubt? = nil) -> Entry {
            Entry(line: line ?? self.line, mask: mask, doubt: doubt, since: since, block: block, wasCut: wasCut)
        }
    }

    private enum Doubt: Equatable {
        case missing
        case other(String)
    }

    struct Outcome: Equatable {
        /// Lines came, went or moved.
        var hasChanged = false
        /// Where something is doubtful and has to be read once more.
        var doubtful: [CGRect] = []
    }

    private var entries: [Entry] = []
    /// Lines that were here a while ago. A subtitle can fade out and in again.
    private var recent: [String] = []
    /// Start value.
    private static let remembered = 200

    var lines: [TextLine] { entries.map(\.line) }

    /// How long a line can still turn out to belong to the ones around it. One that was missed is found by the
    /// next reading or the one after. What comes later is another subtitle or message. Start value.
    private static let joining = Duration.seconds(2)

    /// Remembers which lines are one block now.
    mutating func note(_ blocks: [TextBlock]) {
        for index in entries.indices { entries[index].block = blocks.firstIndex { $0.lines.contains(entries[index].line) } }
    }

    /// The blocks of the last reading, with their lines where they are now.
    func known(at now: Duration) -> [BlockGrouper.Known] {
        Dictionary(grouping: entries.filter { $0.block != nil }, by: \.block).values.map { entries in
            BlockGrouper.Known(lines: entries.map(\.line), isOpen: entries.contains { now - $0.since < Self.joining })
        }
    }

    /// True when the letters of a line aren't there any more.
    func isLost(in plane: LumaPlane) -> Bool { entries.contains { $0.mask?.verdict(plane) == .gone } }

    /// True when only a few lines are still to be seen.
    func isMostlyLost(in plane: LumaPlane) -> Bool {
        let lost = entries.count { entry in
            switch entry.mask?.verdict(plane) {
            case .same, .covered, nil: false
            case .hidden, .unsure, .gone: true
            }
        }
        return lost * 2 > entries.count
    }

    /// True when two of the lines are the same distance further up or down now.
    func hasScrolled(in plane: LumaPlane) -> Bool {
        let middle = plane.bounds.midY
        // Those in the middle stay inside the longest.
        let some = entries.filter { $0.mask != nil }.sorted { abs($0.line.box.midY - middle) < abs($1.line.box.midY - middle) }.prefix(4)
        return (-plane.height...plane.height).contains { step in
            some.lazy.filter { $0.mask?.isRoughly(plane, below: step) == true }.prefix(2).count == 2
        }
    }

    /// Text that was still fading in when it was read looks pale. Gives these lines the colour they have now.
    mutating func refreshColors(of lines: [TextLine], in plane: LumaPlane) -> [TextLine] {
        lines.map { line in
            guard let index = entries.firstIndex(where: { $0.line == line }), let mask = entries[index].mask,
                let colors = line.colors, let level = mask.level(in: plane)
            else { return line }
            let ground = LumaPlane.luma(colors.background), before = LumaPlane.luma(colors.text) - ground
            let share = Double(level - ground) / Double(before == 0 ? 1 : before)
            guard share > 1.2 else { return line }
            func stronger(_ text: Double, _ background: Double) -> Double { min(1, max(0, background + (text - background) * share)) }
            let text = PixelColor(
                red: stronger(colors.text.red, colors.background.red), green: stronger(colors.text.green, colors.background.green),
                blue: stronger(colors.text.blue, colors.background.blue))
            entries[index].line.colors = TextColors(text: text, background: colors.background)
            return entries[index].line
        }
    }

    /// Forgets lines, for example because their app is on top of the picture now.
    mutating func remove(where isUnwanted: (TextLine) -> Bool) -> Bool {
        let count = entries.count
        entries.removeAll { isUnwanted($0.line) }
        return entries.count < count
    }

    /// Forgets lines because of other windows, but knows their words when they come back. `isGone` can ask what
    /// became of the letters in a picture.
    mutating func forget(where isGone: (TextLine, (LumaPlane) -> InkMask.Verdict?) -> Bool) -> Bool {
        let gone = entries.filter { entry in isGone(entry.line) { entry.mask?.verdict($0) } }.map(\.line)
        gone.forEach { remember($0.text) }
        return remove(where: gone.contains)
    }

    /// `fresh` is everything that was read inside `area` of `plane`. Lines outside stay as they are.
    mutating func merge(_ fresh: [TextLine], in area: CGRect, of plane: LumaPlane, at now: Duration = .zero) -> Outcome {
        let inside = entries.filter { $0.line.box.overlaps(area) }
        let outside = entries.filter { !$0.line.box.overlaps(area) }
        var kept: [Entry] = [], old = inside, open = Self.withoutCutLines(fresh, in: plane.bounds)
        var outcome = Outcome()

        // 1. Lines whose letters didn't change, whatever was read there now.
        // A line that was still fading when it was first read has the same letters in other colours now.
        for index in old.indices where old[index].mask?.verdict(plane) != .same {
            let line = old[index].line
            guard let now = open.first(where: { Self.isOver($0.box, line.box) })?.colors,
                old[index].mask?.matches(plane, in: now) == true
            else { continue }
            old[index].mask = InkMask(of: line.box, colors: now, in: plane)
        }
        let verdicts = old.map { $0.mask?.verdict(plane) }
        let unmoved = zip(old, verdicts).filter { $1 == .same }.map(\.0)
        var steady = unmoved.filter { entry in
            let here = open.filter { Self.isOver($0.box, entry.line.box) }
            return here.isEmpty || Self.isExplained(here, by: unmoved.map(\.line))
        }
        old.removeAll { entry in steady.contains { $0.line.box == entry.line.box } }

        // A line that is read in pieces this time is one line all the same, for everything that follows.
        for entry in old {
            let pieces = open.filter { Self.isOver($0.box, entry.line.box) }
            guard pieces.count > 1, let whole = Self.joined(pieces, like: entry.line) else { continue }
            open.removeAll { pieces.contains($0) }
            open.append(whole)
        }
        // And one that was in pieces before stays so when it says the same.
        for line in open {
            let pieces = old.filter { Self.isOver($0.line.box, line.box) }
            guard pieces.count > 1, let whole = Self.joined(pieces.map(\.line), like: line),
                TextLikeness.of(whole.text, line.text) == .same
            else { continue }
            old.removeAll { entry in pieces.contains { $0.line.box == entry.line.box } }
            steady += pieces.map { $0.with(mask: InkMask(of: $0.line.box, colors: line.colors, in: plane) ?? $0.mask) }
        }

        // 2. Lines that all moved by the same distance, as in a chat. Those whose words were read well say how far,
        // and the others are found by their letters.
        // The distance that explains most comes first: one short word fits in more than one place.
        while true {
            let new = open.filter { line in !steady.contains { Self.isOver($0.line.box, line.box) } }
            let guesses = Self.steps(from: old.map(\.line), to: new).map { step in
                var exact = CGPoint(x: step.0, y: step.1)
                var moved: [(old: Int, line: TextLine)] = []
                for (index, entry) in old.enumerated() {
                    guard let mask = entry.mask, let found = mask.find(plane, near: exact, reach: 5) else { continue }
                    exact = found
                    let line = entry.line.shifted(by: found)
                    // Now that all of it is inside, its words count.
                    if entry.wasCut, !Self.isAtEdge(line.box, of: plane),
                        open.contains(where: { Self.isOver($0.box, line.box) && TextLikeness.of($0.text, line.text) != .same })
                    { continue }
                    moved.append((index, line))
                }
                guard !moved.isEmpty else { return moved }
                // In a chat that scrolled, the next message can begin with the same word as the one before.
                for (index, entry) in steady.enumerated() {
                    guard let found = entry.mask?.find(plane, near: exact, reach: 5) else { continue }
                    let line = entry.line.shifted(by: found)
                    if open.contains(where: { Self.isOver($0.box, line.box) }) { moved.append((old.count + index, line)) }
                }
                return moved
            }
            guard var moved = guesses.max(by: { Self.length($0.map(\.line)) < Self.length($1.map(\.line)) }) else { break }
            let places = moved.map(\.line)
            moved.removeAll { move in
                let here = open.filter { Self.isOver($0.box, move.line.box) }
                return !here.isEmpty && !Self.isExplained(here, by: places)
            }
            guard !moved.isEmpty else { break }
            open.removeAll { line in moved.contains { Self.isOver($0.line.box, line.box) } }
            kept += moved.map { move in
                let entry = move.old < old.count ? old[move.old] : steady[move.old - old.count]
                return entry.with(move.line, mask: InkMask(of: move.line.box, colors: move.line.colors, in: plane))
            }
            let gone = Set(moved.map(\.old))
            steady = steady.enumerated().filter { !gone.contains(old.count + $0.offset) }.map(\.element)
            old = old.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
            outcome.hasChanged = true
        }

        open.removeAll { line in steady.contains { Self.isOver($0.line.box, line.box) } }
        kept += steady.map { $0.with(mask: $0.mask) }

        // 3. The same words, in the same place or somewhere else. The nearest pair first.
        var pairs: [(old: Int, new: Int, distance: CGFloat)] = []
        for (i, entry) in old.enumerated() {
            for (j, line) in open.enumerated() where Self.isSame(entry, line, plane) {
                pairs.append((i, j, hypot(line.box.minX - entry.line.box.minX, line.box.minY - entry.line.box.minY)))
            }
        }
        var usedOld: Set<Int> = [], usedNew: Set<Int> = []
        for pair in pairs.sorted(by: { $0.distance < $1.distance })
        where !usedOld.contains(pair.old) && !usedNew.contains(pair.new) {
            usedOld.insert(pair.old)
            usedNew.insert(pair.new)
            let entry = old[pair.old], before = entry.line, read = open[pair.new]
            if Self.isInPlace(before.box, read.box) {
                // The first reading may have been in the middle of a fade, so the colours of now count.
                kept.append(entry.with(mask: InkMask(of: before.box, colors: read.colors, in: plane) ?? entry.mask))
            } else {
                let moved = read.with(text: before.text)
                kept.append(entry.with(moved, mask: InkMask(of: moved.box, colors: moved.colors, in: plane)))
                outcome.hasChanged = true
            }
        }
        old = old.enumerated().filter { !usedOld.contains($0.offset) }.map(\.element)
        open = open.enumerated().filter { !usedNew.contains($0.offset) }.map(\.element)

        // 4. One letter differs. Even when the old letters are gone, it can be the same line, fading out and misread.
        for (index, entry) in old.enumerated().reversed() {
            guard let match = open.firstIndex(where: {
                Self.isInPlace(entry.line.box, $0.box) && TextLikeness.of(entry.line.text, $0.text) == .close(1)
            }) else { continue }
            let line = open[match]
            if case .other(let before)? = entry.doubt, TextLikeness.of(before, line.text) == .same { continue }
            open.remove(at: match)
            old.remove(at: index)
            kept.append(entry.with(mask: entry.mask, doubt: .other(line.text)))
            outcome.doubtful.append(entry.line.box)
        }

        // 5. New lines.
        let added = open.map { line -> Entry in
            let known = recent.last { TextLikeness.of($0, line.text) == .same }
            let line = known.map(line.with(text:)) ?? line
            return Entry(line: line, mask: InkMask(of: line.box, colors: line.colors, in: plane), since: now, wasCut: Self.isAtEdge(line.box, of: plane))
        }

        // 6. Lines that weren't read. They are gone when something else is in their place or nothing at all.
        for entry in old {
            let box = entry.line.box
            let isReplaced = (kept + added).contains { $0.line.box.intersection(box).area > box.area * 0.3 }
            let verdict = entry.mask?.verdict(plane)
            if !isReplaced, verdict == .same || verdict == .covered {
                // Missed by the reader, but plain to see.
                kept.append(entry.with(mask: entry.mask))
            } else if isReplaced || verdict == .gone || entry.doubt == .missing || plane.isFlat(in: box) {
                outcome.hasChanged = true
                remember(entry.line.text)
            } else {
                kept.append(entry.with(mask: entry.mask, doubt: .missing))
                outcome.doubtful.append(box)
            }
        }
        if !added.isEmpty { outcome.hasChanged = true }
        entries = outside + kept + added
        return outcome
    }

    private mutating func remember(_ text: String) {
        recent.removeAll { $0 == text }
        recent.append(text)
        if recent.count > Self.remembered { recent.removeFirst() }
    }

    /// Fills in what was left out while a line might still have turned out to be a known one.
    mutating func complete(_ change: (inout TextLine) -> Void) {
        for index in entries.indices { change(&entries[index].line) }
    }

    // MARK: - Comparing

    private static func length(_ lines: [TextLine]) -> CGFloat { lines.reduce(0) { $0 + max($1.box.width, $1.box.height) } }

    /// How far the lines may have moved, the most likely distance first. Only guesses: the letters' shapes decide.
    /// The same words count most, but every one of them can be misread, so that places count a little as well.
    private static func steps(from old: [TextLine], to new: [TextLine]) -> [(CGFloat, CGFloat)] {
        var found: [(x: CGFloat, y: CGFloat, weight: Int)] = []
        for before in old {
            for now in new {
                let x = now.box.minX - before.box.minX, y = now.box.midY - before.box.midY
                let weight =
                    switch TextLikeness.of(before.text, now.text) {
                    case .same: 2 * now.text.count
                    case .close: now.text.count
                    case .otherNumbers, .different: abs(x) < 6 ? 1 : 0
                    }
                guard weight > 0, abs(x) >= 6 || abs(y) >= 6 else { continue }
                if let index = found.firstIndex(where: { abs($0.x - x) < 6 && abs($0.y - y) < 6 }) {
                    found[index].weight += weight
                } else {
                    found.append((x, y, weight))
                }
            }
        }
        return found.sorted { $0.weight > $1.weight }.prefix(8).map { ($0.x, $0.y) }
    }

    /// Both readings hold the same line, although a letter may have come out differently.
    private static func isSame(_ entry: Entry, _ line: TextLine, _ plane: LumaPlane) -> Bool {
        guard entry.line.isVertical == line.isVertical else { return false }
        switch TextLikeness.of(entry.line.text, line.text) {
        case .same: return true
        // It moved, so its letters can't be compared in place. Boxes are off by a few pixels.
        // A box that is longer holds more than those letters.
        case .close:
            let isLonger = max(line.box.width, line.box.height) - max(entry.line.box.width, entry.line.box.height) > min(line.box.width, line.box.height)
            return !entry.wasCut && !isLonger && entry.mask?.matches(plane, at: line.box.origin, reach: 5) == true
        case .otherNumbers, .different: return false
        }
    }

    /// More than the few pixels that the boxes of two lines below each other can share.
    private static func isOver(_ a: CGRect, _ b: CGRect) -> Bool { a.intersection(b).area > 0.25 * min(a.area, b.area) }

    /// One line made of these, if they lie side by side where `line` is and say about the same together.
    private static func joined(_ pieces: [TextLine], like line: TextLine) -> TextLine? {
        let sorted = pieces.sorted { line.isVertical ? $0.box.minY < $1.box.minY : $0.box.minX < $1.box.minX }
        let box = sorted.dropFirst().reduce(sorted[0].box) { $0.union($1.box) }
        let text = sorted.map(\.text).joined(separator: " ")
        switch TextLikeness.of(text, line.text) {
        case .same, .close: break
        case .otherNumbers, .different: return nil
        }
        guard isInPlace(box, line.box) else { return nil }
        return TextLine(
            text: text, box: box, confidence: sorted[0].confidence, languageHint: sorted[0].languageHint, isVertical: line.isVertical,
            colors: sorted[0].colors)
    }

    private static func isAtEdge(_ box: CGRect, of plane: LumaPlane) -> Bool {
        box.minX < 1.5 || box.minY < 1.5 || box.maxX > CGFloat(plane.width) - 1.5 || box.maxY > CGFloat(plane.height) - 1.5
    }

    /// The same place for a reader whose boxes are never quite the same.
    private static func isInPlace(_ old: CGRect, _ new: CGRect) -> Bool {
        let height = min(old.height, old.width)
        return abs(old.midY - new.midY) < height * 0.35 && abs(old.minX - new.minX) < height * 0.6
            && abs(old.maxX - new.maxX) < height * 0.9
    }

    /// True when `fresh`, all read over lines whose letters are still there, holds nothing new: no other number,
    /// and no text beyond those lines.
    private static func isExplained(_ fresh: [TextLine], by steady: [TextLine]) -> Bool {
        fresh.allSatisfy { line in
            let under = steady.filter { isOver($0.box, line.box) }.sorted { $0.box.minX < $1.box.minX }
            guard let first = under.first else { return false }
            let height = min(first.box.width, first.box.height)
            let covered = under.dropFirst().reduce(first.box) { $0.union($1.box) }.insetBy(dx: -height * 0.6, dy: -height * 0.6)
            guard covered.encloses(line.box) else { return false }
            // Part of a line has part of its numbers.
            let known = under.flatMap { TextLikeness.numbers(in: $0.text) }
            return TextLikeness.numbers(in: line.text).allSatisfy(known.contains)
        }
    }

    /// A line half above the edge of the area, as in a chat that scrolls, is read as nonsense.
    private static func withoutCutLines(_ lines: [TextLine], in bounds: CGRect) -> [TextLine] {
        let heights = lines.map(\.box.height).sorted()
        guard lines.count > 1 else { return lines }
        let usual = heights[heights.count / 2]
        return lines.filter { line in
            line.isVertical || line.box.height >= usual * 0.8 || (line.box.minY > 1.5 && line.box.maxY < bounds.maxY - 1.5)
        }
    }
}

extension TextLine {
    func with(text: String) -> TextLine {
        TextLine(
            text: text, box: box, confidence: confidence, languageHint: languageHint, isVertical: isVertical,
            continuesOnNextLine: continuesOnNextLine, colors: colors, appearance: appearance)
    }

    /// The same line in a picture that this one's picture was cut out of.
    func shifted(by offset: CGPoint) -> TextLine {
        TextLine(
            text: text, box: box.offsetBy(dx: offset.x, dy: offset.y), confidence: confidence, languageHint: languageHint,
            isVertical: isVertical, continuesOnNextLine: continuesOnNextLine, colors: colors,
            appearance: appearance.map {
                TextAppearance(
                    strokeWidth: $0.strokeWidth, plain: $0.plain.offsetBy(dx: offset.x, dy: offset.y), isOnPlate: $0.isOnPlate)
            })
    }
}

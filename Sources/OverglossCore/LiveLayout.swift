import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Lays out live mode's translations so that what is on the screen stays exactly as it is.
public struct LiveLayout {
    public enum Change: Sendable, Equatable {
        /// New, or drawn again.
        case draw(PlannedBlock)
        /// The same picture in another place.
        case move(PlannedBlock)
        case remove(Int)
    }

    private let layout: OverlayLayout
    public private(set) var plan: [PlannedBlock] = []
    /// Where each original was when its translation was drawn, in points.
    private var homes: [Int: CGRect] = [:]
    /// Where the last blocks were, the ones before them too: one subtitle alone doesn't tell that it is centred.
    private var places: [Place] = []
    private var scene = 0

    private struct Place {
        let id: Int
        let box: CGRect
        let fontSize: CGFloat
    }

    /// Start value.
    private static let remembered = 12

    public init(measurer: any TextMeasuring, rules: LayoutPlanner.Rules = .init()) {
        layout = OverlayLayout(measurer: measurer, rules: rules)
    }

    /// What has to be done to show `snapshot`. `canvas` is the whole display.
    public mutating func update(_ snapshot: LiveSnapshot, canvas: CGRect) -> [Change] {
        guard let placement = snapshot.placement else {
            defer { (plan, homes, places) = ([], [:], []) }
            return plan.map { .remove($0.id) }
        }
        // Where the text of another window was says nothing about this one.
        if snapshot.scene != scene { (scene, places) = (snapshot.scene, []) }
        let states = snapshot.blocks, scale = placement.display.scale
        let boxes = Dictionary(states.map { ($0.id, placement.local($0.block.box)) }, uniquingKeysWith: { first, _ in first })
        // Everything goes along with its original, by whole pixels.
        var kept: [Int: PlannedBlock] = [:]
        for block in plan {
            guard let home = homes[block.id], let box = boxes[block.id] else { continue }
            func step(_ distance: CGFloat) -> CGFloat { (distance * scale).rounded() / scale }
            let moved = block.moved(dx: step(box.minX - home.minX), dy: step(box.minY - home.minY))
            if canvas.encloses(moved.frame), !kept.values.contains(where: { $0.frame.overlaps(moved.frame) }) {
                kept[block.id] = moved
            }
        }
        let area = placement.local(CGRect(origin: .zero, size: snapshot.size))
        let next = layout.plan(
            states, placement: placement, canvas: canvas, area: area, keeping: plan.compactMap { kept[$0.id] },
            centred: centred(states.filter { homes[$0.id] == nil }.map { OverlayLayout.original($0.block, placement, measurer: layout.measurer) }, in: area)
        ).map { block in
            // Labels that belong together share the size of the smallest. Here a new one must not redraw the others.
            guard let before = kept[block.id], before.frame == block.frame, before.fullText == block.fullText else { return block }
            return before
        }

        let shown = Dictionary(plan.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changes: [Change] = []
        for block in next {
            guard let before = shown[block.id] else {
                changes.append(.draw(block))
                continue
            }
            if before == block { continue }
            let isMove = before.moved(dx: block.frame.minX - before.frame.minX, dy: block.frame.minY - before.frame.minY) == block
            changes.append(isMove ? .move(block) : .draw(block))
        }
        let ids = Set(next.map(\.id))
        changes += plan.filter { !ids.contains($0.id) }.map { .remove($0.id) }
        for block in next where shown[block.id] != block { homes[block.id] = boxes[block.id] }
        homes = homes.filter { ids.contains($0.key) }
        plan = next
        return changes
    }

    /// Which of `originals` are centred, as subtitles are. Then their translations are too, and grow to both sides.
    private mutating func centred(_ originals: [LayoutPlanner.Original], in area: CGRect) -> Set<Int> {
        for original in originals where !original.isVertical {
            places.removeAll { $0.id == original.id }
            places.append(Place(id: original.id, box: original.box, fontSize: original.fontSize))
        }
        places.removeFirst(max(0, places.count - Self.remembered))
        return Set(originals.filter { isCentred($0, in: area) }.map(\.id))
    }

    private func isCentred(_ original: LayoutPlanner.Original, in area: CGRect) -> Bool {
        typealias Rules = LayoutFamilies.Rules
        let box = original.box, size = original.fontSize
        // Two people talking have a line each, and both start at the left.
        let middles = original.lines.map(\.midX)
        if original.isVertical || (middles.max() ?? 0) - (middles.min() ?? 0) > size * Rules.sameMiddle { return false }
        var sameMiddle = 0, sameEdge = 0
        for other in places where other.id != original.id && abs(other.box.width - box.width) > size * Rules.differentEdge * 2 {
            let limit = max(size, other.fontSize)
            if abs(other.box.midX - box.midX) < limit * Rules.sameMiddle { sameMiddle += 1 }
            if min(abs(other.box.minX - box.minX), abs(other.box.maxX - box.maxX)) < limit * Rules.sameEdge { sameEdge += 1 }
        }
        if sameMiddle + sameEdge > 0 { return sameMiddle > sameEdge }
        // The first one. An area drawn by hand is never exact.
        return abs(box.midX - area.midX) < max(size * Rules.sameEdge, area.width * 0.02) && box.minX - area.minX > size * 2
    }
}

extension PlannedBlock {
    func moved(dx: CGFloat, dy: CGFloat) -> PlannedBlock {
        PlannedBlock(
            id: id, frame: frame.offsetBy(dx: dx, dy: dy), text: text, fullText: fullText, style: style, direction: direction,
            alignment: alignment, lineSpacing: lineSpacing, startsAtTop: startsAtTop, colors: colors, isCut: isCut)
    }
}

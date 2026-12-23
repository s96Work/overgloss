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

    public init(measurer: any TextMeasuring, rules: LayoutPlanner.Rules = .init()) {
        layout = OverlayLayout(measurer: measurer, rules: rules)
    }

    /// What has to be done to show `snapshot`. `canvas` is the whole display.
    public mutating func update(_ snapshot: LiveSnapshot, canvas: CGRect) -> [Change] {
        guard let placement = snapshot.placement else {
            defer { (plan, homes) = ([], [:]) }
            return plan.map { .remove($0.id) }
        }
        let states = snapshot.blocks, scale = placement.display.scale
        let boxes = Dictionary(states.map { ($0.id, placement.local($0.block.box)) }, uniquingKeysWith: { first, _ in first })
        // Everything goes along with its original, by whole pixels.
        var kept: [Int: PlannedBlock] = [:]
        for block in plan {
            guard let home = homes[block.id], let box = boxes[block.id] else { continue }
            func step(_ distance: CGFloat) -> CGFloat { (distance * scale).rounded() / scale }
            let moved = block.moved(dx: step(box.minX - home.minX), dy: step(box.minY - home.minY))
            if canvas.contains(moved.frame), !kept.values.contains(where: { $0.frame.overlaps(moved.frame) }) {
                kept[block.id] = moved
            }
        }
        let next = layout.plan(
            states, placement: placement, canvas: canvas, area: placement.local(CGRect(origin: .zero, size: snapshot.size)),
            keeping: plan.compactMap { kept[$0.id] }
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
}

extension PlannedBlock {
    func moved(dx: CGFloat, dy: CGFloat) -> PlannedBlock {
        PlannedBlock(
            id: id, frame: frame.offsetBy(dx: dx, dy: dy), text: text, fullText: fullText, style: style, direction: direction,
            alignment: alignment, lineSpacing: lineSpacing, startsAtTop: startsAtTop, colors: colors, isCut: isCut)
    }
}

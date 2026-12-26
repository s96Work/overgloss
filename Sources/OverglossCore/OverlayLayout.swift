import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Lays out one picture of a job. The overlay draws the result as it is.
public struct OverlayLayout {
    private let planner: LayoutPlanner
    let measurer: any TextMeasuring

    public init(measurer: any TextMeasuring, rules: LayoutPlanner.Rules = .init()) {
        planner = LayoutPlanner(measurer: measurer, rules: rules)
        self.measurer = measurer
    }

    /// `states` are the blocks of this picture. The result is in points from the display's top left corner.
    /// Those in `centred` are known to be centred, although this one picture can't tell.
    public func plan(
        _ states: [BlockState], placement: ImagePlacement, canvas: CGRect, area: CGRect?, keeping previous: [PlannedBlock] = [],
        centred: Set<Int> = []
    ) -> [PlannedBlock] {
        let items = states.compactMap { state in
            state.translation.map { LayoutPlanner.Item(id: state.id, text: $0) }
        }
        return planner.plan(
            items, originals: states.map { Self.original($0.block, placement, measurer: measurer) }, canvas: canvas, area: area,
            keeping: previous, centred: centred)
    }

    /// `measurer` knows how wide letters are in scripts where they join or stack.
    public static func original(
        _ block: TextBlock, _ placement: ImagePlacement, measurer: (any TextMeasuring)? = nil
    ) -> LayoutPlanner.Original {
        let scale = placement.display.scale, fontSize = block.fontSize(measurer)
        return LayoutPlanner.Original(
            id: block.id, box: placement.local(block.box), lineHeight: block.lineHeight / scale,
            fontSize: fontSize / scale, lines: block.lines.map { placement.local($0.box) },
            isBold: block.isBold(fontSize: fontSize), isVertical: block.isVertical, plain: block.plain.map(placement.local),
            isOnPlate: block.lines.count == 1 && block.lines[0].appearance?.isOnPlate == true,
            isRightToLeft: WritingDirection(of: block.text) == .rightToLeft, colors: block.colors)
    }
}

extension TextBlock {
    /// Long lines say more about the font than short ones.
    private var longestLine: TextLine? { measurable.max { $0.text.count < $1.text.count } }

    /// Without the lines that hold "……", if there are others. Nobody knows how wide dots are, and the reader returns any
    /// number of them.
    private var measurable: [TextLine] {
        let clear = lines.filter { line in !["…", "⋯", "‥", "・・", "··", "••"].contains { line.text.contains($0) } }
        return clear.isEmpty ? lines : clear
    }

    /// The size the text was probably drawn in, in the picture's pixels.
    func fontSize(_ measurer: (any TextMeasuring)? = nil) -> CGFloat {
        guard let longest = longestLine else { return lineHeight }
        // Short lines say little. Of the others the middle one, since a box can be cut off.
        let sizes = measurable.filter { $0.text.count * 2 >= longest.text.count }
            .map { FontEstimate.size(of: $0.text, box: $0.box, isVertical: $0.isVertical, measurer: measurer) }.sorted()
        return sizes[sizes.count / 2]
    }

    func isBold(fontSize: CGFloat) -> Bool {
        guard let line = longestLine, let stroke = line.appearance?.strokeWidth else { return false }
        let isLightOnDark = line.colors.map { $0.text.luminance > $0.background.luminance } ?? false
        return FontEstimate.isBold(strokeWidth: stroke, fontSize: fontSize, text: line.text, isLightOnDark: isLightOnDark)
    }

    /// The box, extended to where every line still has plain background beside it.
    var plain: CGRect? {
        let areas = lines.compactMap { $0.appearance?.plain }
        guard areas.count == lines.count, let first = areas.first, let last = areas.last else { return nil }
        var left = first.minX, right = first.maxX, top = first.minY, bottom = last.maxY
        if isVertical {
            left = last.minX
            top = areas.map(\.minY).max() ?? top
            bottom = areas.map(\.maxY).min() ?? bottom
        } else {
            left = areas.map(\.minX).max() ?? left
            right = areas.map(\.maxX).min() ?? right
        }
        return CGRect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top)).union(box)
    }
}

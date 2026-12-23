import SwiftUI

/// The look of everything that floats over the screen: toolbar, side panel and hints.
struct FloatingBackground<S: InsettableShape>: ViewModifier {
    let shape: S
    /// Glass has to be drawn again whenever something is captured, so live mode's badge does without.
    var isPlain = false
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background(isOpaque || isPlain ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial), in: shape)
            .overlay(
                shape.strokeBorder(
                    contrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.separator),
                    lineWidth: contrast == .increased ? 1.5 : 1))
    }
}

extension View {
    func floating(_ shape: some InsettableShape, isPlain: Bool = false) -> some View {
        modifier(FloatingBackground(shape: shape, isPlain: isPlain))
    }
}

/// Rows below each other, all as wide as the widest, so that a row can push its last button to the edge.
struct EqualRows: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        // Asked again with the width: only then does a text that wraps say how many lines it has.
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in subviews {
            let height = row.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
            row.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height + spacing
        }
    }
}

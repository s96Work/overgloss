import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// What a line looks like, beyond its colours: how thick its strokes are and how much plain
/// background there is around it.
public struct TextAppearance: Sendable, Equatable {
    /// In the picture's pixels. Nil when there was too little ink to tell.
    public let strokeWidth: CGFloat?
    /// The text's box, extended on each side to where the background stops being plain. In the picture's pixels.
    public let plain: CGRect
    /// The plain area ends in a straight edge on all four sides: a button, a tag or a field.
    public let isOnPlate: Bool

    public init(strokeWidth: CGFloat?, plain: CGRect, isOnPlate: Bool = false) {
        self.strokeWidth = strokeWidth
        self.plain = plain
        self.isOnPlate = isOnPlate
    }
}

/// Reads the appearance of a line off the picture.
public enum AppearanceReader {
    /// All start values.
    enum Rules {
        /// A pixel further from the background than this is something else.
        static let tolerance = 0.06
        /// How far a button's edge may be from its text, in line heights.
        static let plateReach = CGSize(width: 14, height: 3)
        /// How far plain background is looked for at all.
        static let farReach = CGSize(width: 60, height: 12)
        /// Share of a row or column that has to change at once for a straight edge.
        static let straightShare = 0.92
    }

    /// `box` is the text's box in the picture's pixels.
    public static func read(
        _ box: CGRect, isVertical: Bool = false, colors: TextColors, in source: any PixelSource
    ) -> TextAppearance {
        let lineHeight = isVertical ? box.width : box.height
        var plain = box, isOnPlate = true
        for side in Side.allCases {
            let edge = edge(of: box, side, lineHeight, colors.background, source)
            plain = side.extend(plain, by: edge.distance)
            if !edge.isStraight { isOnPlate = false }
        }
        return TextAppearance(
            strokeWidth: strokeWidth(in: box, lineHeight, colors, source), plain: plain, isOnPlate: isOnPlate)
    }

    // MARK: - Plain background

    private enum Side: CaseIterable {
        case left, right, top, bottom

        var isHorizontal: Bool { self == .left || self == .right }

        func extend(_ rect: CGRect, by distance: CGFloat) -> CGRect {
            switch self {
            case .left: CGRect(x: rect.minX - distance, y: rect.minY, width: rect.width + distance, height: rect.height)
            case .right: CGRect(x: rect.minX, y: rect.minY, width: rect.width + distance, height: rect.height)
            case .top: CGRect(x: rect.minX, y: rect.minY - distance, width: rect.width, height: rect.height + distance)
            case .bottom: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + distance)
            }
        }

        /// The strip next to `box`, as long as `reach`.
        func strip(_ box: CGRect, _ reach: CGFloat) -> CGRect {
            switch self {
            case .left: CGRect(x: box.minX - reach, y: box.minY, width: reach, height: box.height)
            case .right: CGRect(x: box.maxX, y: box.minY, width: reach, height: box.height)
            case .top: CGRect(x: box.minX, y: box.minY - reach, width: box.width, height: reach)
            case .bottom: CGRect(x: box.minX, y: box.maxY, width: box.width, height: reach)
            }
        }
    }

    /// Where the plain background ends on one side.
    private static func edge(
        of box: CGRect, _ side: Side, _ lineHeight: CGFloat, _ background: PixelColor, _ source: any PixelSource
    ) -> (distance: CGFloat, isStraight: Bool) {
        let near = side.isHorizontal ? Rules.plateReach.width : Rules.plateReach.height
        if let found = scan(box, side, near * lineHeight, 640, lineHeight, background, source) { return found }
        let far = (side.isHorizontal ? Rules.farReach.width : Rules.farReach.height) * lineHeight
        if let found = scan(box, side, far, 480, lineHeight, background, source) { return (found.distance, false) }
        let strip = side.strip(box, far).intersection(CGRect(origin: .zero, size: source.size))
        return (strip.isNull ? 0 : side.isHorizontal ? strip.width : strip.height, false)
    }

    /// Nil when the whole strip is plain.
    private static func scan(
        _ box: CGRect, _ side: Side, _ reach: CGFloat, _ maxSide: Int, _ lineHeight: CGFloat,
        _ background: PixelColor, _ source: any PixelSource
    ) -> (distance: CGFloat, isStraight: Bool)? {
        let bounds = CGRect(origin: .zero, size: source.size)
        // A line that touches the box from above or below, such as a ruler's edge, isn't beside the text.
        let row = side.isHorizontal ? box.insetBy(dx: 0, dy: box.height * 0.15) : box
        let strip = side.strip(row, reach).intersection(bounds)
        guard !strip.isNull, strip.width >= 1, strip.height >= 1, let patch = source.patch(in: strip, maxSide: maxSide)
        else { return (0, false) }
        let length = side.isHorizontal ? patch.width : patch.height
        let across = side.isHorizontal ? patch.height : patch.width
        let scale = (side.isHorizontal ? strip.width : strip.height) / CGFloat(length)

        /// Share of the pixels at `step` away from the text that differ from the background.
        func changed(_ step: Int) -> Double {
            var count = 0
            for position in 0..<across {
                let color =
                    switch side {
                    case .left: patch[length - 1 - step, position]
                    case .right: patch[step, position]
                    case .top: patch[position, length - 1 - step]
                    case .bottom: patch[position, step]
                    }
                if color.distance(to: background) > Rules.tolerance { count += 1 }
            }
            return Double(count) / Double(across)
        }
        // OCR boxes can cut off the edge of a letter, so the first pixels don't count.
        let start = Int((max(1, lineHeight * 0.12) / scale).rounded(.up))
        guard start < length, let stop = (start..<length).first(where: { changed($0) > 0 }) else { return nil }
        // The ends of a pill are round, so the change may take a few pixels to reach every row.
        let slack = max(3, Int((lineHeight * 0.4 / scale).rounded(.up)))
        let isStraight = (stop..<min(length, stop + slack)).contains { changed($0) >= Rules.straightShare }
        return (CGFloat(stop) * scale, isStraight)
    }

    // MARK: - Strokes

    /// Twice the inked area divided by the length of its outline. That is the width of a long stroke,
    /// and blurred edges don't change it.
    private static func strokeWidth(
        in box: CGRect, _ lineHeight: CGFloat, _ colors: TextColors, _ source: any PixelSource
    ) -> CGFloat? {
        // A piece from the middle is enough, and stays at full size.
        let piece = max(200, lineHeight * 8)
        let area = box.insetBy(dx: max(0, box.width - piece) / 2, dy: max(0, box.height - piece) / 2)
            .insetBy(dx: -1, dy: -1).integral.intersection(CGRect(origin: .zero, size: source.size))
        // Whole pixels at full size: any resampling blurs normal text into bold text.
        let size = Int(max(area.width, area.height).rounded(.up))
        guard !area.isNull, size > 1, let patch = source.patch(in: area, maxSide: size) else { return nil }
        let contrast = colors.text.distance(to: colors.background)
        guard contrast > 0.15 else { return nil }
        let ink = patch.colors.map { min(1, max(0, ($0.distance(to: colors.background) / contrast - 0.08) / 0.92)) }
        var filled = 0.0, outline = 0.0
        for y in 0..<(patch.height - 1) {
            for x in 0..<(patch.width - 1) {
                let here = ink[y * patch.width + x]
                let right = ink[y * patch.width + x + 1] - here, down = ink[(y + 1) * patch.width + x] - here
                filled += here
                outline += (right * right + down * down).squareRoot()
            }
        }
        guard filled > 8, outline > 4 else { return nil }
        return CGFloat(2 * filled / outline) * area.width / CGFloat(patch.width)
    }
}

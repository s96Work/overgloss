import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// One display: where it sits among the others, and how many pixels a point has.
///
/// macOS places displays in points with the origin at the bottom left of the main display.
/// Images count pixels from the top left. `convert` is the only place that turns one into the other.
public struct DisplayGeometry: Sendable, Equatable, Identifiable {
    public let id: UInt32
    /// In global points, origin bottom left. Can have negative coordinates.
    public let frame: CGRect
    /// Pixels per point.
    public let scale: CGFloat

    public init(id: UInt32, frame: CGRect, scale: CGFloat) {
        self.id = id
        self.frame = frame
        self.scale = scale > 0 ? scale : 1
    }

    public var pixelSize: CGSize {
        CGSize(width: frame.width * scale, height: frame.height * scale)
    }

    private enum Direction { case toPixels, toGlobal }

    private func convert(_ rect: CGRect, _ direction: Direction) -> CGRect {
        switch direction {
        case .toPixels:
            CGRect(
                x: (rect.minX - frame.minX) * scale,
                y: (frame.maxY - rect.maxY) * scale,
                width: rect.width * scale,
                height: rect.height * scale)
        case .toGlobal:
            CGRect(
                x: rect.minX / scale + frame.minX,
                y: frame.maxY - rect.maxY / scale,
                width: rect.width / scale,
                height: rect.height / scale)
        }
    }

    /// Global points (origin bottom left) to this display's pixels (origin top left).
    public func pixels(fromGlobal rect: CGRect) -> CGRect { convert(rect.standardized, .toPixels) }

    /// This display's pixels to global points.
    public func global(fromPixels rect: CGRect) -> CGRect { convert(rect.standardized, .toGlobal) }

    public func pixel(fromGlobal point: CGPoint) -> CGPoint {
        convert(CGRect(origin: point, size: .zero), .toPixels).origin
    }

    public func global(fromPixel point: CGPoint) -> CGPoint {
        convert(CGRect(origin: point, size: .zero), .toGlobal).origin
    }

    /// This display's pixels to points counted from its own top left corner, as views use.
    public func local(fromPixels rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX / scale, y: rect.minY / scale,
            width: rect.width / scale, height: rect.height / scale)
    }
}

/// The part of one display that a selection covers.
public struct DisplayRegion: Sendable, Equatable {
    public let display: DisplayGeometry
    /// Whole pixels, origin top left, inside the display.
    public let pixels: CGRect

    public init(display: DisplayGeometry, pixels: CGRect) {
        self.display = display
        self.pixels = pixels
    }
}

public enum SelectionPlanner {
    /// Selections smaller than this on either side are treated as a stray click.
    public static let minimumSide: CGFloat = 4

    /// Splits a selection, in global points, into one region per display it touches.
    public static func regions(for selection: CGRect, on displays: [DisplayGeometry]) -> [DisplayRegion] {
        displays.compactMap { display in
            let part = selection.standardized.intersection(display.frame)
            guard !part.isNull, part.width >= minimumSide, part.height >= minimumSide else { return nil }
            let bounds = CGRect(origin: .zero, size: display.pixelSize)
            let pixels = display.pixels(fromGlobal: part).roundedOut().intersection(bounds)
            guard !pixels.isNull, !pixels.isEmpty else { return nil }
            return DisplayRegion(display: display, pixels: pixels)
        }
    }
}

extension CGRect {
    /// The smallest whole-number rectangle that contains this one, ignoring rounding noise.
    func roundedOut() -> CGRect {
        let noise: CGFloat = 0.001
        let left = (minX + noise).rounded(.down), top = (minY + noise).rounded(.down)
        let right = (maxX - noise).rounded(.up), bottom = (maxY - noise).rounded(.up)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    var area: CGFloat { isNull ? 0 : width * height }

    /// True when the two share more than an edge.
    func overlaps(_ other: CGRect) -> Bool {
        let shared = intersection(other)
        return !shared.isNull && shared.width > 0.01 && shared.height > 0.01
    }
}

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

    /// The strip the Dock keeps free, in pixels from the top left. `visible` is what macOS leaves to windows, in
    /// global points. Nil when the Dock is hidden, which still takes a few points, or on another display.
    public func dock(visible: CGRect) -> CGRect? {
        let left = visible.minX - frame.minX, right = frame.maxX - visible.maxX, bottom = visible.minY - frame.minY
        let strip =
            if bottom >= 20 {
                CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: bottom)
            } else if left >= 20 {
                CGRect(x: frame.minX, y: frame.minY, width: left, height: visible.maxY - frame.minY)
            } else if right >= 20 {
                CGRect(x: visible.maxX, y: frame.minY, width: right, height: visible.maxY - frame.minY)
            } else {
                CGRect.null
            }
        return strip.isNull ? nil : convert(strip, .toPixels)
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

/// Where the last translated area was. A place only, never what was in it, and only in memory.
public struct LastArea: Sendable, Equatable {
    private let area: CGRect
    /// The displays it touched, as they were.
    private let displays: [DisplayGeometry]

    /// Nil when nothing of it is on a display.
    public init?(_ area: CGRect, on displays: [DisplayGeometry]) {
        let regions = SelectionPlanner.regions(for: area, on: displays)
        guard !regions.isEmpty else { return nil }
        self.area = area
        self.displays = regions.map(\.display)
    }

    public var isWholeDisplay: Bool { displays.count == 1 && displays[0].frame == area }

    /// The same place now. Nil when one of its displays went or changed, because nobody knows what is there then.
    public func regions(on current: [DisplayGeometry]) -> [DisplayRegion]? {
        guard displays.allSatisfy(current.contains) else { return nil }
        return SelectionPlanner.regions(for: area, on: current.filter(displays.contains))
    }

    /// The same place cut out of new pictures of the displays. A whole display isn't cut: only its own picture knows
    /// where the Dock is, which nobody asked for.
    public func parts(of shots: [CapturedImage]) -> [CapturedImage]? {
        regions(on: shots.map(\.placement.display))?.compactMap { region in
            let shot = shots.first { $0.placement.display == region.display }
            return isWholeDisplay ? shot : shot?.cropped(to: region.pixels)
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

    /// They share at least half of the lower one's height, and some of their width.
    func isInSameRow(as other: CGRect) -> Bool {
        let shared = intersection(other)
        return !shared.isNull && shared.width > 1 && shared.height >= 0.5 * min(height, other.height)
    }

    /// True when the two share more than an edge.
    func overlaps(_ other: CGRect) -> Bool {
        let shared = intersection(other)
        return !shared.isNull && shared.width > 0.01 && shared.height > 0.01
    }
}

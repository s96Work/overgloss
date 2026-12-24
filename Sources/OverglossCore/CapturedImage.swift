import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A small piece of a picture, as plain colour values.
public struct PixelPatch: Sendable, Equatable {
    public let width: Int
    public let height: Int
    /// Row by row from the top left.
    public let colors: [PixelColor]

    public init(width: Int, height: Int, colors: [PixelColor]) {
        precondition(colors.count == width * height, "a patch needs one colour per pixel")
        self.width = width
        self.height = height
        self.colors = colors
    }

    public subscript(x: Int, y: Int) -> PixelColor { colors[y * width + x] }
}

/// The pixels of a capture. The macOS adapter wraps a `CGImage`; tests use plain colours.
public protocol PixelSource: Sendable {
    /// In pixels.
    var size: CGSize { get }
    /// The pixels of `rect`, shrunk so that neither side is longer than `maxSide`.
    func patch(in rect: CGRect, maxSide: Int) -> PixelPatch?
    func cropped(to rect: CGRect) -> (any PixelSource)?
    /// The whole picture in shades of grey, at full size.
    func gray() -> GrayImage?
}

extension PixelSource {
    public func gray() -> GrayImage? {
        patch(in: CGRect(origin: .zero, size: size), maxSide: Int(max(size.width, size.height))).map(GrayImage.init)
    }
}

/// Where a captured picture came from on the screen.
public struct ImagePlacement: Sendable, Equatable {
    public let display: DisplayGeometry
    /// The top left pixel of the picture on that display.
    public let origin: CGPoint

    public init(display: DisplayGeometry, origin: CGPoint = .zero) {
        self.display = display
        self.origin = origin
    }

    /// A box in the picture's pixels, as points from the display's top left corner.
    public func local(_ box: CGRect) -> CGRect {
        display.local(fromPixels: box.offsetBy(dx: origin.x, dy: origin.y))
    }
}

/// One picture to read. Held in memory only.
public struct CapturedImage: Sendable {
    public let source: any PixelSource
    public let placement: ImagePlacement
    /// The windows on the picture and whose they are, front first. Empty when nobody knows.
    public let windows: [AppArea]
    /// Only the cloud guard looks at these: windows that say nothing about where text belongs, but may have some in the
    /// picture. Sheets over a whole display, widgets on the desktop, and what came or moved while the picture was taken.
    public let others: [AppArea]
    /// Where the Dock is, in pixels, on a picture of a whole display. Nobody asked for the letters on its
    /// icons. Somebody who drags over it did, so a part of the picture doesn't have this.
    public let dock: CGRect?

    public init(source: any PixelSource, placement: ImagePlacement, windows: [AppArea] = [], others: [AppArea] = [], dock: CGRect? = nil) {
        self.source = source
        self.placement = placement
        self.windows = windows
        self.others = others
        self.dock = dock
    }

    /// On the Dock, and not on a window: next to the Dock, and over it in full screen, there can be windows.
    func isOnDock(_ box: CGRect) -> Bool {
        let middle = CGPoint(x: box.midX, y: box.midY)
        return dock?.contains(middle) == true && !windows.contains { $0.frame.contains(middle) }
    }

    public var size: CGSize { source.size }

    /// The part inside `pixels`, still knowing where it was on the screen.
    public func cropped(to pixels: CGRect) -> CapturedImage? {
        guard let part = source.cropped(to: pixels) else { return nil }
        let origin = CGPoint(x: placement.origin.x + pixels.minX, y: placement.origin.y + pixels.minY)
        func moved(_ areas: [AppArea]) -> [AppArea] {
            areas.map { AppArea(frame: $0.frame.offsetBy(dx: -pixels.minX, dy: -pixels.minY), app: $0.app, isSystem: $0.isSystem, id: $0.id) }
        }
        return CapturedImage(
            source: part, placement: ImagePlacement(display: placement.display, origin: origin), windows: moved(windows), others: moved(others))
    }

    /// Protected video and similar content is captured as solid black.
    public var isSolidBlack: Bool {
        guard let patch = source.patch(in: CGRect(origin: .zero, size: size), maxSide: 64) else {
            return false
        }
        return patch.colors.allSatisfy { max($0.red, $0.green, $0.blue) < 0.012 }
    }
}

/// What to capture.
public enum CaptureTarget: Sendable, Equatable {
    case allDisplays
    case display(UInt32)
    /// The window alone, also where others cover it.
    case window(ScreenWindow)
}

public protocol ScreenCapturing: Sendable {
    /// One picture per display, at the display's native pixels.
    func snapshot(_ target: CaptureTarget) async throws -> [CapturedImage]
}

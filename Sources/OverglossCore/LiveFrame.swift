import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// How bright every pixel of a picture is, from 0 to 255. Enough to see what changed, and a quarter of the size.
public struct LumaPlane: Sendable, Equatable {
    public let width: Int
    public let height: Int
    /// Row by row from the top left.
    public private(set) var bytes: [UInt8]

    public init(width: Int, height: Int, bytes: [UInt8]) {
        precondition(bytes.count == width * height, "a plane needs one byte per pixel")
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    /// Reads the pixels of a frame: four bytes each, blue first. `bytesPerRow` can be more than the picture needs.
    public init?(bgra: UnsafeRawBufferPointer, width: Int, height: Int, bytesPerRow: Int) {
        guard width > 0, height > 0, bytesPerRow >= width * 4, bgra.count >= bytesPerRow * (height - 1) + width * 4,
            let start = bgra.baseAddress
        else { return nil }
        self.width = width
        self.height = height
        bytes = [UInt8](unsafeUninitializedCapacity: width * height) { output, count in
            for y in 0..<height {
                let row = start.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                let target = y &* width
                for x in 0..<width {
                    output[target &+ x] = Self.luma(row, x)
                }
            }
            count = width * height
        }
    }

    private static func luma(_ row: UnsafePointer<UInt8>, _ x: Int) -> UInt8 {
        let pixel = x &* 4
        let sum = Int(row[pixel]) &* 19 &+ Int(row[pixel &+ 1]) &* 183 &+ Int(row[pixel &+ 2]) &* 54
        return UInt8(truncatingIfNeeded: sum >> 8)
    }

    /// Reads only `rects` of the next frame, which has the same size. False when it looks the same there.
    public mutating func refresh(_ rects: [CGRect], bgra: UnsafeRawBufferPointer, bytesPerRow: Int) -> Bool {
        guard bytesPerRow >= width * 4, bgra.count >= bytesPerRow * (height - 1) + width * 4, let start = bgra.baseAddress
        else { return false }
        var hasChanged = false
        for part in rects.compactMap(pixels) {
            for y in part.y {
                let row = start.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                for x in part.x {
                    let new = Self.luma(row, x)
                    // Writing the same value would copy the whole plane when a frame still holds it.
                    if bytes[y * width + x] != new {
                        bytes[y * width + x] = new
                        hasChanged = true
                    }
                }
            }
        }
        return hasChanged
    }

    static func luma(_ color: PixelColor) -> Int {
        Int((color.red * 54 + color.green * 183 + color.blue * 19) * 255 / 256)
    }

    public var bounds: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

    /// The part of `rect` inside the picture, in whole pixels. Nil when there is none.
    func pixels(_ rect: CGRect) -> (x: Range<Int>, y: Range<Int>)? {
        let part = rect.roundedOut().intersection(bounds)
        guard !part.isNull, part.width >= 1, part.height >= 1 else { return nil }
        return (Int(part.minX)..<Int(part.maxX), Int(part.minY)..<Int(part.maxY))
    }

    /// Nothing but one shade: whatever text was here is gone.
    func isFlat(in rect: CGRect) -> Bool {
        guard let part = pixels(rect) else { return true }
        var low = UInt8.max, high = UInt8.min
        for y in part.y {
            for value in bytes[(y * width + part.x.lowerBound)..<(y * width + part.x.upperBound)] {
                low = min(low, value)
                high = max(high, value)
            }
        }
        return Int(high) - Int(low) < 24
    }

    /// Takes over the pixels of `rect` from a plane of the same size.
    mutating func take(_ rect: CGRect, from other: LumaPlane) {
        guard other.width == width, other.height == height, let part = pixels(rect) else { return }
        for y in part.y {
            let row = (y * width + part.x.lowerBound)..<(y * width + part.x.upperBound)
            bytes.replaceSubrange(row, with: other.bytes[row])
        }
    }
}

extension CGRect {
    /// Like `contains`, which says no when a side is off by a rounding error.
    func encloses(_ other: CGRect) -> Bool {
        let noise: CGFloat = 0.01
        return minX <= other.minX + noise && minY <= other.minY + noise && maxX >= other.maxX - noise && maxY >= other.maxY - noise
    }
}

/// One frame of live mode. Held in memory only, and only the newest one.
public struct LiveFrame: Sendable {
    public let luma: LumaPlane
    /// Whose windows are in the picture, front first. Nil when nobody looked.
    public let windows: [AppArea]?
    /// The picture itself, made when somebody wants to read it. Most frames are never read.
    public let image: @Sendable () -> CapturedImage?

    public init(luma: LumaPlane, windows: [AppArea]? = nil, image: @escaping @Sendable () -> CapturedImage?) {
        self.luma = luma
        self.windows = windows
        self.image = image
    }
}

/// Which frames are worth a look. macOS sends many a second while something moves. Most can wait for the next look, but
/// not when another window came: the translations of the last one lie over it.
public struct FramePace: Sendable {
    private let interval: Duration
    /// Windows elsewhere don't count.
    private let area: CGRect
    private var last: (time: Duration, windows: [AppArea])?
    private var hurriesUntil = Duration.zero
    /// The list of windows can be ahead of the picture, and windows fade and slide. Start value.
    private static let hurry = Duration.seconds(1)

    public init(maxFPS: Int, area: CGRect) {
        interval = .seconds(1) / max(1, maxFPS)
        self.area = area
    }

    /// Zero when the frame has to be looked at now. Otherwise the newest frame is due after this time.
    public mutating func wait(at now: Duration, windows: [AppArea]) -> Duration {
        let windows = AppArea.all(at: area, in: windows)
        if let last {
            if last.windows != windows { hurriesUntil = now + Self.hurry }
            if now >= hurriesUntil, now < last.time + interval { return last.time + interval - now }
        }
        last = (now, windows)
        return .zero
    }
}

/// Delivers pictures of one area for as long as somebody listens.
public protocol FrameStreaming: Sendable {
    /// Our own windows are never in the frames; when that can't be guaranteed, the stream throws. It may send
    /// nothing while nothing changes.
    func frames(of region: DisplayRegion, maxFPS: Int) -> AsyncThrowingStream<LiveFrame, any Error>
}

import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Brightness only, one byte a pixel, row by row from the top left. For finding and reading lines.
public struct GrayImage: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height, "one byte per pixel")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public init(_ patch: PixelPatch) {
        self.init(
            width: patch.width, height: patch.height,
            pixels: patch.colors.map { UInt8(clamping: Int(($0.red * 0.299 + $0.green * 0.587 + $0.blue * 0.114) * 255 + 0.5)) })
    }

    public subscript(x: Int, y: Int) -> UInt8 { pixels[y * width + x] }
    public var size: CGSize { CGSize(width: width, height: height) }

    /// The part of `rect` inside the picture. Nil when nothing is.
    public func cropped(to rect: CGRect) -> GrayImage? {
        let area = rect.integral.intersection(CGRect(origin: .zero, size: size))
        guard !area.isNull, area.width >= 1, area.height >= 1 else { return nil }
        let left = Int(area.minX), columns = Int(area.width)
        var out: [UInt8] = []
        out.reserveCapacity(columns * Int(area.height))
        for y in Int(area.minY)..<Int(area.maxY) { out += pixels[(y * width + left)..<(y * width + left + columns)] }
        return GrayImage(width: columns, height: Int(area.height), pixels: out)
    }

    /// The brightness most of the pixels are close to: the background of a line of text.
    public var background: UInt8 {
        var counts = [Int](repeating: 0, count: 32)
        for pixel in pixels { counts[Int(pixel) >> 3] += 1 }
        let best = counts.indices.max { counts[$0] < counts[$1] } ?? 31
        return UInt8(best * 8 + 4)
    }

    /// Dark text on a light background, using the whole range from black to white. Tesseract reads that best.
    public func normalized() -> GrayImage {
        let background = Int(background)
        // Which side of the background the ink is on.
        var darker = 0, lighter = 0
        for pixel in pixels {
            let difference = Int(pixel) - background
            if difference < -24 { darker -= difference } else if difference > 24 { lighter += difference }
        }
        let isDark = lighter > darker
        var strongest = 40
        for pixel in pixels { strongest = max(strongest, isDark ? Int(pixel) - background : background - Int(pixel)) }
        let table = (0..<256).map { value -> UInt8 in
            let ink = isDark ? value - background : background - value
            return UInt8(clamping: 255 - max(0, ink) * 255 / strongest)
        }
        return GrayImage(width: width, height: height, pixels: pixels.map { table[Int($0)] })
    }

    /// One line of text, ready for a reader: a little space around it, dark on white, and twice the size
    /// unless it is large already. Twice was good for every script; other sizes helped some and harmed others.
    public func line(at box: CGRect) -> GrayImage? {
        guard box.height >= 1, let part = cropped(to: box.insetBy(dx: -4, dy: -4)) else { return nil }
        return part.normalized().scaled(by: min(2, 110 / Double(box.height)), border: 10)
    }

    /// Smoothly resized (Catmull-Rom), with a border in the colour of paper. Expects dark text on white.
    public func scaled(by factor: Double, border: Int = 0) -> GrayImage {
        let innerWidth = max(1, Int((Double(width) * factor).rounded()))
        let innerHeight = max(1, Int((Double(height) * factor).rounded()))
        let columns = Self.weights(from: width, to: innerWidth), rows = Self.weights(from: height, to: innerHeight)
        var middle = [Float](repeating: 0, count: innerWidth * height)
        pixels.withUnsafeBufferPointer { source in
            for y in 0..<height {
                for x in 0..<innerWidth {
                    var sum: Float = 0
                    for (offset, weight) in columns[x].weights.enumerated() {
                        sum += Float(source[y * width + min(max(columns[x].start + offset, 0), width - 1)]) * weight
                    }
                    middle[y * innerWidth + x] = sum
                }
            }
        }
        let fullWidth = innerWidth + 2 * border, fullHeight = innerHeight + 2 * border
        var out = [UInt8](repeating: 255, count: fullWidth * fullHeight)
        for y in 0..<innerHeight {
            for x in 0..<innerWidth {
                var sum: Float = 0
                for (offset, weight) in rows[y].weights.enumerated() {
                    sum += middle[min(max(rows[y].start + offset, 0), height - 1) * innerWidth + x] * weight
                }
                out[(y + border) * fullWidth + x + border] = UInt8(min(255, max(0, sum + 0.5)))
            }
        }
        return GrayImage(width: fullWidth, height: fullHeight, pixels: out)
    }

    private static func weights(from source: Int, to target: Int) -> [(start: Int, weights: [Float])] {
        let step = Double(source) / Double(target)
        let stretch = max(1, step)
        return (0..<target).map { index in
            let center = (Double(index) + 0.5) * step - 0.5
            let first = Int((center - 2 * stretch).rounded(.up)), last = Int((center + 2 * stretch).rounded(.down))
            var weights = (first...last).map { position -> Double in
                let x = abs(Double(position) - center) / stretch
                if x < 1 { return 1.5 * x * x * x - 2.5 * x * x + 1 }
                return x < 2 ? -0.5 * x * x * x + 2.5 * x * x - 4 * x + 2 : 0
            }
            let sum = weights.reduce(0, +)
            weights = weights.map { $0 / sum }
            return (first, weights.map { Float($0) })
        }
    }
}

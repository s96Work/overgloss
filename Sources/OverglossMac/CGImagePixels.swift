import CoreGraphics
import Foundation
import OverglossCore

/// A `CGImage` as the core sees it.
public struct CGImagePixels: PixelSource, @unchecked Sendable {  // CGImage is immutable.
    public let image: CGImage

    public init(_ image: CGImage) { self.image = image }

    public var size: CGSize { CGSize(width: image.width, height: image.height) }

    public func cropped(to rect: CGRect) -> (any PixelSource)? {
        image.cropping(to: rect).map(CGImagePixels.init)
    }

    public func patch(in rect: CGRect, maxSide: Int) -> PixelPatch? {
        let area = rect.integral.intersection(CGRect(origin: .zero, size: size))
        guard !area.isNull, area.width >= 1, area.height >= 1, let part = image.cropping(to: area) else {
            return nil
        }
        let shrink = max(1, max(area.width, area.height) / CGFloat(maxSide))
        let width = max(1, Int(area.width / shrink)), height = max(1, Int(area.height / shrink))
        guard let context = Self.context(width: width, height: height) else { return nil }
        context.interpolationQuality = shrink > 1 ? .medium : .none
        context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var colors: [PixelColor] = []
        colors.reserveCapacity(width * height)
        for y in 0..<height {
            for x in 0..<width {
                let pixel = bytes + y * context.bytesPerRow + x * 4
                colors.append(
                    PixelColor(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255))
            }
        }
        return PixelPatch(width: width, height: height, colors: colors)
    }

    public func gray() -> GrayImage? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2) else { return nil }
        var pixels = [UInt8](repeating: 255, count: width * height)
        let isDrawn = pixels.withUnsafeMutableBytes { bytes in
            guard
                let context = CGContext(
                    data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                    space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return isDrawn ? GrayImage(width: width, height: height, pixels: pixels) : nil
    }

    /// The same picture, `factor` times larger.
    func enlarged(by factor: CGFloat) -> CGImage? {
        let width = Int(CGFloat(image.width) * factor), height = Int(CGFloat(image.height) * factor)
        guard let context = Self.context(width: width, height: height) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func context(width: Int, height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    }
}

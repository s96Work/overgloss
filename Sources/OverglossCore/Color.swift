import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A colour with parts from 0 to 1, in sRGB.
public struct PixelColor: Sendable, Equatable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let black = PixelColor(red: 0, green: 0, blue: 0)
    public static let white = PixelColor(red: 1, green: 1, blue: 1)

    /// Relative luminance as defined by WCAG 2.
    public var luminance: Double {
        func linear(_ part: Double) -> Double {
            part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast ratio, from 1 to 21.
    public func contrast(with other: PixelColor) -> Double {
        let bright = max(luminance, other.luminance), dark = min(luminance, other.luminance)
        return (bright + 0.05) / (dark + 0.05)
    }

    public func distance(to other: PixelColor) -> Double {
        let r = red - other.red, g = green - other.green, b = blue - other.blue
        return (r * r + g * g + b * b).squareRoot()
    }

    public func mixed(with other: PixelColor, amount: Double) -> PixelColor {
        PixelColor(
            red: red + (other.red - red) * amount,
            green: green + (other.green - green) * amount,
            blue: blue + (other.blue - blue) * amount)
    }

    /// This colour, moved toward black or white just far enough to read well on `background`.
    public func readable(on background: PixelColor, ratio: Double = 4.5) -> PixelColor {
        if contrast(with: background) >= ratio { return self }
        // At 4.5 to 1, black or white always passes, so pick the one that contrasts more.
        let end: PixelColor =
            PixelColor.black.contrast(with: background) >= PixelColor.white.contrast(with: background)
            ? .black : .white
        for step in 1...20 {
            let candidate = mixed(with: end, amount: Double(step) / 20)
            if candidate.contrast(with: background) >= ratio { return candidate }
        }
        return end
    }
}

/// The colours a piece of text was drawn with.
public struct TextColors: Sendable, Equatable {
    public let text: PixelColor
    public let background: PixelColor

    public init(text: PixelColor, background: PixelColor) {
        self.text = text
        self.background = background
    }
}

extension TextColors {
    /// The largest change of a background that still looks like the button next to it. Start value.
    static let backgroundShift = 0.18

    /// The same colours, changed just far enough to read well. Light text stays light and dark text dark:
    /// where the text alone can't reach `ratio`, such as white on macOS's blue, the background moves a little too.
    public func readable(ratio: Double = 4.5) -> TextColors {
        if text.contrast(with: background) >= ratio { return self }
        // With hardly any difference there is no telling which of the two was lighter.
        guard text.contrast(with: background) > 1.2 else { return TextColors(text: text.readable(on: background, ratio: ratio), background: background) }
        let isLight = text.luminance > background.luminance
        let end: PixelColor = isLight ? .white : .black, away: PixelColor = isLight ? .black : .white
        for step in 1...20 {
            let candidate = text.mixed(with: end, amount: Double(step) / 20)
            if candidate.contrast(with: background) >= ratio { return TextColors(text: candidate, background: background) }
        }
        for step in 1...18 {
            let candidate = background.mixed(with: away, amount: Self.backgroundShift * Double(step) / 18)
            if end.contrast(with: candidate) >= ratio { return TextColors(text: end, background: candidate) }
        }
        return TextColors(text: text.readable(on: background, ratio: ratio), background: background)
    }
}

/// Reads text and background colours off the picture.
public enum ColorSampler {
    /// `box` is the text's box in the picture's pixels.
    public static func colors(of box: CGRect, in source: any PixelSource) -> TextColors? {
        let bounds = CGRect(origin: .zero, size: source.size)
        // Shrinking a long line blends its thin strokes with the background, and black text would look
        // grey. So look at a piece from its middle, at full size.
        let piece = max(256, min(box.width, box.height) * 4)
        let box = box.insetBy(dx: max(0, box.width - piece) / 2, dy: max(0, box.height - piece) / 2)
        let margin = max(2, (box.height * 0.15).rounded())
        let outer = box.insetBy(dx: -margin, dy: -margin).intersection(bounds)
        guard !outer.isNull, outer.width >= 1, outer.height >= 1,
            let patch = source.patch(in: outer, maxSide: 320), !patch.colors.isEmpty
        else { return nil }

        // The background is the usual colour of the frame just outside the text.
        let scaleX = CGFloat(patch.width) / outer.width, scaleY = CGFloat(patch.height) / outer.height
        let inner = CGRect(
            x: (box.minX - outer.minX) * scaleX, y: (box.minY - outer.minY) * scaleY,
            width: box.width * scaleX, height: box.height * scaleY)
        var frame: [PixelColor] = [], inside: [PixelColor] = []
        for y in 0..<patch.height {
            for x in 0..<patch.width {
                let isInside =
                    CGFloat(x) + 0.5 > inner.minX && CGFloat(x) + 0.5 < inner.maxX
                    && CGFloat(y) + 0.5 > inner.minY && CGFloat(y) + 0.5 < inner.maxY
                if isInside { inside.append(patch[x, y]) } else { frame.append(patch[x, y]) }
            }
        }
        let background = usual(frame.isEmpty ? patch.colors : frame)

        // The text colour is what differs most from it. Edge pixels are blends, so leave them out.
        let distances = inside.map { $0.distance(to: background) }
        guard let farthest = distances.max(), farthest > 0.08 else {
            return TextColors(text: background.readable(on: background), background: background)
        }
        let core = zip(inside, distances).filter { $0.1 >= farthest * 0.75 }.map(\.0)
        return TextColors(text: median(core), background: background)
    }

    /// The colour most of them nearly have. In a comic the lines are so close that the frame runs through the letters of
    /// the next one, and the median of white paper and black ink is a grey. On a photo no colour is common, and the
    /// median has to do.
    private static func usual(_ colors: [PixelColor]) -> PixelColor {
        func step(_ color: PixelColor) -> [Int] { [color.red, color.green, color.blue].map { Int($0 * 15.99) } }
        // Of two that are equally common, the lighter one, so that the result never depends on the order.
        guard let most = Dictionary(grouping: colors, by: step).values.max(by: { ($0.count, $0[0].luminance) < ($1.count, $1[0].luminance) }),
            most.count * 4 > colors.count
        else { return median(colors) }
        let middle = median(most)
        return median(colors.filter { $0.distance(to: middle) < 0.08 })
    }

    static func median(_ colors: [PixelColor]) -> PixelColor {
        guard !colors.isEmpty else { return .white }
        func middle(_ part: KeyPath<PixelColor, Double>) -> Double {
            colors.map { $0[keyPath: part] }.sorted()[colors.count / 2]
        }
        return PixelColor(red: middle(\.red), green: middle(\.green), blue: middle(\.blue))
    }
}

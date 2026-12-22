import AppKit
import OverglossCore

/// How overlay text looks. The measurer and the view share it, so what was measured is what is drawn.
public enum OverlayText {
    public static func attributes(
        for text: String, fontSize: CGFloat, color: NSColor = .labelColor
    ) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.lineHeightMultiple = lineHeightMultiple(for: text)
        let direction = WritingDirection(of: text)
        style.baseWritingDirection = direction == .rightToLeft ? .rightToLeft : .leftToRight
        style.alignment = direction == .rightToLeft ? .right : .left
        return [
            .font: NSFont.systemFont(ofSize: fontSize), .paragraphStyle: style, .foregroundColor: color,
        ]
    }

    /// Extra room above each line for scripts that stack marks. macOS gives every script the same line
    /// height, and the marks would be cut off at the top of a block.
    static func lineHeightMultiple(for text: String) -> CGFloat {
        var multiple: CGFloat = 1
        for scalar in text.unicodeScalars {
            switch TextScript(letter: scalar) {
            case .thai, .lao, .khmer, .myanmar, .tibetan: return 1.2
            // Vietnamese letters with two marks, such as "Ấ".
            case .latin where (0x1E00...0x1EFF).contains(scalar.value): multiple = 1.1
            default: break
            }
        }
        return multiple
    }

    public static let drawingOptions: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
}

/// Measures with the system font, which brings its own fallback fonts and line heights per script.
public struct SystemTextMeasurer: TextMeasuring {
    public init() {}

    public func size(of text: String, fontSize: CGFloat, width: CGFloat) -> CGSize {
        let attributes = OverlayText.attributes(for: text, fontSize: fontSize)
        let limit = CGSize(width: width, height: .greatestFiniteMagnitude)
        let whole = NSAttributedString(string: text, attributes: attributes)
            .boundingRect(with: limit, options: OverlayText.drawingOptions)
        var widest = whole.width
        // The system would break inside a long word; say that it doesn't fit instead.
        for word in text.split(whereSeparator: \.isWhitespace)
        where ScriptProfile(word).dominant?.joinsWithoutSpaces != true {
            widest = max(widest, NSAttributedString(string: String(word), attributes: attributes).size().width)
        }
        return CGSize(width: widest.rounded(.up), height: whole.height.rounded(.up))
    }
}

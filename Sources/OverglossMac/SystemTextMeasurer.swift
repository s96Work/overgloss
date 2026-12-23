import AppKit
import OverglossCore

/// How overlay text looks. The measurer and the view share it, so what was measured is what is drawn.
public enum OverlayText {
    public static func attributes(
        for text: String, fontSize: CGFloat, color: NSColor = .labelColor
    ) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        let direction = WritingDirection(of: text)
        style.baseWritingDirection = direction == .rightToLeft ? .rightToLeft : .leftToRight
        style.alignment = direction == .rightToLeft ? .right : .left
        let font = NSFont.systemFont(ofSize: fontSize)
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: style, .foregroundColor: color]
        let room = extraRoom(for: text)
        style.lineHeightMultiple = 1 + room.above
        if room.below > 0 {
            // A taller line puts all of its extra height above the letters; raising them moves some below.
            let line = (font.ascender - font.descender + font.leading) * (1 + room.above + room.below)
            style.lineHeightMultiple = 0
            style.minimumLineHeight = line
            style.maximumLineHeight = line
            attributes[.baselineOffset] = (font.ascender - font.descender + font.leading) * room.below
        }
        return attributes
    }

    /// Extra room for scripts that stack marks, as parts of the font's own height. macOS gives every script the
    /// same line height, and the marks would be cut off or touch the next line. Measured in `AdapterTests`.
    static func extraRoom(for text: String) -> (above: CGFloat, below: CGFloat) {
        var room: (above: CGFloat, below: CGFloat) = (0, 0)
        func need(_ above: CGFloat, _ below: CGFloat) { room = (max(room.above, above), max(room.below, below)) }
        for scalar in text.unicodeScalars {
            switch TextScript(letter: scalar) {
            case .thai, .lao, .tibetan: need(0.2, 0)
            case .khmer: need(0.04, 0.57)
            case .myanmar: need(0.12, 0.48)
            case .bengali: need(0, 0.22)
            // Letters of Urdu that Arabic doesn't have. Arabic itself fits.
            case .arabic where [0x0679, 0x0688, 0x0691, 0x06BA, 0x06BE, 0x06C1, 0x06D2].contains(scalar.value):
                need(0.08, 0.34)
            // Vietnamese letters with two marks, such as "Ấ".
            case .latin where (0x1E00...0x1EFF).contains(scalar.value): need(0.1, 0)
            default: break
            }
        }
        return room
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

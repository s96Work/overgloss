import AppKit
import CoreText
import OverglossCore

/// How overlay text looks. The measurer and the view share it, so what was measured is what is drawn.
public enum OverlayText {
    public static func attributes(
        for text: String, style: TextStyle, alignment: TextAlignmentSide? = nil, lineSpacing: CGFloat = 0,
        color: NSColor = .labelColor
    ) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineHeightMultiple = lineHeightMultiple(for: text)
        paragraph.lineSpacing = lineSpacing
        let direction = WritingDirection(of: text)
        paragraph.baseWritingDirection = direction == .rightToLeft ? .rightToLeft : .leftToRight
        switch alignment ?? (direction == .rightToLeft ? .right : .left) {
        case .left: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .right: paragraph.alignment = .right
        }
        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: style.fontSize, weight: style.isBold ? .semibold : .regular),
            .paragraphStyle: paragraph, .foregroundColor: color,
        ]
        if style.isVertical { attributes[verticalForms] = true }
        return attributes
    }

    public static func attributes(
        for text: String, fontSize: CGFloat, color: NSColor = .labelColor
    ) -> [NSAttributedString.Key: Any] {
        attributes(for: text, style: TextStyle(fontSize: fontSize), color: color)
    }

    /// Draws a planned block in a view whose origin is at the top left and whose size is `size`.
    public static func draw(_ block: PlannedBlock, in size: CGSize) {
        let text = NSAttributedString(
            string: block.text,
            attributes: attributes(
                for: block.text, style: block.style, alignment: block.alignment, lineSpacing: block.lineSpacing,
                color: NSColor(block.colors.text)))
        let room = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 1)
        if block.style.isVertical {
            drawColumns(text, spacing: block.lineSpacing, in: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 2))
            return
        }
        let height = text.boundingRect(with: room.size, options: drawingOptions).height
        // A label sits in the middle of its box; a paragraph starts at the top, like the original.
        let spare = block.startsAtTop ? 0 : max(0, room.height - height) / 2
        text.draw(with: room.offsetBy(dx: 0, dy: spare), options: drawingOptions, context: nil)
    }

    // MARK: - Columns from right to left

    private static let verticalForms = NSAttributedString.Key(kCTVerticalFormsAttributeName as String)
    /// From the middle of one column to the next, in font sizes. The fonts' own numbers are for lines.
    private static let columnPitch: CGFloat = 1.3

    /// Each column is a line that is drawn turned. Core Text turns the letters back upright.
    private static func columns(_ text: NSAttributedString, length: CGFloat) -> [CTLine] {
        let setter = CTTypesetterCreateWithAttributedString(text)
        var lines: [CTLine] = [], start = 0
        while start < text.length {
            let count = max(1, CTTypesetterSuggestLineBreak(setter, start, Double(length)))
            lines.append(CTTypesetterCreateLine(setter, CFRange(location: start, length: count)))
            start += count
        }
        return lines
    }

    private static func pitch(_ text: NSAttributedString) -> CGFloat {
        let font = text.length > 0 ? text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil
        return (font?.pointSize ?? NSFont.systemFontSize) * columnPitch
    }

    /// The length of the longest column, and the room all of them take beside each other.
    static func columnSize(_ text: NSAttributedString, length: CGFloat) -> CGSize {
        let lines = columns(text, length: length)
        let longest = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth($0) }.max()
        return CGSize(width: CGFloat(longest ?? 0), height: CGFloat(lines.count) * pitch(text))
    }

    static func drawColumns(_ text: NSAttributedString, spacing: CGFloat = 0, in rect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let lines = columns(text, length: rect.height + 0.5), step = pitch(text) + spacing
        // Where the letters are above or below the line depends on the font, so measure it.
        let ink = lines.map { CTLineGetBoundsWithOptions($0, .useGlyphPathBounds) }.filter { !$0.isNull && !$0.isEmpty }
            .reduce(CGRect.null) { $0.union($1) }
        let used = step * CGFloat(lines.count) - spacing
        var middle = rect.midX + used / 2 - pitch(text) / 2
        for line in lines {
            context.saveGState()
            // The view counts from the top. Down the column is along the line.
            context.translateBy(x: middle, y: rect.minY)
            context.scaleBy(x: 1, y: -1)
            context.rotate(by: -.pi / 2)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: 0, y: ink.isNull ? 0 : -ink.midY)
            CTLineDraw(line, context)
            context.restoreGState()
            middle -= step
        }
    }

    // MARK: - Line heights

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

extension NSColor {
    public convenience init(_ color: PixelColor) {
        self.init(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
    }
}

/// Measures with the system font, which brings its own fallback fonts and line heights per script.
public struct SystemTextMeasurer: TextMeasuring {
    public init() {}

    public func size(of text: String, style: TextStyle, width: CGFloat) -> CGSize {
        let attributes = OverlayText.attributes(for: text, style: style)
        if style.isVertical {
            let size = OverlayText.columnSize(NSAttributedString(string: text, attributes: attributes), length: width)
            return CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
        }
        let limit = CGSize(width: width, height: .greatestFiniteMagnitude)
        let whole = NSAttributedString(string: text, attributes: attributes)
            .boundingRect(with: limit, options: OverlayText.drawingOptions)
        var widest = whole.width
        // The system would break inside a long word; say that it doesn't fit instead.
        // A no-break space keeps two words together, so they count as one.
        for word in text.split(whereSeparator: { $0.isWhitespace && $0 != "\u{A0}" })
        where ScriptProfile(word).dominant?.joinsWithoutSpaces != true {
            widest = max(widest, NSAttributedString(string: String(word), attributes: attributes).size().width)
        }
        return CGSize(width: widest.rounded(.up), height: whole.height.rounded(.up))
    }
}

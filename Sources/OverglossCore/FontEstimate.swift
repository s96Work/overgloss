import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The font size a line was probably drawn in.
///
/// The height of an OCR box says little: "Cancel" gets a much flatter box than "Paging" at the same size.
/// The width of known letters says more.
public enum FontEstimate {
    /// In the same unit as `box`. The box belongs to one line.
    public static func size(
        of text: String, box: CGRect, isVertical: Bool = false, measurer: (any TextMeasuring)? = nil
    ) -> CGFloat {
        let length = isVertical ? box.height : box.width, height = isVertical ? box.width : box.height
        guard let ems = width(of: text) else {
            // Letters that join or stack have no width of their own, so the whole line is measured. The height of
            // such a line, in font sizes, runs from 0.6 in Hebrew to 1.5 in Burmese.
            // Measured at a usual size, because the system font sets small letters wider apart than large ones.
            let usual: CGFloat = 16
            guard let measured = measurer?.size(of: text, style: TextStyle(fontSize: usual), width: 100_000).width, measured > usual * 0.4
            else { return height * 0.9 }
            return min(max(length * usual / measured, height * 0.5), height * 1.7)
        }
        guard ems > 0.4 else { return height * 0.9 }
        // A line such as "our own" has nothing above or below its middle, so its box is only half as high.
        return min(max(length / ems, height * 0.65), height * 1.4)
    }

    /// The system font's strokes, measured on a Mac at 11 to 56 pixels: normal text has 0.08 to 0.09 of the
    /// font size, semibold and bold 0.10 to 0.13. Small text is blurred and looks thicker. Both numbers per
    /// script lie between medium and semibold; `SnapshotTests` prints new measurements.
    static func isBold(strokeWidth: CGFloat, fontSize: CGFloat, text: String, isLightOnDark: Bool = false) -> Bool {
        guard fontSize > 0 else { return false }
        let script = ScriptProfile(text).dominant
        let (share, blur): (CGFloat, CGFloat) =
            switch script {
            case .hangul: (0.092, 45)
            case .han, .kana: (0.1035, 45)
            case .thai, .lao, .khmer, .myanmar: (0.092, 50)
            default: (0.1075, 30)
            }
        // Light text on dark spreads a little further, most of all when it is small. In a word of a few
        // letters one wide letter counts for much, and digits are thicker than letters.
        let dark: (share: CGFloat, blur: CGFloat) = isLightOnDark ? (0.002, 15) : (0, 0)
        let isDense = script == .hangul || script == .han || script == .kana
        let doubt: CGFloat = text.count < 6 && !isDense ? 1.05 : 1
        // Between normal Urdu, which is thicker than Arabic, and bold Arabic is little room.
        if script == .arabic {
            let limit = isLightOnDark ? 0.094 + 0.43 / fontSize : 0.1 + 32 / (fontSize * fontSize * fontSize)
            return strokeWidth / fontSize >= limit * (isLightOnDark ? 1 : doubt)
        }
        if isLightOnDark, script == .thai { return strokeWidth / fontSize >= 0.075 + 0.81 / fontSize }
        let limit = (share + dark.share) * doubt + (blur + dark.blur) / (fontSize * fontSize * fontSize)
        return strokeWidth / fontSize >= limit
    }

    /// In font sizes, with the proportions of a plain sans serif. Nil for scripts whose letters join or stack.
    static func width(of text: String) -> CGFloat? {
        var sum: CGFloat = 0
        for character in text {
            guard let scalar = character.unicodeScalars.first else { continue }
            if let known = widths[character] {
                sum += known
                continue
            }
            switch TextScript(letter: scalar) {
            case .han, .kana: sum += 1
            case .hangul: sum += 0.9
            case .latin, .greek, .cyrillic, .armenian, .georgian:
                sum += character.isUppercase ? 0.68 : 0.57
            case .some: return nil
            case nil:
                if character.isWhitespace {
                    sum += 0.27
                } else if character.isNumber {
                    sum += 0.62
                } else {
                    // Full-width punctuation such as "。" and "！".
                    sum += (0x2E80...0xFFEF).contains(scalar.value) ? 1 : 0.4
                }
            }
        }
        return sum
    }

    private static let widths: [Character: CGFloat] = {
        var table: [Character: CGFloat] = [:]
        for (letters, width) in [
            ("iljI.,:;'’!|", 0.27), ("ftr()[]-", 0.36), ("mwMW", 0.86), ("scJkzxvy", 0.52), ("?\"“”", 0.46), ("…", 0.8),
        ] as [(String, CGFloat)] {
            for letter in letters { table[letter] = width }
        }
        return table
    }()
}

import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Tells columns of Chinese, Japanese or Korean from lines, by the shape of their box.
public enum VerticalText {
    /// `box` holds one line or column in the picture's pixels.
    public static func isColumn(_ text: String, _ box: CGRect) -> Bool {
        let script = ScriptProfile(text).dominant
        guard script == .han || script == .kana || script == .hangul, text.count > 1 else { return false }
        return box.height > box.width * 1.5
    }
}

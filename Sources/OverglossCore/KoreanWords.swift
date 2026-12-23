import Foundation

/// Korean puts spaces between its words, but macOS breaks a line between any two of its letters unless it is
/// told not to. Japanese and Chinese are broken like that on purpose, and stay as they are.
public enum KoreanWords {
    /// The text needs lines that break at spaces.
    public static func areIn(_ text: some StringProtocol) -> Bool { text.unicodeScalars.contains { isHangul($0) } }

    /// The text with an invisible mark (word joiner, U+2060) next to every Korean letter inside a word, for views
    /// that have no setting for this. Only for showing: never copy, store or read this text aloud.
    public static func glued(_ text: String) -> String {
        guard areIn(text) else { return text }
        var result = "", last: Character?
        for character in text {
            if let last, !last.isWhitespace, !character.isWhitespace, isKorean(last) || isKorean(character) {
                result.append("\u{2060}")
            }
            result.append(character)
            last = character
        }
        return result
    }

    private static func isKorean(_ character: Character) -> Bool { character.unicodeScalars.contains { isHangul($0) } }
    private static func isHangul(_ scalar: Unicode.Scalar) -> Bool { TextScript(letter: scalar) == .hangul }
}

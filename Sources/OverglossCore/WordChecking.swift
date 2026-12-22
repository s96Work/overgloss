import Foundation

/// Knows real words. The macOS adapter asks the system's spelling dictionary.
public protocol WordChecking: Sendable {
    /// `language` is nil when it isn't known yet.
    func isWord(_ word: String, language: LanguageTag?) async -> Bool
}

/// Used where no dictionary is available: it knows no words, so the fallback rules decide.
public struct NoWordCheck: WordChecking {
    public init() {}
    public func isWord(_ word: String, language: LanguageTag?) async -> Bool { false }
}

/// Joins the lines of one block into running text.
struct LineJoiner: Sendable {
    let words: any WordChecking

    /// `fillsWidth` says whether every line but the last reaches the right edge.
    func join(_ lines: [String], fillsWidth: Bool) async -> String {
        let tidy = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard var result = tidy.first else { return "" }
        let profile = ScriptProfile(tidy.joined())
        for next in tidy.dropFirst() {
            result = await append(next, to: result, script: profile.dominant, fillsWidth: fillsWidth)
        }
        return result
    }

    private func append(
        _ next: String, to text: String, script: TextScript?, fillsWidth: Bool
    ) async -> String {
        guard let last = text.last, let first = next.first else { return text + next }

        if last == "\u{AD}" { return text.dropLast() + next }
        if "-\u{2010}".contains(last), let before = text.dropLast().last, before.isLetter, first.isLowercase {
            return await repairHyphen(text, next)
        }
        // Scripts without spaces join directly, unless Latin words or numbers meet.
        if script?.joinsWithoutSpaces == true {
            let needsSpace = isLatinOrDigit(last) && isLatinOrDigit(first)
            return needsSpace ? text + " " + next : text + next
        }
        if script == .hangul, fillsWidth, isHangul(last), Self.koreanEndings.contains(firstWord(of: next)) {
            return text + next
        }
        return text + " " + next
    }

    private func repairHyphen(_ text: String, _ next: String) async -> String {
        let left = lastWord(of: String(text.dropLast())), right = firstWord(of: next)
        // "long-term-" has a real hyphen already, so this one is real too.
        if left.contains("-") { return text + next }
        if await words.isWord(left + right, language: nil) { return text.dropLast() + next }
        if Self.prefixesKeepingHyphen.contains(left.lowercased()) { return text + next }
        if await words.isWord(left, language: nil), await words.isWord(right, language: nil) {
            return text + next
        }
        return text.dropLast() + next
    }

    /// Particles and verb endings that never stand alone, so a line that starts with one continues a word.
    /// Left out: those that are also words, such as "이", "도" or "합니다". macOS has no useful Korean
    /// dictionary: it accepts any syllables.
    private static let koreanEndings: Set<String> = [
        "을", "를", "은", "는", "의", "에", "로", "와", "에서", "으로", "에게", "께서", "까지", "부터", "마다", "처럼", "에는", "에도",
        "로서", "로써", "이나", "이며", "이고", "입니다", "니다", "습니다", "십시오", "시오", "세요", "어요", "아요", "에요", "예요", "네요", "지요",
        "으면", "으며", "으니", "면서", "지만", "거나", "도록", "는데", "다면", "다는", "지며",
    ]

    private static let prefixesKeepingHyphen: Set<String> = [
        "well", "self", "all", "ex", "half", "high", "low", "long", "short", "full", "part", "non",
        "one", "two", "three", "first", "second", "third", "real", "open", "read", "built", "up",
    ]

    private func lastWord(of text: String) -> String {
        String(text.reversed().prefix { $0.isLetter || $0.isNumber || $0 == "-" }.reversed())
    }

    private func firstWord(of text: String) -> String {
        String(text.prefix { $0.isLetter || $0.isNumber })
    }

    private func isHangul(_ character: Character) -> Bool {
        character.unicodeScalars.first.flatMap { TextScript(letter: $0) } == .hangul
    }

    private func isLatinOrDigit(_ character: Character) -> Bool {
        if character.isASCII, character.isNumber { return true }
        return character.unicodeScalars.first.flatMap { TextScript(letter: $0) } == .latin
    }
}

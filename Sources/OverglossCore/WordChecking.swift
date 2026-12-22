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
        if script == .hangul, fillsWidth, last.isLetter || last.isNumber, isHangul(first) {
            let left = lastWord(of: text), right = firstWord(of: next)
            if await words.isWord(left + right, language: .korean) {
                // When both halves are words too, the space is the safer guess.
                let leftAlone = await words.isWord(left, language: .korean)
                let rightAlone = await words.isWord(right, language: .korean)
                if !(leftAlone && rightAlone) { return text + next }
            }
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

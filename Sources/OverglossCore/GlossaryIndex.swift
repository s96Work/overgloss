import Foundation

/// Finds words in scripts that write no spaces between them. The macOS adapter asks `NLTokenizer`.
public protocol WordSplitting: Sendable {
    /// Where words begin and end, counted in characters. Nil when it can't tell.
    func boundaries(in text: String) -> Set<Int>?
}

public struct NoWordSplitter: WordSplitting {
    public init() {}
    public func boundaries(in text: String) -> Set<Int>? { nil }
}

/// The glossary prepared for one target language.
///
/// It would rather miss a term than find one inside another word: a wrong forced word is worse than none.
public struct GlossaryIndex: Sendable {
    public enum Answer: Sendable, Equatable {
        case translation(String)
        /// Leave the original on the screen.
        case keep
    }

    /// The vendor's example has three. Start value.
    static let maxTerms = 8

    private struct Entry: Sendable {
        let letters: [Character]
        /// Nil when the term has a capital letter, so that only the same letters count.
        let anyCase: [String]?
        let translation: String
        let isKept: Bool
        let isForWholeTextOnly: Bool
        let isForOneLanguage: Bool
    }

    public let version: Int
    private var byFirst: [String: [Entry]] = [:]
    private let words: any WordSplitting

    public init(_ glossary: Glossary = Glossary(), target: LanguageTag, words: any WordSplitting = NoWordSplitter()) {
        self.words = words
        version = glossary.version
        for entry in glossary.entries where entry.isUsable && entry.target?.isSameLanguage(as: target) != false {
            let tidy = entry.tidy, letters = Self.letters(of: tidy.term)
            guard let first = letters.first else { continue }
            let hasCapital = letters.contains(where: \.isUppercase)
            byFirst[first.lowercased(), default: []].append(
                Entry(
                    letters: letters, anyCase: hasCapital ? nil : letters.map { $0.lowercased() }, translation: tidy.translation,
                    isKept: tidy.isKept, isForWholeTextOnly: tidy.isForWholeTextOnly, isForOneLanguage: tidy.target != nil))
        }
        for (key, entries) in byFirst {
            // Longest first; then this language's own, then the user's order.
            byFirst[key] = entries.enumerated().sorted { left, right in
                let a = left.element, b = right.element
                if a.letters.count != b.letters.count { return a.letters.count > b.letters.count }
                if a.isForOneLanguage != b.isForOneLanguage { return a.isForOneLanguage }
                return left.offset < right.offset
            }.map(\.element)
        }
    }

    public var isEmpty: Bool { byFirst.isEmpty }

    /// For a text that is one term and nothing else, such as a button. A colon or dots after it stay.
    public func answer(for text: String) -> Answer? {
        guard !isEmpty else { return nil }
        let letters = Self.letters(of: text)
        var end = letters.count
        while end > 0, ":：….".contains(letters[end - 1]) { end -= 1 }
        let tail = String(letters[end...])
        // One full stop ends a sentence; three are dots.
        guard ["", ":", "：", "…", "..."].contains(tail) else { return nil }
        let body = Array(letters[..<end]).trimmed
        guard let entry = entry(in: body, at: 0, where: { $0 == body.count }) else { return nil }
        return entry.isKept ? .keep : .translation(entry.translation + tail)
    }

    /// The terms inside a longer text, in its order, each once.
    public func terms(in text: String) -> [GlossaryTerm] {
        guard !isEmpty else { return [] }
        let letters = Self.letters(of: text)
        lazy var borders = Borders(letters, words)
        var found: [GlossaryTerm] = [], index = 0
        while index < letters.count, found.count < Self.maxTerms {
            guard byFirst[letters[index].lowercased()] != nil, borders.canStart(at: index),
                let entry = entry(in: letters, at: index, isInside: true, where: { borders.canEnd(at: $0, from: index) })
            else {
                index += 1
                continue
            }
            let term = String(letters[index..<index + entry.letters.count])
            let hit = GlossaryTerm(term: term, translation: entry.isKept ? term : entry.translation)
            if !found.contains(where: { $0.term.lowercased() == term.lowercased() && $0.translation == hit.translation }) { found.append(hit) }
            index += entry.letters.count
        }
        return found
    }

    /// The best entry that starts at `start` and ends where `fits` allows.
    private func entry(in letters: [Character], at start: Int, isInside: Bool = false, where fits: (Int) -> Bool) -> Entry? {
        guard start < letters.count, let entries = byFirst[letters[start].lowercased()] else { return nil }
        var best: Entry?
        for entry in entries where !(isInside && entry.isForWholeTextOnly) {
            if let best, best.letters.count > entry.letters.count { break }
            let end = start + entry.letters.count
            guard end <= letters.count, fits(end) else { continue }
            let part = letters[start..<end]
            if part.elementsEqual(entry.letters) { return entry }
            if best == nil, let anyCase = entry.anyCase, part.lazy.map({ $0.lowercased() }).elementsEqual(anyCase) { best = entry }
        }
        return best
    }

    /// One way of writing: composed accents, single spaces, no full-width letters.
    private static func letters(of text: String) -> [Character] {
        let tidy = text.precomposedStringWithCanonicalMapping.split { $0.isWhitespace || $0.isNewline }.joined(separator: " ")
        return Array(tidy.folding(options: .widthInsensitive, locale: nil).precomposedStringWithCanonicalMapping.replacing("’", with: "'"))
    }
}

/// Where a term may begin and end in a text.
private struct Borders {
    private let letters: [Character]
    private let scripts: [TextScript?]
    private let words: any WordSplitting
    /// Asked for only when a text without spaces needs it.
    private lazy var splits: Set<Int>? = words.boundaries(in: String(letters))

    init(_ letters: [Character], _ words: any WordSplitting) {
        self.letters = letters
        self.words = words
        scripts = letters.map { $0.unicodeScalars.lazy.compactMap { TextScript(letter: $0) }.first }
    }

    private func isWordPart(_ index: Int) -> Bool {
        letters.indices.contains(index) && (letters[index].isLetter || letters[index].isNumber || scripts[index] != nil)
    }

    mutating func canStart(at index: Int) -> Bool {
        // "pre-report", "my_report" and "/report" are other words, or no words at all.
        if index > 0, "-_./\\@&‐‑".contains(letters[index - 1]), index == 1 || !letters[index - 2].isWhitespace { return false }
        return isBorder(index)
    }

    mutating func canEnd(at index: Int, from start: Int) -> Bool {
        if index < letters.count, "-_./\\@&‐‑".contains(letters[index]), isWordPart(index + 1) { return false }
        if index < letters.count, scripts[index] == .hangul { return isParticle(from: index, after: start) }
        return isBorder(index)
    }

    /// Between two letters, only a change of script can be a border, or what the word splitter says.
    private mutating func isBorder(_ index: Int) -> Bool {
        guard isWordPart(index - 1), isWordPart(index) else { return true }
        let before = scripts[index - 1], after = scripts[index]
        let isBeforeOpen = before?.joinsWithoutSpaces == true, isAfterOpen = after?.joinsWithoutSpaces == true
        guard isBeforeOpen || isAfterOpen else { return before != after && before == .hangul }
        // "PDFを"
        guard isBeforeOpen && isAfterOpen else { return true }
        if let splits { return splits.contains(index) }
        // Japanese writes most words in kanji and what connects them in kana.
        if before == .han, after == .kana { return "はがをにでとのもへや".contains(letters[index]) }
        return before == .kana && after == .han && !"おご".contains(letters[index - 1])
    }

    /// Everything Korean that hangs on the word has to be particles: "보고서" is in "보고서에서는", not in "보고서철".
    private func isParticle(from index: Int, after start: Int) -> Bool {
        let rest = String(letters[index...].prefix { $0.unicodeScalars.first.flatMap { TextScript(letter: $0) } == .hangul })
        // 회의 is a meeting, not 회 with a particle.
        guard index - start >= 2 || scripts[index - 1] != .hangul else { return false }
        return Self.areParticles(Substring(rest), 3)
    }

    private static func areParticles(_ text: Substring, _ depth: Int) -> Bool {
        if text.isEmpty { return true }
        guard depth > 0 else { return false }
        return (1...min(4, text.count)).contains { particles.contains(String(text.prefix($0))) && areParticles(text.dropFirst($0), depth - 1) }
    }

    private static let particles: Set<String> = [
        "은", "는", "이", "가", "을", "를", "의", "에", "에서", "에게", "께", "께서", "한테", "으로", "로", "와", "과", "랑", "이랑", "하고", "도", "만",
        "까지", "부터", "보다", "처럼", "마다", "조차", "마저", "밖에", "만큼", "이나", "나", "라도", "이라도", "들", "입니다", "이다", "인", "이며", "이고",
        "이란", "란", "로서", "으로서", "로써", "으로써", "대로", "요", "이요",
    ]
}

extension [Character] {
    fileprivate var trimmed: [Character] {
        guard let first = firstIndex(where: { !$0.isWhitespace }), let last = lastIndex(where: { !$0.isWhitespace }) else { return [] }
        return Array(self[first...last])
    }
}

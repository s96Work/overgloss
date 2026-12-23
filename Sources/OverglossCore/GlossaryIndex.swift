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
        /// Without a capital letter in the term, any case counts.
        let isAnyCase: Bool
        let translation: String
        let isKept: Bool
        let isForWholeTextOnly: Bool
        let isForOneLanguage: Bool
    }

    public let version: Int
    /// By the whole term in small letters, best first.
    private var byTerm: [String: [Entry]] = [:]
    /// How long the terms with this first letter are, longest first.
    private var lengths: [String: [Int]] = [:]
    private let words: any WordSplitting

    public init(_ glossary: Glossary = Glossary(), target: LanguageTag, words: any WordSplitting = NoWordSplitter()) {
        self.words = words
        version = glossary.version
        for entry in glossary.entries where entry.isUsable && entry.target?.isSameLanguage(as: target) != false {
            let tidy = entry.tidy, letters = Self.letters(of: tidy.term)
            let small = letters.lowercased
            guard let first = small.first else { continue }
            byTerm[small.joined(), default: []].append(
                Entry(
                    letters: letters, isAnyCase: !letters.contains(where: \.isUppercase), translation: tidy.translation,
                    isKept: tidy.isKept, isForWholeTextOnly: tidy.isForWholeTextOnly, isForOneLanguage: tidy.target != nil))
            if lengths[first]?.contains(letters.count) != true { lengths[first, default: []].append(letters.count) }
        }
        // This language's own first, then the user's order.
        byTerm = byTerm.mapValues { $0.filter(\.isForOneLanguage) + $0.filter { !$0.isForOneLanguage } }
        lengths = lengths.mapValues { $0.sorted(by: >) }
    }

    public var isEmpty: Bool { byTerm.isEmpty }

    /// For a text that is one term and nothing else, such as a button. A colon or dots after it stay.
    public func answer(for text: String) -> Answer? {
        guard !isEmpty else { return nil }
        let letters = Self.letters(of: text)
        // The entry may have its own dots: "Save As…".
        if let entry = entry(in: letters, letters.lowercased, at: 0, where: { $0 == letters.count }) {
            return entry.isKept ? .keep : .translation(entry.translation)
        }
        var end = letters.count
        while end > 0, ":：….".contains(letters[end - 1]) { end -= 1 }
        let tail = String(letters[end...])
        // One full stop ends a sentence; three are dots.
        guard ["", ":", "：", "…", "..."].contains(tail) else { return nil }
        let body = Array(letters[..<end]).trimmed
        guard let entry = entry(in: body, body.lowercased, at: 0, where: { $0 == body.count }) else { return nil }
        return entry.isKept ? .keep : .translation(entry.translation + tail)
    }

    /// The terms inside a longer text, in its order, each once.
    public func terms(in text: String) -> [GlossaryTerm] {
        guard !isEmpty else { return [] }
        let letters = Self.letters(of: text), small = letters.lowercased
        lazy var borders = Borders(letters, words)
        var found: [GlossaryTerm] = [], index = 0
        while index < letters.count, found.count < Self.maxTerms {
            guard lengths[small[index]] != nil, borders.canStart(at: index),
                let entry = entry(in: letters, small, at: index, isInside: true, where: { borders.canEnd(at: $0, from: index) })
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

    /// The best entry that starts at `start` and ends where `fits` allows: the longest, then the one with the same
    /// capitals.
    private func entry(
        in letters: [Character], _ small: [String], at start: Int, isInside: Bool = false, where fits: (Int) -> Bool
    ) -> Entry? {
        guard start < letters.count, let lengths = lengths[small[start]] else { return nil }
        for length in lengths where start + length <= letters.count {
            let part = start..<start + length
            let known = (byTerm[small[part].joined()] ?? []).filter { !(isInside && $0.isForWholeTextOnly) }
            guard let best = known.first(where: { letters[part].elementsEqual($0.letters) }) ?? known.first(where: \.isAnyCase) else { continue }
            if fits(part.upperBound) { return best }
        }
        return nil
    }

    /// Whether `term`, as `terms(in:)` found it in a longer text, is in this part of it.
    public static func has(_ term: GlossaryTerm, in part: String) -> Bool {
        let letters = letters(of: part), wanted = Self.letters(of: term.term)
        guard !wanted.isEmpty, letters.count >= wanted.count else { return false }
        var borders = Borders(letters, NoWordSplitter())
        return (0...letters.count - wanted.count).contains { start in
            let end = start + wanted.count
            guard letters[start..<end].elementsEqual(wanted) else { return false }
            // Without spaces only the word lists can tell, and those were asked about the whole text.
            return borders.isOpen(at: start) || borders.isOpen(at: end - 1) || (borders.canStart(at: start) && borders.canEnd(at: end, from: start))
        }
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

    func isOpen(at index: Int) -> Bool { scripts[index]?.joinsWithoutSpaces == true }

    /// The letters that follow, up to the next space or sign.
    private func word(from index: Int) -> String { String((index..<letters.count).prefix(while: isWordPart).map { letters[$0] }) }

    private func isWordPart(_ index: Int) -> Bool {
        letters.indices.contains(index) && (letters[index].isLetter || letters[index].isNumber || scripts[index] != nil)
    }

    mutating func canStart(at index: Int) -> Bool {
        // "pre-report", "my_report" and "/report" are other words, or no words at all.
        if index > 0, "-_./\\@&‐‑".contains(letters[index - 1]), index == 1 || !letters[index - 2].isWhitespace { return false }
        // What is left of "is", "are" and so on. After "l'" in French begins a new word.
        if index > 0, letters[index - 1] == "'", isWordPart(index - 2), ["s", "t", "re", "ve", "ll", "d", "m"].contains(word(from: index).lowercased()) { return false }
        return isBorder(index)
    }

    mutating func canEnd(at index: Int, from start: Int) -> Bool {
        if index < letters.count, "-_./\\@&‐‑".contains(letters[index]), isWordPart(index + 1) { return false }
        // "won't" isn't about the Korean won; "the report's" is about the report.
        if index < letters.count, letters[index] == "'", isWordPart(index + 1), word(from: index + 1).lowercased() != "s" { return false }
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
        return Self.areParticles(Substring(rest), after: letters[index - 1], 3)
    }

    private static func areParticles(_ text: Substring, after previous: Character, _ depth: Int) -> Bool {
        guard let last = text.last else { return true }
        guard depth > 0 else { return false }
        return (1...min(4, text.count)).contains { length in
            let particle = text.prefix(length)
            return particles.contains(String(particle)) && fits(String(particle), after: previous)
                && areParticles(text.dropFirst(length), after: particle.last ?? last, depth - 1)
        }
    }

    /// Many particles have two forms, one after a consonant and one after a vowel. 전문가, an expert, is not 전문
    /// with a particle: that would be 전문이. After letters of other scripts either form will do.
    private static func fits(_ particle: String, after previous: Character) -> Bool {
        guard let value = previous.unicodeScalars.first?.value, (0xAC00...0xD7A3).contains(value) else { return true }
        // 0 is none, 8 is ㄹ.
        let final = (value - 0xAC00) % 28
        if particle.hasPrefix("으로") { return final != 0 && final != 8 }
        if ["로", "로서", "로써"].contains(particle) { return final == 0 || final == 8 }
        if ["은", "이", "을", "과", "이랑", "이나", "이라도", "이란", "이요"].contains(particle) { return final != 0 }
        if ["는", "가", "를", "와", "랑", "나", "라도", "란"].contains(particle) { return final == 0 }
        // 한국인 is a Korean person.
        return particle != "인"
    }

    private static let particles: Set<String> = [
        "은", "는", "이", "가", "을", "를", "의", "에", "에서", "에게", "께", "께서", "한테", "으로", "로", "와", "과", "랑", "이랑", "하고", "도", "만",
        "까지", "부터", "보다", "처럼", "마다", "조차", "마저", "밖에", "만큼", "이나", "나", "라도", "이라도", "들", "입니다", "이다", "인", "이며", "이고",
        "이란", "란", "로서", "으로서", "로써", "으로써", "대로", "요", "이요",
    ]
}

extension [Character] {
    fileprivate var lowercased: [String] { map { $0.lowercased() } }

    fileprivate var trimmed: [Character] {
        guard let first = firstIndex(where: { !$0.isWhitespace }), let last = lastIndex(where: { !$0.isWhitespace }) else { return [] }
        return Array(self[first...last])
    }
}

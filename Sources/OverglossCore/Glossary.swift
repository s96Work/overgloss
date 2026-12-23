import Foundation

/// One fixed translation the user wrote down.
public struct GlossaryEntry: Sendable, Equatable, Codable, Identifiable {
    public let id: UUID
    public var term: String
    public var translation: String
    /// Nil means every target language.
    public var target: LanguageTag?
    /// "Keep as it is": a name that is never translated.
    public var isKept: Bool
    /// Only for a block that is the term and nothing else. For words with several meanings: an engine that is
    /// told "run is 실행" also writes 실행 where children run.
    public var isForWholeTextOnly: Bool

    public init(
        id: UUID = UUID(), term: String, translation: String = "", target: LanguageTag? = nil, isKept: Bool = false,
        isForWholeTextOnly: Bool = false
    ) {
        self.id = id
        self.term = term
        self.translation = translation
        self.target = target
        self.isKept = isKept
        self.isForWholeTextOnly = isForWholeTextOnly
    }

    private enum CodingKeys: String, CodingKey { case id, term, translation, target, isKept, isForWholeTextOnly }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? values.decode(UUID.self, forKey: .id)) ?? UUID()
        term = try values.decode(String.self, forKey: .term)
        translation = (try? values.decode(String.self, forKey: .translation)) ?? ""
        target = try? values.decode(LanguageTag.self, forKey: .target)
        isKept = (try? values.decode(Bool.self, forKey: .isKept)) ?? false
        isForWholeTextOnly = (try? values.decode(Bool.self, forKey: .isForWholeTextOnly)) ?? false
    }

    /// A term is a word or a short phrase. This also keeps an imported file from filling a prompt. Start value.
    public static let maxLength = 100

    /// Without line breaks and spaces around it, as it is used.
    public var tidy: GlossaryEntry {
        var entry = self
        entry.term = Self.tidy(term)
        entry.translation = isKept ? entry.term : Self.tidy(translation)
        return entry
    }

    /// Characters a file can bring along unseen: control codes, marks that turn the writing direction around, and
    /// spaces without a width. The joiners stay, because Persian and Hindi are spelled with them.
    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0xAD, 0x200B, 0x2060, 0xFEFF, 0x202A...0x202E, 0x2066...0x2069: true
        default: scalar.properties.generalCategory == .control && !scalar.properties.isWhitespace
        }
    }

    /// False for a row the user is still filling in.
    public var isUsable: Bool {
        let entry = tidy
        return [entry.term, entry.translation].allSatisfy { text in
            !text.isEmpty && text.count <= Self.maxLength && text.contains { $0.isLetter || $0.isNumber }
        }
    }

    private static func tidy(_ text: String) -> String {
        var text = text
        text.unicodeScalars.removeAll(where: isInvisible)
        return text.precomposedStringWithCanonicalMapping.split { $0.isWhitespace || $0.isNewline }.joined(separator: " ")
    }
}

/// The user's own fixed translations, in the order they wrote them.
public struct Glossary: Sendable, Equatable, Codable {
    public var entries: [GlossaryEntry]

    /// Start value.
    public static let maxEntries = 2000

    public init(_ entries: [GlossaryEntry] = []) { self.entries = entries }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        entries = try values.decode([Tolerant<GlossaryEntry>].self, forKey: .entries).compactMap(\.value)
    }

    /// Part of the cache key. The same entries give the same number; 0 means that there are none.
    public var version: Int {
        let usable = entries.filter(\.isUsable)
        guard !usable.isEmpty else { return 0 }
        // FNV-1a
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func add(_ text: String) {
            for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
            hash = (hash ^ 0xFF) &* 0x100_0000_01b3
        }
        for entry in usable.map(\.tidy) {
            add(entry.term)
            add(entry.translation)
            add(entry.target?.bcp47 ?? "")
            add(entry.isKept ? "1" : "0")
            add(entry.isForWholeTextOnly ? "1" : "0")
        }
        return Int(truncatingIfNeeded: hash)
    }

    public struct Change: Sendable, Equatable {
        public var added = 0
        public var replaced = 0
        /// No room for these.
        public var refused = 0
        public init(added: Int = 0, replaced: Int = 0, refused: Int = 0) {
            self.added = added
            self.replaced = replaced
            self.refused = refused
        }
    }

    /// Adds `new` to the end. The same term for the same language is replaced where it stands.
    @discardableResult
    public mutating func merge(_ new: [GlossaryEntry]) -> Change {
        struct Key: Hashable { let term: String, target: String? }
        func key(_ entry: GlossaryEntry) -> Key { Key(term: entry.tidy.term, target: entry.target?.bcp47) }
        var places = Dictionary(entries.enumerated().map { (key($0.element), $0.offset) }, uniquingKeysWith: { first, _ in first })
        var change = Change()
        for entry in new.map(\.tidy) {
            if let place = places[key(entry)] {
                let old = entries[place].tidy
                if (old.translation, old.isKept, old.isForWholeTextOnly) == (entry.translation, entry.isKept, entry.isForWholeTextOnly) { continue }
                entries[place].translation = entry.translation
                entries[place].isKept = entry.isKept
                entries[place].isForWholeTextOnly = entry.isForWholeTextOnly
                change.replaced += 1
            } else if entries.count < Self.maxEntries {
                places[key(entry)] = entries.count
                entries.append(entry)
                change.added += 1
            } else {
                change.refused += 1
            }
        }
        return change
    }
}

/// A glossary entry found in a text, for an engine that can use it.
public struct GlossaryTerm: Sendable, Equatable, Hashable {
    /// As the text writes it.
    public let term: String
    /// The same as `term` for a name to keep.
    public let translation: String

    public init(term: String, translation: String) {
        self.term = term
        self.translation = translation
    }
}

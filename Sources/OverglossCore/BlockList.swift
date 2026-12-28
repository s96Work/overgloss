import Foundation

/// The side panel's list: every translated block with its original, in reading order.
public struct BlockList: Sendable, Equatable {
    public struct Row: Sendable, Equatable, Identifiable {
        public let id: Int
        public let original: String
        /// Nil while it is being translated, or when it failed.
        public let translation: String?
        public let problem: String?
        /// The language of the original, if it is known.
        public let source: LanguageTag?
        /// The language of the translation.
        public let into: LanguageTag
    }

    public let rows: [Row]

    public init() { rows = [] }

    /// Leaves out what is not translated on purpose, such as numbers.
    public init(_ snapshot: JobSnapshot) {
        rows = snapshot.blocks.filter { $0.status != .original }.map { state in
            Row(
                id: state.id, original: state.block.text, translation: state.translation,
                problem: state.error?.userMessage, source: state.block.source.language, into: snapshot.target)
        }
    }

    /// Rows that hold every word of `query` in the original or the translation. Case, accents and
    /// full-width forms don't matter.
    public func matching(_ query: String) -> [Row] {
        let search = TextSearch(query)
        return rows.filter { search.matches($0.original + "\n" + ($0.translation ?? "")) }
    }

    /// What copying takes: the chosen rows, or all `visible` ones when none is chosen, in reading order.
    public func text(of chosen: Set<Int>, visible: [Row]? = nil, original: Bool = false) -> String {
        let visible = visible ?? rows
        let selected = visible.filter { chosen.contains($0.id) }
        return (selected.isEmpty ? visible : selected)
            .map { original ? $0.original : $0.translation ?? $0.original }.joined(separator: "\n")
    }

    /// The same rows, for reading aloud. A row without a translation is left out of the translation.
    public func parts(of chosen: Set<Int>, visible: [Row]? = nil, original: Bool) -> [SpeechPart] {
        let visible = visible ?? rows
        let selected = visible.filter { chosen.contains($0.id) }
        return (selected.isEmpty ? visible : selected).compactMap { $0.part(original: original) }
    }
}

extension BlockList.Row {
    public func part(original: Bool) -> SpeechPart? {
        original ? SpeechPart(text: self.original, language: source) : translation.map { SpeechPart(text: $0, language: into) }
    }
}

/// What VoiceOver says for one translated block.
public enum BlockSpeech {
    public static func text(translation: String, original: String) -> String {
        let end = translation.last.map { ".!?。！？…:".contains($0) } == true ? " " : ". "
        return "\(translation)\(end)" + tr("Original: \(original)")
    }
}

/// Decides when the original shows through: while Option alone is held.
public struct PeekKey: Sendable, Equatable {
    /// The shortcut that opened the overlay may hold Option itself. It has to be let go first.
    private var isWaitingForRelease: Bool
    public private(set) var isPeeking = false

    public init(isOptionDown: Bool = false) { isWaitingForRelease = isOptionDown }

    /// Call on every change of the modifier keys.
    public mutating func changed(isOptionDown: Bool, withOthers: Bool) {
        if !isOptionDown { isWaitingForRelease = false }
        isPeeking = isOptionDown && !withOthers && !isWaitingForRelease
    }
}

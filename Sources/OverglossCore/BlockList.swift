import Foundation

/// The side panel's list: every translated block with its original, in reading order.
public struct BlockList: Sendable, Equatable {
    public struct Row: Sendable, Equatable, Identifiable {
        public let id: Int
        public let original: String
        /// Nil while it is being translated, or when it failed.
        public let translation: String?
        public let problem: String?
    }

    public let rows: [Row]

    public init() { rows = [] }

    /// Leaves out what is not translated on purpose, such as numbers.
    public init(_ snapshot: JobSnapshot) {
        rows = snapshot.blocks.filter { $0.status != .original }.map { state in
            Row(
                id: state.id, original: state.block.text, translation: state.translation,
                problem: state.error?.userMessage)
        }
    }

    /// Rows that hold every word of `query` in the original or the translation. Case, accents and
    /// full-width forms don't matter.
    public func matching(_ query: String) -> [Row] {
        let terms = Self.folded(query).split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return rows }
        return rows.filter { row in
            let text = Self.folded(row.original + "\n" + (row.translation ?? ""))
            return terms.allSatisfy { text.contains($0) }
        }
    }

    /// What copying takes: the chosen rows, or all `visible` ones when none is chosen, in reading order.
    public func text(of chosen: Set<Int>, visible: [Row]? = nil, original: Bool = false) -> String {
        let visible = visible ?? rows
        let selected = visible.filter { chosen.contains($0.id) }
        return (selected.isEmpty ? visible : selected)
            .map { original ? $0.original : $0.translation ?? $0.original }.joined(separator: "\n")
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

/// What VoiceOver says for one translated block.
public enum BlockSpeech {
    public static func text(translation: String, original: String) -> String {
        let end = translation.last.map { ".!?。！？…:".contains($0) } == true ? " " : ". "
        return "\(translation)\(end)Original: \(original)"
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

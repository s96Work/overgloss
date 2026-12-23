import Foundation

/// What the user wants with the history. Off unless they switch it on.
public struct HistoryPolicy: Sendable, Equatable, Codable {
    public var isOn: Bool
    /// Entries older than this are deleted.
    public var days: Int

    public static let choices = [1, 7, 30, 90]

    public init(isOn: Bool = false, days: Int = 7) {
        self.isOn = isOn
        self.days = days
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isOn = (try? values.decode(Bool.self, forKey: .isOn)) ?? false
        let days = (try? values.decode(Int.self, forKey: .days)) ?? 0
        self.days = Self.choices.contains(days) ? days : HistoryPolicy().days
    }
}

public struct HistoryItem: Sendable, Equatable, Hashable, Codable {
    public let original: String
    public let translation: String

    public init(original: String, translation: String) {
        self.original = original
        self.translation = translation
    }
}

/// One capture with its translation: text, languages and the time. No picture, and not which app it was.
public struct HistoryEntry: Sendable, Equatable, Codable, Identifiable {
    public let id: UUID
    public internal(set) var date: Date
    public let source: LanguageTag?
    public let target: LanguageTag
    public let items: [HistoryItem]

    public init(id: UUID = UUID(), date: Date, source: LanguageTag?, target: LanguageTag, items: [HistoryItem]) {
        self.id = id
        self.date = date
        self.source = source
        self.target = target
        self.items = items
    }

    /// Nil when nothing in the job may or can be kept.
    public init?(_ snapshot: JobSnapshot, id: UUID = UUID(), date: Date, rules: [AppRule]) {
        let items = snapshot.blocks.compactMap { state -> HistoryItem? in
            guard case .translated(let text, _) = state.status, snapshot.images.indices.contains(state.block.image) else { return nil }
            let isLeftOut = snapshot.images[state.block.image].apps(under: state.block).contains { app in
                let rule = rules.rule(for: app)
                return rule?.isNeverTranslated == true || rule?.isKeptOutOfHistory == true
            }
            guard !isLeftOut else { return nil }
            return HistoryItem(original: state.block.text, translation: text)
        }
        guard !items.isEmpty else { return nil }
        self.init(id: id, date: date, source: snapshot.sources.first, target: snapshot.target, items: items)
    }

    public var translatedText: String { items.map(\.translation).joined(separator: "\n") }
    public var originalText: String { items.map(\.original).joined(separator: "\n") }
}

extension CapturedImage {
    /// Every app a block has text of. Lines of two windows that touch can end up in one block, and even one line can.
    fileprivate func apps(under block: TextBlock) -> Set<String> {
        let boxes = [block.box] + block.lines.map(\.box)
        return Set(boxes.flatMap { box in
            (0...8).compactMap { step in
                let place = CGFloat(step) / 8
                // Along the line, which may be a vertical one.
                let point = box.width >= box.height
                    ? CGRect(x: box.minX + box.width * place, y: box.midY, width: 0, height: 0)
                    : CGRect(x: box.midX, y: box.minY + box.height * place, width: 0, height: 0)
                return app(at: point)
            }
        })
    }
}

extension [HistoryEntry] {
    /// Entries that hold every word of `query`, in either language.
    public func matching(_ query: String) -> [HistoryEntry] {
        let terms = TextSearch(query)
        guard !terms.isEmpty else { return self }
        return filter { terms.matches($0.originalText + "\n" + $0.translatedText) }
    }
}

/// Case, accents and full-width forms don't matter.
struct TextSearch {
    private let terms: [Substring]

    init(_ query: String) { terms = Self.folded(query).split(whereSeparator: \.isWhitespace) }

    var isEmpty: Bool { terms.isEmpty }

    func matches(_ text: String) -> Bool {
        guard !terms.isEmpty else { return true }
        let text = Self.folded(text)
        return terms.allSatisfy { text.contains($0) }
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

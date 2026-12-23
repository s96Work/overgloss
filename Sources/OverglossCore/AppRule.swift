import Foundation

/// Where translations are shown.
public enum DisplayStyle: String, Sendable, Codable, CaseIterable {
    /// On top of the original text.
    case inPlace
    /// In a list beside it. The original stays visible.
    case sidePanel
}

/// "Always for this app". Holds the app's bundle identifier and choices, never anything from the screen.
public struct AppRule: Sendable, Equatable, Codable, Identifiable {
    public let app: String
    /// Everything in this app is in this language.
    public var source: LanguageTag?
    public var style: DisplayStyle?
    public var isNeverTranslated: Bool
    /// Translated, but never written into the history.
    public var isKeptOutOfHistory: Bool

    public var id: String { app }
    /// Says nothing any more, so it can go.
    public var isEmpty: Bool { source == nil && style == nil && !isNeverTranslated && !isKeptOutOfHistory }

    public init(
        app: String, source: LanguageTag? = nil, style: DisplayStyle? = nil, isNeverTranslated: Bool = false,
        isKeptOutOfHistory: Bool = false
    ) {
        self.app = app
        self.source = source
        self.style = style
        self.isNeverTranslated = isNeverTranslated
        self.isKeptOutOfHistory = isKeptOutOfHistory
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        app = try values.decode(String.self, forKey: .app)
        source = try? values.decode(LanguageTag.self, forKey: .source)
        style = try? values.decode(DisplayStyle.self, forKey: .style)
        isNeverTranslated = (try? values.decode(Bool.self, forKey: .isNeverTranslated)) ?? false
        isKeptOutOfHistory = (try? values.decode(Bool.self, forKey: .isKeptOutOfHistory)) ?? false
    }
}

extension [AppRule] {
    public func rule(for app: String?) -> AppRule? { app.flatMap { app in first { $0.app == app } } }

    /// Changes one app's rule, and drops it when nothing is left of it. New ones go to the end.
    public mutating func change(_ app: String, _ change: (inout AppRule) -> Void) {
        var rule = rule(for: app) ?? AppRule(app: app)
        change(&rule)
        let index = firstIndex { $0.app == app }
        switch (index, rule.isEmpty) {
        case (let index?, true): remove(at: index)
        case (let index?, false): self[index] = rule
        case (nil, true): break
        case (nil, false): append(rule)
        }
    }
}

/// Damaged entries are skipped, so that one doesn't cost the user all the others.
struct Tolerant<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
}

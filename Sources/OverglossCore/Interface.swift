import Foundation

/// The languages the app itself speaks. Not the ones it translates.
public enum InterfaceLanguage: String, Sendable, CaseIterable {
    case english = "en"
    case korean = "ko"

    /// `preferred` is what macOS chose for the app: the first language of the user, or the one they gave this
    /// app in System Settings.
    public init(preferred: [String]) {
        let known = preferred.lazy.compactMap { InterfaceLanguage(rawValue: LanguageTag(bcp47: $0).languageCode) }
        self = known.first ?? .english
    }

    public static var current: InterfaceLanguage { scoped ?? chosen.value }

    /// Once, when the app starts. Windows and menus that are open don't change.
    public static func use(_ language: InterfaceLanguage) { chosen.value = language }

    /// For tests, which run side by side.
    @TaskLocal public static var scoped: InterfaceLanguage?

    private static let chosen = Choice()

    private final class Choice: @unchecked Sendable {
        private let lock = NSLock()
        private var language = InterfaceLanguage.english
        var value: InterfaceLanguage {
            get { lock.withLock { language } }
            set { lock.withLock { language = newValue } }
        }
    }

    public var locale: Locale { Locale(identifier: rawValue) }

    /// The English texts are the keys, so they need no table.
    var table: [String: String] {
        switch self {
        case .english: [:]
        case .korean: Korean.texts
        }
    }
}

/// A text of the interface, in the language of the interface. Always with the English text right there:
/// `tr("Remove \(name)?")`. A test reads the source code and looks for every one of them in the tables.
public func tr(_ phrase: Phrase) -> String { phrase.text(in: .current) }

/// An English text, with its values taken out: "Remove {1}?".
public struct Phrase: Sendable, Equatable, ExpressibleByStringInterpolation {
    public let key: String
    let values: [String]

    public init(stringLiteral value: String) {
        key = value
        values = []
    }

    public init(stringInterpolation: Interpolation) {
        key = stringInterpolation.key
        values = stringInterpolation.values
    }

    public struct Interpolation: StringInterpolationProtocol {
        var key = "", values: [String] = []
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) { key += literal }
        public mutating func appendInterpolation(_ value: String) { append(value) }
        public mutating func appendInterpolation(_ value: Int) { append(String(value)) }

        private mutating func append(_ value: String) {
            values.append(value)
            key += "{\(values.count)}"
        }
    }

    public func text(in language: InterfaceLanguage) -> String {
        guard !values.isEmpty || language != .english else { return key }
        return Self.fill(language.table[key] ?? key, values)
    }

    /// Puts the values in. In Korean, the word after a value depends on how the value ends: `{1}(을/를)`.
    static func fill(_ pattern: String, _ values: [String]) -> String {
        var result = "", rest = Substring(pattern)
        while let open = rest.firstIndex(of: "{") {
            result += rest[..<open]
            rest = rest[open...]
            guard let close = rest.firstIndex(of: "}"), let number = Int(rest[rest.index(after: open)..<close]),
                values.indices.contains(number - 1)
            else {
                result.append(rest.removeFirst())
                continue
            }
            let value = values[number - 1]
            result += value
            rest = rest[rest.index(after: close)...]
            if let particle = Korean.particle(at: rest) {
                result += particle.after(value)
                rest = rest[particle.end...]
            }
        }
        return result + rest
    }
}

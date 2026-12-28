import Foundation

public struct EngineID: Hashable, Sendable, Codable, RawRepresentable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let apple = EngineID(rawValue: "apple")
    /// The local AI, from phase 2a on.
    public static let hyMT3 = EngineID(rawValue: "hy-mt3")
    /// Claude, with the user's own key. Used only when they chose it.
    public static let claude = EngineID(rawValue: "claude")
    /// Not an engine: the user's own glossary answered.
    public static let glossary = EngineID(rawValue: "glossary")

    public var displayName: String {
        switch self {
        case .apple: tr("Apple Translation")
        case .hyMT3: "Hy-MT3"
        case .claude: "Claude"
        case .glossary: tr("Your Glossary")
        default: rawValue
        }
    }
}

/// Where the text goes. Only ever chosen by the user, never changed by a fallback.
public enum PrivacyTier: Sendable, Hashable {
    case onDevice
    case cloud(provider: String)
}

public enum PairSupport: Sendable, Equatable {
    case ready, needsDownload, unsupported
}

public struct TranslationSegment: Sendable, Equatable {
    public let id: Int
    public let text: String
    /// Text next to it in the same window, for engines that ask for it with `usesContext`.
    public let context: [String]
    /// Glossary entries in the text, for engines that say `usesTerms`.
    public let terms: [GlossaryTerm]

    public init(id: Int, text: String, context: [String] = [], terms: [GlossaryTerm] = []) {
        self.id = id
        self.text = text
        self.context = context
        self.terms = terms
    }
}

/// Segments of one language pair.
public struct TranslationJob: Sendable {
    /// Nil only for engines that don't need it.
    public let source: LanguageTag?
    public let target: LanguageTag
    public let segments: [TranslationSegment]
    /// Whose windows the text comes from. A cloud engine sends nothing without it.
    public let seen: ScreenApps?

    public init(source: LanguageTag?, target: LanguageTag, segments: [TranslationSegment], seen: ScreenApps? = nil) {
        self.source = source
        self.target = target
        self.segments = segments
        self.seen = seen
    }
}

public struct TranslatedBlock: Sendable, Equatable {
    public let id: Int
    public let text: String
    /// False while an engine is still writing this block.
    public let isFinal: Bool

    public init(id: Int, text: String, isFinal: Bool = true) {
        self.id = id
        self.text = text
        self.isFinal = isFinal
    }
}

/// Something that translates. The rules every engine follows are in `EngineContract`.
public protocol TranslationEngine: Sendable {
    var id: EngineID { get }
    var privacy: PrivacyTier { get }
    /// Part of the cache key, so a changed model never returns old results.
    var version: String { get }
    var needsSourceLanguage: Bool { get }
    func support(from source: LanguageTag?, to target: LanguageTag) async -> PairSupport
    /// Results come in any order. A segment that fails on its own is left out; an error
    /// thrown by the stream means the segments without a final result all failed.
    /// Ending the stream's consumer stops the work.
    func translate(_ job: TranslationJob) -> AsyncThrowingStream<TranslatedBlock, any Error>
    /// True when text nearby changes how this one is translated.
    func usesContext(for text: String) -> Bool
    /// True when it has a reliable way to use the glossary inside a sentence.
    var usesTerms: Bool { get }
    /// What to tell the user when `support` says that a download is needed.
    func missing(from source: LanguageTag?, to target: LanguageTag) async -> OverglossError
}

extension TranslationEngine {
    public func usesContext(for text: String) -> Bool { false }
    public var usesTerms: Bool { false }
    public func missing(from source: LanguageTag?, to target: LanguageTag) async -> OverglossError {
        source.map { .pairNotDownloaded(from: $0, to: target) } ?? .unknownSource
    }
}

/// Which engine handles a language pair.
public enum Route: Sendable, Equatable {
    case engine(EngineID)
    /// `readyNow` is another engine that could do it without the download.
    case offerDownload(EngineID, readyNow: EngineID?)
    case noEngine
}

/// Picks the first engine, in the user's order, that supports a pair.
///
/// An engine that lacks only a download still comes first: skipping it silently would change
/// the engine without telling anyone. Cloud engines are never picked unless the user selected one.
/// Chinese is the exception among the Mac's own engines: the local AI does it whenever it is ready.
public struct EngineRouter: Sendable {
    private let engines: [any TranslationEngine]

    public init(order: [any TranslationEngine], selectedCloudEngine: EngineID? = nil) {
        engines = order.filter { $0.privacy == .onDevice || $0.id == selectedCloudEngine }
    }

    /// Without any cloud engine: for captures that stay on the Mac, and for live mode.
    public var onDevice: EngineRouter { EngineRouter(order: engines) }
    public var hasCloudEngine: Bool { engines.contains { $0.privacy != .onDevice } }

    public func engine(_ id: EngineID) -> (any TranslationEngine)? { engines.first { $0.id == id } }

    public func route(from source: LanguageTag?, to target: LanguageTag) async -> Route {
        var missing: EngineID?
        for engine in await order(from: source, to: target) where source != nil || !engine.needsSourceLanguage {
            switch await engine.support(from: source, to: target) {
            case .ready:
                if let missing { return .offerDownload(missing, readyNow: engine.id) }
                return .engine(engine.id)
            case .needsDownload:
                missing = missing ?? engine.id
            case .unsupported:
                continue
            }
        }
        return missing.map { .offerDownload($0, readyNow: nil) } ?? .noEngine
    }

    private func order(from source: LanguageTag?, to target: LanguageTag) async -> [any TranslationEngine] {
        guard source?.languageCode == "zh" || target.languageCode == "zh", let ai = engine(.hyMT3),
            await ai.support(from: source, to: target) == .ready
        else { return engines }
        return engines.filter { $0.privacy != .onDevice } + [ai] + engines.filter { $0.privacy == .onDevice && $0.id != ai.id }
    }
}

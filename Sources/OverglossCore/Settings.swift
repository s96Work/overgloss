import Foundation

/// A global shortcut, by hardware key code so that it works on every keyboard layout.
public struct Shortcut: Sendable, Equatable, Hashable, Codable {
    public struct Modifiers: OptionSet, Sendable, Hashable, Codable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)

        /// In the order macOS writes them.
        public var symbols: String {
            (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
                + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
        }
    }

    public let keyCode: UInt32
    public let modifiers: Modifiers

    public init(keyCode: UInt32, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// A shortcut that would get in the way of typing is refused.
    public var isUsable: Bool { !modifiers.isDisjoint(with: [.control, .option, .command]) }

    /// ⌃⌥T
    public static let translateArea = Shortcut(keyCode: 0x11, modifiers: [.control, .option])
    /// ⌃⌥F
    public static let translateDisplay = Shortcut(keyCode: 0x03, modifiers: [.control, .option])
    /// ⌃⌥W
    public static let translateWindow = Shortcut(keyCode: 0x0D, modifiers: [.control, .option])
    /// ⌃⌥R, for repeat
    public static let translateLastArea = Shortcut(keyCode: 0x0F, modifiers: [.control, .option])
    /// ⌃⌥L
    public static let liveArea = Shortcut(keyCode: 0x25, modifiers: [.control, .option])
    /// ⌃⌥⇧L
    public static let stopLiveArea = Shortcut(keyCode: 0x25, modifiers: [.control, .option, .shift])
}

/// What a global shortcut can do, in the order of the settings. The raw value names its slot in the system call.
public enum ShortcutAction: UInt32, Sendable, CaseIterable {
    case area = 1, lastArea = 4, display = 2, window = 3
    /// Starts a live area, and then pauses and resumes it.
    case live = 5
    case stopLive = 6
}

public enum SetupStep: String, Sendable, Codable, CaseIterable {
    case welcome, target, permission, reads, downloads, shortcuts, tryIt, done
}

/// Which engine gets the first try. The first two work on the Mac.
public enum EnginePreference: String, Sendable, Codable, CaseIterable {
    /// Apple Translation, and the local AI where Apple lacks the language.
    case automatic
    case preferAI
    /// The user's own cloud engine. Counts only while it is turned on: ask `AppSettings.usesCloud`.
    case cloud = "claude"
}

/// Everything the app remembers. Never screen content.
public struct AppSettings: Sendable, Equatable, Codable {
    public var target: LanguageTag = .english
    public var reads: [LanguageTag] = []
    public var areaShortcut: Shortcut? = .translateArea
    public var displayShortcut: Shortcut? = .translateDisplay
    public var windowShortcut: Shortcut? = .translateWindow
    public var lastAreaShortcut: Shortcut? = .translateLastArea
    public var liveShortcut: Shortcut? = .liveArea
    public var stopLiveShortcut: Shortcut? = .stopLiveArea
    public var displayStyle: DisplayStyle = .inPlace
    public var appRules: [AppRule] = []
    public var glossary = Glossary()
    public var history = HistoryPolicy()
    public var cloud = CloudSettings()
    /// Where setup continues after a restart.
    public var setupStep: SetupStep = .welcome
    public var engine: EnginePreference = .automatic {
        didSet { if engine != .cloud { macEngine = engine } }
    }
    /// The last choice that works on the Mac. It goes on counting there while the cloud is selected: for live mode,
    /// for "Translate on This Mac", and when the cloud is turned off again.
    public private(set) var macEngine: EnginePreference = .automatic
    /// The AI model the user chose, by its ID. Nil lets the app choose among the downloaded ones.
    public var aiModel: String?
    /// Measured on this Mac, in tokens a second, by model ID.
    public var aiSpeeds: [String: Double] = [:]

    public init() {}

    public subscript(_ action: ShortcutAction) -> Shortcut? {
        get { self[keyPath: Self.path(action)] }
        set { self[keyPath: Self.path(action)] = newValue }
    }

    public var shortcuts: [ShortcutAction: Shortcut] {
        ShortcutAction.allCases.reduce(into: [:]) { $0[$1] = self[$1] }
    }

    /// Actions whose shortcut an earlier one has too. They don't get it.
    public var duplicateShortcuts: Set<ShortcutAction> {
        var used: Set<Shortcut> = []
        return Set(ShortcutAction.allCases.filter { action in self[action].map { !used.insert($0).inserted } ?? false })
    }

    private static func path(_ action: ShortcutAction) -> WritableKeyPath<AppSettings, Shortcut?> {
        switch action {
        case .area: \.areaShortcut
        case .lastArea: \.lastAreaShortcut
        case .display: \.displayShortcut
        case .window: \.windowShortcut
        case .live: \.liveShortcut
        case .stopLive: \.stopLiveShortcut
        }
    }

    public var preferences: LanguagePreferences {
        var preferences = LanguagePreferences(target: target, reads: reads, appRules: appRules, glossary: glossary, neverSend: cloud.neverSend)
        // Said with every capture, so that turning the cloud off counts from this moment on.
        preferences.staysOnMac = !usesCloud
        return preferences
    }

    public init(from decoder: any Decoder) throws {
        // A missing or unreadable value falls back to its default, so an older or newer
        // version of the app never loses the rest of the settings.
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        target = (try? values.decode(LanguageTag.self, forKey: .target)) ?? defaults.target
        reads = (try? values.decode([LanguageTag].self, forKey: .reads)) ?? defaults.reads
        areaShortcut = Self.shortcut(values, .areaShortcut, defaults.areaShortcut)
        displayShortcut = Self.shortcut(values, .displayShortcut, defaults.displayShortcut)
        windowShortcut = Self.shortcut(values, .windowShortcut, defaults.windowShortcut)
        lastAreaShortcut = Self.shortcut(values, .lastAreaShortcut, defaults.lastAreaShortcut)
        liveShortcut = Self.shortcut(values, .liveShortcut, defaults.liveShortcut)
        stopLiveShortcut = Self.shortcut(values, .stopLiveShortcut, defaults.stopLiveShortcut)
        // Newer than the first three. After an update they must not take what the user chose for another action.
        let newer: [(ShortcutAction, CodingKeys)] = [
            (.lastArea, .lastAreaShortcut), (.live, .liveShortcut), (.stopLive, .stopLiveShortcut),
        ]
        for (action, key) in newer where !values.contains(key) {
            if ShortcutAction.allCases.contains(where: { $0 != action && self[$0] == self[action] }) { self[action] = nil }
        }
        displayStyle = (try? values.decode(DisplayStyle.self, forKey: .displayStyle)) ?? defaults.displayStyle
        appRules = ((try? values.decode([Tolerant<AppRule>].self, forKey: .appRules)) ?? []).compactMap(\.value)
        glossary = (try? values.decode(Glossary.self, forKey: .glossary)) ?? defaults.glossary
        history = (try? values.decode(HistoryPolicy.self, forKey: .history)) ?? defaults.history
        cloud = (try? values.decode(CloudSettings.self, forKey: .cloud)) ?? defaults.cloud
        setupStep = (try? values.decode(SetupStep.self, forKey: .setupStep)) ?? defaults.setupStep
        let chosen = (try? values.decode(EnginePreference.self, forKey: .engine)) ?? defaults.engine
        let onMac = chosen == .cloud ? try? values.decode(EnginePreference.self, forKey: .macEngine) : chosen
        macEngine = onMac == .cloud ? .automatic : onMac ?? .automatic
        // Selected but not agreed to: the settings would show nothing as chosen.
        engine = chosen == .cloud && !cloud.isAgreed ? macEngine : chosen
        aiModel = try? values.decode(String.self, forKey: .aiModel)
        aiSpeeds = (try? values.decode([String: Double].self, forKey: .aiSpeeds)) ?? defaults.aiSpeeds
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(target, forKey: .target)
        try values.encode(reads, forKey: .reads)
        // Written even when nil, so that "no shortcut" survives.
        try values.encode(areaShortcut, forKey: .areaShortcut)
        try values.encode(displayShortcut, forKey: .displayShortcut)
        try values.encode(windowShortcut, forKey: .windowShortcut)
        try values.encode(lastAreaShortcut, forKey: .lastAreaShortcut)
        try values.encode(liveShortcut, forKey: .liveShortcut)
        try values.encode(stopLiveShortcut, forKey: .stopLiveShortcut)
        try values.encode(displayStyle, forKey: .displayStyle)
        try values.encode(appRules, forKey: .appRules)
        try values.encode(glossary, forKey: .glossary)
        try values.encode(history, forKey: .history)
        try values.encode(cloud, forKey: .cloud)
        try values.encode(setupStep, forKey: .setupStep)
        try values.encode(engine, forKey: .engine)
        try values.encode(macEngine, forKey: .macEngine)
        try values.encodeIfPresent(aiModel, forKey: .aiModel)
        try values.encode(aiSpeeds, forKey: .aiSpeeds)
    }

    private enum CodingKeys: String, CodingKey {
        case target, reads, areaShortcut, displayShortcut, windowShortcut, displayStyle, appRules, setupStep
        case lastAreaShortcut, liveShortcut, stopLiveShortcut
        case engine, macEngine, aiModel, aiSpeeds, glossary, history, cloud
    }

    private static func shortcut(
        _ values: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys, _ fallback: Shortcut?
    ) -> Shortcut? {
        guard values.contains(key) else { return fallback }
        if (try? values.decodeNil(forKey: key)) == true { return nil }
        guard let value = try? values.decode(Shortcut.self, forKey: key), value.isUsable else { return fallback }
        return value
    }

    /// Suggestions for a new user: translate into their first language, and read English
    /// (or Korean, for an English speaker).
    public static func suggested(systemLanguages: [String]) -> AppSettings {
        var settings = AppSettings()
        let languages = systemLanguages.map { LanguageTag(bcp47: $0) }
        settings.target = languages.first?.withoutRegion ?? .english
        let others = languages.dropFirst().map(\.withoutRegion)
            .filter { !$0.isSameLanguage(as: settings.target) }
        settings.reads = others.first.map { [$0] }
            ?? [settings.target.isSameLanguage(as: .english) ? .korean : .english]
        return settings
    }
}

/// Keeps settings in the app's preferences.
public struct SettingsStore {
    private let defaults: UserDefaults
    private static let key = "settings"

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Nil on first launch.
    public func load() -> AppSettings? {
        guard let data = defaults.data(forKey: Self.key) else { return nil }
        return try? JSONDecoder().decode(AppSettings.self, from: data)
    }

    public func save(_ settings: AppSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

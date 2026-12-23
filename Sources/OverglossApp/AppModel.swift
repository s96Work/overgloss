import AppKit
import EngineApple
import EngineLlama
import Observation
import OCRTesseract
import OverglossCore
import OverglossMac

/// A pair the user is likely to need, and whether it is on the Mac.
struct LanguagePair: Hashable, Identifiable {
    let source: LanguageTag
    let target: LanguageTag
    var id: Self { self }
    var title: String { "\(source.displayName()) to \(target.displayName())" }
}

/// What the whole app shares: settings, permission, languages and the services behind them.
@MainActor
@Observable
final class AppModel {
    enum ShortcutSlot: UInt32, CaseIterable {
        case area = 1, display = 2, window = 3
        var title: String {
            switch self {
            case .area: "Translate an area"
            case .display: "Translate the display"
            case .window: "Translate the front window"
            }
        }
    }

    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            store.save(settings)
            if settings.areaShortcut != oldValue.areaShortcut
                || settings.displayShortcut != oldValue.displayShortcut
                || settings.windowShortcut != oldValue.windowShortcut
            {
                registerShortcuts()
            }
            if settings.history != oldValue.history { history.use(settings.history) }
            if settings.aiModel != oldValue.aiModel { ai.choose(settings.aiModel) }
            let orderChanged = settings.engine != oldValue.engine
            if orderChanged {
                let router = router
                Task { await coordinator.use(router) }
            }
            if orderChanged || settings.preferences != oldValue.preferences {
                Task { await refresh() }
                languagesChanged()
            }
        }
    }

    private(set) var isPermitted: Bool
    /// Every language some engine can translate, by name. Empty until asked for.
    private(set) var translatable: [LanguageTag] = []
    /// The ones Apple can translate on this Mac.
    private(set) var appleLanguages: [LanguageTag] = []
    /// Languages Vision can read on this Mac.
    private(set) var appleReads: [LanguageTag] = []
    /// Those, and the ones Tesseract reads.
    private(set) var readable: [LanguageTag] = []
    /// Whether Apple has the pair.
    private(set) var support: [LanguagePair: PairSupport] = [:]
    let ai: LocalAI
    /// Language data for reading what Vision can't.
    let reading: ReadingLibrary
    let history: HistoryModel
    private(set) var shortcutProblems: [ShortcutSlot: String] = [:]

    @ObservationIgnored let log: DiagnosticsLog
    @ObservationIgnored let coordinator: TranslationCoordinator
    @ObservationIgnored let capture: any ScreenCapturing
    @ObservationIgnored var shortcutActions: (area: () -> Void, display: () -> Void, window: () -> Void) =
        ({}, {}, {})
    @ObservationIgnored var showHistory: () -> Void = {}
    /// For live mode, which goes on while settings change.
    @ObservationIgnored var languagesChanged: () -> Void = {}
    @ObservationIgnored var cleared: () async -> Void = {}
    /// One for everything, so that live mode knows what was translated before.
    @ObservationIgnored private let cache = TranslationCache()
    @ObservationIgnored private let engine: any TranslationEngine
    @ObservationIgnored private let checkPermission: () -> Bool
    @ObservationIgnored private let recognizer: any TextRecognizing
    @ObservationIgnored private let store: SettingsStore

    /// Tests pass others.
    init(
        store: SettingsStore = SettingsStore(), engine: any TranslationEngine = AppleEngine(), ai: LocalAI? = nil, reading: ReadingLibrary? = nil,
        capture: any ScreenCapturing = ScreenCaptureService(), historyFolder: URL = HistoryModel.folder,
        checkPermission: @escaping () -> Bool = { ScreenPermission.isGranted }
    ) {
        // One helper process does both: it reads lines and runs the AI model.
        let helper = XPCHelper(), log = DiagnosticsLog()
        let reading = reading ?? ReadingLibrary(helper: helper, log: log)
        self.reading = reading
        self.capture = capture
        let recognizer = OCRRouter(first: VisionTextRecognizer(), reader: reading.reader)
        self.engine = engine
        self.checkPermission = checkPermission
        isPermitted = checkPermission()
        self.recognizer = recognizer
        self.log = log
        self.store = store
        let settings = store.load() ?? .suggested(systemLanguages: Locale.preferredLanguages)
        self.settings = settings
        history = HistoryModel(folder: historyFolder, policy: settings.history, log: log)
        let ai = ai ?? LocalAI(helper: helper, chosen: settings.aiModel, speeds: settings.aiSpeeds, log: log)
        self.ai = ai
        coordinator = Self.makeCoordinator(
            engines: Self.order(engine, ai.engine, settings.engine), recognizer: recognizer, log: log, cache: cache)
        ai.onChange = { [weak self] in
            guard let self else { return }
            if self.settings.aiSpeeds != self.ai.speeds { self.settings.aiSpeeds = self.ai.speeds }
        }
    }

    private static func order(
        _ apple: any TranslationEngine, _ ai: any TranslationEngine, _ preference: EnginePreference
    ) -> [any TranslationEngine] {
        switch preference {
        case .automatic: [apple, ai]
        case .preferAI: [ai, apple]
        }
    }

    var router: EngineRouter { EngineRouter(order: Self.order(engine, ai.engine, settings.engine)) }

    static func makeCoordinator(
        engine: any TranslationEngine, recognizer: any TextRecognizing, log: any DiagnosticLogging
    ) -> TranslationCoordinator {
        makeCoordinator(engines: [engine], recognizer: recognizer, log: log)
    }

    static func makeCoordinator(
        engines: [any TranslationEngine], recognizer: any TextRecognizing, log: any DiagnosticLogging,
        cache: TranslationCache = TranslationCache()
    ) -> TranslationCoordinator {
        TranslationCoordinator(
            recognizer: recognizer, grouper: BlockGrouper(words: SystemWordChecker()),
            resolver: LanguageResolver(detector: SystemLanguageDetector()), router: EngineRouter(order: engines),
            cache: cache, words: SystemWordSplitter(), log: log)
    }

    func makeLiveSession() -> LiveSession {
        LiveSession(
            recognizer: recognizer, grouper: BlockGrouper(words: SystemWordChecker()),
            resolver: LanguageResolver(detector: SystemLanguageDetector()), router: router, cache: cache,
            preferences: settings.preferences, words: SystemWordSplitter(), log: log)
    }

    /// The pairs the ticked languages need.
    var neededPairs: [LanguagePair] {
        settings.reads.filter { !$0.isSameLanguage(as: settings.target) }
            .map { LanguagePair(source: $0, target: settings.target) }
    }

    /// The pairs Apple can do, with or without a download.
    var applePairs: [LanguagePair] { neededPairs.filter { support[$0] != .unsupported } }

    /// How well a language is read by Tesseract. Nil when Vision reads it, or nobody does.
    func readingEntry(for language: LanguageTag) -> ReadingLanguage? {
        guard !appleReads.isEmpty, !appleReads.contains(where: { $0.isSameLanguage(as: language) }) else { return nil }
        return ReadingCatalog.entry(for: language)
    }

    /// The language data the ticked languages need.
    var neededReading: [ReadingLanguage] { settings.reads.compactMap(readingEntry) }

    /// Something the user wants to translate goes through the local AI.
    var needsAI: Bool {
        if settings.engine == .preferAI { return true }
        guard !appleLanguages.isEmpty else { return false }
        return !appleLanguages.contains { $0.isSameLanguage(as: settings.target) }
            || neededPairs.contains { support[$0] == .unsupported }
    }

    /// Languages that can be both read and translated, for "languages I read".
    var sourceChoices: [LanguageTag] {
        translatable.filter { language in
            readable.contains { $0.isSameLanguage(as: language) } && !language.isSameLanguage(as: settings.target)
        }
    }

    /// False when macOS has no such target, for example because it is the Mac's own language.
    var canTranslateIntoTarget: Bool {
        translatable.isEmpty || translatable.contains { $0.isSameLanguage(as: settings.target) }
    }

    func setReads(_ language: LanguageTag, _ isOn: Bool) {
        settings.reads.removeAll { $0.isSameLanguage(as: language) }
        if isOn { settings.reads.append(language) }
    }

    /// Looks again at everything the user can change outside the app.
    func refresh() async {
        isPermitted = checkPermission()
        if translatable.isEmpty {
            appleLanguages = Self.tidy(await AppleEngine.supportedLanguages())
            translatable = Self.tidy(appleLanguages + HyLanguages.targets)
        }
        if appleReads.isEmpty {
            appleReads = Self.tidy(await recognizer.supportedLanguages())
            readable = Self.tidy(appleReads + ReadingCatalog.offered.map(\.language))
        }
        for pair in neededPairs { support[pair] = await engine.support(from: pair.source, to: pair.target) }
    }

    /// One entry per language, without regional forms, sorted by name.
    private static func tidy(_ languages: [LanguageTag]) -> [LanguageTag] {
        Array(Set(languages.map(\.withoutRegion))).sorted { $0.displayName() < $1.displayName() }
    }

    // MARK: - Shortcuts

    func shortcut(_ slot: ShortcutSlot) -> Shortcut? {
        switch slot {
        case .area: settings.areaShortcut
        case .display: settings.displayShortcut
        case .window: settings.windowShortcut
        }
    }

    func setShortcut(_ shortcut: Shortcut?, for slot: ShortcutSlot) {
        switch slot {
        case .area: settings.areaShortcut = shortcut
        case .display: settings.displayShortcut = shortcut
        case .window: settings.windowShortcut = shortcut
        }
    }

    func registerShortcuts() {
        shortcutProblems = [:]
        var used: Set<Shortcut> = []
        for slot in ShortcutSlot.allCases {
            if let shortcut = shortcut(slot), !used.insert(shortcut).inserted {
                shortcutProblems[slot] = "Another action uses the same shortcut."
            }
            let isDuplicate = shortcutProblems[slot] != nil
            do {
                try HotKeyCenter.shared.set(isDuplicate ? nil : shortcut(slot), slot: slot.rawValue) { [weak self] in
                    switch slot {
                    case .area: self?.shortcutActions.area()
                    case .display: self?.shortcutActions.display()
                    case .window: self?.shortcutActions.window()
                    }
                }
            } catch {
                shortcutProblems[slot] = "Another app already uses this shortcut. Choose a different one."
            }
        }
    }

    /// So that a shortcut can be typed into the field without starting it.
    func pauseShortcuts() { HotKeyCenter.shared.removeAll() }

    // MARK: - Privacy

    func clearEverything() {
        Task {
            // Nothing may still be translating when the cache is emptied, or its answer would be remembered.
            await cleared()
            await coordinator.cancel()
            await coordinator.clearCache()
        }
    }
}

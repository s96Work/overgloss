import AppKit
import EngineApple
import Observation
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
            if settings.preferences != oldValue.preferences { Task { await refresh() } }
        }
    }

    private(set) var isPermitted: Bool
    /// Languages Apple can translate on this Mac, by name. Empty until asked for.
    private(set) var translatable: [LanguageTag] = []
    /// Languages Vision can read on this Mac.
    private(set) var readable: [LanguageTag] = []
    private(set) var support: [LanguagePair: PairSupport] = [:]
    private(set) var shortcutProblems: [ShortcutSlot: String] = [:]

    @ObservationIgnored let log: DiagnosticsLog
    @ObservationIgnored let coordinator: TranslationCoordinator
    @ObservationIgnored let capture: any ScreenCapturing = ScreenCaptureService()
    @ObservationIgnored var shortcutActions: (area: () -> Void, display: () -> Void, window: () -> Void) =
        ({}, {}, {})
    @ObservationIgnored private let engine: any TranslationEngine
    @ObservationIgnored private let checkPermission: () -> Bool
    @ObservationIgnored private let recognizer: VisionTextRecognizer
    @ObservationIgnored private let store: SettingsStore

    /// Tests pass another engine or permission.
    init(
        store: SettingsStore = SettingsStore(), engine: any TranslationEngine = AppleEngine(),
        checkPermission: @escaping () -> Bool = { ScreenPermission.isGranted }
    ) {
        let recognizer = VisionTextRecognizer(), log = DiagnosticsLog()
        self.engine = engine
        self.checkPermission = checkPermission
        isPermitted = checkPermission()
        self.recognizer = recognizer
        self.log = log
        self.store = store
        settings = store.load() ?? .suggested(systemLanguages: Locale.preferredLanguages)
        coordinator = Self.makeCoordinator(engine: engine, recognizer: recognizer, log: log)
    }

    static func makeCoordinator(
        engine: any TranslationEngine, recognizer: any TextRecognizing, log: any DiagnosticLogging
    ) -> TranslationCoordinator {
        TranslationCoordinator(
            recognizer: recognizer, grouper: BlockGrouper(words: SystemWordChecker()),
            resolver: LanguageResolver(detector: SystemLanguageDetector()), router: EngineRouter(order: [engine]),
            log: log)
    }

    /// The pairs the ticked languages need.
    var neededPairs: [LanguagePair] {
        settings.reads.filter { !$0.isSameLanguage(as: settings.target) }
            .map { LanguagePair(source: $0, target: settings.target) }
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
        if translatable.isEmpty { translatable = Self.tidy(await AppleEngine.supportedLanguages()) }
        if readable.isEmpty { readable = Self.tidy(await recognizer.supportedLanguages()) }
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
            await coordinator.cancel()
            await coordinator.clearCache()
        }
    }
}

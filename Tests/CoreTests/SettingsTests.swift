import Foundation
import OverglossCore
import Testing

@Suite("Settings")
struct SettingsTests {
    private func decode(_ json: String) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
    }

    @Test("settings survive saving, including a removed shortcut")
    func roundTrip() throws {
        let name = "app.overgloss.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        #expect(store.load() == nil)
        var settings = AppSettings()
        settings.target = .korean
        settings.reads = [.english, .japanese]
        settings.displayShortcut = nil
        settings.setupStep = .downloads
        settings.windowShortcut = nil
        settings.displayStyle = .sidePanel
        settings.appRules = [AppRule(app: "com.example.chat", source: .japanese, style: .inPlace)]
        store.save(settings)
        #expect(store.load() == settings)
    }

    @Test("unknown or damaged values fall back one by one")
    func tolerant() throws {
        let settings = try decode(#"{"target":"ko","reads":5,"setupStep":"future","areaShortcut":{"keyCode":1,"modifiers":4},"new":1}"#)
        #expect(settings.target == .korean)
        #expect(settings.reads.isEmpty)
        #expect(settings.setupStep == .welcome)
        #expect(settings.areaShortcut == .translateArea)
        #expect(try decode("{}") == AppSettings())
        // One damaged rule doesn't cost the others.
        let rules = try decode(
            #"{"displayStyle":"hologram","appRules":[{"app":"a","isNeverTranslated":true},{"source":"ko"},{"app":"b","style":"future","source":"ko"}]}"#)
        #expect(rules.displayStyle == .inPlace)
        #expect(rules.appRules == [AppRule(app: "a", isNeverTranslated: true), AppRule(app: "b", source: .korean)])
    }

    @Test("shortcuts need a modifier other than Shift")
    func shortcuts() {
        #expect(Shortcut.translateArea.isUsable)
        #expect(Shortcut.translateArea.modifiers.symbols == "⌃⌥")
        #expect(!Shortcut(keyCode: 1, modifiers: [.shift]).isUsable)
        #expect(!Shortcut(keyCode: 1, modifiers: []).isUsable)
    }

    @Test("suggestions follow the Mac's languages", arguments: [
        (["ko-KR", "en-US"], "ko", "en"), (["en-GB"], "en", "ko"), (["ko-KR"], "ko", "en"),
        (["zh-Hant-TW", "ja-JP"], "zh-Hant", "ja"), ([], "en", "ko"), (["en-US", "en-GB", "ko-KR"], "en", "ko"),
    ])
    func suggestions(system: [String], target: String, reads: String) {
        let settings = AppSettings.suggested(systemLanguages: system)
        #expect(settings.target == tag(target))
        #expect(settings.reads == [tag(reads)])
    }

    @Test("every error has a message and a unique code, and none holds an underlying description")
    func errors() {
        let all: [OverglossError] = [
            .permissionMissing, .captureFailed, .noWindow, .appExcluded, .protectedContent, .noText, .nothingToTranslate, .readingFailed,
            .alreadyInTarget(.english), .unknownSource, .unsupportedPair(from: .korean, to: .english),
            .unsupportedPair(from: nil, to: .english), .pairNotDownloaded(from: .japanese, to: .english),
            .engineFailed, .badResponse, .cancelled, .readingDataMissing(.korean, bytes: 1_000_000), .unreadText,
        ]
        #expect(all.allSatisfy { !$0.userMessage.isEmpty && !$0.logCode.isEmpty })
        #expect(Set(all.map(\.logCode)).count == all.count - 1)
        #expect(OverglossError.alreadyInTarget(.english).userMessage == "This is already in English.")
        #expect(OverglossError.pairNotDownloaded(from: .japanese, to: .english).userMessage.contains("Japanese"))
        struct Secret: Error {}
        #expect(OverglossError.wrapping(Secret(), as: .engineFailed) == .engineFailed)
        #expect(OverglossError.wrapping(CancellationError(), as: .engineFailed) == .cancelled)
        #expect(OverglossError.wrapping(OverglossError.noText, as: .engineFailed) == .noText)
    }
}

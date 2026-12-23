import AppKit
import HelperCore
import OCRTesseract
import OverglossCore
import OverglossTestSupport
import SwiftUI
import Testing

@testable import OverglossApp

private struct NoReading: ReadingConnection {
    func loadReadingModel(_ file: FileHandle, id: String) async throws {}
    func readLine(_ request: ReadLineRequest, pixels: Data) async throws -> ReadLineResult { ReadLineResult(words: []) }
    func quit() {}
}

@Suite("Reading languages in the app", .serialized)
@MainActor
struct ReadingViewTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("reading-\(UUID().uuidString)")

    /// Files of the right size without content.
    private func library(_ files: [(ReadingData, Double)]) throws -> ReadingLibrary {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (data, share) in files {
            let path = folder.appendingPathComponent(data.fileName + (share < 1 ? ".part" : ""))
            FileManager.default.createFile(atPath: path.path, contents: nil)
            let handle = try FileHandle(forWritingTo: path)
            try handle.truncate(atOffset: UInt64(Double(data.bytes) * share))
            try handle.close()
        }
        return ReadingLibrary(helper: NoReading(), folder: folder, log: NoLog())
    }

    private func entry(_ code: String) throws -> ReadingLanguage { try #require(ReadingCatalog.entry(for: LanguageTag(bcp47: code))) }

    @Test("a language needs its own data and the English one, which goes with the last language")
    func states() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let bengali = try entry("bn"), hebrew = try entry("he"), tamil = try entry("ta")
        let library = try library([(bengali.data, 1), (hebrew.data, 1), (tamil.data, 0.5), (ReadingCatalog.english, 1)])
        #expect(library.state(of: bengali) == .ready && library.state(of: hebrew) == .ready)
        #expect(library.state(of: tamil).text.hasPrefix("Download paused"))
        #expect(library.state(of: try entry("hi")) == .notDownloaded)
        #expect(await library.reader.state(of: bengali.language) == .ready)
        await library.remove(tamil)
        await library.remove(hebrew)
        #expect(library.state(of: hebrew) == .notDownloaded && library.state(of: bengali) == .ready)
        #expect(library.bytes(of: hebrew) == hebrew.data.bytes)
        await library.remove(bengali)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        #expect(library.bytes(of: hebrew) == hebrew.data.bytes + ReadingCatalog.english.bytes)
    }

    @Test("pictures: the list of languages and what they need", arguments: [false, true])
    func pictures(isDark: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try library([(try entry("bn").data, 1), (ReadingCatalog.english, 1), (try entry("hi").data, 0.4)])
        let defaults = try #require(UserDefaults(suiteName: "app.overgloss.tests.reading"))
        defaults.removePersistentDomain(forName: "app.overgloss.tests.reading")
        let model = AppModel(store: SettingsStore(defaults: defaults), reading: library, checkPermission: { true })
        model.settings.target = .english
        model.settings.reads = ["ko", "bn", "he", "hi"].map { LanguageTag(bcp47: $0) }
        await model.refresh()
        #expect(model.sourceChoices.contains { $0.languageCode == "bn" })
        #expect(model.neededReading.map(\.id).contains("bn") && !model.neededReading.map(\.id).contains("ko"))
        let look = isDark ? "dark" : "light"
        try keep(SettingsView(model: model, page: .languages, openSetup: {}), "window-reading-settings-\(look)", isDark)
        model.settings.setupStep = .reads
        try keep(SetupView(model: model, close: {}), "window-reading-setup-\(look)", isDark)
        model.settings.setupStep = .downloads
        try keep(SetupView(model: model, close: {}), "window-reading-downloads-\(look)", isDark)
        try keep(ScrollView { Form { ReadsList(model: model) } .formStyle(.grouped) }.frame(width: 560, height: 700), "window-reading-list-\(look)", isDark)

        let toolbar = ToolbarModel(), image = try #require(SampleImage.make(SampleText.all[0]))
        for (name, problem) in [("missing", OverglossError.readingDataMissing(LanguageTag(bcp47: "he"), bytes: 961_404)), ("unread", .unreadText)] {
            let recognizer = FakeRecognizer { _ in throw problem }
            let coordinator = AppModel.makeCoordinator(engine: FakeEngine(), recognizer: recognizer, log: NoLog())
            for await next in await coordinator.start(preferences: model.settings.preferences, capture: { [image] }) { toolbar.show(next) }
            #expect(toolbar.problem == problem)
            try keep(ToolbarView(model: toolbar, perform: { _ in }), "window-reading-toolbar-\(name)-\(look)", isDark)
        }
    }

    private func keep(_ view: some View, _ name: String, _ isDark: Bool) throws {
        // A window without a frame draws no background of its own.
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: picture)
        guard let folder = ProcessInfo.processInfo.environment["OVERGLOSS_PICTURES"] else { return }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try picture.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}

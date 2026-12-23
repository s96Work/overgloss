import AppKit
import EngineLlama
import HelperCore
import OverglossCore
import OverglossTestSupport
import SwiftUI
import Testing

@testable import OverglossApp
@testable import OverglossMac

/// Answers at once, without a process.
private final class CannedHelper: HelperConnection, @unchecked Sendable {
    func health() async throws -> HelperHealth { HelperHealth(processID: 1, isSandboxed: true, modelID: nil, open: 0) }
    func load(_ file: FileHandle, _ spec: ModelSpec) async throws -> LoadReport { LoadReport(milliseconds: 1, isOnGPU: true) }
    func generate(_ request: GenerateRequest, wrote: @escaping @Sendable (String) -> Void) async throws -> GenerateResult {
        GenerateResult(text: "저장", isComplete: true, promptTokens: 9, newTokens: 41, firstMilliseconds: 9, writeMilliseconds: 1000)
    }
    var onUnload: @Sendable () async -> Void = {}
    private(set) var unloads = 0
    func unload() async {
        unloads += 1
        await onUnload()
    }
    func quit() {}
}

@Suite("Local AI in the app", .serialized)
@MainActor
struct LocalAIViewTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("models-\(UUID().uuidString)")

    /// Files of the right size without content. They take no space.
    private func ai(_ files: [(AIModel, Double)], memory: Int = 16, speeds: [String: Double] = [:], helper: CannedHelper = CannedHelper()) throws -> LocalAI {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (model, share) in files {
            let path = folder.appendingPathComponent(model.fileName + (share < 1 ? ".part" : ""))
            FileManager.default.createFile(atPath: path.path, contents: nil)
            let handle = try FileHandle(forWritingTo: path)
            try handle.truncate(atOffset: UInt64(Double(model.bytes) * share))
            try handle.close()
        }
        return LocalAI(helper: helper, folder: folder, memory: memory, speeds: speeds, log: NoLog())
    }

    private func makeModel(_ ai: LocalAI, _ change: (inout AppSettings) -> Void) async throws -> AppModel {
        let name = "app.overgloss.tests.ai"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let model = AppModel(store: SettingsStore(defaults: defaults), ai: ai, checkPermission: { true })
        change(&model.settings)
        await model.refresh()
        return model
    }

    @Test("what is on the disk decides the state, the model in use and the advice")
    func states() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let small = ModelCatalog.small, medium = ModelCatalog.medium
        let ai = try ai([(small, 1), (medium, 0.4)], speeds: [small.id: 40])
        #expect(ai.state(of: small) == .ready)
        #expect(ai.state(of: medium).text == "Download paused at 40%" || ai.state(of: medium).text == "Download paused at 39%")
        #expect(ai.state(of: ModelCatalog.large) == .notDownloaded)
        #expect(ai.listed == [small, medium])
        #expect(ai.inUse == small && ai.suggestion == medium)
        #expect(await ai.engine.support(from: .english, to: LanguageTag(bcp47: "bn")) == .ready)
        await ai.remove(small)
        #expect(ai.state(of: small) == .notDownloaded && ai.inUse == nil && ai.suggestion == small)
        #expect(ai.speeds.isEmpty)
        await ai.remove(medium)
        #expect(ai.state(of: medium) == .notDownloaded)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        #expect(await ai.engine.support(from: .english, to: LanguageTag(bcp47: "bn")) == .needsDownload)
    }

    @Test("removing a model takes it off the shelf before its file goes, whether or not it is in use")
    func removes() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let small = ModelCatalog.small, medium = ModelCatalog.medium, helper = CannedHelper()
        let ai = try ai([(small, 1), (medium, 1)], speeds: [small.id: 40, medium.id: 15], helper: helper)
        #expect(ai.inUse == medium)
        let file = folder.appendingPathComponent(small.fileName).path
        helper.onUnload = {
            await MainActor.run {
                #expect(ai.state(of: small) == .notDownloaded)
                #expect(FileManager.default.fileExists(atPath: file))
            }
        }
        await ai.remove(small)
        #expect(helper.unloads == 1 && ai.inUse == medium)
        #expect(!FileManager.default.fileExists(atPath: file))
    }

    @Test("18: a target Apple lacks needs the AI model, also without any language to read")
    func needs() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let ai = try ai([])
        let model = try await makeModel(ai) {
            $0.target = LanguageTag(bcp47: "bn")
            $0.reads = []
        }
        #expect(model.needsAI && model.neededPairs.isEmpty)
        model.settings.reads = [.english]
        await model.refresh()
        #expect(model.support[LanguagePair(source: .english, target: LanguageTag(bcp47: "bn"))] == .unsupported)
        #expect(model.applePairs.isEmpty)
        model.settings.target = .korean
        await model.refresh()
        #expect(!model.needsAI && model.applePairs.count == 1)
        model.settings.engine = .preferAI
        #expect(model.needsAI)
        #expect(model.translatable.count > 90)
        #expect(model.sourceChoices.contains { $0.languageCode == "ru" })
    }

    @Test("windows are found in pixels, without our own and without glass over the whole display")
    func windowList() {
        func window(_ pid: Int32, _ layer: Int, _ frame: CGRect, alpha: Double = 1, owner: String = "Notes") -> [String: Any] {
            [
                kCGWindowNumber as String: NSNumber(value: 1), kCGWindowOwnerName as String: owner,
                kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha,
                kCGWindowBounds as String: frame.dictionaryRepresentation as NSDictionary,
            ]
        }
        let display = CGRect(x: 1000, y: 0, width: 800, height: 600)
        let all = [
            window(7, 0, CGRect(x: 1010, y: 20, width: 100, height: 50)), window(5, 20, display),
            window(5, 101, CGRect(x: 1100, y: 100, width: 80, height: 200)),
            window(5, 0, CGRect(x: 1200, y: 100, width: 300, height: 200)), window(5, 0, CGRect(x: 0, y: 0, width: 300, height: 200)),
            window(5, 0, CGRect(x: 1200, y: 100, width: 300, height: 200), alpha: 0), window(5, 0, display),
            window(5, -2_147_483_600, display), window(6, 20, CGRect(x: 1100, y: 540, width: 600, height: 60), owner: "Dock"),
        ]
        let windows = ScreenWindowList.parse(all, displays: [display], mainHeight: 600, ourselves: 7, app: { _ in nil })
        #expect(
            ScreenWindowList.areas(windows, on: DisplayGeometry(id: 1, frame: display, scale: 2)).map(\.frame) == [
                CGRect(x: 200, y: 200, width: 160, height: 400), CGRect(x: 400, y: 200, width: 600, height: 400),
                CGRect(x: 0, y: 0, width: 1600, height: 1200),
            ])
    }

    @Test("pictures: engines, downloads and what the toolbar says", arguments: [false, true])
    func pictures(isDark: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let ai = try ai([(ModelCatalog.small, 1), (ModelCatalog.medium, 0.4)], memory: 32, speeds: [ModelCatalog.small.id: 41])
        let model = try await makeModel(ai) {
            $0.target = LanguageTag(bcp47: "bn")
            $0.reads = [.english]
        }
        let look = isDark ? "dark" : "light"
        try keep(SettingsView(model: model, page: .engines, openSetup: {}), "window-ai-engines-\(look)", isDark)

        let toolbar = ToolbarModel()
        toolbar.targetChoices = model.translatable
        toolbar.sourceChoices = model.sourceChoices
        let image = try #require(SampleImage.make(SampleText.all[0]))
        let local = FakeEngine(id: .hyMT3)
        for (name, engines) in [
            ("done", [local]), ("offer", [FakeEngine(id: .apple, support: .needsDownload), local]),
        ] {
            let coordinator = AppModel.makeCoordinator(engines: engines, recognizer: VisionTextRecognizer(), log: NoLog())
            for await next in await coordinator.start(preferences: LanguagePreferences(target: .english, reads: [.korean]), capture: { [image] }) {
                toolbar.show(next)
            }
            #expect(toolbar.readyNow == (name == "offer" ? .hyMT3 : nil))
            if name == "done" { #expect(toolbar.detail == "Hy-MT3 · On-device") }
            try keep(ToolbarView(model: toolbar, perform: { _ in }), "window-ai-toolbar-\(name)-\(look)", isDark)
        }
    }

    private func keep(_ view: some View, _ name: String, _ isDark: Bool) throws {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: picture)
        #expect(picture.pixelsWide > 40)
        guard let folder = ProcessInfo.processInfo.environment["OVERGLOSS_PICTURES"] else { return }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try picture.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}

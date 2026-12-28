import AppKit
import OverglossTestSupport
import SwiftUI
import Testing

@testable import EngineLlama
@testable import OverglossApp
@testable import OverglossCore
@testable import OverglossMac

/// The app on a Mac in Korean. The language is one for the whole process, as in the app, so these tests need
/// `--no-parallel`, which CI and `make test-mac` use.
@MainActor
extension WindowTests.ScreenTests {
    @Test("167: every window of the app in Korean, for a look at what is cut off")
    func koreanWindows() async throws {
        TestApp.run()
        InterfaceLanguage.use(.korean)
        defer { InterfaceLanguage.use(.english) }
        NSApp.appearance = NSAppearance(named: .aqua)
        defer { NSApp.appearance = nil }
        func show(_ view: some View, _ title: String, _ name: String) async throws {
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = title
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            await pump(0.5)
            try photograph(window, "window-ko-\(name)")
            window.close()
        }
        func korean(_ model: AppModel) {
            model.settings.target = .korean
            model.settings.reads = [.english, .japanese]
        }
        let model = try await makeModel(Self.engine([:], support: .needsDownload))
        korean(model)
        await model.refresh()
        for step in SetupStep.allCases where step != .done {
            model.settings.setupStep = step
            try await show(SetupView(model: model, close: {}), tr("Welcome to Overgloss"), "setup-\(step.rawValue)")
        }
        for page in SettingsView.Page.allCases {
            try await show(SettingsView(model: model, page: page, openSetup: {}), tr("Overgloss Settings"), "settings-\(page)")
        }
        model.settings.appRules = [
            AppRule(app: "com.apple.TextEdit", source: .japanese, style: .sidePanel), AppRule(app: "com.apple.Safari", isNeverTranslated: true),
        ]
        try await show(SettingsView(model: model, page: .overlay, openSetup: {}), tr("Overgloss Settings"), "settings-rules")
        try await show(CloudSetupView(model: model), "", "cloud-consent")
        try await show(HistoryView(model: model, openSettings: {}).frame(width: 640, height: 340), tr("History"), "history-off")
        try await show(GlossaryEditor(entry: GlossaryEntry(term: "", target: .korean), languages: model.translatable) { _ in }, "", "glossary-editor")
        try await show(
            DownloadWindowView(pair: LanguagePair(source: .english, target: .korean), outcome: .failed, finished: { _ in }),
            tr("Download Languages"), "download")
        try await show(ProblemReportView(text: "Overgloss 1\nmacOS 26"), "", "report")

        let refused = try await makeModel(Self.engine([:]), isPermitted: false)
        korean(refused)
        refused.settings.setupStep = .permission
        try await show(SetupView(model: refused, close: {}), tr("Welcome to Overgloss"), "setup-permission-missing")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("no-models-\(UUID().uuidString)")
        let ai = LocalAI(folder: folder, memory: 16, log: NoLog()), first = try await makeModel(nil, ai: ai)
        first.settings.target = LanguageTag(bcp47: "bn")
        first.settings.reads = [.korean]
        first.settings.setupStep = .downloads
        await first.refresh()
        ai.states[ModelCatalog.small.id] = .failed(.notEnoughSpace(needed: 2_400_000_000, free: 2_100_000_000))
        try await show(SetupView(model: first, close: {}), tr("Welcome to Overgloss"), "ai-setup-space")
        try await show(SettingsView(model: first, page: .engines, openSetup: {}), tr("Overgloss Settings"), "ai-engines")

        // The toolbar, as wide as its words.
        let toolbar = ToolbarModel()
        var snapshot = JobSnapshot(generation: 1, target: .korean)
        snapshot.phase = .complete
        toolbar.show(snapshot)
        let problems: [OverglossError] = [
            .permissionMissing, .noText, .pairNotDownloaded(from: .english, to: .korean), .unreadText, .lowMemory(canUseSmallerModel: true),
            .aiModelMissing(from: .korean, to: LanguageTag(bcp47: "bn"), bytes: 1_908_528_448), .cloud(.notAccepted(.opus)),
            .cloud(.rateLimited(seconds: 40)),
        ]
        for (index, problem) in problems.enumerated() {
            toolbar.show(problem)
            let bar = NSHostingView(rootView: ToolbarView(model: toolbar, perform: { _ in }))
            #expect(bar.fittingSize.width < 700, "\(problem.logCode) is \(bar.fittingSize.width) points wide")
            try await show(ToolbarView(model: toolbar, perform: { _ in }).padding(20), "", "toolbar-\(index)")
        }
    }

    @Test("167: the menu in Korean, with the shortcuts")
    func koreanMenu() async throws {
        TestApp.run()
        InterfaceLanguage.use(.korean)
        defer { InterfaceLanguage.use(.english) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("no-history-\(UUID().uuidString)")
        let model = try await makeModel(Self.engine([:]), historyFolder: folder), windows = AppWindows(model: model)
        model.settings.target = .korean
        let live = LiveController(model: model, windows: windows, translation: TranslationController(model: model, windows: windows))
        let status = StatusMenu(
            model: model, live: live,
            actions: StatusMenu.Actions(
                perform: { _ in }, hasLastArea: { false }, pickContent: {}, openSettings: {}, openSetup: {}, reportProblem: {}))
        let menu = NSMenu()
        status.menuNeedsUpdate(menu)
        let titles = menu.items.map(\.title).filter { !$0.isEmpty }
        #expect(titles == [
            "영역 번역", "마지막 영역 다시 번역", "디스플레이 번역", "윈도우 번역", "실시간 영역…", "한국어로 번역", "설정…", "설정 가이드…", "문제 신고…", "Overgloss 종료",
        ])
        #expect(!titles.contains { $0.contains(where: { $0.isASCII && $0.isLetter }) && !$0.contains("Overgloss") })
    }
}

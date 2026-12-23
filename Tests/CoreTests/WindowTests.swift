import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import OverglossCore
import OverglossTestSupport
import Testing

@Suite("Picking a window")
struct WindowPickingTests {
    private let menu = ScreenWindow(id: 9, frame: CGRect(x: 100, y: 500, width: 200, height: 300), app: "mail", isNormal: false)
    private let mail = ScreenWindow(id: 1, frame: CGRect(x: 0, y: 200, width: 600, height: 600), app: "mail")
    private let notes = ScreenWindow(id: 2, frame: CGRect(x: 500, y: 100, width: 600, height: 600), app: "notes")
    private let far = ScreenWindow(id: 3, frame: CGRect(x: 1300, y: 100, width: 400, height: 300), app: nil)
    private var all: [ScreenWindow] { [menu, mail, notes, far] }

    @Test("the frontmost window under the pointer wins")
    func underPointer() {
        #expect(WindowPicker.window(at: CGPoint(x: 150, y: 600), in: all)?.id == 9)
        #expect(WindowPicker.window(at: CGPoint(x: 550, y: 300), in: all)?.id == 1)
        #expect(WindowPicker.window(at: CGPoint(x: 700, y: 300), in: all)?.id == 2)
        #expect(WindowPicker.window(at: CGPoint(x: 1200, y: 850), in: all) == nil)
        // Edges belong to one side only.
        #expect(WindowPicker.window(at: CGPoint(x: 600, y: 300), in: all)?.id == 2)
    }

    @Test("the keyboard walks through all windows and starts over")
    func keyboard() {
        var seen: [UInt32] = [], current: UInt32?
        for _ in 0..<5 {
            current = WindowPicker.next(after: current, in: all)?.id
            seen.append(current ?? 0)
        }
        #expect(seen == [9, 1, 2, 3, 9])
        #expect(WindowPicker.next(after: 9, forward: false, in: all)?.id == 3)
        #expect(WindowPicker.next(after: nil, forward: false, in: all)?.id == 3)
        #expect(WindowPicker.next(after: 1, in: []) == nil)
        // The chosen window closed meanwhile.
        #expect(WindowPicker.next(after: 77, in: all)?.id == 9)
    }

    @Test("the front window is the active app's, never a menu")
    func front() {
        #expect(WindowPicker.front(of: "mail", in: all)?.id == 1)
        #expect(WindowPicker.front(of: "notes", in: all)?.id == 2)
        #expect(WindowPicker.front(of: "music", in: all)?.id == 1)
        #expect(WindowPicker.front(of: nil, in: all)?.id == 1)
        #expect(WindowPicker.front(of: "mail", in: [menu]) == nil)
    }

    @Test("a covered or cut off window needs a picture of its own")
    func covered() {
        #expect(WindowPicker.isCovered(notes, in: all))
        #expect(!WindowPicker.isCovered(menu, in: all))
        #expect(!WindowPicker.isCovered(far, in: all))
        #expect(WindowPicker.isCutOff(far, on: [retina]))
        #expect(!WindowPicker.isCutOff(mail, on: [retina]))
    }

    @Test("on two displays, a window is found where it is, and one that spans both needs its own picture")
    func twoDisplays() throws {
        // The second display stands to the left and lower, as arranged by the user.
        let left = DisplayGeometry(id: 2, frame: CGRect(x: -1920, y: -300, width: 1920, height: 1080), scale: 1)
        let there = ScreenWindow(id: 20, frame: CGRect(x: -1800, y: -200, width: 500, height: 400), app: "there")
        let both = ScreenWindow(id: 21, frame: CGRect(x: -200, y: 100, width: 500, height: 400), app: "both")
        let full = ScreenWindow(id: 22, frame: left.frame, app: "full")
        let below = ScreenWindow(id: 23, frame: CGRect(x: 100, y: -380, width: 500, height: 400), app: "below")
        let windows = WindowPicker.choices([there, both, below, full], on: [retina, left])
        // Only 20 points of the last one's title bar are left.
        #expect(windows.map(\.id) == [20, 21, 22])
        #expect(WindowPicker.window(at: CGPoint(x: -1700, y: -100), in: windows)?.id == 20)
        #expect(WindowPicker.window(at: CGPoint(x: -1000, y: 700), in: windows)?.id == 22)
        #expect(WindowPicker.window(at: CGPoint(x: 100, y: 200), in: windows)?.id == 21)
        #expect(!WindowPicker.isCutOff(there, on: [left]) && !WindowPicker.isCutOff(full, on: [left]))
        #expect(!WindowPicker.isCutOff(both, on: [retina, left]))
        #expect(WindowPicker.isCutOff(both, on: [left]) && WindowPicker.isCutOff(both, on: [retina]))
        #expect(WindowPicker.isCovered(full, in: windows) && !WindowPicker.isCovered(both, in: windows))
        // Its pixels count from that display's own top left corner.
        #expect(left.pixels(fromGlobal: there.frame) == CGRect(x: 120, y: 580, width: 500, height: 400))
    }

    @Test("the menu bar's text belongs to somebody, but it is no window to pick")
    func bars() {
        let icon = ScreenWindow(
            id: 30, frame: CGRect(x: 900, y: 870, width: 60, height: 30), app: "clock", isNormal: false, canBePicked: false)
        #expect(WindowPicker.choices([icon] + all, on: [retina]).map(\.id) == [9, 1, 2, 3])
    }

    @Test("tiny windows and those outside every display are not offered")
    func choices() {
        let handle = ScreenWindow(id: 5, frame: CGRect(x: 10, y: 10, width: 6, height: 300), app: "mail")
        let gone = ScreenWindow(id: 6, frame: CGRect(x: 5000, y: 0, width: 600, height: 600), app: "mail")
        #expect(WindowPicker.choices([handle, gone] + all, on: [retina]).map(\.id) == [9, 1, 2, 3])
    }

    @Test("a picture knows whose text it shows, also after cropping")
    func apps() throws {
        let areas = [
            AppArea(frame: CGRect(x: 0, y: 0, width: 300, height: 600), app: "chat"),
            AppArea(frame: CGRect(x: 0, y: 0, width: 800, height: 600), app: "notes"),
        ]
        let image = CapturedImage(
            source: FakePixels(width: 800, height: 600), placement: ImagePlacement(display: retina), windows: areas)
        #expect(image.app(at: CGRect(x: 100, y: 100, width: 50, height: 20)) == "chat")
        #expect(image.app(at: CGRect(x: 280, y: 100, width: 100, height: 20)) == "notes")
        #expect(image.mainApp == "notes")
        let part = try #require(image.cropped(to: CGRect(x: 200, y: 100, width: 120, height: 200)))
        #expect(part.app(at: CGRect(x: 10, y: 0, width: 10, height: 10)) == "chat")
        #expect(part.app(at: CGRect(x: 110, y: 0, width: 5, height: 10)) == "notes")
        #expect(part.mainApp == "chat")
        #expect(picture().mainApp == nil)
    }
}

@Suite("Rules for one app")
struct AppRuleTests {
    @Test("a rule is changed in place, and disappears when nothing is left of it")
    func changing() {
        var rules: [AppRule] = []
        rules.change("chat") { $0.source = .japanese }
        rules.change("notes") { $0.isNeverTranslated = true }
        rules.change("chat") { $0.style = .sidePanel }
        #expect(rules == [AppRule(app: "chat", source: .japanese, style: .sidePanel), AppRule(app: "notes", isNeverTranslated: true)])
        rules.change("chat") { $0.source = nil }
        rules.change("chat") { $0.style = nil }
        rules.change("mail") { $0.style = nil }
        #expect(rules.map(\.app) == ["notes"])
        #expect(rules.rule(for: nil) == nil && rules.rule(for: "notes")?.isNeverTranslated == true)
    }

    private func job(_ rules: [AppRule], _ lines: [TextLine], engine: FakeEngine = FakeEngine()) async -> JobSnapshot? {
        let areas = [
            AppArea(frame: CGRect(x: 0, y: 0, width: 800, height: 300), app: "chat"),
            AppArea(frame: CGRect(x: 0, y: 300, width: 800, height: 300), app: "notes"),
        ]
        let image = CapturedImage(
            source: FakePixels(width: 800, height: 600), placement: ImagePlacement(display: retina), windows: areas)
        let coordinator = TranslationCoordinator(
            recognizer: FakeRecognizer(lines: lines), grouper: BlockGrouper(words: NoWordCheck()),
            resolver: LanguageResolver(detector: FakeDetector()), router: EngineRouter(order: [engine]))
        var last: JobSnapshot?
        for await next in await coordinator.start(
            preferences: LanguagePreferences(target: .english, appRules: rules), capture: { [image] })
        { last = next }
        return last
    }

    @Test("a rule, a correction and the choice of engine work together")
    func together() async throws {
        let apple = FakeEngine(
            support: { from, _ in from == .korean ? .ready : .unsupported })
        let local = FakeEngine(id: .hyMT3, contextUpTo: 100, support: { _, _ in .ready })
        let areas = [
            AppArea(frame: CGRect(x: 0, y: 0, width: 800, height: 300), app: "chat"),
            AppArea(frame: CGRect(x: 0, y: 300, width: 800, height: 300), app: "notes"),
            AppArea(frame: CGRect(x: 0, y: 0, width: 800, height: 600), app: "secret"),
        ]
        let image = CapturedImage(
            source: FakePixels(width: 800, height: 700), placement: ImagePlacement(display: retina), windows: areas)
        let lines = [label, line("열기", y: 200, width: 50), line("닫기", y: 400, width: 50), line("비밀번호", y: 540, width: 90)]
        var rules = [AppRule(app: "chat", source: .japanese)]
        func run(_ coordinator: TranslationCoordinator, _ again: SourceCorrection?? = .none) async -> JobSnapshot? {
            let preferences = LanguagePreferences(target: .english, reads: [.korean], appRules: rules)
            var last: JobSnapshot?
            let stream =
                if let again { await coordinator.translateAgain(preferences: preferences, correction: again) } else {
                    await coordinator.start(preferences: preferences, capture: { [image] })
                }
            for await next in stream { last = next }
            return last
        }
        let coordinator = TranslationCoordinator(
            recognizer: FakeRecognizer(lines: lines), grouper: BlockGrouper(words: NoWordCheck()),
            resolver: LanguageResolver(detector: FakeDetector()), router: EngineRouter(order: [apple, local]))
        func sources(_ snapshot: JobSnapshot?) -> [String] {
            (snapshot?.blocks ?? []).map { $0.block.source.language?.bcp47 ?? "-" }
        }
        // The rule makes one label Japanese, which only the local AI can do; the rest stays with Apple.
        var last = await run(coordinator)
        #expect(sources(last) == ["ja", "ko", "ko", "ko"])
        #expect(last?.engines.count == 2 && last?.phase == .complete)
        // A correction in the toolbar wins over the rule, and taking it back brings the rule again.
        last = await run(coordinator, SourceCorrection(allTo: .korean))
        #expect(sources(last) == ["ko", "ko", "ko", "ko"] && last?.engines == [.apple])
        last = await run(coordinator, SourceCorrection(allTo: nil))
        #expect(sources(last) == ["ja", "ko", "ko", "ko"])
        // A rule changed while the overlay is open: that app's text goes, also from what engines see nearby.
        rules = [AppRule(app: "notes", isNeverTranslated: true)]
        await coordinator.use(EngineRouter(order: [local]))
        last = await run(coordinator, .some(nil))
        #expect(last?.blocks.count == 2)
        let seen = await local.jobs.last?.segments.flatMap { [$0.text] + $0.context } ?? []
        #expect(!seen.isEmpty && !seen.contains("비밀번호"))
        // And comes back when the rule is removed.
        rules = []
        last = await run(coordinator, .some(nil))
        #expect(last?.blocks.count == 4)
    }

    @Test("rules hold the app's bundle identifier and choices, nothing else")
    func whatIsSaved() throws {
        let rule = AppRule(app: "com.example.chat", source: .japanese, style: .sidePanel, isNeverTranslated: true, isKeptOutOfHistory: true)
        let saved = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(rule)) as? [String: Any])
        #expect(Set(saved.keys) == ["app", "source", "style", "isNeverTranslated", "isKeptOutOfHistory"])
    }

    private let label = line("設定", y: 100, width: 50), other = line("設定", y: 400, width: 50)

    @Test("a source language for one app counts there only, and only for its scripts")
    func source() async throws {
        let korean = line("저장하세요", y: 200, width: 90)
        let last = try #require(await job([AppRule(app: "chat", source: .japanese)], [label, other, korean]))
        #expect(last.blocks.map(\.block.source.origin) == [.appRule, .script, .context])
        #expect(last.blocks.first?.block.source.language == .japanese)
        #expect(last.blocks[1].block.source.language == .korean)
    }

    @Test("text of an app that is never translated reaches no engine")
    func never() async throws {
        let engine = FakeEngine()
        let rules = [AppRule(app: "chat", isNeverTranslated: true), AppRule(app: "notes", source: .japanese)]
        let last = try #require(await job(rules, [label, other], engine: engine))
        #expect(last.blocks.count == 1 && last.phase == .complete)
        #expect(await engine.jobs.flatMap(\.segments).count == 1)
        let nothing = try #require(await job(rules, [label], engine: engine))
        #expect(nothing.phase == .empty(.appExcluded))
        #expect(await engine.jobs.count == 1)
        #expect(OverglossError.appExcluded.suggestedAction == .openAppRules)
    }
}

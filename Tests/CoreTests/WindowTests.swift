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

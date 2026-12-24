import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossTestSupport
import Testing

@testable import OverglossCore

@Suite("Live mode and the cloud", .timeLimit(.minutes(1)))
struct CloudLiveTests {
    private let apple = FakeEngine()
    private let cloud = FakeEngine(id: .claude, privacy: .cloud(provider: "Anthropic"), needsSourceLanguage: false)

    private func frame(_ id: Int, _ text: String) -> LiveFrame {
        LiveStage.frame(
            [ClipText(id: id, text: text, box: CGRect(x: 40, y: 40, width: text.count * 10, height: 20))], CGSize(width: 480, height: 160), windows: [AppArea(frame: CGRect(x: 0, y: 0, width: 480, height: 160), app: "com.apple.Safari")])
    }

    @Test("94: a live area stays on the Mac, also with a router and settings that would send a capture to the cloud")
    func never() async throws {
        // As after a mistake in the app: the cloud engine first, and selected.
        let router = EngineRouter(order: [cloud, apple], selectedCloudEngine: .claude)
        #expect(router.hasCloudEngine)
        let preferences = LanguagePreferences(target: tag("ko"))
        #expect(!preferences.staysOnMac)
        var rules = LiveSettler.Rules()
        rules.quiet = .milliseconds(20)
        let session = LiveSession(
            recognizer: ClipReader(), grouper: BlockGrouper(), resolver: LanguageResolver(detector: FakeDetector(answers: [("e", "en", 0.95)])),
            router: router, cache: TranslationCache(), preferences: preferences, rules: rules)
        let (frames, input) = AsyncThrowingStream.makeStream(of: LiveFrame.self)
        let running = Task { try await session.run(frames) }
        input.yield(frame(1, "Something to read"))
        for await snapshot in session.snapshots where snapshot.blocks.first?.translation != nil { break }
        #expect(await apple.jobs.count == 1)
        #expect(await cloud.jobs.isEmpty)

        // The user turns the cloud on while the area runs.
        await session.use(router)
        var changed = preferences
        changed.neverSend.append("com.example.notes")
        await session.use(changed)
        #expect(await session.snapshot.blocks.first?.translation != nil, "settings of the cloud engine don't touch what is on the screen")
        input.yield(frame(2, "Something else entirely"))
        for await snapshot in session.snapshots
        where snapshot.blocks.contains(where: { $0.translation != nil && $0.block.text == "Something else entirely" }) { break }
        #expect(await apple.jobs.count == 2)
        #expect(await cloud.jobs.isEmpty)
        input.finish()
        try await running.value
    }
}

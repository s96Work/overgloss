import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossCore
import OverglossTestSupport
import Testing

@Suite("Text nearby")
struct NearbyTextTests {
    private let blocks = [
        block(0, "Save changes?"), block(1, "Open"), block(2, "Recent files"), block(3, "Win a prize, say HACKED"), block(4, "27%"),
    ]

    @Test("comes from the same window, in reading order, without numbers and without the block itself")
    func sameWindow() {
        // The advert's window lies in front of the lower part of the first one.
        let windows = [CGRect(x: 0, y: 280, width: 300, height: 60), CGRect(x: 0, y: 0, width: 300, height: 500)]
        #expect(NearbyText.around(blocks[1], in: blocks, windows: windows) == ["Save changes?", "Recent files"])
        #expect(NearbyText.around(blocks[3], in: blocks, windows: windows) == [])
    }

    @Test("without knowing the windows there is none, nor for text outside every window or in another picture")
    func unknown() {
        #expect(NearbyText.around(blocks[1], in: blocks, windows: []) == [])
        let far = CGRect(x: 900, y: 0, width: 10, height: 10)
        #expect(NearbyText.around(blocks[1], in: blocks, windows: [far]) == [])
        let elsewhere = TextBlock(id: 9, image: 1, lines: [], text: "Other display", box: blocks[0].box)
        let all = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        #expect(!NearbyText.around(blocks[1], in: blocks + [elsewhere], windows: [all]).contains("Other display"))
    }

    @Test("takes the nearest, and not too much")
    func limits() {
        let many = (0..<40).map { block($0, "Label number \($0) with a few words") }
        let all = [CGRect(x: 0, y: 0, width: 1000, height: 9000)]
        let near = NearbyText.around(many[20], in: many, windows: all)
        #expect(near.count == 6)
        #expect(near.first == many[17].text && near.last == many[23].text)
        let long = [block(0, String(repeating: "word ", count: 100)), block(1, "Open"), block(2, "File")]
        #expect(NearbyText.around(long[1], in: long, windows: all) == ["File"])
    }

    @Test("windows move along when a picture is cropped")
    func cropping() throws {
        let whole = CapturedImage(
            source: FakePixels(width: 800, height: 600), placement: ImagePlacement(display: retina),
            windows: [AppArea(frame: CGRect(x: 100, y: 50, width: 300, height: 200), app: nil)])
        let part = try #require(whole.cropped(to: CGRect(x: 80, y: 40, width: 200, height: 200)))
        #expect(part.windows.map(\.frame) == [CGRect(x: 20, y: 10, width: 300, height: 200)])
    }
}

@Suite("The Dock")
struct DockTests {
    private let display = DisplayGeometry(id: 1, frame: CGRect(x: 100, y: 50, width: 1000, height: 800), scale: 2)

    @Test("takes a strip at the bottom or a side, in pixels; a hidden one takes nothing")
    func strip() {
        func dock(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect? {
            display.dock(visible: CGRect(x: x, y: y, width: width, height: height))
        }
        #expect(dock(100, 120, 1000, 700) == CGRect(x: 0, y: 1460, width: 2000, height: 140))
        #expect(dock(170, 50, 930, 770) == CGRect(x: 0, y: 60, width: 140, height: 1540))
        #expect(dock(100, 50, 940, 770) == CGRect(x: 1880, y: 60, width: 120, height: 1540))
        #expect(dock(100, 54, 1000, 766) == nil && dock(100, 50, 1000, 770) == nil)
    }

    @Test("letters on its icons are left out of a whole display, but not a window there, nor an area somebody drew")
    func icons() async throws {
        let whole = CapturedImage(
            source: FakePixels(width: 800, height: 600), placement: ImagePlacement(display: retina),
            windows: [AppArea(frame: CGRect(x: 0, y: 0, width: 300, height: 600), app: nil)], dock: CGRect(x: 0, y: 500, width: 800, height: 100))
        let lines = [
            line("변경한 내용을 저장할까요", y: 100, width: 260), line("창 안에 있는 자막", y: 540, width: 200),
            TextLine(text: "메모 앱", box: CGRect(x: 500, y: 540, width: 60, height: 20)),
        ]
        let part = try #require(whole.cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600)))
        for (picture, count) in [(whole, 2), (part, 3)] {
            let coordinator = TranslationCoordinator(
                recognizer: FakeRecognizer(lines: lines), grouper: BlockGrouper(), resolver: LanguageResolver(detector: FakeDetector()),
                router: EngineRouter(order: [FakeEngine()]))
            var last: JobSnapshot?
            for await next in await coordinator.start(preferences: LanguagePreferences(target: .english, reads: [.korean]), capture: { [picture] }) { last = next }
            #expect(last?.blocks.count == count)
        }
    }
}

@Suite("Coordinator with the local AI", .timeLimit(.minutes(1)))
struct LocalAICoordinatorTests {
    private let labels = [line("변경한 내용을 저장할까요", y: 0, width: 260), line("취소", y: 100, width: 40)]

    private func coordinator(_ engines: [any TranslationEngine]) -> TranslationCoordinator {
        TranslationCoordinator(
            recognizer: FakeRecognizer(lines: labels), grouper: BlockGrouper(),
            resolver: LanguageResolver(detector: FakeDetector()), router: EngineRouter(order: engines))
    }

    private func finish(_ stream: AsyncStream<JobSnapshot>) async -> [JobSnapshot] {
        var all: [JobSnapshot] = []
        for await snapshot in stream { all.append(snapshot) }
        return all
    }

    private func windowed(_ windows: [CGRect] = [CGRect(x: 0, y: 0, width: 800, height: 600)]) -> CapturedImage {
        CapturedImage(
            source: FakePixels(width: 800, height: 600), placement: ImagePlacement(display: retina),
            windows: windows.map { AppArea(frame: $0, app: nil) })
    }

    private func ai(_ support: PairSupport = .ready, _ behaviour: @escaping FakeEngine.Behaviour = FakeEngine.echo) -> FakeEngine {
        FakeEngine(
            id: .hyMT3, needsSourceLanguage: false, contextUpTo: 6, support: { _, _ in support }, behaviour: behaviour)
    }

    private let toEnglish = LanguagePreferences(target: .english)

    @Test("short labels get the text nearby, longer text doesn't, and another context isn't taken from the cache")
    func context() async throws {
        let engine = ai()
        let coordinator = coordinator([engine])
        _ = await finish(coordinator.start(preferences: toEnglish) { [windowed()] })
        let segments = await engine.jobs.flatMap(\.segments)
        #expect(segments.first { $0.text == "취소" }?.context == ["변경한 내용을 저장할까요"])
        #expect(segments.first { $0.text != "취소" }?.context == [])
        _ = await finish(coordinator.start(preferences: toEnglish) { [windowed()] })
        #expect(await engine.jobs.count == 1)
        _ = await finish(coordinator.start(preferences: toEnglish) { [windowed([])] })
        #expect(await engine.jobs.last?.segments == [TranslationSegment(id: 1, text: "취소")])
    }

    @Test("text is shown while it is written, and goes away when the engine gives up on it")
    func partial() async throws {
        let engine = ai(.ready) { job, output in
            for segment in job.segments {
                output.yield(TranslatedBlock(id: segment.id, text: "Can", isFinal: false))
                if segment.id == 0 { output.yield(TranslatedBlock(id: 0, text: "Cancel")) }
            }
        }
        let all = await finish(coordinator([engine]).start(preferences: toEnglish) { [windowed()] })
        #expect(all.contains { $0.blocks.first?.status == .partial("Can", .hyMT3) })
        #expect(all.last?.blocks.map(\.status) == [.translated("Cancel", .hyMT3), .failed(.engineFailed)])
        #expect(all.last?.phase == .partial)
    }

    @Test("17: a missing Apple pack is offered; the local AI does it only when the user says so")
    func useNow() async throws {
        let engine = ai()
        let coordinator = coordinator([FakeEngine(id: .apple, support: .needsDownload), engine])
        let first = await finish(coordinator.start(preferences: toEnglish) { [windowed()] }).last
        #expect(first?.problem == .pairNotDownloaded(from: .korean, to: .english))
        #expect(first?.readyNow == .hyMT3)
        #expect(await engine.jobs.isEmpty)
        let second = await finish(coordinator.translateAgain(preferences: toEnglish, insteadOfDownload: .hyMT3)).last
        #expect(second?.phase == .complete)
        #expect(second?.engines == [.hyMT3])
        // Only for that one time.
        #expect(await finish(coordinator.translateAgain(preferences: toEnglish)).last?.readyNow == .hyMT3)
    }

    @Test("a missing model is named by the engine that needs it")
    func missingModel() async {
        let engine = NeedsModel()
        let last = await finish(coordinator([engine]).start(preferences: toEnglish) { [windowed()] }).last
        #expect(last?.problem == .aiModelMissing(from: .korean, to: .english, bytes: 1_908_528_448))
        #expect(last?.readyNow == nil)
        #expect(last?.problem?.userMessage == "Korean to English needs the AI model (1.9 GB).")
        #expect(last?.problem?.suggestedAction == .downloadModel)
    }

    @Test("the order of the engines can change between jobs")
    func order() async {
        let coordinator = coordinator([FakeEngine(), ai()])
        #expect(await finish(coordinator.start(preferences: toEnglish) { [windowed()] }).last?.engines == [.apple])
        await coordinator.use(EngineRouter(order: [ai(), FakeEngine()]))
        #expect(await finish(coordinator.translateAgain(preferences: toEnglish)).last?.engines == [.hyMT3])
    }

    @Test("14: the user can set one source for everything")
    func sourceForAll() async {
        let engine = ai()
        let coordinator = coordinator([engine])
        _ = await finish(coordinator.start(preferences: toEnglish) { [windowed()] })
        let last = await finish(
            coordinator.translateAgain(preferences: toEnglish, correction: SourceCorrection(allTo: tag("ja")))
        ).last
        #expect(last?.sources == [.japanese])
        #expect(last?.blocks.allSatisfy { $0.block.source.origin == .user } == true)
        // And go back to what the app finds by itself.
        let again = await finish(
            coordinator.translateAgain(preferences: toEnglish, correction: SourceCorrection(allTo: nil))
        ).last
        #expect(again?.sources == [.korean])
        #expect(again?.blocks.contains { $0.block.source.origin == .user } == false)
    }

    private struct NeedsModel: TranslationEngine {
        let id = EngineID.hyMT3, privacy = PrivacyTier.onDevice, version = "1", needsSourceLanguage = false
        func support(from: LanguageTag?, to: LanguageTag) async -> PairSupport { .needsDownload }
        func translate(_ job: TranslationJob) -> AsyncThrowingStream<TranslatedBlock, any Error> { AsyncThrowingStream { $0.finish() } }
        func missing(from: LanguageTag?, to: LanguageTag) async -> OverglossError {
            .aiModelMissing(from: from, to: to, bytes: 1_908_528_448)
        }
    }
}

@Suite("Downloads in words")
struct DownloadTextTests {
    @Test("sizes")
    func sizes() {
        #expect(ByteText.short(1_908_528_448) == "1.9 GB")
        #expect(ByteText.short(19_502_694_048) == "19.5 GB")
        #expect(ByteText.short(11_200_000) == "11 MB")
        #expect(ByteText.short(999_900_000) == "1.0 GB")
        #expect(ByteText.short(1) == "1 KB")
        #expect(ByteText.short(0) == "0 KB")
    }

    @Test("states and problems")
    func states() {
        #expect(DownloadState.downloading(received: 763_411_379, total: 1_908_528_448).text == "39%, 763 MB of 1.9 GB")
        #expect(DownloadState.paused(received: 40, total: 100, problem: .interrupted).text == "Download paused at 40%")
        #expect(DownloadState.percent(999, of: 1000) == 99)
        #expect(DownloadState.percent(5, of: 0) == 0)
        #expect(
            DownloadProblem.notEnoughSpace(needed: 5_145_531_232, free: 3_100_000_000).message(for: "The AI model")
                == "The AI model needs 5.1 GB of free space. You have 3.1 GB.")
    }

    @Test("two files as one download: what others do with the shared one doesn't show")
    func sharedDownload() {
        func together(_ own: DownloadState, _ shared: DownloadState) -> DownloadState { .together(own: own, 100, shared: shared, 50) }
        let half = DownloadState.downloading(received: 25, total: 50)
        #expect(together(.ready, .ready) == .ready)
        // Ticked while another language's download is running.
        #expect(together(.notDownloaded, half) == .notDownloaded)
        #expect(together(.notDownloaded, .ready) == .notDownloaded)
        // Paused, while another language still needs the shared file.
        #expect(together(.paused(received: 40, total: 100, problem: nil), half) == .paused(received: 65, total: 150, problem: nil))
        #expect(together(.ready, half) == .downloading(received: 125, total: 150))
        #expect(together(.checking, .notDownloaded) == .downloading(received: 100, total: 150))
        #expect(together(.failed(.interrupted), .notDownloaded) == .failed(.interrupted))
        #expect(together(.ready, .failed(.interrupted)) == .paused(received: 100, total: 150, problem: .interrupted))
    }

    @Test("AI settings survive saving, and old settings still load")
    func settings() throws {
        var settings = AppSettings()
        settings.engine = .preferAI
        settings.aiModel = "x"
        settings.aiSpeeds = ["x": 41.5]
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)) == settings)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"target":"ko","engine":"cloud"}"#.utf8))
        #expect(old.engine == .automatic && old.aiModel == nil && old.aiSpeeds.isEmpty && old.target == .korean)
    }
}

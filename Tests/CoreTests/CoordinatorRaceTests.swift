import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossCore
import OverglossTestSupport
import Testing

/// Found by attacking the coordinator: races, engines that misbehave, and what is kept in memory.
@Suite("Coordinator under attack", .timeLimit(.minutes(1)))
struct CoordinatorRaceTests {
    private let toEnglish = LanguagePreferences(target: .english)
    private let korean = [line("파일을 저장할 수 없습니다", y: 0, width: 260), line("취소", y: 200, width: 40)]

    private func coordinator(
        _ engine: FakeEngine, recognizer: FakeRecognizer? = nil, detector: FakeDetector = FakeDetector(),
        patience: Duration = .seconds(60)
    ) -> TranslationCoordinator {
        TranslationCoordinator(
            recognizer: recognizer ?? FakeRecognizer(lines: korean), grouper: BlockGrouper(),
            resolver: LanguageResolver(detector: detector), router: EngineRouter(order: [engine]), patience: patience)
    }

    @discardableResult
    private func finish(_ stream: AsyncStream<JobSnapshot>) async -> JobSnapshot? {
        var last: JobSnapshot?
        for await snapshot in stream { last = snapshot }
        return last
    }

    @Test("a capture that is called off ends the stream instead of leaving “Reading…” on the screen")
    func cancelledCapture() async {
        let last = await finish(coordinator(FakeEngine()).start(preferences: toEnglish) { throw CancellationError() })
        #expect(last?.phase.isFinished == false)
    }

    @Test("an engine that says “cancelled” by itself failed, so the user can try again")
    func engineCancelsItself() async {
        let engine = FakeEngine { _, _ in throw CancellationError() }
        let last = await finish(coordinator(engine).start(preferences: toEnglish) { [picture()] })
        #expect(last?.phase == .failed(.engineFailed))
        #expect(last?.problem?.suggestedAction == .tryAgain)
    }

    @Test("an engine that never answers is given up; what it finished stays")
    func silentEngine() async {
        let engine = FakeEngine { job, output in
            output.yield(TranslatedBlock(id: job.segments[0].id, text: "done"))
            try await Task.sleep(for: .seconds(1000))
        }
        let last = await finish(
            coordinator(engine, patience: .milliseconds(100)).start(preferences: toEnglish) { [picture()] })
        #expect(last?.phase == .partial)
        #expect(last?.blocks.map(\.translation) == ["done", nil])
        #expect(last?.problem == .engineFailed)
    }

    @Test("a slow engine that keeps writing is not given up")
    func slowEngine() async {
        let engine = FakeEngine { job, output in
            for step in 0..<8 {
                try await Task.sleep(for: .milliseconds(40))
                output.yield(TranslatedBlock(id: job.segments[0].id, text: String(repeating: "x", count: step + 1), isFinal: false))
            }
            for segment in job.segments { output.yield(TranslatedBlock(id: segment.id, text: "done")) }
        }
        let last = await finish(
            coordinator(engine, patience: .milliseconds(200)).start(preferences: toEnglish) { [picture()] })
        #expect(last?.phase == .complete)
    }

    @Test("unknown IDs, second answers and late partial text change nothing")
    func messyEngine() async {
        let engine = FakeEngine { job, output in
            output.yield(TranslatedBlock(id: 999, text: "whose?"))
            for segment in job.segments {
                output.yield(TranslatedBlock(id: segment.id, text: "first"))
                output.yield(TranslatedBlock(id: segment.id, text: "second"))
                output.yield(TranslatedBlock(id: segment.id, text: "third", isFinal: false))
            }
        }
        let last = await finish(coordinator(engine).start(preferences: toEnglish) { [picture()] })
        #expect(last?.blocks.map(\.translation) == ["first", "first"])
        #expect(last?.phase == .complete)
    }

    @Test("a block that turns out to be in the target language ignores the answer to the earlier guess")
    func lateAnswerForOriginal() async {
        // "Datei" stands alone in the first picture. The second one shows that everything is English.
        let asked = AsyncStream.makeStream(of: Void.self), answered = AsyncStream.makeStream(of: Void.self)
        let detector = FakeDetector(answers: [("Settings", "de", 0.95), ("The file", "en", 0.99)])
        let recognizer = FakeRecognizer { image in
            if image.size.width == 100 { return [RecognitionBatch(added: [line("Settings", y: 0, width: 80)])] }
            for await _ in asked.stream { break }
            return [RecognitionBatch(added: [line("The file could not be saved to the disk", y: 0, width: 400)])]
        }
        let engine = FakeEngine { job, output in
            asked.continuation.yield()
            for await _ in answered.stream { break }
            for segment in job.segments { output.yield(TranslatedBlock(id: segment.id, text: "wrong")) }
        }
        var last: JobSnapshot?
        for await snapshot in await coordinator(engine, recognizer: recognizer, detector: detector)
            .start(preferences: toEnglish, capture: { [picture(width: 100), picture(width: 500)] })
        {
            last = snapshot
            if snapshot.blocks.count == 2 { answered.continuation.yield() }
        }
        #expect(last?.blocks.map(\.status) == [.original, .original])
    }

    @Test("pressing the shortcut again and again leaves one job, and every stream ends")
    func manyStarts() async {
        let coordinator = coordinator(FakeEngine())
        let results = await withTaskGroup(of: Bool.self, returning: [Bool].self) { group in
            for index in 0..<60 {
                let stream = await coordinator.start(preferences: toEnglish) {
                    if index % 3 == 0 { try await Task.sleep(for: .milliseconds(2)) }
                    return [picture()]
                }
                group.addTask {
                    var last: JobSnapshot?
                    for await snapshot in stream { last = snapshot }
                    return last?.phase == .complete
                }
                if index % 5 == 0 { await Task.yield() }
            }
            var all: [Bool] = []
            for await result in group { all.append(result) }
            return all
        }
        #expect(results.count == 60)
        #expect(results.contains(true))
    }

    @Test("a corrected source stays corrected when the target changes, and can be corrected again")
    func correctionLasts() async {
        let coordinator = coordinator(FakeEngine())
        await finish(coordinator.start(preferences: toEnglish) { [picture()] })
        let toJapanese = SourceCorrection(from: .korean, to: .japanese)
        #expect(await finish(coordinator.translateAgain(preferences: toEnglish, correction: toJapanese))?.sources == [.japanese])
        let french = LanguagePreferences(target: tag("fr"))
        #expect(await finish(coordinator.translateAgain(preferences: french))?.sources == [.japanese])
        let toGerman = SourceCorrection(from: .japanese, to: tag("de"))
        #expect(await finish(coordinator.translateAgain(preferences: french, correction: toGerman))?.sources == [tag("de")])
        // A new capture starts without it.
        #expect(await finish(coordinator.start(preferences: toEnglish) { [picture()] })?.sources == [.korean])
    }

    @Test("the target changes while the picture is still being read")
    func changedWhileReading() async {
        let reads = AsyncStream.makeStream(of: Void.self)
        let recognizer = FakeRecognizer { _ in
            reads.continuation.yield()
            try await Task.sleep(for: .milliseconds(30))
            return [RecognitionBatch(added: [line("파일을 저장할 수 없습니다", y: 0, width: 260)])]
        }
        let coordinator = coordinator(FakeEngine(), recognizer: recognizer)
        let first = await coordinator.start(preferences: toEnglish) { [picture()] }
        for await _ in reads.stream { break }
        let second = await coordinator.translateAgain(preferences: LanguagePreferences(target: .japanese))
        #expect(await finish(first)?.phase.isFinished == false)
        let last = await finish(second)
        #expect(last?.phase == .complete)
        #expect(last?.blocks.map(\.translation) == ["[ja] 파일을 저장할 수 없습니다"])
    }

    @Test("asking again after everything was forgotten doesn't blame protected content")
    func againAfterForgetting() async {
        let coordinator = coordinator(FakeEngine())
        await finish(coordinator.start(preferences: toEnglish) { [picture()] })
        await coordinator.cancel()
        #expect(await finish(coordinator.translateAgain(preferences: toEnglish))?.phase == .empty(.noText))
    }

    // MARK: - Forgetting

    /// A picture that can be watched being released.
    private final class Pixels: PixelSource {
        let size = CGSize(width: 800, height: 600)
        func patch(in rect: CGRect, maxSide: Int) -> PixelPatch? { nil }
        func cropped(to rect: CGRect) -> (any PixelSource)? { nil }
    }

    private struct Watch: @unchecked Sendable { weak var pixels: Pixels? }

    private func isReleased(_ watch: Watch) async -> Bool {
        for _ in 0..<200 where watch.pixels != nil { try? await Task.sleep(for: .milliseconds(5)) }
        return watch.pixels == nil
    }

    @Test("closing releases the picture: after the end, half way, and before the first result", arguments: 0..<3)
    func pictureIsReleased(moment: Int) async {
        let engine = FakeEngine { job, output in
            if moment == 1 { try await Task.sleep(for: .seconds(1000)) }
            for segment in job.segments { output.yield(TranslatedBlock(id: segment.id, text: "done")) }
        }
        let coordinator = coordinator(engine)
        func run() async -> Watch {
            let pixels = Pixels()
            let image = CapturedImage(source: pixels, placement: ImagePlacement(display: retina))
            let stream = await coordinator.start(preferences: toEnglish) { [image] }
            if moment < 2 {
                for await snapshot in stream where moment == 0 || snapshot.phase == .translating {
                    if moment == 1 { break }
                }
            }
            return Watch(pixels: pixels)
        }
        let watch = await run()
        await coordinator.cancel()
        #expect(await isReleased(watch))
    }
}

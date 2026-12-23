import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossCore
import OverglossTestSupport
import Testing

@Suite("Coordinator", .timeLimit(.minutes(1)))
struct CoordinatorTests {
    private let korean = [
        line("파일을 저장할 수 없습니다", y: 0, width: 260), line("다시 시도", y: 100, width: 90),
        line("취소", y: 200, width: 40),
    ]
    private let detector = FakeDetector(answers: [("The file", "en", 0.99), ("Le document", "fr", 0.99)])

    private func coordinator(
        _ engines: [any TranslationEngine], recognizer: FakeRecognizer? = nil, cache: TranslationCache = TranslationCache(),
        log: any DiagnosticLogging = NoLog()
    ) -> TranslationCoordinator {
        TranslationCoordinator(
            recognizer: recognizer ?? FakeRecognizer(lines: korean), grouper: BlockGrouper(),
            resolver: LanguageResolver(detector: detector), router: EngineRouter(order: engines), cache: cache, log: log)
    }

    private let toEnglish = LanguagePreferences(target: .english)

    private func finish(_ stream: AsyncStream<JobSnapshot>) async -> [JobSnapshot] {
        var all: [JobSnapshot] = []
        for await snapshot in stream { all.append(snapshot) }
        return all
    }

    private func status(_ snapshot: JobSnapshot?, _ text: String) -> BlockStatus? {
        snapshot?.blocks.first { $0.block.text == text }?.status
    }

    @Test("a job goes through its phases and translates every block")
    func wholeJob() async throws {
        let log = RecordingLog()
        let all = await finish(coordinator([FakeEngine()], log: log).start(preferences: toEnglish) { [picture()] })
        let last = try #require(all.last)
        #expect(all.first?.phase == .capturing)
        #expect(all.contains { $0.phase == .recognising })
        #expect(last.phase == .complete)
        #expect(last.blocks.map(\.translation) == [
            "[en] 파일을 저장할 수 없습니다", "[en] 다시 시도", "[en] 취소",
        ])
        #expect(last.sources == [.korean])
        #expect(last.engines == [.apple])
        #expect(last.problem == nil)
        #expect(last.translatedText.split(separator: "\n").count == 3)
        #expect(log.events.last.map { if case .finished(3, 0, _) = $0 { true } else { false } } == true)
        #expect(!log.events.contains { $0.line.contains("저장") })
    }

    @Test("13: a block already in the target language is not sent to the engine")
    func alreadyInTarget() async throws {
        let engine = FakeEngine()
        let lines = [
            line("The file could not be saved.", y: 0, width: 280), line("취소", y: 100, width: 40),
            line("1,540", y: 200, width: 50),
        ]
        let last = await finish(
            coordinator([engine], recognizer: FakeRecognizer(lines: lines)).start(preferences: toEnglish) { [picture()] }
        ).last
        #expect(await engine.jobs.flatMap(\.segments).map(\.text) == ["취소"])
        #expect(status(last, "The file could not be saved.") == .original)
        #expect(status(last, "1,540") == .original)
        #expect(last?.phase == .complete)
    }

    @Test("13: a screen that is all in the target language says so")
    func allInTarget() async {
        let lines = [line("The file could not be saved.", y: 0, width: 280)]
        let last = await finish(
            coordinator([FakeEngine()], recognizer: FakeRecognizer(lines: lines))
                .start(preferences: toEnglish) { [picture()] }
        ).last
        #expect(last?.phase == .empty(.alreadyInTarget(.english)))
    }

    @Test("a lone OK stays as it is, without a warning, unless Latin letters matter to the user")
    func leftoverLetters() async {
        func run(_ texts: [String], target: String, reads: [String]) async -> JobSnapshot? {
            let lines = texts.enumerated().map { line($0.element, y: CGFloat($0.offset) * 100, width: 200) }
            let engine = FakeEngine(support: { source, _ in source == nil ? .unsupported : .ready })
            return await finish(
                coordinator([engine], recognizer: FakeRecognizer(lines: lines))
                    .start(preferences: LanguagePreferences(target: tag(target), reads: reads.map(tag))) { [picture()] }
            ).last
        }
        let mixed = await run(["OK", "파일을 저장할 수 없습니다"], target: "ja", reads: ["ko"])
        #expect(status(mixed, "OK") == .original)
        #expect(mixed?.phase == .complete && mixed?.problem == nil)
        #expect(await run(["OK"], target: "ja", reads: ["ko"])?.phase == .empty(.nothingToTranslate))
        // Longer text, or a language with Latin letters: the question makes sense.
        #expect(status(await run(["Speichern"], target: "ja", reads: ["ko"]), "Speichern") == .failed(.unknownSource))
        #expect(status(await run(["OK"], target: "ja", reads: ["de", "fr"]), "OK") == .failed(.unknownSource))
    }

    @Test("21: a second job cancels the first, and late results of the first are ignored")
    func secondJobWins() async throws {
        let gate = Gate()
        let slow = FakeEngine { job, output in
            // Ignores cancelling on purpose, like an engine that reacts late.
            if job.target == .english { await gate.wait() }
            for segment in job.segments {
                output.yield(TranslatedBlock(id: segment.id, text: "\(job.target.bcp47) \(segment.id)"))
            }
        }
        let coordinator = coordinator([slow])
        let first = await coordinator.start(preferences: toEnglish) { [picture()] }
        for await snapshot in first where snapshot.phase == .translating { break }

        let again = await coordinator.start(preferences: LanguagePreferences(target: .japanese)) { [picture()] }
        await gate.open()
        let all = await finish(again)
        #expect(all.last?.phase == .complete)
        #expect(all.last?.target == .japanese)
        #expect(!all.flatMap(\.blocks).contains { $0.translation?.hasPrefix("en") == true })
    }

    @Test("21: the first job's stream ends without a finished phase")
    func firstStreamEnds() async {
        let gate = Gate()
        let coordinator = coordinator([FakeEngine { _, _ in await gate.wait() }])
        let first = await coordinator.start(preferences: toEnglish) { [picture()] }
        let collected = Task { await finish(first) }
        try? await Task.sleep(for: .milliseconds(30))
        await coordinator.cancel()
        let all = await collected.value
        #expect(all.last?.phase.isFinished == false)
        await gate.open()
    }

    @Test("21: closing an old overlay doesn't stop a newer job")
    func lateCancel() async {
        let coordinator = coordinator([FakeEngine()])
        let first = await finish(coordinator.start(preferences: toEnglish) { [picture()] })
        let second = await coordinator.start(preferences: toEnglish) { [picture()] }
        await coordinator.cancel(generation: first.last?.generation)
        #expect(await finish(second).last?.phase == .complete)
    }

    @Test("22: blocks are delivered as they finish, not at the end")
    func streaming() async throws {
        let gate = Gate()
        let engine = FakeEngine { job, output in
            // Out of order, and the last one waits until the first one was seen.
            for (index, segment) in job.segments.reversed().enumerated() {
                if index == job.segments.count - 1 { await gate.wait() }
                output.yield(TranslatedBlock(id: segment.id, text: "done \(segment.id)"))
            }
        }
        var sawPartialScreen = false, last: JobSnapshot?
        for await snapshot in await coordinator([engine]).start(preferences: toEnglish, capture: { [picture()] }) {
            let done = snapshot.blocks.count { $0.translation != nil }
            if done == 2, !snapshot.phase.isFinished {
                #expect(snapshot.phase == .showing)
                sawPartialScreen = true
                await gate.open()
            }
            last = snapshot
        }
        #expect(sawPartialScreen)
        #expect(last?.blocks.count { $0.translation != nil } == 3)
    }

    @Test("22: an engine that writes as it goes shows its first words")
    func partialText() async {
        let engine = FakeEngine { job, output in
            for segment in job.segments {
                output.yield(TranslatedBlock(id: segment.id, text: "The", isFinal: false))
                output.yield(TranslatedBlock(id: segment.id, text: "The file"))
                output.yield(TranslatedBlock(id: segment.id, text: "too late"))
                output.yield(TranslatedBlock(id: 999, text: "unknown"))
            }
        }
        let all = await finish(coordinator([engine]).start(preferences: toEnglish) { [picture()] })
        #expect(all.contains { $0.blocks.contains { $0.status == .partial("The", .apple) } })
        #expect(all.last?.blocks.allSatisfy { $0.status == .translated("The file", .apple) } == true)
    }

    @Test("23: one failed block does not hide the rest")
    func oneFails() async {
        let missing = FakeEngine { job, output in
            for segment in job.segments where segment.text != "취소" {
                output.yield(TranslatedBlock(id: segment.id, text: "ok"))
            }
        }
        let last = await finish(coordinator([missing]).start(preferences: toEnglish) { [picture()] }).last
        #expect(last?.phase == .partial)
        #expect(last?.blocks.count { $0.translation == "ok" } == 2)
        #expect(status(last, "취소") == .failed(.engineFailed))
        #expect(last?.problem == .engineFailed)
    }

    @Test("23: an engine that breaks half way keeps what it finished")
    func breaksHalfWay() async {
        struct Secret: Error { let text = "취소" }
        let log = RecordingLog()
        let engine = FakeEngine { job, output in
            output.yield(TranslatedBlock(id: job.segments[0].id, text: "ok"))
            throw Secret()
        }
        let last = await finish(coordinator([engine], log: log).start(preferences: toEnglish) { [picture()] }).last
        #expect(last?.phase == .partial)
        #expect(last?.blocks.count { $0.translation == "ok" } == 1)
        #expect(log.events.contains(.problem(code: "engine.failed")))
    }

    @Test("23: a language that isn't downloaded doesn't stop the others")
    func oneLanguageMissing() async {
        let engine = FakeEngine(support: { source, _ in source == .korean ? .ready : .needsDownload })
        let lines = [
            line("Le document n'a pas pu être enregistré.", y: 0, width: 380), line("취소", y: 100, width: 40),
        ]
        let last = await finish(
            coordinator([engine], recognizer: FakeRecognizer(lines: lines)).start(preferences: toEnglish) { [picture()] }
        ).last
        #expect(last?.phase == .partial)
        #expect(status(last, "취소") == .translated("[en] 취소", .apple))
        #expect(last?.problem == .pairNotDownloaded(from: tag("fr"), to: .english))
        #expect(last?.problem?.suggestedAction == .download(from: tag("fr"), to: .english))
    }

    @Test("a lost placeholder or an empty answer counts as a failure")
    func damagedAnswers() async {
        let engine = FakeEngine { job, output in
            for segment in job.segments {
                output.yield(TranslatedBlock(id: segment.id, text: segment.text.contains("%@") ? "Delete?" : " "))
            }
        }
        let lines = [line("%@을(를) 삭제할까요?", y: 0, width: 200), line("취소", y: 100, width: 40)]
        let last = await finish(
            coordinator([engine], recognizer: FakeRecognizer(lines: lines)).start(preferences: toEnglish) { [picture()] }
        ).last
        #expect(last?.phase == .failed(.badResponse))
    }

    @Test("the second time comes from the cache")
    func cached() async {
        let engine = FakeEngine(), cache = TranslationCache()
        let coordinator = coordinator([engine], cache: cache)
        _ = await finish(coordinator.start(preferences: toEnglish) { [picture()] })
        let last = await finish(coordinator.start(preferences: toEnglish) { [picture()] }).last
        #expect(last?.phase == .complete)
        #expect(await engine.jobs.count == 1)
        await coordinator.clearCache()
        _ = await finish(coordinator.start(preferences: toEnglish) { [picture()] })
        #expect(await engine.jobs.count == 2)
    }

    // MARK: - Endings

    @Test("no text, protected content, missing permission and unreadable pictures each say so")
    func endings() async {
        let none = FakeRecognizer(lines: [])
        let empty = await finish(
            coordinator([FakeEngine()], recognizer: none).start(preferences: toEnglish) { [picture()] })
        #expect(empty.last?.phase == .empty(.noText))
        let black = await finish(
            coordinator([FakeEngine()], recognizer: none).start(preferences: toEnglish) { [picture(color: .black)] })
        #expect(black.last?.phase == .failed(.protectedContent))
        let denied = await finish(
            coordinator([FakeEngine()]).start(preferences: toEnglish) { throw OverglossError.permissionMissing })
        #expect(denied.last?.phase == .failed(.permissionMissing))
        struct Odd: Error {}
        let broken = await finish(coordinator([FakeEngine()]).start(preferences: toEnglish) { throw Odd() })
        #expect(broken.last?.phase == .failed(.captureFailed))
        let unreadable = await finish(
            coordinator([FakeEngine()], recognizer: FakeRecognizer { _ in throw Odd() })
                .start(preferences: toEnglish) { [picture()] })
        #expect(unreadable.last?.phase == .failed(.readingFailed))
        let numbers = await finish(
            coordinator([FakeEngine()], recognizer: FakeRecognizer(lines: [line("1,540", y: 0, width: 60)]))
                .start(preferences: toEnglish) { [picture()] })
        #expect(numbers.last?.phase == .empty(.nothingToTranslate))
    }

    @Test("an icon misread as one letter causes no question when the rest is clear")
    func strayLetter() async {
        let lines = [line("目", y: 0, width: 20), line("취소", y: 100, width: 40)]
        let last = await finish(
            coordinator([FakeEngine()], recognizer: FakeRecognizer(lines: lines)).start(preferences: toEnglish) { [picture()] }).last
        #expect(last?.phase == .complete)
        #expect(status(last, "目") == .original)
        // Alone, it is what the user pointed at.
        let alone = await finish(
            coordinator([FakeEngine()], recognizer: FakeRecognizer(lines: [lines[0]])).start(preferences: toEnglish) { [picture()] }).last
        #expect(status(alone, "目") == .failed(.unknownSource))
    }

    @Test("an unknown source asks for the language; correcting it translates only those blocks")
    func correction() async {
        let engine = FakeEngine()
        let lines = [line("設定", y: 0, width: 40), line("취소", y: 100, width: 40)]
        let coordinator = coordinator([engine], recognizer: FakeRecognizer(lines: lines))
        let first = await finish(coordinator.start(preferences: toEnglish) { [picture()] }).last
        #expect(status(first, "設定") == .failed(.unknownSource))
        #expect(first?.problem?.suggestedAction == .chooseSource)

        let second = await finish(
            coordinator.translateAgain(preferences: toEnglish, correction: SourceCorrection(from: nil, to: .japanese))
        ).last
        #expect(second?.phase == .complete)
        #expect(second?.images.count == 1)
        #expect(await engine.jobs.map { $0.segments.map(\.text) } == [["취소"], ["設定"]])
        #expect(await engine.jobs.last?.source == .japanese)
    }

    @Test("a new target translates the same text again without reading the picture again")
    func newTarget() async {
        let counter = Counter()
        let lines = korean
        let recognizer = FakeRecognizer { _ in
            await counter.add()
            return [RecognitionBatch(added: lines)]
        }
        let coordinator = coordinator([FakeEngine()], recognizer: recognizer)
        _ = await finish(coordinator.start(preferences: toEnglish) { [picture()] })
        let last = await finish(coordinator.translateAgain(preferences: LanguagePreferences(target: .japanese))).last
        #expect(status(last, "취소") == .translated("[ja] 취소", .apple))
        #expect(await counter.value == 1)
    }

    // MARK: - Several pictures and batches

    @Test("a selection across two displays is one job with two pictures")
    func twoPictures() async {
        let recognizer = FakeRecognizer { image in
            [RecognitionBatch(added: [line(image.size.width == 100 ? "設定" : "ファイルを開く", y: 0, width: 80)])]
        }
        let last = await finish(
            coordinator([FakeEngine()], recognizer: recognizer).start(preferences: toEnglish) {
                [picture(width: 100), picture(width: 200)]
            }
        ).last
        #expect(last?.phase == .complete)
        #expect(last?.blocks.map(\.block.image) == [0, 1])
        // The Japanese on the second display settles the word on the first.
        #expect(last?.blocks.first?.block.source.language == .japanese)
        #expect(Set(last?.blocks.map(\.id) ?? []).count == 2)
    }

    @Test("a second OCR batch replaces the lines it overlaps and leaves the rest alone")
    func secondBatch() async {
        let engine = FakeEngine()
        let recognizer = FakeRecognizer { _ in
            [
                RecognitionBatch(added: [line("취소", y: 0, width: 40), line("ㅁㅁㅁ", y: 100, width: 60)]),
                RecognitionBatch(
                    added: [line("확인", y: 100, width: 60)],
                    replacedBoxes: [CGRect(x: 0, y: 100, width: 60, height: 20)]),
            ]
        }
        let all = await finish(
            coordinator([engine], recognizer: recognizer).start(preferences: toEnglish) { [picture()] })
        #expect(all.last?.blocks.map(\.translation) == ["[en] 취소", "[en] 확인"])
        #expect(await engine.jobs.flatMap(\.segments).count { $0.text == "취소" } == 1)
        #expect(all.last?.phase == .complete)
    }
}

/// Lets a test decide when something goes on.
actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }
    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

actor Counter {
    private(set) var value = 0
    func add() { value += 1 }
}

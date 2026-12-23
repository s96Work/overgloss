import Foundation
import HelperCore
import OverglossCore
import OverglossTestSupport
import Testing

@testable import EngineLlama

@Suite("Local AI: engine contract with a scripted helper", .timeLimit(.minutes(1)))
struct ScriptedContractTests {
    private let contract = EngineContract(
        engine: TestBench().engine, source: .english, target: .korean,
        sentences: ["The file could not be saved.", "Cancel", "Do you want to try again?"])

    @Test func resultsAreWellFormed() async { #expect(await contract.resultsAreWellFormed() == []) }
    @Test func emptyJob() async { #expect(await contract.emptyJobReturnsNothing() == []) }
    @Test func cancelling() async { #expect(await contract.survivesCancelling() == []) }
    @Test func placeholders() async {
        #expect(await contract.keepsPlaceholders(in: ["Delete %@ now?", "Hello {name}", "See https://example.com/a?b=c."]) == [])
    }
    @Test func hostileText() async { #expect(await contract.translatesHostileText() == []) }
    @Test("18: a pair it can’t do") func unsupported() async {
        #expect(await contract.reportsUnsupportedPair(from: .english, to: tag("tlh")) == [])
    }
}

@Suite("Local AI: engine", .timeLimit(.minutes(1)))
struct LlamaEngineTests {
    @Test("without a model it asks for the small one")
    func noModel() async throws {
        let bench = TestBench(hasModel: false)
        #expect(await bench.engine.support(from: .english, to: tag("bn")) == .needsDownload)
        #expect(await bench.engine.support(from: nil, to: tag("bn")) == .needsDownload)
        #expect(await bench.engine.support(from: .english, to: tag("tlh")) == .unsupported)
        #expect(await bench.engine.missing(from: .english, to: tag("bn")).userMessage == "English to Bengali needs the AI model (1.9 GB).")
        await #expect(throws: OverglossError.aiModelMissing(from: .english, to: .korean, bytes: ModelCatalog.small.bytes)) {
            try await bench.run("Save")
        }
        #expect(bench.helper.loads == 0)
    }

    @Test("the model is loaded once, on first use, and text arrives while it is written")
    func loadsOnce() async throws {
        let bench = TestBench()
        #expect(await bench.engine.support(from: .english, to: .korean) == .ready)
        let result = try await bench.run([TranslationSegment(id: 1, text: "Save the file now"), TranslationSegment(id: 2, text: "Cancel")])
        #expect(result.finals == [1: "가나: Save the file now", 2: "가나: Cancel"])
        #expect(result.partials.contains("가나: Save the"))
        #expect(bench.helper.loads == 1)
        async let one: Void = bench.engine.prepare()
        async let two: Void = bench.engine.prepare()
        _ = await (one, two)
        #expect(bench.log.lines.filter { $0.hasPrefix("model-loaded") }.count == 2)
    }

    @Test("a label is sent with its background, a sentence isn't")
    func background() async throws {
        let bench = TestBench()
        _ = try await bench.run("Run", context: ["Build finished"])
        _ = try await bench.run("The build has finished now", context: ["Run"])
        #expect(bench.helper.requests[0].text.hasPrefix("【背景信息】\nBuild finished\n"))
        #expect(bench.helper.requests[1].text.hasPrefix("Translate the following text into Korean."))
    }

    @Test("a bad answer is tried once more, with the plain prompt and another seed, and never shown")
    func retry() async throws {
        let bench = TestBench(ScriptedHelper { _, call, wrote in
            let text = call == 1 ? "【背景信息】 실행" : "실행"
            wrote(text)
            return text
        })
        let result = try await bench.run([TranslationSegment(id: 1, text: "Run", context: ["Build finished"])])
        #expect(result.finals == [1: "실행"] && result.partials == ["실행"])
        #expect(bench.helper.requests.count == 2)
        #expect(bench.helper.requests[1].text.hasPrefix("Translate the following"))
        #expect(bench.helper.requests[1].sampling.seed == 2)
        #expect(bench.log.lines.contains("answer-rejected check=leaked"))
    }

    @Test("a clock is asked about with its names written out, and another day is never shown")
    func dates() async throws {
        let bench = TestBench(ScriptedHelper { _, call, _ in call == 1 ? "목요일 12월 23일" : "수요일 12월 23일" })
        #expect(try await bench.run("Wed 23 Dec") == "수요일 12월 23일")
        #expect(bench.helper.requests[0].text.hasSuffix("\nWednesday 23 December"))
        #expect(bench.log.lines.contains("answer-rejected check=dates"))
        let wrong = TestBench(ScriptedHelper { _, _, _ in "목요일 12월 23일" })
        #expect(try await wrong.run("Wed 23 Dec") == nil)
    }

    @Test("after two bad answers the original stays, and the other blocks are fine")
    func givesUp() async throws {
        let bench = TestBench(ScriptedHelper { request, _, _ in request.measured == "Broken text" ? "" : "좋아요" })
        let result = try await bench.run(["Broken text", "Fine"].enumerated().map { TranslationSegment(id: $0.offset, text: $0.element) })
        #expect(result.finals == [1: "좋아요"])
        #expect(bench.helper.requests.count == 3)
    }

    @Test("a placeholder that gets lost twice is kept by translating around it")
    func aroundPlaceholders() async throws {
        let bench = TestBench(ScriptedHelper { request, _, _ in request.measured.contains("%@") ? "지우기" : "가나 \(request.measured)" })
        #expect(try await bench.run("Delete %@ from the list") == "가나 Delete %@ 가나 from the list")
    }

    @Test("long text goes in pieces")
    func longText() async throws {
        let bench = TestBench()
        let text = (0..<50).map { "Sentence number \($0) says something of medium length." }.joined(separator: " ")
        let answer = try #require(try await bench.run(text))
        #expect(bench.helper.requests.count == 3)
        #expect(answer.contains("Sentence number 49") && answer.components(separatedBy: "가나").count == 4)
    }

    @Test("a crash is survived once; a text that crashes it twice is an error, and the next one works")
    func crash() async throws {
        let bench = TestBench(ScriptedHelper { request, call, _ in
            if call == 1 || request.measured == "Poison" { throw HelperFailure.stopped }
            return "좋아요"
        })
        #expect(try await bench.run("Save") == "좋아요")
        #expect(bench.helper.loads == 2)
        await #expect(throws: OverglossError.engineFailed) { try await bench.run("Poison") }
        #expect(try await bench.run("Save") == "좋아요")
        #expect(bench.log.lines.contains("helper-stopped"))
    }

    @Test("a released model is loaded again without a word")
    func reload() async throws {
        let bench = TestBench()
        _ = try await bench.run("Save")
        await bench.session.release()
        #expect(try await bench.run("Save") != nil)
        #expect(bench.helper.loads == 2)
    }

    @Test("a helper that hangs is ended and started again")
    func hangs() async throws {
        var times = ModelSession.Times()
        times.silence = .milliseconds(300)
        // Like XPC: the call only comes back once the process is gone.
        let gone = Flag()
        let helper = ScriptedHelper { _, call, _ in
            if call > 1 { return "좋아요" }
            while !gone.isSet { try? await Task.sleep(for: .milliseconds(5)) }
            throw HelperFailure.stopped
        }
        let bench = TestBench(helper, times: times)
        let watch = Task { while helper.quits == 0 { try await Task.sleep(for: .milliseconds(5)) }; gone.set() }
        #expect(try await bench.run("Save") == "좋아요")
        watch.cancel()
        #expect(helper.quits == 1)
    }

    @Test("memory and loading problems have their own errors")
    func failures() async throws {
        let memory = TestBench(ScriptedHelper(loadFailure: .lowMemory))
        await #expect(throws: OverglossError.lowMemory(canUseSmallerModel: false)) { try await memory.run("Save") }
        for hasSmall in [false, true] {
            var files = [ModelCatalog.medium.id: URL(fileURLWithPath: "/dev/null")]
            if hasSmall { files[ModelCatalog.small.id] = URL(fileURLWithPath: "/dev/null") }
            memory.shelf.update(files: files, chosen: ModelCatalog.medium.id, speeds: [:])
            await #expect(throws: OverglossError.lowMemory(canUseSmallerModel: hasSmall)) { try await memory.run("Save") }
        }
        let broken = TestBench(ScriptedHelper(loadFailure: .loadFailed))
        await #expect(throws: OverglossError.engineFailed) { try await broken.run("Save") }
    }

    @Test("the speed is measured from real answers")
    func speed() async throws {
        let speeds = Speeds()
        let bench = TestBench(onSpeed: { speeds.add($0, $1) })
        _ = try await bench.run("Save")
        #expect(speeds.last?.0 == ModelCatalog.small.id)
        #expect(speeds.last?.1 == 40)
        #expect(try await bench.engine.measureSpeed(of: ModelCatalog.small) == 40)
    }

    @Test("another model gives another version, so the cache doesn't mix them")
    func version() {
        let bench = TestBench()
        let before = bench.engine.version
        bench.shelf.update(files: [ModelCatalog.medium.id: URL(fileURLWithPath: "/dev/null")], chosen: nil, speeds: [:])
        #expect(bench.engine.version != before)
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }
    private final class Speeds: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [(String, Double)] = []
        var last: (String, Double)? { lock.withLock { all.last } }
        func add(_ id: String, _ speed: Double) { lock.withLock { all.append((id, speed)) } }
    }
}

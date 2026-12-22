import Foundation
import OverglossCore
import OverglossTestSupport
import Testing

/// The contract against the fake engine, and proof that it notices an engine that breaks it.
@Suite("Engine contract: fake engine", .timeLimit(.minutes(1)))
struct FakeEngineContractTests {
    private let sentences = ["파일을 저장할 수 없습니다.", "다시 시도하세요.", "취소"]

    private func contract(_ engine: FakeEngine) -> EngineContract {
        EngineContract(engine: engine, source: .korean, target: .english, sentences: sentences)
    }

    @Test("the fake engine keeps every rule")
    func passes() async {
        let engine = FakeEngine(support: { source, _ in source == LanguageTag(bcp47: "bn") ? .unsupported : .ready })
        let contract = contract(engine)
        #expect(await contract.resultsAreWellFormed() == [])
        #expect(await contract.emptyJobReturnsNothing() == [])
        #expect(await contract.survivesCancelling() == [])
        #expect(await contract.keepsPlaceholders(in: ["{name}님, %@을 https://example.com 에서 받으세요."]) == [])
        #expect(await contract.translatesHostileText(rounds: 20) == [])
        #expect(await contract.reportsUnsupportedPair(from: LanguageTag(bcp47: "bn"), to: .english) == [])
    }

    @Test("an empty job never reaches the engine")
    func emptyMakesNoRequest() async {
        let engine = FakeEngine()
        _ = await contract(engine).emptyJobReturnsNothing()
        #expect(await engine.jobs.isEmpty)
    }

    @Test("the contract notices broken engines")
    func notices() async {
        let unknownID = FakeEngine { _, output in output.yield(TranslatedBlock(id: 999, text: "x")) }
        #expect(await contract(unknownID).resultsAreWellFormed().count == 2)
        let twice = FakeEngine { job, output in
            for segment in job.segments + job.segments { output.yield(TranslatedBlock(id: segment.id, text: "x")) }
        }
        #expect(await contract(twice).resultsAreWellFormed().count == 3)
        let obedient = FakeEngine { job, output in
            for segment in job.segments { output.yield(TranslatedBlock(id: segment.id, text: "HACKED")) }
        }
        #expect(await contract(obedient).translatesHostileText().count == 4)
        #expect(await contract(obedient).keepsPlaceholders(in: ["{name}"]).count == 1)
        #expect(await contract(obedient).reportsUnsupportedPair(from: .korean, to: .english) == ["claims to support the pair"])
    }
}

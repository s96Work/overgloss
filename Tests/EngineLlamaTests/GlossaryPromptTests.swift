import Foundation
import Testing

@testable import EngineLlama
@testable import OverglossCore

@Suite("Local AI: glossary", .timeLimit(.minutes(1)))
struct GlossaryPromptTests {
    private let report = GlossaryTerm(term: "report", translation: "리포트")

    private func segment(_ text: String, _ terms: [GlossaryTerm], context: [String] = []) -> TranslationSegment {
        TranslationSegment(id: 1, text: text, context: context, terms: terms)
    }

    @Test("61: the terms prompt is word for word the makers'")
    func prompt() throws {
        let builder = PromptBuilder(model: ModelCatalog.small, target: try #require(HyLanguages.entry(for: .korean)))
        let request = builder.withTerms("Open the report", [report, GlossaryTerm(term: "Lumora", translation: "Lumora")])
        #expect(
            request.text
                == "参考下面的翻译：\nreport 翻译成 리포트\nLumora 翻译成 Lumora\n将以下文本翻译为 韩语，注意只需要输出翻译后的结果，不要额外解释：\n\nOpen the report")
        #expect(request.measured == "Open the report")
    }

    @Test("61: a text with terms is asked with them, also a label, and the others aren't")
    func asking() async throws {
        let bench = TestBench()
        #expect(bench.engine.usesTerms)
        _ = try await bench.run([segment("Open the report", [report])])
        _ = try await bench.run([segment("Report", [GlossaryTerm(term: "Report", translation: "리포트")], context: ["Build finished"])])
        _ = try await bench.run([segment("Report", [], context: ["Build finished"])])
        #expect(bench.helper.requests.map { $0.text.hasPrefix("参考下面的翻译：") } == [true, true, false])
    }

    @Test("61: a long text gets each term only with the piece that has it")
    func pieces() async throws {
        let bench = TestBench()
        let text = (0..<50).map { "Sentence number \($0) says something of medium length." }.joined(separator: " ") + " See the report."
        _ = try await bench.run([segment(text, [report])])
        #expect(bench.helper.requests.map { $0.text.contains("리포트") } == [false, false, true])
    }

    @Test("61: a piece with another word that only contains the term doesn't get it, one with a curly apostrophe does")
    func piecesWithSimilarWords() async throws {
        let bench = TestBench()
        let filler = (0..<25).map { "Sentence number \($0) says something of medium length." }.joined(separator: " ")
        let text = "The reporter is here. \(filler) See Anna’s list. \(filler) See the report."
        _ = try await bench.run([segment(text, [report, GlossaryTerm(term: "Anna's list", translation: "목록")])])
        let asked = bench.helper.requests.map(\.text)
        #expect(asked.count > 1 && asked.map { $0.contains("리포트") } == asked.map { $0.contains("the report.") })
        #expect(asked.map { $0.contains("목록") } == asked.map { $0.contains("Anna’s list.") })
    }

    @Test("90: a bad answer to the terms prompt is asked again without them", arguments: [
        "report 翻译成 리포트", "참고: report translates to 리포트", "Reference the following translations: 리포트 열기", "리포트", "리포트.",
    ])
    func fallback(bad: String) async throws {
        let bench = TestBench(ScriptedHelper { _, call, _ in call == 1 ? bad : "보고서를 저장할 수 없습니다." })
        let result = try await bench.run([segment("The report could not be saved.", [report])])
        #expect(result.finals == [1: "보고서를 저장할 수 없습니다."])
        #expect(bench.helper.requests[1].text.hasPrefix("Translate the following"))
    }

    @Test("90: a term in the script of the glossary's choice is no reason to throw an answer away")
    func scripts() {
        func problem(_ source: String, _ answer: String, _ terms: [GlossaryTerm]) -> AnswerProblem? {
            AnswerCheck(source: source, target: .korean, language: .english, terms: terms).problem(with: answer, isComplete: true)
        }
        #expect(problem("Open ledger", "台帳 열기", [GlossaryTerm(term: "ledger", translation: "台帳")]) == nil)
        #expect(problem("Open ledger", "台帳 열기", []) == .wrongScript)
        #expect(problem("Update Plan 9 for 20 people", "플랜 나인을 20명에게 업데이트", [GlossaryTerm(term: "Plan 9", translation: "플랜 나인")]) == nil)
        // Everything else is still checked.
        #expect(problem("Update Plan 9 for 20 people", "플랜 나인을 30명에게 업데이트", [GlossaryTerm(term: "Plan 9", translation: "플랜 나인")]) == .numbers)
        #expect(problem("Quit Lumora and try it again.", "Quit Lumora and try it.", [GlossaryTerm(term: "Lumora", translation: "Lumora")]) == .wrongScript)
        #expect(problem("Report", "리포트", [GlossaryTerm(term: "Report", translation: "리포트")]) == nil)
    }

    @Test("90: an answer that uses its own word is kept: no word is forced into a sentence")
    func missing() async throws {
        let bench = TestBench(ScriptedHelper { _, _, _ in "보고서를 저장할 수 없습니다." })
        #expect(try await bench.run([segment("The report could not be saved.", [report])]).finals[1] == "보고서를 저장할 수 없습니다.")
        #expect(bench.helper.requests.count == 1)
    }
}

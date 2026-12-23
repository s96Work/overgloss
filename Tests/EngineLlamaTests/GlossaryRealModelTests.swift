#if canImport(LlamaRuntime)
import Foundation
import HelperCore
import OverglossCore
import Testing

@testable import EngineLlama

private let modelFile = ProcessInfo.processInfo.environment["OVERGLOSS_MODEL"].map { URL(fileURLWithPath: $0) }

/// What the real 1.8B does with a glossary. The wished words are never the ones it would choose itself,
/// so that a word in the answer comes from the glossary. Run with the other RealModel tests.
@Suite("RealModel: glossary", .enabled(if: modelFile != nil), .serialized, .timeLimit(.minutes(40)))
struct GlossaryRealModelTests {
    struct Case: Sendable {
        let text: String
        let terms: [String]
    }

    static let english = [
        Case(text: "The report could not be saved.", terms: ["report"]),
        Case(text: "Open the report and print it.", terms: ["report"]),
        Case(text: "Who can see this report?", terms: ["report"]),
        Case(text: "Report sent", terms: ["report"]),
        Case(text: "Your workspace is almost full.", terms: ["workspace"]),
        Case(text: "Move 3 files to another workspace", terms: ["workspace"]),
        Case(text: "The invoice of March 14, 2026 has not been paid yet.", terms: ["invoice"]),
        Case(text: "Delete %@ from this workspace?", terms: ["workspace"]),
        Case(text: "Attach the invoice to the report before Friday.", terms: ["invoice", "report"]),
        Case(text: "Lumora needs access to your workspace.", terms: ["Lumora", "workspace"]),
        Case(text: "Quit Lumora and try again.", terms: ["Lumora"]),
        Case(text: "Press Space to open Swift Peek.", terms: ["Swift Peek"]),
        // The entry means a button. Here the same word means something else.
        Case(text: "Children must not run in the hallway.", terms: ["run"]),
        Case(text: "Save 20% until Sunday.", terms: ["save"]),
    ]
    static let wishes: [String: [String: String]] = [
        "ko": ["report": "리포트", "workspace": "작업실", "invoice": "인보이스", "run": "실행", "save": "보관"],
        "bn": ["report": "বিবরণী", "workspace": "কর্মক্ষেত্র", "invoice": "চালান", "run": "চালান", "save": "জমা"],
        "de": ["report": "Akte", "workspace": "Werkbank", "invoice": "Faktura", "run": "Ausführen", "save": "Sichern"],
        "es": ["report": "parte", "workspace": "taller", "invoice": "minuta", "run": "Ejecutar", "save": "Guardar"],
        "ja": ["report": "報告", "workspace": "作業場", "invoice": "インボイス", "run": "実行", "save": "保存"],
    ]

    @Test("ways of asking", arguments: ["ko", "bn", "de", "es", "ja"])
    func compare(target: String) async throws {
        let shelf = ModelShelf(advisor: ModelAdvisor(memory: 8)), model = ModelCatalog.small
        shelf.update(files: [model.id: try #require(modelFile)], chosen: nil, speeds: [:])
        let session = ModelSession(helper: InProcessHelper(), shelf: shelf)
        let prompts = PromptBuilder(model: model, target: try #require(HyLanguages.entry(for: tag(target))))
        for way in ["plain", "chinese", "english"] {
            var used = 0, wanted = 0, problems = 0
            for item in Self.english {
                let terms = item.terms.map { GlossaryTerm(term: $0, translation: Self.wishes[target]?[$0] ?? $0) }
                let request = way == "plain" ? prompts.plain(item.text) : prompts.withTerms(item.text, terms, inChinese: way == "chinese")
                let result = try await session.generate(request, with: model) { _ in }
                let answer = AnswerCheck.tidy(result.text, for: item.text)
                let problem = AnswerCheck(source: item.text, target: tag(target), language: .english).problem(with: answer, isComplete: result.isComplete)
                let missing = terms.filter { answer.range(of: $0.translation, options: .caseInsensitive) == nil }
                used += terms.count - missing.count
                wanted += terms.count
                if problem != nil { problems += 1 }
                print("GLOSSARY \(way) \(target) | \(item.text) | \(answer.replacingOccurrences(of: "\n", with: "⏎")) | missing \(missing.map(\.translation)) | \(problem?.rawValue ?? "-")")
            }
            print("GLOSSARY-SCORE \(way) \(target): \(used) of \(wanted) terms used, \(problems) of \(Self.english.count) rejected")
        }
    }
}
#endif

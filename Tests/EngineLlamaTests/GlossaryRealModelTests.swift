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
    static let texts: [(text: String, terms: [String])] = [
        ("The report could not be saved.", ["report"]),
        ("Who can see this report?", ["report"]),
        ("Report sent", ["report"]),
        ("Move 3 files to another workspace", ["workspace"]),
        ("The invoice of March 14, 2026 has not been paid yet.", ["invoice"]),
        ("Delete %@ from this workspace?", ["workspace"]),
        ("Attach the invoice to the report before Friday.", ["invoice", "report"]),
        ("Lumora needs access to your workspace.", ["Lumora", "workspace"]),
        ("Press Space to open Swift Peek.", ["Swift Peek"]),
    ]
    static let wishes: [String: [String: String]] = [
        "ko": ["report": "리포트", "workspace": "작업실", "invoice": "인보이스"],
        "bn": ["report": "বিবরণী", "workspace": "কর্মক্ষেত্র", "invoice": "চালান"],
        "de": ["report": "Akte", "workspace": "Werkbank", "invoice": "Faktura"],
    ]

    @Test("59: the terms are used inside sentences, by the engine as the app uses it", arguments: ["ko", "bn", "de"])
    func terms(target: String) async throws {
        let shelf = ModelShelf(advisor: ModelAdvisor(memory: 8)), model = ModelCatalog.small
        shelf.update(files: [model.id: try #require(modelFile)], chosen: nil, speeds: [:])
        let engine = LlamaEngine(shelf: shelf, session: ModelSession(helper: InProcessHelper(), shelf: shelf))
        let wishes = try #require(Self.wishes[target])
        let glossary = Glossary(
            wishes.sorted { $0.key < $1.key }.map { GlossaryEntry(term: $0.key, translation: $0.value) }
                + ["Lumora", "Swift Peek"].map { GlossaryEntry(term: $0, isKept: true) })
        let index = GlossaryIndex(glossary, target: tag(target))
        let segments = Self.texts.enumerated().map { TranslationSegment(id: $0.offset, text: $0.element.text, terms: index.terms(in: $0.element.text)) }
        var used = 0, wanted = 0, answers = 0
        for try await block in engine.translate(TranslationJob(source: .english, target: tag(target), segments: segments)) where block.isFinal {
            let terms = segments[block.id].terms
            #expect(terms.map(\.term) == Self.texts[block.id].terms.map { word in terms.first { $0.term.lowercased() == word.lowercased() }?.term ?? "missing \(word)" })
            let found = terms.filter { block.text.range(of: $0.translation, options: .caseInsensitive) != nil }
            answers += 1
            used += found.count
            wanted += terms.count
            print("GLOSSARY \(target) | \(segments[block.id].text) | \(block.text) | \(found.count) of \(terms.count)")
        }
        print("GLOSSARY-SCORE \(target): \(used) of \(wanted) terms used")
        #expect(answers == segments.count)
        // It was 70 of 70 for such terms when the prompt was chosen.
        #expect(used * 10 >= wanted * 9)
    }
}
#endif

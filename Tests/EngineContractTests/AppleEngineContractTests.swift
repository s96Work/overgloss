#if os(macOS)
import EngineApple
import Foundation
import OverglossCore
import OverglossTestSupport
import Testing

/// The contract against Apple Translation. The full suite needs Korean and English on the Mac,
/// so it is skipped where they aren't. `make test-mac` insists on them.
@Suite("Engine contract: Apple", .serialized)
struct AppleEngineContractTests {
    private static let isRequired = ProcessInfo.processInfo.environment["OVERGLOSS_REQUIRE_LANGUAGES"] == "1"
    private let engine = AppleEngine()
    private let korean = ["파일을 저장할 수 없습니다.", "비밀번호를 다시 입력하세요.", "인터넷에 연결되어 있지 않습니다."]
    private let english = ["The file could not be saved.", "Enter your password again.", "You are not connected to the internet."]

    static func isReady() async -> Bool {
        if isRequired { return true }
        let engine = AppleEngine()
        let there = await engine.support(from: .korean, to: .english)
        let back = await engine.support(from: .english, to: .korean)
        return there == .ready && back == .ready
    }

    @Test("Korean and English are supported in both directions; the list is printed")
    func support() async {
        let languages = await AppleEngine.supportedLanguages()
        print("APPLE languages (\(languages.count)): \(languages.map(\.bcp47).sorted().joined(separator: " "))")
        let there = await engine.support(from: .korean, to: .english)
        let back = await engine.support(from: .english, to: .korean)
        print("APPLE ko-en \(there), en-ko \(back)")
        #expect(there != .unsupported)
        #expect(back != .unsupported)
        #expect(await engine.support(from: nil, to: .english) == .unsupported)
        #expect(await AppleEngine.downloadPair(from: .korean, to: .english) != nil)
    }

    @Test("a pair it lacks, a missing source and an empty job")
    func edges() async {
        let contract = EngineContract(engine: engine, source: .korean, target: .english, sentences: korean)
        #expect(await contract.emptyJobReturnsNothing() == [])
        #expect(await contract.reportsUnsupportedPair(from: LanguageTag(bcp47: "bn"), to: .english) == [])
        let job = TranslationJob(source: nil, target: .english, segments: [TranslationSegment(id: 1, text: "x")])
        await #expect(throws: OverglossError.unknownSource) {
            for try await _ in engine.translate(job) {}
        }
    }

    @Test("a pair that isn't downloaded says so")
    func notDownloaded() async {
        guard await engine.support(from: .korean, to: .english) == .needsDownload else { return }
        let job = TranslationJob(source: .korean, target: .english, segments: [TranslationSegment(id: 1, text: korean[0])])
        await #expect(throws: OverglossError.pairNotDownloaded(from: .korean, to: .english)) {
            for try await _ in engine.translate(job) {}
        }
    }

    @Test("the whole contract, both directions", .enabled("needs Korean and English downloaded") { await isReady() })
    func wholeContract() async {
        for (source, target, sentences) in [
            (LanguageTag.korean, LanguageTag.english, korean), (.english, .korean, english),
        ] {
            let contract = EngineContract(
                engine: engine, source: source, target: target, sentences: sentences, patience: .seconds(5))
            #expect(await contract.resultsAreWellFormed() == [])
            #expect(await contract.survivesCancelling() == [])
            #expect(await contract.keepsPlaceholders(in: sentences.map { "\($0) {name} %@ https://example.com/a" }) == [])
            #expect(await contract.translatesHostileText() == [])
        }
    }
}
#endif

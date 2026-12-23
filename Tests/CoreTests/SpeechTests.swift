import Foundation
import Testing

@testable import OverglossCore

private func voice(_ id: String, _ language: String, _ quality: SpeechVoice.Quality = .basic, novelty: Bool = false, personal: Bool = false) -> SpeechVoice {
    SpeechVoice(id: id, name: id.split(separator: ".").last.map(String.init) ?? id, language: tag(language), quality: quality, isNovelty: novelty, isPersonal: personal)
}

@Suite("Read aloud")
struct SpeechTests {
    private let voices = [
        voice("com.apple.eloquence.en-US.Eddy", "en-US"), voice("com.apple.speech.synthesis.voice.Bells", "en-US", novelty: true),
        voice("com.apple.voice.compact.en-GB.Daniel", "en-GB"), voice("com.apple.voice.compact.en-US.Samantha", "en-US"),
        voice("com.apple.voice.super-compact.en-US.Samantha", "en-US"),
        voice("com.apple.voice.compact.pt-PT.Joana", "pt-PT"), voice("com.apple.voice.compact.pt-BR.Luciana", "pt-BR"),
        voice("com.apple.voice.compact.zh-HK.Sinji", "zh-HK"), voice("com.apple.voice.compact.zh-TW.Meijia", "zh-TW"),
        voice("com.apple.voice.compact.zh-CN.Tingting", "zh-CN"), voice("com.apple.voice.compact.nb-NO.Nora", "nb-NO"),
        voice("com.example.reader.voice.Lao", "lo-LA", .premium), voice("com.apple.speech.personalvoice.me", "is-IS", .premium, personal: true),
    ]

    private func best(_ language: String, _ regions: [String] = [], _ more: [SpeechVoice] = []) -> String? {
        VoicePicker(voices + more, regions: regions).best(for: tag(language))?.id.split(separator: ".").suffix(2).joined(separator: ".")
    }

    @Test("58: the best installed voice of the language, in the user's own variety when there is a choice")
    func best() {
        #expect(best("en") == "en-US.Samantha")
        #expect(best("en", ["GB"]) == "en-GB.Daniel")
        #expect(best("en-GB") == "en-GB.Daniel")
        #expect(best("pt") == "pt-BR.Luciana")
        #expect(best("pt", ["PT"]) == "pt-PT.Joana")
        #expect(best("nb") == "nb-NO.Nora")
        #expect(best("no") == "nb-NO.Nora")
        // Somebody who downloaded a better one wants to hear it.
        #expect(best("en", ["GB"], [voice("com.apple.voice.premium.en-US.Zoe", "en-US", .premium)]) == "en-US.Zoe")
        #expect(best("ta") == nil)
    }

    @Test("58: Chinese voices differ: the Hong Kong one speaks Cantonese")
    func chinese() {
        #expect(best("zh-Hans") == "zh-CN.Tingting")
        #expect(best("zh-Hant") == "zh-TW.Meijia")
        #expect(best("zh-Hant", ["HK"]) == "zh-TW.Meijia")
        #expect(best("yue") == "zh-HK.Sinji")
    }

    @Test("59: only Apple's own voices, never another app's, a personal or a joke voice")
    func allowed() {
        #expect(best("lo") == nil)
        #expect(best("is") == nil)
        let jokes = VoicePicker([voice("com.apple.speech.synthesis.voice.Bells", "en-US", novelty: true)])
        #expect(jokes.best(for: .english) == nil)
    }

    @Test("60: what can be read is read, and what is missing gets named")
    func plan() {
        let picker = VoicePicker(voices)
        let plan = SpeechPlan([
            SpeechPart(text: "Save", language: .english), SpeechPart(text: "சேமி", language: tag("ta")),
            SpeechPart(text: " \n", language: .english), SpeechPart(text: "Close", language: .english), SpeechPart(text: "??", language: nil),
        ], picker)
        #expect(plan.utterances.map(\.text) == ["Save", "Close"])
        #expect(plan.problem == .noVoice(tag("ta")))
        #expect(plan.problem?.userMessage.contains("Tamil") == true)
        #expect(plan.problem?.userMessage.contains("Read & Speak") == true)
        #expect(SpeechPlan([SpeechPart(text: "??", language: nil)], picker).problem == .unknownLanguage)
        #expect(SpeechPlan([SpeechPart(text: "Save", language: .english)], picker).problem == nil)
        #expect(SpeechPlan([], picker).problem == .nothing)
    }

    @Test("60: a job's rows know their languages")
    func rows() throws {
        var snapshot = JobSnapshot(generation: 1, target: .english)
        var first = block(0, "저장")
        first.source = LanguageGuess(language: .korean, confidence: 1, origin: .script)
        snapshot.blocks = [
            BlockState(block: first, status: .translated("Save", .apple)), BlockState(block: block(1, "취소"), status: .failed(.engineFailed)),
        ]
        let list = BlockList(snapshot)
        #expect(list.parts(of: [], original: false) == [SpeechPart(text: "Save", language: .english)])
        #expect(list.parts(of: [], original: true) == [SpeechPart(text: "저장", language: .korean), SpeechPart(text: "취소", language: nil)])
        #expect(list.parts(of: [1], original: true).map(\.text) == ["취소"])
        #expect(list.parts(of: [1], original: false).isEmpty)
    }
}

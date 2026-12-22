import AppKit
import Foundation
import NaturalLanguage
import OverglossCore

/// Detects languages with `NLLanguageRecognizer`.
public struct SystemLanguageDetector: LanguageDetecting {
    public init() {}

    public let knownLanguages: [LanguageTag] = [
        NLLanguage.amharic, .arabic, .armenian, .bengali, .bulgarian, .burmese, .catalan, .croatian, .czech, .danish,
        .dutch, .english, .finnish, .french, .georgian, .german, .greek, .gujarati, .hebrew, .hindi, .hungarian,
        .icelandic, .indonesian, .italian, .japanese, .kannada, .kazakh, .khmer, .korean, .lao, .malay, .malayalam,
        .marathi, .mongolian, .norwegian, .oriya, .persian, .polish, .portuguese, .punjabi, .romanian, .russian,
        .simplifiedChinese, .sinhalese, .slovak, .spanish, .swedish, .tamil, .telugu, .thai, .tibetan,
        .traditionalChinese, .turkish, .ukrainian, .urdu, .vietnamese,
    ].map { LanguageTag(bcp47: $0.rawValue) }

    public func hypotheses(for text: String, among candidates: [LanguageTag]) -> [LanguageHypothesis] {
        guard !candidates.isEmpty else { return [] }
        // One recognizer per call: an instance must not be used from two threads.
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = candidates.map { NLLanguage(rawValue: $0.bcp47) }
        recognizer.processString(text)
        return recognizer.languageHypotheses(withMaximum: 3)
            .map { LanguageHypothesis(language: LanguageTag(bcp47: $0.key.rawValue), confidence: $0.value) }
            .filter { candidates.contains($0.language) }
            .sorted { $0.confidence > $1.confidence }
    }
}

/// Looks words up in the system's spelling dictionaries.
public struct SystemWordChecker: WordChecking {
    public init() {}

    public func isWord(_ word: String, language: LanguageTag?) async -> Bool {
        guard word.count > 1 else { return false }
        return await MainActor.run {
            let checker = NSSpellChecker.shared
            let code = (language ?? .english).languageCode
            guard let dictionary = checker.availableLanguages.first(where: { LanguageTag(bcp47: $0).languageCode == code })
            else { return false }
            let wrong = checker.checkSpelling(
                of: word, startingAt: 0, language: dictionary, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
            return wrong.length == 0
        }
    }
}

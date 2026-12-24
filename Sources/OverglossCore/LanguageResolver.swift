import Foundation

public struct LanguageHypothesis: Sendable, Equatable {
    public let language: LanguageTag
    /// From 0 to 1.
    public let confidence: Double

    public init(language: LanguageTag, confidence: Double) {
        self.language = language
        self.confidence = confidence
    }
}

/// Guesses the language of running text. The macOS adapter wraps `NLLanguageRecognizer`.
public protocol LanguageDetecting: Sendable {
    var knownLanguages: [LanguageTag] { get }
    /// Most likely first. Only languages in `candidates` may come back.
    func hypotheses(for text: String, among candidates: [LanguageTag]) -> [LanguageHypothesis]
}

/// What the user told us about languages.
public struct LanguagePreferences: Sendable, Equatable {
    public var target: LanguageTag
    /// The languages ticked under "languages I read".
    public var reads: [LanguageTag]
    /// "Always for this app".
    public var appRules: [AppRule]
    /// The user's own fixed translations.
    public var glossary: Glossary
    /// Apps whose text no cloud engine gets.
    public var neverSend: [String]
    /// For this capture the user wants the Mac's own engines.
    public var staysOnMac = false

    public init(
        target: LanguageTag, reads: [LanguageTag] = [], appRules: [AppRule] = [], glossary: Glossary = Glossary(), neverSend: [String] = CloudSettings.neverSendAtFirst
    ) {
        self.target = target
        self.reads = reads
        self.appRules = appRules
        self.glossary = glossary
        self.neverSend = neverSend
    }
}

/// Decides the source language of every block in a capture. First match wins:
/// the user's choice, a script that settles it, the detector, then the neighbours.
public struct LanguageResolver: Sendable {
    /// All start values.
    public struct Rules: Sendable {
        /// Below this many letters the detector is not asked first. Han text says more per character.
        public var minLetters = 20
        public var minHanCharacters = 10
        public var acceptAlone = 0.80
        /// Enough for a language the user ticked.
        public var acceptWithSupport = 0.60
        /// For short text with no useful neighbours.
        public var minLettersForShortText = 6
        public var acceptShortText = 0.90
        /// How much of a text has to be in a script for that script to settle the language.
        public var settlingShare = 0.10
        /// The same for the letters only Urdu or Persian use.
        public var arabicLetterShare = 0.03

        public init() {}
    }

    private let detector: any LanguageDetecting
    private let rules: Rules

    public init(detector: any LanguageDetecting, rules: Rules = Rules()) {
        self.detector = detector
        self.rules = rules
    }

    /// The same blocks with `source` filled in.
    public func resolve(
        _ blocks: [TextBlock], preferences: LanguagePreferences, userChoice: LanguageTag? = nil,
        appRule: (TextBlock) -> LanguageTag? = { _ in nil }
    ) -> [TextBlock] {
        if let userChoice {
            return blocks.map { $0.with(LanguageGuess(language: userChoice, confidence: 1, origin: .user)) }
        }
        let profiles = blocks.map { ScriptProfile($0.text) }
        let first = zip(blocks, profiles).map { block, profile -> OwnLanguage in
            // "This app is always German" says nothing about the Korean name in it.
            if let rule = appRule(block), profile.dominant.map(rule.scripts.contains) ?? true {
                return .settled(LanguageGuess(language: rule, confidence: 1, origin: .appRule))
            }
            return ownLanguage(of: block, profile, preferences)
        }

        return blocks.indices.map { index in
            let guess: LanguageGuess
            switch first[index] {
            case .settled(let own): guess = own
            case .undecidable: guess = .unknown
            case .open:
                guess =
                    neighbours(of: index, blocks, profiles, first)
                    ?? shortText(blocks[index], profiles[index], preferences)
                    ?? leftover(profiles[index], first, preferences) ?? .unknown
            }
            return blocks[index].with(guess)
        }
    }

    private enum OwnLanguage {
        case settled(LanguageGuess)
        /// Too short or unclear: the neighbours may help.
        case open
        /// Several ticked languages fit and nothing can tell them apart.
        case undecidable
    }

    // MARK: - Rules 2 to 4: what the block says by itself

    private func ownLanguage(
        of block: TextBlock, _ profile: ScriptProfile, _ preferences: LanguagePreferences
    ) -> OwnLanguage {
        if let language = settledByScript(profile) {
            return .settled(LanguageGuess(language: language, confidence: 1, origin: .script))
        }
        guard let script = profile.dominant else { return .open }

        // Rule 4: a ticked language the detector doesn't know makes its answer worthless here.
        let ticked = preferences.reads.filter { $0.scripts.contains(script) }
        if ticked.contains(where: { !isKnownToDetector($0) }) {
            guard ticked.count == 1 else {
                // Letters tell Urdu and Persian apart in running text, whoever read it.
                if script == .arabic, profile.letters >= rules.minLetters {
                    let language = languageOfArabicLetters(block.text)
                    if ticked.contains(where: { $0.isSameLanguage(as: language) }), language.languageCode != "ar" {
                        return .settled(LanguageGuess(language: language, confidence: 0.8, origin: .script))
                    }
                }
                // Every line was read with the models of all these languages, and one fitted best.
                let hints = Set(block.lines.map(\.languageHint))
                guard hints.count == 1, let hint = hints.first ?? nil, ticked.contains(where: { $0.isSameLanguage(as: hint) })
                else { return .undecidable }
                return .settled(LanguageGuess(language: hint, confidence: 0.6, origin: .context))
            }
            return .settled(LanguageGuess(language: ticked[0], confidence: 0.6, origin: .context))
        }

        // Rule 3
        let enough = script == .han ? rules.minHanCharacters : rules.minLetters
        guard profile.letters >= enough else { return .open }
        if script == .arabic {
            let language = languageOfArabicLetters(block.text)
            return .settled(LanguageGuess(language: language, confidence: 0.8, origin: .script))
        }
        guard let best = detect(block.text, script) else { return .open }
        let supported = ticked.contains { $0.isSameLanguage(as: best.language) }
        guard best.confidence >= (supported ? rules.acceptWithSupport : rules.acceptAlone) else { return .open }
        return .settled(
            LanguageGuess(language: best.language, confidence: best.confidence, origin: .detector))
    }

    private func settledByScript(_ profile: ScriptProfile) -> LanguageTag? {
        // Hangul first: Korean may hold Chinese characters. A foreign word inside a long
        // English paragraph must not decide, so a small share is needed.
        for script in [TextScript.hangul, .kana] where profile.count(script) > 0 {
            if profile.share(script) >= rules.settlingShare { return script.onlyLanguage }
        }
        return profile.dominant?.onlyLanguage
    }

    /// Apple's detector never recognises Persian: it says Urdu or Arabic, and is sure of it. Letters tell
    /// them apart. A small share is needed, so that one foreign name doesn't decide.
    private func languageOfArabicLetters(_ text: String) -> LanguageTag {
        let (urdu, persian, all) = arabicLetters(in: text)
        if urdu >= all * rules.arabicLetterShare { return LanguageTag(bcp47: "ur") }
        return LanguageTag(bcp47: persian >= all * rules.arabicLetterShare ? "fa" : "ar")
    }

    /// How many letters only Urdu has, how many Persian and Urdu share, and all of them.
    private func arabicLetters(in text: String) -> (urdu: Double, persian: Double, all: Double) {
        var urdu = 0.0, persian = 0.0, all = 0.0
        for scalar in text.unicodeScalars where TextScript(letter: scalar) == .arabic {
            all += 1
            if "ٹڈڑںےہھ".unicodeScalars.contains(scalar) { urdu += 1 }
            if "پچژگیک".unicodeScalars.contains(scalar) { persian += 1 }
        }
        return (urdu, persian, all)
    }

    private func isKnownToDetector(_ language: LanguageTag) -> Bool {
        detector.knownLanguages.contains { $0.isSameLanguage(as: language) }
    }

    private func detect(_ text: String, _ script: TextScript) -> LanguageHypothesis? {
        let candidates = detector.knownLanguages.filter { $0.scripts.contains(script) }
        return detector.hypotheses(for: text, among: candidates).max { $0.confidence < $1.confidence }
    }

    // MARK: - Rule 5: what the rest of the capture says

    /// The language with the most text among blocks that share this one's script.
    private func neighbours(
        of index: Int, _ blocks: [TextBlock], _ profiles: [ScriptProfile], _ first: [OwnLanguage]
    ) -> LanguageGuess? {
        guard let script = profiles[index].dominant else { return nil }
        var weights: [LanguageTag: Int] = [:]
        for other in blocks.indices where other != index {
            guard case .settled(let guess) = first[other], let language = guess.language,
                language.scripts.contains(script)
            else { continue }
            weights[language, default: 0] += profiles[other].letters
        }
        guard let best = weights.max(by: { ($0.value, $1.key.bcp47) < ($1.value, $0.key.bcp47) }) else {
            return nil
        }
        let share = Double(best.value) / Double(max(1, weights.values.reduce(0, +)))
        return LanguageGuess(language: best.key, confidence: 0.7 * share, origin: .context)
    }

    /// A lone button or label: the only ticked language that fits, or a very sure detector.
    private func shortText(
        _ block: TextBlock, _ profile: ScriptProfile, _ preferences: LanguagePreferences
    ) -> LanguageGuess? {
        guard let script = profile.dominant else { return nil }
        if script == .arabic { return shortArabicText(block, profile, preferences) }
        let best = profile.letters >= rules.minLettersForShortText ? detect(block.text, script) : nil
        if let best, best.confidence >= rules.acceptShortText {
            return LanguageGuess(language: best.language, confidence: best.confidence, origin: .detector)
        }
        let ticked = preferences.reads.filter { $0.scripts.contains(script) }
        guard ticked.count == 1 else { return nil }
        return LanguageGuess(language: ticked[0], confidence: 0.5, origin: .context)
    }

    /// The detector is as wrong about a short Persian label as about long text. One telling letter
    /// decides here; without one, the user's list does.
    private func shortArabicText(
        _ block: TextBlock, _ profile: ScriptProfile, _ preferences: LanguagePreferences
    ) -> LanguageGuess? {
        let (urdu, persian, _) = arabicLetters(in: block.text)
        if urdu > 0 { return LanguageGuess(language: LanguageTag(bcp47: "ur"), confidence: 0.6, origin: .script) }
        let ticked = preferences.reads.filter { $0.scripts.contains(.arabic) }
        if ticked.count == 1, persian == 0 || ["fa", "ur"].contains(ticked[0].languageCode) {
            return LanguageGuess(language: ticked[0], confidence: 0.5, origin: .context)
        }
        if persian > 0 { return LanguageGuess(language: LanguageTag(bcp47: "fa"), confidence: 0.5, origin: .script) }
        guard ticked.isEmpty, profile.letters >= rules.minLettersForShortText else { return nil }
        return LanguageGuess(language: LanguageTag(bcp47: "ar"), confidence: 0.5, origin: .script)
    }

    /// "OK" or "Wi-Fi" in a Korean window: nothing says that it needs translating, so when the target
    /// is written in the same script it is taken as already readable. Alone, it stays unknown.
    private func leftover(
        _ profile: ScriptProfile, _ first: [OwnLanguage], _ preferences: LanguagePreferences
    ) -> LanguageGuess? {
        guard let script = profile.dominant, profile.letters < rules.minLetters,
            preferences.target.scripts.contains(script),
            !preferences.reads.contains(where: { $0.scripts.contains(script) }),
            first.contains(where: { if case .settled = $0 { true } else { false } })
        else { return nil }
        return LanguageGuess(language: preferences.target, confidence: 0.3, origin: .context)
    }
}

extension TextBlock {
    func with(_ guess: LanguageGuess) -> TextBlock {
        var copy = self
        copy.source = guess
        return copy
    }
}

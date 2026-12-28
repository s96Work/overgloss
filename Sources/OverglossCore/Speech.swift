import Foundation

/// A voice that is installed on the Mac.
public struct SpeechVoice: Sendable, Equatable, Identifiable {
    public enum Quality: Int, Sendable, Comparable {
        case basic, enhanced, premium
        public static func < (left: Quality, right: Quality) -> Bool { left.rawValue < right.rawValue }
    }

    public let id: String
    public let name: String
    public let language: LanguageTag
    public let quality: Quality
    /// Bells, Zarvox and the like.
    public let isNovelty: Bool
    /// Made from a person's own voice.
    public let isPersonal: Bool

    public init(id: String, name: String, language: LanguageTag, quality: Quality, isNovelty: Bool = false, isPersonal: Bool = false) {
        self.id = id
        self.name = name
        self.language = language
        self.quality = quality
        self.isNovelty = isNovelty
        self.isPersonal = isPersonal
    }

    /// Only Apple's own voices, which speak on the Mac. Others are parts of other apps. Apple says those
    /// can't use the network, but the text would still go through somebody else's code.
    var isAllowed: Bool { id.hasPrefix("com.apple.") && !isNovelty && !isPersonal }

    /// "zh-HK" voices speak Cantonese.
    fileprivate var spoken: LanguageTag { language.languageCode == "zh" && language.region == "HK" ? LanguageTag(bcp47: "yue-HK") : language }

    /// How natural voices of the same quality sound. The robotic ones come last.
    fileprivate var kind: Int {
        if id.contains(".eloquence.") { return 3 }
        if id.contains(".speech.synthesis.") { return 2 }
        return id.contains(".super-compact.") ? 1 : 0
    }
}

/// Finds the voice for a language.
public struct VoicePicker: Sendable {
    private let voices: [SpeechVoice]
    /// The user's regions, the first one first.
    private let regions: [String]

    public init(_ voices: [SpeechVoice], regions: [String] = []) {
        self.voices = voices.filter(\.isAllowed)
        self.regions = regions
    }

    public func best(for language: LanguageTag) -> SpeechVoice? {
        // "pt" alone most often means Brazil.
        let likely = LanguageTag(bcp47: Locale.Language(identifier: language.bcp47).maximalIdentifier).region
        func rank(_ voice: SpeechVoice) -> [Int] {
            let region = voice.language.region
            return [
                language.region != nil && language.region == region ? 0 : 1, -voice.quality.rawValue,
                region.flatMap(regions.firstIndex) ?? regions.count, region == likely ? 0 : 1, voice.kind,
            ]
        }
        return voices.filter { $0.spoken.isSameLanguage(as: language) }
            .map { (voice: $0, rank: rank($0)) }
            .min { $0.rank == $1.rank ? $0.voice.id < $1.voice.id : $0.rank.lexicographicallyPrecedes($1.rank) }?.voice
    }
}

/// Something to read aloud.
public struct SpeechPart: Sendable, Equatable {
    public let text: String
    public let language: LanguageTag?

    public init(text: String, language: LanguageTag?) {
        self.text = text
        self.language = language
    }
}

/// Which voice reads what, and what can't be read.
public struct SpeechPlan: Sendable {
    public struct Utterance: Sendable, Equatable {
        public let text: String
        public let voice: SpeechVoice
    }

    public enum Problem: Sendable, Equatable {
        case noVoice(LanguageTag)
        case unknownLanguage
        case nothing

        public var userMessage: String {
            switch self {
            case .noVoice(let language):
                tr("This Mac has no voice for \(language.displayName()). To look for one, open System Settings, Accessibility, Read & Speak, and click ⓘ next to “System voice”.")
            case .unknownLanguage: tr("Overgloss can’t tell which language this is, so it can’t read it aloud.")
            case .nothing: tr("There’s nothing to read aloud.")
            }
        }
    }

    public let utterances: [Utterance]
    /// The first thing that is missing. The rest is read all the same.
    public let problem: Problem?

    public init(_ parts: [SpeechPart], _ picker: VoicePicker) {
        var utterances: [Utterance] = [], problem: Problem?
        for part in parts where part.text.contains(where: { !$0.isWhitespace }) {
            guard let language = part.language else {
                problem = problem ?? .unknownLanguage
                continue
            }
            if let voice = picker.best(for: language) {
                utterances.append(Utterance(text: part.text, voice: voice))
            } else {
                problem = problem ?? .noVoice(language)
            }
        }
        self.utterances = utterances
        self.problem = problem ?? (utterances.isEmpty ? .nothing : nil)
    }
}

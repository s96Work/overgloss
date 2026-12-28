import Foundation

/// A language written as a BCP 47 tag: "ja", "en-GB", "zh-Hant".
public struct LanguageTag: Hashable, Sendable, Codable {
    public let bcp47: String

    /// Accepts "-" or "_" as separators and any letter case.
    public init(bcp47 raw: String) {
        let parts = raw.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        var tidy: [String] = []
        for (index, part) in parts.enumerated() {
            if index == 0 {
                tidy.append(part.lowercased())
            } else if part.count == 4, part.allSatisfy(\.isLetter) {
                tidy.append(part.prefix(1).uppercased() + part.dropFirst().lowercased())
            } else if part.count == 2 {
                tidy.append(part.uppercased())
            } else {
                tidy.append(part)
            }
        }
        bcp47 = tidy.joined(separator: "-")
    }

    public init(from decoder: any Decoder) throws {
        self.init(bcp47: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(bcp47)
    }

    private var parts: [Substring] { bcp47.split(separator: "-") }

    /// The language part alone, with old and alternative codes unified ("nb" and "no" are one).
    public var languageCode: String {
        let code = parts.first.map(String.init) ?? ""
        return Self.aliases[code] ?? code
    }

    public var region: String? {
        parts.dropFirst().first { $0.count == 2 || ($0.count == 3 && $0.allSatisfy(\.isNumber)) }
            .map(String.init)
    }

    /// The script written in the tag, or the one implied by the region for Chinese.
    public var variantScript: String? {
        if let script = parts.dropFirst().first(where: { $0.count == 4 }) { return String(script) }
        guard languageCode == "zh" else { return nil }
        switch region {
        case "TW", "HK", "MO": return "Hant"
        default: return "Hans"
        }
    }

    /// True when a reader of one reads the other: "en" and "en-GB", but not
    /// Simplified and Traditional Chinese.
    public func isSameLanguage(as other: LanguageTag) -> Bool {
        guard languageCode == other.languageCode else { return false }
        let mine = variantScript, theirs = other.variantScript
        return mine == nil || theirs == nil || mine == theirs
    }

    /// "ko-KR" becomes "ko"; Chinese keeps its written variant.
    public var withoutRegion: LanguageTag {
        switch languageCode {
        case "zh": LanguageTag(bcp47: "zh-\(variantScript ?? "Hans")")
        case "no": LanguageTag(bcp47: "nb")
        default: LanguageTag(bcp47: languageCode)
        }
    }

    /// The name shown to the user, in the language of the app or in the given one.
    public func displayName(in locale: Locale = InterfaceLanguage.current.locale) -> String {
        if locale.language.languageCode?.identifier == "en" {
            if languageCode == "zh" { return variantScript == "Hant" ? "Chinese (Traditional)" : "Chinese (Simplified)" }
            // The system says "Bangla". The rest of the app and its documents say Bengali.
            if languageCode == "bn" { return "Bengali" }
        }
        return locale.localizedString(forIdentifier: bcp47) ?? bcp47
    }

    private static let aliases = [
        "nb": "no", "nn": "no", "iw": "he", "in": "id", "ji": "yi", "tl": "fil", "mo": "ro",
        "cmn": "zh",
    ]
}

extension LanguageTag {
    public static let korean = LanguageTag(bcp47: "ko")
    public static let english = LanguageTag(bcp47: "en")
    public static let japanese = LanguageTag(bcp47: "ja")
}

/// Finds the form of a language that an engine actually has.
public enum LanguageMatcher {
    /// `en` becomes `en-GB` when that is what is installed. Never crosses from one
    /// written variant to another. Returns nil when nothing fits.
    public static func variant(of wanted: LanguageTag, in available: [LanguageTag]) -> LanguageTag? {
        variants(of: wanted, in: available).first
    }

    /// Every form that would do, best first.
    public static func variants(of wanted: LanguageTag, in available: [LanguageTag]) -> [LanguageTag] {
        func rank(_ tag: LanguageTag) -> Int {
            if tag == wanted { return 0 }
            if let region = wanted.region, tag.region == region { return 1 }
            return tag.region == nil ? 2 : 3
        }
        return available.filter { $0.isSameLanguage(as: wanted) }
            .sorted { (rank($0), $0.bcp47) < (rank($1), $1.bcp47) }
    }
}

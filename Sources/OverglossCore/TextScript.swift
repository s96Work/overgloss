import Foundation

/// The writing systems the rules need to tell apart.
public enum TextScript: String, Sendable, CaseIterable, Codable {
    case latin, cyrillic, greek, armenian, georgian
    case hebrew, arabic, syriac, thaana, nko, adlam
    case devanagari, bengali, gurmukhi, gujarati, odia, tamil, telugu, kannada, malayalam, sinhala
    case thai, lao, khmer, myanmar, tibetan
    case han, kana, hangul
    case ethiopic, mongolian
    case other

    public var isRightToLeft: Bool {
        switch self {
        case .hebrew, .arabic, .syriac, .thaana, .nko, .adlam: true
        default: false
        }
    }

    /// Scripts written without spaces between words.
    public var joinsWithoutSpaces: Bool {
        switch self {
        case .han, .kana, .thai, .lao, .khmer, .myanmar, .tibetan: true
        default: false
        }
    }

    /// Roughly how many Latin letters one letter of this script is worth when comparing amounts.
    var letterWeight: Double {
        switch self {
        case .han: 2.5
        case .hangul: 2.5
        case .kana: 1.5
        default: 1
        }
    }

    /// The only common language of a script, when there is one.
    var onlyLanguage: LanguageTag? {
        switch self {
        case .kana: .japanese
        case .hangul: .korean
        case .thai: LanguageTag(bcp47: "th")
        case .lao: LanguageTag(bcp47: "lo")
        case .khmer: LanguageTag(bcp47: "km")
        case .greek: LanguageTag(bcp47: "el")
        case .armenian: LanguageTag(bcp47: "hy")
        case .georgian: LanguageTag(bcp47: "ka")
        case .tamil: LanguageTag(bcp47: "ta")
        case .telugu: LanguageTag(bcp47: "te")
        case .kannada: LanguageTag(bcp47: "kn")
        case .malayalam: LanguageTag(bcp47: "ml")
        case .gujarati: LanguageTag(bcp47: "gu")
        case .odia: LanguageTag(bcp47: "or")
        case .sinhala: LanguageTag(bcp47: "si")
        default: nil
        }
    }

    /// The script of one letter, or nil for digits, marks, punctuation and symbols.
    public init?(letter scalar: Unicode.Scalar) {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter, .modifierLetter:
            break
        default:
            return nil
        }
        switch scalar.value {
        case 0x30FC, 0xFF70: return nil  // the long-vowel mark says nothing by itself
        case 0x41...0x24F, 0x1E00...0x1EFF, 0xFB00...0xFB06, 0xFF21...0xFF5A: self = .latin
        case 0x370...0x3FF, 0x1F00...0x1FFF: self = .greek
        case 0x400...0x52F, 0x1C80...0x1C8F, 0x2DE0...0x2DFF, 0xA640...0xA69F: self = .cyrillic
        case 0x530...0x58F, 0xFB13...0xFB17: self = .armenian
        case 0x590...0x5FF, 0xFB1D...0xFB4F: self = .hebrew
        case 0x600...0x6FF, 0x750...0x77F, 0x870...0x8FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF:
            self = .arabic
        case 0x700...0x74F, 0x860...0x86F: self = .syriac
        case 0x780...0x7BF: self = .thaana
        case 0x7C0...0x7FF: self = .nko
        case 0x1E900...0x1E95F: self = .adlam
        case 0x900...0x97F, 0xA8E0...0xA8FF: self = .devanagari
        case 0x980...0x9FF: self = .bengali
        case 0xA00...0xA7F: self = .gurmukhi
        case 0xA80...0xAFF: self = .gujarati
        case 0xB00...0xB7F: self = .odia
        case 0xB80...0xBFF: self = .tamil
        case 0xC00...0xC7F: self = .telugu
        case 0xC80...0xCFF: self = .kannada
        case 0xD00...0xD7F: self = .malayalam
        case 0xD80...0xDFF: self = .sinhala
        case 0xE00...0xE7F: self = .thai
        case 0xE80...0xEFF: self = .lao
        case 0xF00...0xFFF: self = .tibetan
        case 0x1000...0x109F, 0xA9E0...0xA9FF, 0xAA60...0xAA7F: self = .myanmar
        case 0x10A0...0x10FF, 0x1C90...0x1CBF, 0x2D00...0x2D2F: self = .georgian
        case 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xAC00...0xD7FF, 0xFFA0...0xFFDC:
            self = .hangul
        case 0x1200...0x139F, 0x2D80...0x2DDF, 0xAB00...0xAB2F: self = .ethiopic
        case 0x1780...0x17FF, 0x19E0...0x19FF: self = .khmer
        case 0x1800...0x18AF: self = .mongolian
        case 0x3041...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F: self = .kana
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF, 0x3005...0x3007:
            self = .han
        default: self = .other
        }
    }
}

/// How much of each script a text holds.
public struct ScriptProfile: Sendable, Equatable {
    public private(set) var counts: [TextScript: Int] = [:]
    public private(set) var letters = 0

    public init(_ text: some StringProtocol) {
        for scalar in text.unicodeScalars {
            guard let script = TextScript(letter: scalar) else { continue }
            counts[script, default: 0] += 1
            letters += 1
        }
    }

    public func count(_ script: TextScript) -> Int { counts[script] ?? 0 }

    /// The script's part of the text, from 0 to 1, counting a Hangul or Han letter as several Latin ones.
    public func share(_ script: TextScript) -> Double {
        let total = counts.reduce(0) { $0 + Double($1.value) * $1.key.letterWeight }
        guard total > 0 else { return 0 }
        return Double(count(script)) * script.letterWeight / total
    }

    public var dominant: TextScript? {
        counts.max { left, right in
            let a = Double(left.value) * left.key.letterWeight
            let b = Double(right.value) * right.key.letterWeight
            return a == b ? left.key.rawValue > right.key.rawValue : a < b
        }?.key
    }
}

extension LanguageTag {
    /// The scripts this language is normally written in.
    public var scripts: Set<TextScript> {
        switch languageCode {
        case "ja": return [.kana, .han]
        case "ko": return [.hangul]
        case "zh", "yue": return [.han]
        case "ru", "uk", "bg", "mk", "be", "kk", "ky", "mn", "tg", "tt", "ba", "cv", "ce", "os":
            return variantScript == "Latn" ? [.latin] : (variantScript == "Arab" ? [.arabic] : [.cyrillic])
        case "sr": return variantScript == "Latn" ? [.latin] : [.cyrillic, .latin]
        case "el": return [.greek]
        case "hy": return [.armenian]
        case "ka": return [.georgian]
        case "he", "yi": return [.hebrew]
        case "ar", "ars", "fa", "ur", "ps", "sd", "ug", "ckb", "ks": return [.arabic]
        case "dv": return [.thaana]
        case "hi", "mr", "ne", "sa", "mai", "bho", "kok": return [.devanagari]
        case "bn", "as": return [.bengali]
        case "pa": return variantScript == "Arab" ? [.arabic] : [.gurmukhi]
        case "gu": return [.gujarati]
        case "or": return [.odia]
        case "ta": return [.tamil]
        case "te": return [.telugu]
        case "kn": return [.kannada]
        case "ml": return [.malayalam]
        case "si": return [.sinhala]
        case "th": return [.thai]
        case "lo": return [.lao]
        case "km": return [.khmer]
        case "my": return [.myanmar]
        case "bo", "dz": return [.tibetan]
        case "am", "ti": return [.ethiopic]
        case "mvf": return [.mongolian]
        default: return [.latin]
        }
    }
}

/// Which way text runs. Decided by its letters, not by a list of languages.
public enum WritingDirection: String, Sendable, Codable {
    case leftToRight, rightToLeft

    public init(of text: String) {
        let profile = ScriptProfile(text)
        let share = TextScript.allCases.filter(\.isRightToLeft).reduce(0) { $0 + profile.share($1) }
        self = share > 0.3 ? .rightToLeft : .leftToRight
    }
}

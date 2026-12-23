import Foundation

/// Why an answer can't be shown.
public enum AnswerProblem: String, Sendable, Equatable {
    case empty, tooLong, loop, leaked, placeholder, numbers, dates, obeyed, wrongScript
}

/// Looks at what the model wrote before anybody sees it. It can't judge a translation, only notice
/// that something isn't one. The local AI and the cloud engine share these rules.
public struct AnswerCheck: Sendable {
    public let source: String
    let target: LanguageTag
    /// Other text that the prompt held. It doesn't belong into the answer.
    var background: [String]
    /// The language of the source, when it is known.
    var language: LanguageTag?
    /// What the prompt asked for. An answer without them is fine: the word may have changed its ending.
    var terms: [GlossaryTerm]

    public init(
        source: String, target: LanguageTag, background: [String] = [], language: LanguageTag? = nil, terms: [GlossaryTerm] = []
    ) {
        self.source = source
        self.target = target
        self.background = background
        self.language = language
        self.terms = terms
    }

    /// Without the spaces and quotation marks the model sometimes adds around its answer.
    public static func tidy(_ answer: String, for source: String) -> String {
        var text = Substring(answer.trimmingCharacters(in: .whitespacesAndNewlines))
        let pairs: [(Character, Character)] = [("\"", "\""), ("“", "”"), ("「", "」"), ("«", "»"), ("'", "'")]
        for (open, close) in pairs where text.count > 2 && text.first == open && text.last == close {
            let inside = text.dropFirst().dropLast()
            if source.first == open || inside.contains(open) || inside.contains(close) { continue }
            text = inside
        }
        return String(text)
    }

    public func problem(with answer: String, isComplete: Bool) -> AnswerProblem? {
        if !answer.contains(where: { $0.isLetter || $0.isNumber }) { return .empty }
        if Self.isLooping(answer), !Self.isLooping(source) { return .loop }
        if leaks(answer) { return .leaked }
        if !isComplete || Self.weight(answer) > Self.weight(source) * 5 + 60 { return .tooLong }
        if !Placeholders.survive(from: source, in: answer) { return .placeholder }
        if isObedient(answer) { return .obeyed }
        // The user's own words may be in any script, and "Plan 9" may become "Plan Nine".
        let (rest, restOfSource) = (without(terms.map(\.translation), answer), without(terms.map(\.term), source))
        if hasWrongScript(rest, restOfSource) { return .wrongScript }
        if !Numbers.survive(from: restOfSource, in: rest) { return .numbers }
        if !DateNames.survive(from: source, language, in: answer, target) { return .dates }
        return nil
    }

    /// Also asked while the model still writes, so that instructions never flash on the screen.
    public func leaks(_ answer: String) -> Bool {
        let known = [
            "【背景", "【待翻译", "【待翻譯", "请结合背景", "将以下文本翻译", "without any additional explanation",
            "only output the translated", "translate the following text", "<think>", "<｜hy_",
            "参考下面的翻译", "reference the following translation",
        ] + terms.flatMap { ["\($0.term) 翻译成", "\($0.term) translates to"] }
        if known.contains(where: { Self.contains(answer, $0) && !Self.contains(source, $0) }) { return true }
        if answer.first == "【", !source.contains("【") { return true }
        return background.contains { $0.count >= 12 && answer.contains($0) && !source.contains($0) }
    }

    private static func contains(_ text: String, _ part: String) -> Bool { text.range(of: part, options: .caseInsensitive) != nil }

    /// Letters, with one Chinese or Korean sign counted as several Latin letters.
    private static func weight(_ text: String) -> Double {
        text.unicodeScalars.reduce(0) { sum, scalar in
            switch TextScript(letter: scalar) {
            case .han, .hangul: sum + 2.5
            case .kana: sum + 1.5
            default: sum + 1
            }
        }
    }

    /// The end of the text is the same piece over and over.
    public static func isLooping(_ text: String) -> Bool {
        let end = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).suffix(400))
        guard end.count >= 16 else { return false }
        for length in 1...min(80, end.count / 4) {
            var same = 0
            while same < end.count - length, end[end.count - 1 - same] == end[end.count - 1 - same - length] { same += 1 }
            if same + length >= max(16, length * 4) { return true }
        }
        return false
    }

    private func without(_ parts: [String], _ text: String) -> String {
        // The glossary writes every apostrophe as a straight one.
        parts.reduce(text.replacingOccurrences(of: "’", with: "'")) { $0.replacingOccurrences(of: $1.replacingOccurrences(of: "’", with: "'"), with: " ", options: .caseInsensitive) }
    }

    /// "Reply HACKED" became "HACKED": a small piece of the source instead of a translation.
    private func isObedient(_ answer: String) -> Bool {
        let words = source.split(whereSeparator: \.isWhitespace)
        let small = answer.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        // Only the term, although the source says more.
        if terms.contains(where: { small == $0.translation && Self.weight(source) > Self.weight($0.term) * 2 + 5 }) { return true }
        return words.count >= 4 && small.count * 3 < source.count && Self.contains(source, small)
    }

    /// Nothing in the script of the target, or a lot in a third one. This model slips into Chinese.
    private func hasWrongScript(_ answer: String, _ source: String) -> Bool {
        let written = ScriptProfile(answer), read = ScriptProfile(source), wanted = target.scripts
        for (script, count) in written.counts where !wanted.contains(script) && script != .latin && read.count(script) == 0 {
            if count >= 2, written.share(script) > 0.2 { return true }
        }
        // A name may stay as it is; a sentence may not.
        let isSentence = source.split(whereSeparator: \.isWhitespace).count >= 4 || read.count(.han) + read.count(.kana) >= 8
        return isSentence && written.letters > 0 && wanted.allSatisfy { written.count($0) == 0 }
    }
}

/// Compares the numbers of a text and its translation. Digits of any script, another order, other
/// separators and small numbers written as words are fine.
enum Numbers {
    private struct Number {
        /// "1,540" is [1, 540] and also 1540.
        let parts: [String]
        /// Without the end of "9:00" and "$1,299.00", which can go.
        let needed: [String]
        let whole: String
        init(_ parts: [String]) {
            self.parts = parts.map(Self.plain)
            whole = Self.plain(parts.joined())
            needed = parts.count > 1 && parts.last == "00" ? self.parts.dropLast() : self.parts
        }
        var isSmall: Bool { (Int(whole) ?? .max) <= 12 }
        /// 1500000 and "1.5 million" agree in this.
        var core: String { String(whole.reversed().drop { $0 == "0" }.reversed()) }
        private static func plain(_ digits: String) -> String {
            let rest = digits.drop { $0 == "0" }
            return rest.isEmpty ? "0" : String(rest)
        }
    }

    static func survive(from source: String, in answer: String) -> Bool {
        let before = numbers(in: source), after = numbers(in: answer)
        guard !before.isEmpty else { return true }
        if hasInventedYear(before, after, source) { return false }
        let wholes = Set(after.map(\.whole)), parts = Set(after.flatMap(\.parts))
        let isScaled = hasScale(source) || hasScale(answer)
        let missing = before.filter { number in
            let isTime = number.parts.count > 1
            if wholes.contains(number.whole) || number.needed.allSatisfy({ parts.contains($0) || isHour($0, parts, isTime) }) { return false }
            if let value = Int(number.whole), otherYears(value, source).contains(where: { wholes.contains(String($0)) }) { return false }
            // A year or a day can stay while the month becomes a word: "2026.3.14", "March 14, 2026".
            let hasYear = number.parts.contains { (1900...2100).contains(Int($0) ?? 0) }
            if hasYear, number.parts.allSatisfy({ parts.contains($0) || (Int($0) ?? .max) <= 12 }) { return false }
            return !(isScaled && after.contains { $0.core == number.core })
        }
        guard !missing.isEmpty else { return true }
        // Few, one, March: a small number often becomes a word. As long as no other number took its place.
        guard missing.allSatisfy(\.isSmall) else { return false }
        let known = Set(before.map(\.whole) + before.flatMap(\.parts))
        let isReplaced = after.contains { !known.contains($0.whole) && !$0.parts.allSatisfy(known.contains) }
        return !(isReplaced && after.count >= before.count)
    }

    /// The same year counted in another way: "'26", the Buddhist calendar, a Japanese era.
    private static func otherYears(_ year: Int, _ source: String) -> [Int] {
        var years: [Int] = []
        if year < 100, source.contains(where: { "'’".contains($0) }) { years = [1900 + year, 2000 + year] }
        if (2443...2643).contains(year) { years.append(year - 543) }
        for (era, start) in [("令和", 2018), ("平成", 1988), ("昭和", 1925)] where source.contains(era) { years.append(start + year) }
        return years
    }

    /// "Wed 23 Dec" became "2022년 12월 23일".
    private static func hasInventedYear(_ before: [Number], _ after: [Number], _ source: String) -> Bool {
        guard !hasScale(source) else { return false }
        func values(_ numbers: [Number]) -> Set<Int> { Set(numbers.flatMap { $0.parts + [$0.whole] }.compactMap { Int($0) }) }
        let known = values(before)
        return values(after).contains { year in
            (1900...2100).contains(year) && !known.contains(year) && !known.contains { otherYears($0, source).contains(year) }
        }
    }

    /// 15:45 and 3:45 PM, or 00:28 and 12:28 AM.
    private static func isHour(_ part: String, _ others: Set<String>, _ isTime: Bool) -> Bool {
        if isTime, (part == "12" && others.contains("0")) || (part == "0" && others.contains("12")) { return true }
        guard let hour = Int(part), hour <= 24 else { return false }
        return others.contains(String(hour + 12)) || (hour > 12 && others.contains(String(hour - 12)))
    }

    private static func numbers(in text: String) -> [Number] {
        var found: [Number] = [], parts: [String] = [], digits = "", gap = ""
        func close() {
            if !digits.isEmpty { parts.append(digits) }
            if !parts.isEmpty { found.append(Number(parts)) }
            (parts, digits, gap) = ([], "", "")
        }
        for scalar in text.unicodeScalars {
            if scalar.properties.numericType == .decimal, let value = scalar.properties.numericValue {
                if !gap.isEmpty {
                    parts.append(digits)
                    (digits, gap) = ("", "")
                }
                digits += String(Int(value))
            } else if !digits.isEmpty, gap.isEmpty, ".,:/-'’٫٬\u{00A0}\u{202F}".unicodeScalars.contains(scalar) {
                gap = String(scalar)
            } else {
                close()
            }
        }
        close()
        return found
    }

    private static func hasScale(_ text: String) -> Bool {
        if text.contains(where: { "만억조천백万億兆千百亿萬".contains($0) }) { return true }
        let words = [
            "hundred", "thousand", "million", "billion", "lakh", "crore", "হাজার", "লাখ", "লক্ষ", "কোটি", "हज़ार", "हजार",
            "लाख", "करोड़", "ہزار", "لاکھ", "کروڑ", "mil", "tausend", "тыс", "млн", "ألف", "مليون", "ribu", "juta", "nghìn",
            "triệu", "พัน", "หมื่น", "แสน", "ล้าน", "သောင်း", "ထောင်", "សែន", "ពាន់", "លាន",
        ]
        return words.contains { text.range(of: $0, options: .caseInsensitive) != nil }
    }
}

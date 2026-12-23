import Foundation
import OverglossCore

/// Compares the weekdays and months that a text and its translation name, by the system's own lists of
/// names. The 1.8B sometimes writes the neighbour of the right day, which looks fine and is wrong.
///
/// It only objects when the answer names another day instead of the right one. Languages bend names in
/// ways the lists don't hold, so a name that can't be found says nothing.
enum DateNames {
    static func survive(from source: String, _ language: LanguageTag?, in answer: String, _ target: LanguageTag) -> Bool {
        guard let language else { return true }
        let read = Names.of(language), written = Names.of(target)
        return isKept(read.weekdays.source, written.weekdays.answer, source, answer)
            && isKept(read.months.source, written.months.answer, source, answer)
    }

    private static func isKept(_ read: [Name], _ written: [Name], _ source: String, _ answer: String) -> Bool {
        let before = find(read, in: source, isExact: true)
        guard !before.isEmpty else { return true }
        let after = find(written, in: answer, isExact: false)
        return after.isSubset(of: before) || before.isSubset(of: after)
    }

    /// "Wed 23 Dec" as "Wednesday 23 December", for texts with a number in them. The 1.8B often takes "Wed" for
    /// another day. Only from English, where this was measured (S4). "Sun" and "Mar" are also other words, so a day
    /// needs a number or another name after it, and a month a number on either side: not "SPF 50 Sun Cream".
    static func spelledOut(_ text: String, _ language: LanguageTag?) -> String {
        guard let language, language.languageCode == "en", text.contains(where: \.isNumber) else { return text }
        let names = Names.of(language)
        var text = text
        func isInDate(_ place: Range<String.Index>, _ isMonth: Bool) -> Bool {
            let next = text[place.upperBound...].drop { !$0.isLetter && !$0.isNumber }
            if next.first?.isNumber == true { return true }
            if isMonth { return text[..<place.lowerBound].reversed().drop { " -/.".contains($0) }.first?.isNumber == true }
            let word = next.prefix(while: \.isLetter)
            return (names.weekdays.source + names.months.source).contains { $0.text == word }
        }
        for (list, isMonth) in [(names.months, true), (names.weekdays, false)] {
            for name in list.source.reversed() {
                guard let full = list.source.first(where: { $0.number == name.number }), full.text.count > name.text.count else { continue }
                var from = text.startIndex
                while let place = text.range(of: name.text, range: from..<text.endIndex) {
                    let offset = text.distance(from: text.startIndex, to: place.lowerBound)
                    let stands = name.stands(at: place, in: text) && isInDate(place, isMonth)
                    if stands { text.replaceSubrange(place, with: full.text) }
                    from = text.index(text.startIndex, offsetBy: offset + (stands ? full.text.count : 1))
                }
            }
        }
        return text
    }

    /// The numbers of the days or months named in `text`.
    static func find(_ names: [Name], in text: String, isExact: Bool) -> Set<Int> {
        var rest = plain(text), found: Set<Int> = []
        // Literal: otherwise Foundation doesn't find "புதன்" in "புதன்கிழமை", because the next letter joins it.
        // The longest first, and each place only once: "سه‌شنبه" (Tuesday) holds "شنبه" (Saturday).
        for name in names {
            var from = rest.startIndex
            while let place = rest.range(of: name.text, options: isExact ? .literal : [.literal, .caseInsensitive], range: from..<rest.endIndex) {
                guard name.stands(at: place, in: rest) else {
                    from = rest.unicodeScalars.index(after: place.lowerBound)
                    continue
                }
                found.insert(name.number)
                let start = rest.distance(from: rest.startIndex, to: place.lowerBound)
                rest.replaceSubrange(place, with: "|")
                from = rest.index(rest.startIndex, offsetBy: min(start + 1, rest.count))
            }
        }
        return found
    }

    /// Persian joins the parts of a name with a mark that has no width, a space, or nothing.
    fileprivate static func plain(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "\u{200C}", with: "")
    }
}

extension DateNames {
    struct Name: Sendable {
        let text: String
        let number: Int
        /// Letters may touch it: particles and endings, or scripts without spaces.
        let isLoose: Bool

        func stands(at place: Range<String.Index>, in text: String) -> Bool {
            let scalars = text.unicodeScalars
            let before = place.lowerBound > scalars.startIndex ? scalars[scalars.index(before: place.lowerBound)] : nil
            var after = place.upperBound < scalars.endIndex ? scalars[place.upperBound] : nil
            // "Closed on Sundays".
            if after == "s", self.text.count > 4 { after = scalars[scalars.index(after: place.upperBound)...].first }
            func isDigit(_ scalar: Unicode.Scalar?) -> Bool { scalar?.properties.numericType == .decimal }
            func isLetter(_ scalar: Unicode.Scalar?) -> Bool {
                scalar.map { $0.properties.isAlphabetic || CharacterSet.nonBaseCharacters.contains($0) } ?? false
            }
            // "2월" isn't in "12월", nor "tháng 1" in "tháng 12".
            if isDigit(self.text.unicodeScalars.first), isDigit(before) { return false }
            if isDigit(self.text.unicodeScalars.last), isDigit(after) { return false }
            return isLoose || (!isLetter(before) && !isLetter(after))
        }
    }

    /// Both lists hold the longest names first.
    struct List: Sendable {
        /// With abbreviations such as "Wed", written as the language writes them.
        let source: [Name]
        /// Without very short ones: "ter" is Tuesday in Portuguese, and also "to have".
        let answer: [Name]

        init(full: [[String]], short: [[String]]) {
            func names(shortFrom length: Int) -> [Name] {
                var known: Set<String> = [], names: [Name] = []
                for (list, length) in full.map({ ($0, 3) }) + short.map({ ($0, length) }) {
                    for (index, text) in list.enumerated() {
                        // Persian names are also written with a space in the middle.
                        let spaced = text.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "\u{200C}", with: " ")
                        let text = DateNames.plain(text).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
                        let script = text.unicodeScalars.lazy.compactMap(TextScript.init(letter:)).first
                        let isDense = script == .han || script == .kana || script == .hangul
                        let isAlphabet = script == .latin || script == .cyrillic || script == .greek
                        // "மே" and "मई" are May, in full.
                        guard text.unicodeScalars.count >= (isDense || (!isAlphabet && list == full.first) ? 2 : length) else { continue }
                        var forms: Set = [text, spaced, text.replacingOccurrences(of: " ", with: "")]
                        // Tamil often adds "day": "சனி" is also "சனிக்கிழமை".
                        if script == .tamil { forms.formUnion([text + "கிழமை", text + "க்கிழமை"]) }
                        for text in forms where known.insert("\(index) \(text)").inserted {
                            names.append(Name(text: text, number: index + 1, isLoose: isDense || (!isAlphabet && text.unicodeScalars.count >= 4)))
                        }
                    }
                }
                // A name that stands for two days or months tells nothing.
                let owners = Dictionary(grouping: names, by: { $0.text.lowercased() })
                return names.filter { name in owners[name.text.lowercased()]?.allSatisfy { $0.number == name.number } == true }
                    .sorted { $0.text.count > $1.text.count }
            }
            source = names(shortFrom: 3)
            answer = names(shortFrom: 4)
        }
    }

    struct Names: Sendable {
        let weekdays: List
        let months: List

        private init(_ language: LanguageTag) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = Locale(identifier: language.bcp47)
            weekdays = List(
                full: [calendar.weekdaySymbols, calendar.standaloneWeekdaySymbols],
                short: [calendar.shortWeekdaySymbols, calendar.shortStandaloneWeekdaySymbols])
            months = List(
                full: [calendar.monthSymbols, calendar.standaloneMonthSymbols],
                short: [calendar.shortMonthSymbols, calendar.shortStandaloneMonthSymbols])
        }

        private final class Known: @unchecked Sendable {
            let lock = NSLock()
            var names: [String: Names] = [:]
        }
        private static let known = Known()

        static func of(_ language: LanguageTag) -> Names {
            known.lock.withLock {
                if let names = known.names[language.bcp47] { return names }
                let names = Names(language)
                known.names[language.bcp47] = names
                return names
            }
        }
    }
}

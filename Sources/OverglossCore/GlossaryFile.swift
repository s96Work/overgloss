import Foundation

/// The glossary as a file for a spreadsheet: term, translation, language, use.
///
/// "whole" in the last column means that the entry is not for terms inside a sentence.
/// No language means every language. A translation that equals its term means "keep as it is".
public enum GlossaryFile {
    public enum Kind: String, Sendable, CaseIterable {
        case csv, tsv
        var separator: Character { self == .csv ? "," : "\t" }
    }

    public enum Problem: Error, Sendable, Equatable {
        case notText, tooLarge, noEntries

        public var userMessage: String {
            switch self {
            case .notText: tr("Overgloss can’t read this file. In your spreadsheet app, save the list as “CSV UTF-8” or as Unicode text, then import that.")
            case .tooLarge: tr("This file is too large for a glossary.")
            case .noEntries: tr("No entries found. Put the term in the first column and its translation in the second.")
            }
        }
    }

    public struct Content: Sendable, Equatable {
        public let entries: [GlossaryEntry]
        /// Rows without a term or a translation, or with a language nobody knows.
        public let skipped: Int
    }

    /// Far more than 2,000 entries need.
    public static let maxBytes = 2_000_000
    private static let header = ["term", "translation", "language", "use"]

    public static func write(_ glossary: Glossary, as kind: Kind) -> Data {
        let rows = glossary.entries.filter(\.isUsable).map(\.tidy).map { [marked($0.term), marked($0.translation), $0.target?.bcp47 ?? "", $0.isForWholeTextOnly ? "whole" : ""] }
        let text = ([header] + rows).map { row in
            row.map { cell in
                let needsQuotes = cell.contains { $0 == kind.separator || $0 == "\"" || $0.isNewline }
                return needsQuotes ? "\"\(cell.replacing("\"", with: "\"\""))\"" : cell
            }.joined(separator: String(kind.separator))
        }.joined(separator: "\r\n") + "\r\n"
        // The mark at the start tells Excel that this is UTF-8.
        return Data("\u{FEFF}\(text)".utf8)
    }

    public static func read(_ data: Data) throws(Problem) -> Content {
        guard data.count <= maxBytes else { throw .tooLarge }
        guard let text = decode(data) else { throw .notText }
        var rows = parse(text)
        if let first = rows.first, isHeader(first) { rows.removeFirst() }
        rows.removeAll { $0.allSatisfy(\.isEmpty) }
        var entries: [GlossaryEntry] = [], skipped = 0
        for row in rows {
            let code = row.count > 2 ? row[2] : "", target = language(code)
            var entry = GlossaryEntry(term: unmarked(row[0]), translation: row.count > 1 ? unmarked(row[1]) : "", target: target)
            entry.isForWholeTextOnly = row.count > 3 && row[3].lowercased() == "whole"
            entry = entry.tidy
            entry.isKept = entry.term == entry.translation
            if entry.isUsable, code.isEmpty || target != nil { entries.append(entry) } else { skipped += 1 }
        }
        guard !entries.isEmpty else { throw .noEntries }
        return Content(entries: entries, skipped: skipped)
    }

    private static func isHeader(_ row: [String]) -> Bool {
        let names = row.map { $0.lowercased() }
        return names.count > 1 && ["term", "source", "source term"].contains(names[0])
            && ["translation", "target", "target term"].contains(names[1])
    }

    /// Spreadsheets run a cell that starts with one of these as a formula, and an imported list may hold any text.
    /// An apostrophe before it says that it is text. Reading takes that one away again.
    private static func isFormula(_ cell: String) -> Bool {
        cell.first { $0 != "'" }.map { "=+-@＝＋－＠".contains($0) } == true
    }
    private static func marked(_ cell: String) -> String { isFormula(cell) ? "'\(cell)" : cell }
    private static func unmarked(_ cell: String) -> String { cell.first == "'" && isFormula(cell) ? String(cell.dropFirst()) : cell }

    /// Nil for a code that is no language, such as "jp" for Japanese. "kor" becomes "ko".
    private static func language(_ code: String) -> LanguageTag? {
        let parts = code.split(separator: "-").flatMap { $0.split(separator: "_") }
        guard let first = parts.first, (2...3).contains(first.count),
            code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) })
        else { return nil }
        let known = Locale.LanguageCode(LanguageTag(bcp47: String(first)).languageCode)
        guard known.isISOLanguage else { return nil }
        let short = first.count == 3 ? Locale.LanguageCode(first.lowercased()).identifier(.alpha2) : nil
        return LanguageTag(bcp47: ([short.map { $0[...] } ?? first] + parts.dropFirst()).joined(separator: "-"))
    }

    /// UTF-8, or UTF-16 as Excel writes "Unicode text". Anything else would be a guess.
    private static func decode(_ data: Data) -> String? {
        let start = [UInt8](data.prefix(4))
        var text: String?
        if start.starts(with: [0xFF, 0xFE]) || start.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16)
        } else if start.count > 1, start[1] == 0 {
            text = String(data: data, encoding: .utf16LittleEndian)
        } else {
            text = String(data: data, encoding: .utf8)
        }
        guard let text, !text.unicodeScalars.contains(where: { $0.value == 0 }) else { return nil }
        return text.first == "\u{FEFF}" ? String(text.dropFirst()) : text
    }

    /// The separator that the first line uses most, outside quotes.
    private static func separator(of text: String) -> Character {
        var counts: [Character: Int] = [:], isQuoted = false
        for character in text {
            if character == "\"" { isQuoted.toggle() }
            if isQuoted { continue }
            if character.isNewline { break }
            if "\t;,".contains(character) { counts[character, default: 0] += 1 }
        }
        if let tabs = counts["\t"], tabs > 0 { return "\t" }
        return counts[";", default: 0] > counts[",", default: 0] ? ";" : ","
    }

    private static func parse(_ text: String) -> [[String]] {
        let separator = separator(of: text)
        var rows: [[String]] = [], row: [String] = [], cell = "", isQuoted = false
        func closeCell() {
            row.append(cell.trimmingCharacters(in: .whitespacesAndNewlines))
            cell = ""
        }
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            index = text.index(after: index)
            if isQuoted {
                guard character == "\"" else {
                    cell.append(character)
                    continue
                }
                if index < text.endIndex, text[index] == "\"" {
                    cell.append("\"")
                    index = text.index(after: index)
                } else {
                    isQuoted = false
                }
            } else if character == "\"", cell.allSatisfy(\.isWhitespace) {
                (cell, isQuoted) = ("", true)
            } else if character == separator {
                closeCell()
            } else if character.isNewline {
                closeCell()
                rows.append(row)
                row = []
            } else {
                cell.append(character)
            }
        }
        if !cell.isEmpty || !row.isEmpty {
            closeCell()
            rows.append(row)
        }
        return rows
    }
}

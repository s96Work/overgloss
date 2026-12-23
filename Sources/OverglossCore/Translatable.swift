import Foundation

/// Finds text that must be left alone: numbers, addresses, file paths and symbols.
public enum Translatable {
    public static func isWorthTranslating(_ text: String) -> Bool {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A little arrow after a file name, as in a window's title, is read as one of these.
        while let last = trimmed.last, "~›>*•".contains(last) { trimmed.removeLast() }
        let profile = ScriptProfile(trimmed)
        if profile.letters == 0 { return false }
        // One Latin letter is a keyboard key, a close button or a misread icon.
        if profile.letters == 1, profile.dominant == .latin { return false }
        return !isAddress(trimmed)
    }

    /// A URL, email address, domain, file name or path, and nothing else.
    static func isAddress(_ text: String) -> Bool {
        if text.hasPrefix("~/") || text.hasPrefix("/") || isWindowsPath(text) {
            // "/Users/me/My Files" is a path; "/ month" is not.
            let rest = text.drop { $0 == "~" || $0 == "/" }
            return rest.first?.isWhitespace == false
                && (!text.contains(where: \.isWhitespace) || text.filter { $0 == "/" || $0 == "\\" }.count > 1)
        }
        guard !text.contains(where: \.isWhitespace) else { return false }
        if text.contains("://") || text.lowercased().hasPrefix("www.") { return true }
        guard text.allSatisfy(\.isASCII) else { return false }
        if text.contains("@") {
            let sides = text.split(separator: "@", omittingEmptySubsequences: false)
            return sides.count == 2 && !sides[0].isEmpty && isDomain(sides[1])
        }
        return isDomain(text.prefix { $0 != "/" })
    }

    private static func isWindowsPath(_ text: String) -> Bool {
        let start = Array(text.prefix(3))
        return start.count == 3 && start[0].isASCII && start[0].isLetter && start[1] == ":"
            && start[2] == "\\"
    }

    private static func isDomain(_ text: some StringProtocol) -> Bool {
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let last = labels.last, (2...10).contains(last.count),
            last.allSatisfy(\.isLetter)
        else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        }
    }
}

/// Pieces of text that have to come through a translation unchanged: "%@", "{name}", URLs.
public enum Placeholders {
    public enum Piece: Equatable, Sendable {
        case text(String)
        case placeholder(String)
    }

    public static func split(_ text: String) -> [Piece] {
        var pieces: [Piece] = [], plain = ""
        var index = text.startIndex
        while index < text.endIndex {
            if let end = placeholderEnd(in: text, at: index) {
                if !plain.isEmpty { pieces.append(.text(plain)) }
                plain = ""
                pieces.append(.placeholder(String(text[index..<end])))
                index = end
            } else {
                plain.append(text[index])
                index = text.index(after: index)
            }
        }
        if !plain.isEmpty { pieces.append(.text(plain)) }
        return pieces
    }

    public static func all(in text: String) -> [String] {
        split(text).compactMap { if case .placeholder(let value) = $0 { value } else { nil } }
    }

    /// True when every placeholder of `original` is still in `translation`, as often as before.
    public static func survive(from original: String, in translation: String) -> Bool {
        var rest = translation
        for item in all(in: original) {
            guard let range = rest.range(of: item) else { return false }
            rest.removeSubrange(range)
        }
        return true
    }

    private static func placeholderEnd(in text: String, at start: String.Index) -> String.Index? {
        let rest = text[start...]
        switch text[start] {
        case "{":
            // {name}, {0} and {{name}}
            let open = rest.prefix { $0 == "{" }.count
            guard open <= 2 else { return nil }
            let body = rest.dropFirst(open).prefix { $0.isASCII && ($0.isLetter || $0.isNumber || "_.-:".contains($0)) }
            guard !body.isEmpty, text[body.endIndex...].hasPrefix(String(repeating: "}", count: open)) else {
                return nil
            }
            return text.index(body.endIndex, offsetBy: open)
        case "%":
            // %@, %d, %1$@, %.2f, %ld and %(name)s
            var body = rest.dropFirst()
            if body.first == "(" {
                guard let close = body.firstIndex(of: ")") else { return nil }
                let kind = text.index(after: close)
                guard kind < text.endIndex, "sdf".contains(text[kind]) else { return nil }
                return text.index(after: kind)
            }
            let flags = body.prefix { $0.isASCII && ($0.isNumber || ".$l".contains($0)) }
            body = body.dropFirst(flags.count)
            guard let kind = body.first, "@dsfiux".contains(kind) else { return nil }
            let end = text.index(after: body.startIndex)
            // "50%discount" has no space, but "%d" is never followed by another letter.
            if kind != "@", end < text.endIndex, text[end].isLetter { return nil }
            return end
        case "h", "H", "w", "W":
            if start > text.startIndex, text[text.index(before: start)].isLetter { return nil }
            let word = rest.prefix { $0.isASCII && !$0.isWhitespace && !"<>\"".contains($0) }
            let lower = word.lowercased()
            guard ["http://", "https://", "www."].contains(where: { lower.hasPrefix($0) && lower.count > $0.count })
            else { return nil }
            var end = word.endIndex
            while end > start, ".,;:!?)".contains(text[text.index(before: end)]) { end = text.index(before: end) }
            return end
        default:
            return nil
        }
    }
}

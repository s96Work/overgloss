import Foundation

/// Takes secrets out of text before it goes to a cloud engine, and puts them back into the answer.
/// It lowers the risk; it can't find everything.
///
/// One redactor serves one request, so that every marker in it is different.
public struct Redactor: Sendable {
    private var last = 0

    public init() {}

    public mutating func redact(_ text: String) -> RedactedText {
        var places: [Range<String.Index>] = []
        for place in Self.secrets(in: text).sorted(by: { ($0.lowerBound, $1.upperBound) < ($1.lowerBound, $0.upperBound) }) {
            // Two rules can find parts of the same secret.
            if let end = places.last?.upperBound, place.lowerBound < end {
                let start = places[places.count - 1].lowerBound
                places[places.count - 1] = start..<max(end, place.upperBound)
            } else {
                places.append(place)
            }
        }
        var result = "", from = text.startIndex, originals: [(marker: String, text: String)] = []
        for place in places {
            last += 1
            let marker = "⟦\(last)⟧"
            originals.append((marker, String(text[place])))
            result += text[from..<place.lowerBound] + marker
            from = place.upperBound
        }
        return RedactedText(text: result + text[from...], originals: originals.map { RedactedText.Original(marker: $0.marker, text: $0.text) })
    }

    // MARK: - What counts as a secret

    private static func secrets(in text: String) -> [Range<String.Index>] {
        let whole = NSRange(text.startIndex..., in: text)
        var found: [Range<String.Index>] = []
        for rule in rules {
            for match in rule.pattern.matches(in: text, range: whole) {
                // The first group, where there is one, is the secret itself.
                let group = match.numberOfRanges > 1 ? match.range(at: 1) : match.range
                guard let place = Range(group, in: text), rule.isSecret(String(text[place])) else { continue }
                found.append(place)
            }
        }
        return found
    }

    private struct Rule: Sendable {
        let pattern: NSRegularExpression
        let isSecret: @Sendable (String) -> Bool
        /// The patterns are fixed and tested, so a broken one would show in every test.
        init?(_ pattern: String, isSecret: @escaping @Sendable (String) -> Bool = { _ in true }) {
            guard let pattern = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            self.pattern = pattern
            self.isSecret = isSecret
        }
    }

    /// Letters and digits right next to a key would be part of it, but "키는 sk-…입니다" has other letters there.
    private static let before = "(?<![A-Za-z0-9_-])"

    private static let rules: [Rule] = [
        // Marks that look like ours.
        Rule("⟦[^⟦⟧]*⟧|[⟦⟧]"),
        // Private keys, also when the end is outside the picture.
        Rule("-----BEGIN [A-Z ]*PRIVATE KEY(?: BLOCK)?-----[\\s\\S]*?(?:-----END [A-Z ]*PRIVATE KEY(?: BLOCK)?-----|$(?![\\s\\S]))"),
        // Email addresses.
        Rule("[A-Z0-9._%+-]+@[A-Z0-9-]+(?:\\.[A-Z0-9-]+)*\\.[A-Z]{2,}"),
        // Card numbers.
        Rule("(?<!\\d)(?<!\\d[ -])\\d(?:[ -]?\\d){12,18}(?![ -]?\\d)", isSecret: isCardNumber),
        // Keys with a well-known start: Anthropic, OpenAI and Stripe, GitHub, GitLab, Slack, AWS, Google, Hugging Face, npm.
        Rule(before + "(?:sk|rk|pk)[-_][A-Z0-9_-]{16,}"),
        Rule(before + "(?:gh[pousr]_|github_pat_|glpat-|hf_|npm_|xox[a-z]-|xapp-|ya29\\.)[A-Z0-9._-]{10,}"),
        Rule(before + "(?:AKIA|ASIA)[A-Z0-9]{12,}", isSecret: { $0 == $0.uppercased() }),
        Rule(before + "AIza[A-Z0-9_-]{30,}"),
        // Sign-in tokens (JWT).
        Rule(before + "eyJ[A-Z0-9_-]{8,}\\.[A-Z0-9_-]{8,}\\.?[A-Z0-9_-]*"),
        Rule("\\bBearer\\s+([A-Z0-9._~+/=-]{16,})"),
        // What stands behind the word itself.
        Rule(
            "(?:password|passwd|passcode|pwd|api[ _-]?key|secret(?:[ _-]?key)?|access[ _-]?token|token|비밀번호|암호|パスワード|密码|密碼|contraseña|"
                + "mot de passe|passwort|senha|пароль)\\s*[:=：]\\s*[\"'“]?([^\\s\"'”]{6,})",
            isSecret: { $0.contains(where: \.isNumber) || $0.contains { "!@#$%^&*".contains($0) } }),
    ].compactMap(\.self)

    /// 13 to 19 digits with the right check digit (Luhn).
    static func isCardNumber(_ text: String) -> Bool {
        let digits = text.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count), Set(digits).count > 1 else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { sum, digit in
            guard digit.offset % 2 == 1 else { return sum + digit.element }
            return sum + (digit.element * 2 > 9 ? digit.element * 2 - 9 : digit.element * 2)
        }
        return sum % 10 == 0
    }
}

/// Text that may be sent, and what was taken out of it. The originals never leave the app.
public struct RedactedText: Sendable {
    struct Original: Sendable {
        let marker: String
        let text: String
    }

    public let text: String
    let originals: [Original]

    public var count: Int { originals.count }

    /// The answer with the originals back in place. Nil when a marker was lost, doubled or made up:
    /// then nobody can say what belongs where.
    public func restore(_ answer: String) -> String? {
        var result = "", rest = answer[...], open = originals
        while let start = rest.firstIndex(where: { "⟦⟧".contains($0) }) {
            guard let index = open.firstIndex(where: { rest[start...].hasPrefix($0.marker) }) else { return nil }
            let original = open.remove(at: index)
            result += rest[..<start] + original.text
            rest = rest[rest.index(start, offsetBy: original.marker.count)...]
        }
        return open.isEmpty ? result + rest : nil
    }
}

import Foundation

/// Takes secrets out of text before it goes to a cloud engine, and puts them back into the answer.
/// It lowers the risk; it can't find everything.
///
/// One redactor serves one request, so that every marker in it is different.
public struct Redactor: Sendable {
    private var last = 0

    public init() {}

    /// `previous` is the text right before this one: a password often stands in a box of its own next to the word.
    public mutating func redact(_ part: String, after previous: String = "") -> RedactedText {
        let text = previous.isEmpty ? part : previous.suffix(80) + "\n" + part
        let start = text.index(text.endIndex, offsetBy: -part.count)
        var places: [Range<String.Index>] = []
        for found in Self.secrets(in: text) where found.upperBound > start {
            places.append(max(found.lowerBound, start)..<found.upperBound)
        }
        places = Self.merged(places)
        var result = "", from = start, originals: [(marker: String, text: String)] = []
        for place in places {
            last += 1
            let marker = "⟦\(last)⟧"
            originals.append((marker, String(text[place])))
            result += text[from..<place.lowerBound] + marker
            from = place.upperBound
        }
        return RedactedText(text: result + text[from...], originals: originals.map { RedactedText.Original(marker: $0.marker, text: $0.text) })
    }

    private static func merged(_ found: [Range<String.Index>]) -> [Range<String.Index>] {
        var places: [Range<String.Index>] = []
        for place in found.sorted(by: { ($0.lowerBound, $1.upperBound) < ($1.lowerBound, $0.upperBound) }) {
            // Two rules can find parts of the same secret.
            if let end = places.last?.upperBound, place.lowerBound < end {
                let start = places[places.count - 1].lowerBound
                places[places.count - 1] = start..<max(end, place.upperBound)
            } else {
                places.append(place)
            }
        }
        return places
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
    /// The rest of a key that went on in the next line. In a paragraph, a line end is a space.
    private static let goesOn = "(?:\\s(?=\\S*\\d)(?=\\S*[A-Z])[A-Z0-9_.+/=-]{8,})*"
    private static let passwordWord =
        "(?:password|passwd|passcode|passphrase|pwd|(?<![A-Z])(?:pw|pass)(?![A-Z])|api[ _-]?key|secret(?:[ _-]?key)?|access[ _-]?(?:token|key)|token"
        + "|비밀번호|비번|암호|패스워드|토큰|(?:API|비밀|액세스)\\s?키|パスワード|密码|密碼|contraseña|mot de passe|passwort|senha|пароль)"
    private static let codeWord =
        "(?:(?:verification|security|one-time|login|sign-in|access|confirmation|authentication) (?:code|pin|password)|(?<![A-Z])(?:otp|2fa|pin|passcode)(?![A-Z])"
        + "|(?:인증|확인|보안|승인)\\s?(?:번호|코드)|認証コード|認証番号|確認コード|验证码|驗證碼)"
    /// The part before the @. It can't start in the middle, or long text without any @ would take seconds.
    private static let name = "(?<![A-Z0-9._%+-])[A-Z0-9._%+-]++"
    private static let opening = "[\"'“‘「\\[(]*"
    private static let dash = "\\s?[-–.]\\s?"

    /// Wide rather than narrow. What is taken out by mistake comes back unchanged and costs a little quality;
    /// what is missed is gone.
    private static let rules: [Rule] = [
        // Marks that look like ours.
        Rule("⟦[^⟦⟧]*⟧|[⟦⟧]"),
        // Private keys, also when the end is outside the picture. Readers mix up the dashes.
        Rule("(?<![-–—])[-–—]{2,}+\\s?BEGIN [A-Z ]*PRIVATE KEY(?: BLOCK)?[-–—]*[\\s\\S]*?(?:[-–—]{2,}\\s?END [A-Z ]*PRIVATE KEY(?: BLOCK)?[-–—]*|$(?![\\s\\S]))"),
        // Email addresses. The second also takes what readers make of them: "jo@ example,com".
        Rule(name + "[@＠][A-Z0-9-]+(?:\\.[A-Z0-9-]+)*\\.[A-Z]{2,}"),
        Rule(
            name + "\\s?(?:[@＠©®]|\\[at\\]|\\(at\\))\\s?[A-Z0-9-]+(?:\\s?[.,]\\s?[A-Z0-9-]+)*?\\s?[.,]\\s?"
                + "(?:com|net|org|edu|gov|info|biz|io|ai|app|dev|me|co|kr|jp|cn|tw|de|fr|es|it|nl|uk|eu|us|ca|au|br|in|ru)(?![A-Z0-9])"),
        // Card numbers: any long number with the right check digit, and everything written like a card. There the check
        // digit doesn't matter, because one digit that was read wrongly spoils it.
        Rule("(?<!\\d)(?<!\\d[ -])\\d(?:[ -]?\\d){12,18}(?![ -]?\\d)", isSecret: isCardNumber),
        Rule("(?<!\\d)\\d{13,19}(?!\\d)", isSecret: isCardNumber),
        Rule(
            "(?<![A-Z0-9])(?:[0-9OILSB|]{4}[\\s.|–-]{1,3}){3}[0-9OILSB|]{4}(?![A-Z0-9])",
            isSecret: { $0.count(where: \.isNumber) >= 11 && Set($0.filter(\.isNumber)).count > 1 }),
        Rule("(?<!\\d)3\\d{3}[\\s.|–-]{1,3}\\d{6}[\\s.|–-]{1,3}\\d{4,5}(?!\\d)"),
        Rule("(?<![A-Z])(?:cvc|cvv|csc)2?\\s*[:=：]?\\s*(\\d{3,4})(?!\\d)"),
        // Bank accounts: IBAN, and numbers in three or four groups. A book's number looks the same.
        Rule("(?-i:(?<![A-Z0-9])[A-Z]{2}[0-9O]{2}(?:[A-Z0-9]{11,30}|(?:\\s[A-Z0-9]{4}){2,7}(?:\\s[A-Z0-9]{1,3}(?![A-Za-z0-9]))?))", isSecret: { $0.count(where: \.isNumber) >= 8 }),
        Rule("(?<![\\d-])\\d{2,6}-\\d{2,6}-\\d{2,7}(?:-\\d{1,6})?(?![\\d-])", isSecret: { $0.count(where: \.isNumber) >= 10 && !$0.hasPrefix("978") && !$0.hasPrefix("979") }),
        Rule("(?:계좌(?:\\s?번호)?|konto(?:nummer)?|account\\s?(?:number|no\\.?|#)|acct\\.?(?:\\s?no\\.?)?|口座番号|账号|帳號)\\s*[:=：]?\\s*(\\d(?:[ -]?\\d){6,17})"),
        // Phone numbers: with a country code, Korean and Japanese ones, European ones that start with 0, and American ones.
        Rule("(?<![\\d+])\\+\\d{1,3}(?:[\\s.()-]{0,3}\\d){6,13}(?!\\d)"),
        Rule("(?<![A-Z0-9.-])[0O](?:1[0O1-9]|2|[3-6]\\d|70|50\\d)(?:\\s?[-–.)]\\s?|\\s)\\d{3,4}(?:\(dash)|\\s)\\d{4}(?!\\d)"),
        Rule("(?<!\\d)01\\d{8,9}(?!\\d)"),
        Rule("(?<![\\d.,:-])0\\d(?:(?:[ .]\\d{2}){4}|\\d{1,3}[ /-]\\d{5,9})(?!\\d)"),
        Rule("(?<![\\d.-])(?:\\(\\d{3}\\)\\s?|\\d{3}[-. ])\\d{3}[-. ]\\d{4}(?!\\d)"),
        // Numbers of people: Korean resident numbers, American social security numbers, and passports.
        Rule("(?:passport|여권)[^\\d\\n]{0,12}?((?<![A-Z])[A-Z]{1,2}\\d{6,8})(?!\\d)"),
        Rule("(?<!\\d)\\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\\d|3[01])\(dash)\\d[\\d*]{6}(?!\\d)"),
        Rule("(?<![\\d-])\\d{3}-\\d{2}-\\d{4}(?![\\d-])"),
        // Keys with a well-known start: Anthropic, OpenAI and Stripe, GitHub, GitLab, Slack, AWS, Google, Hugging Face, npm.
        Rule(before + "(?:sk|rk|pk)[-_][A-Z0-9_-]{16,}" + goesOn),
        Rule(before + "(?:gh[pousr]_|github_pat_|glpat-|hf_|npm_|xox[a-z]-|xapp-|ya29\\.)[A-Z0-9._-]{8,}" + goesOn),
        Rule(before + "(?:AKIA|ASIA)[A-Z0-9]{12,}", isSecret: { $0 == $0.uppercased() }),
        Rule(before + "AIza[A-Z0-9_-]{30,}"),
        // Sign-in tokens (JWT).
        Rule(before + "eyJ[A-Z0-9_-]{8,}(?:\\.[A-Z0-9_-]*){0,2}" + goesOn),
        Rule("\\bBearer\\s+([A-Z0-9._~+/=-]{16,})"),
        // A name and a password in an address.
        Rule("://([^\\s/@:]+:[^\\s/@]+)@"),
        // Long and random: the middle of a private key, or a key nobody told us about.
        Rule(before + "[A-Z0-9+/_=-]{20,}", isSecret: looksRandom),
        // What stands behind the word itself. With a colon, anything that has a digit or a sign in it.
        Rule(
            passwordWord + "[^\\n\\d:=：]{0,24}[:=：]\\s*" + opening + "([!-~]{4,}|[^\\s\"'”]{4,})",
            isSecret: { $0.contains(where: \.isNumber) || $0.dropLast().contains { "!@#$%^&*-_".contains($0) } }),
        // Without one, only what no sentence has there.
        Rule(
            passwordWord + "(?:는|은|가|이)?(?:\\s+(?:is|was|has|been|ist|est|es|changed|set|reset|to|→|->)){0,4}\\s+" + opening + "([!-~]{5,})",
            isSecret: { $0.contains(where: \.isNumber) && $0.contains { $0.isLetter || "!@#$%^&*".contains($0) } }),
        // Codes for signing in.
        Rule(codeWord + "(?:는|은|가|이)?(?:\\s+is)?\\s*[:=：]?\\s*" + opening + "((?:[A-Z]-)?\\d[\\d -]{2,8}\\d)"),
        Rule("(?<![A-Z])code\\s*[:：]\\s*(\\d[\\d -]{2,8}\\d)"),
        Rule("(?<![A-Z0-9])((?:[A-Z]-)?\\d{4,8})\\s+(?:is your|to (?:verify|sign|log))\\b"),
    ].compactMap(\.self)

    /// Capitals, small letters and digits in one long word, a long hexadecimal number, or a licence key.
    private static func looksRandom(_ text: String) -> Bool {
        let digits = text.count(where: \.isNumber), hasCapitals = text.contains(where: \.isUppercase), hasSmall = text.contains(where: \.isLowercase)
        if hasCapitals { return digits >= (hasSmall ? 2 : 5) }
        // "key-" and the like can stand in front.
        return text.split { "-_".contains($0) }.contains { $0.count >= 16 && isHex($0) } || (digits >= 6 && hasSmall && isHex(text.filter { $0 != "-" }))
    }

    private static func isHex(_ text: some StringProtocol) -> Bool { text.contains(where: \.isNumber) && text.allSatisfy(\.isHexDigit) }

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

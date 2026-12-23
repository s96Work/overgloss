import Foundation

/// A word as one reading model saw it.
public struct ReadWord: Sendable, Equatable {
    public var text: String
    /// From 0 to 100.
    public var confidence: Int
    /// Edges in the picture's pixels.
    public var left: Int
    public var right: Int

    public init(_ text: String, confidence: Int, left: Int, right: Int) {
        self.text = text
        self.confidence = confidence
        self.left = left
        self.right = right
    }
}

/// Puts one line together from what two models read: the language's own, and the English one, which reads
/// Latin words and digits. Each is good at its own letters and makes up the others. Tesseract can use both
/// at once, but then English wins too many words of the other language.
public enum LineMerger {
    /// All start values.
    static let englishMinimum = 60
    /// Between two readings of the same place, English has to be this much surer.
    static let margin = 8

    /// Whether it is worth asking the English model: something looks like Latin letters or digits, or was hard to read.
    public static func needsEnglish(_ words: [ReadWord]) -> Bool {
        words.contains { $0.confidence < 80 || $0.text.unicodeScalars.contains { $0.isASCII && $0.properties.isAlphabetic || isDigit($0) } }
    }

    /// `own` is in reading order, and the result too.
    public static func merge(own: [ReadWord], english: [ReadWord], isRightToLeft: Bool) -> [ReadWord] {
        let own = separated(own), english = separated(english)
        let useful = english.filter { isLatinOrNumber($0.text) && $0.confidence >= englishMinimum - 20 }
        guard !useful.isEmpty else { return own }
        var result = own
        for word in useful.sorted(by: { $0.left < $1.left }) {
            // Everything the own model has in this place.
            let covered = result.indices.filter { overlaps(result[$0], word) }
            guard let first = covered.first else {
                // The own model left a hole here.
                guard word.confidence >= englishMinimum else { continue }
                let middle = word.left + word.right
                let next = result.firstIndex { ($0.left + $0.right > middle) != isRightToLeft }
                result.insert(word, at: next ?? result.endIndex)
                continue
            }
            guard covered.allSatisfy({ beats(word, result[$0]) }) else { continue }
            // One Latin word can stand for several pieces of junk.
            for index in covered.dropFirst().reversed() { result.remove(at: index) }
            result[first] = word
        }
        return isRightToLeft ? withLatinRuns(result) : result
    }

    /// Tesseract gives the first word of some lines a box as wide as the whole line.
    static func separated(_ words: [ReadWord]) -> [ReadWord] {
        guard words.count > 1 else { return words }
        func middle(_ word: ReadWord) -> Int { word.left + word.right }
        let goesRight = middle(words[words.count - 1]) > middle(words[0])
        var result = words
        for index in words.indices {
            for other in words.indices where other != index {
                guard words[other].left >= words[index].left, words[other].right <= words[index].right,
                    words[other].right - words[other].left < words[index].right - words[index].left
                else { continue }
                if (other > index) == goesRight {
                    result[index].right = min(result[index].right, words[other].left)
                } else {
                    result[index].left = max(result[index].left, words[other].right)
                }
            }
            if result[index].left >= result[index].right { result[index] = words[index] }
        }
        return result
    }

    /// Whether the English reader saw the same words, and was sure of nearly all of them. Greek and Armenian
    /// letters give it the same made-up words as Vision, but it doubts them.
    public static func confirms(_ words: [ReadWord], _ latin: String) -> Bool {
        let letters = words.map { word in word.text.count { $0.isLetter || $0.isNumber } }
        let sure = zip(words, letters).filter { $0.0.confidence >= 75 }.map(\.1).reduce(0, +)
        return sure * 10 >= letters.reduce(0, +) * 9 && isSameText(latin, words.map(\.text).joined(separator: " "))
    }

    /// The same words, but for a letter here and there, accents and signs.
    public static func isSameText(_ one: String, _ other: String) -> Bool {
        func letters(_ text: String) -> [Character] {
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }.map { $0 }
        }
        let a = letters(one), b = letters(other)
        guard !a.isEmpty, !b.isEmpty else { return false }
        var row = Array(0...b.count)
        for i in a.indices {
            var diagonal = row[0]
            row[0] = i + 1
            for j in b.indices {
                (diagonal, row[j + 1]) = (row[j + 1], min(row[j + 1] + 1, row[j] + 1, diagonal + (a[i] == b[j] ? 0 : 1)))
            }
        }
        return row[b.count] * 4 <= max(a.count, b.count)
    }

    /// The last step for a line: today's letters, and signs in their place.
    public static func finished(_ words: [ReadWord], as language: LanguageTag) -> [ReadWord] {
        let isRightToLeft = language.scripts.contains(where: \.isRightToLeft)
        var words = words
        for index in words.indices {
            let text = words[index].text
            // "%85" is how "85%" looks from the right.
            let isTurned = isRightToLeft && text.count > 1 && text.first == "%" && text.dropFirst().allSatisfy(\.isNumber)
            words[index].text = isTurned ? text.dropFirst() + "%" : ReadTextRepair.repaired(text, as: language)
        }
        return isRightToLeft ? withMarkAtEnd(words) : words
    }

    /// An English app shows a Hebrew question with its mark at the wrong end: "?האם לשמור". No sentence
    /// starts with one, so it goes to the end, where it was written.
    public static func withMarkAtEnd(_ words: [ReadWord]) -> [ReadWord] {
        guard let first = words.first, let last = words.last, let mark = first.text.first, "?؟!.:…".contains(mark),
            let end = last.text.last, end.isLetter || end.isNumber, words.count > 1 || first.text.count > 1
        else { return words }
        var words = words
        words[0].text = String(first.text.drop { $0 == mark })
        if words[0].text.isEmpty { words.removeFirst() }
        guard !words.isEmpty else { return [first] }
        words[words.count - 1].text.append(mark)
        return words
    }

    /// Boxes of neighbours touch now and then, so one of them has to lie mostly within the other.
    private static func overlaps(_ one: ReadWord, _ other: ReadWord) -> Bool {
        let shared = min(one.right, other.right) - max(one.left, other.left)
        return shared > 0 && shared * 2 >= min(one.right - one.left, other.right - other.left)
    }

    /// Words that apps show in every language. The English model knows them even when it isn't sure.
    private static let common: Set<String> = [
        "KB", "MB", "GB", "TB", "PDF", "ZIP", "USB", "URL", "VPN", "PIN", "SIM", "QR", "HTML", "Wi-Fi", "Bluetooth",
    ]

    private static func beats(_ english: ReadWord, _ own: ReadWord) -> Bool {
        let scalars = own.text.unicodeScalars.filter { !".,:;?!\u{200C}\u{200D}".unicodeScalars.contains($0) }
        let latin = ScriptProfile(english.text), profile = ScriptProfile(own.text)
        let hasOwnDigits = scalars.contains { !$0.isASCII && $0.properties.numericType != nil }
        let hasPlainDigits = scalars.contains(where: isDigit)
        // Vowel signs belong to the letters.
        let ownLetters = scalars.count { !$0.isASCII && $0.properties.numericType == nil && !"|·•–—’‘“”".unicodeScalars.contains($0) }
        if common.contains(english.text), english.confidence >= 40, profile.letters <= latin.letters + 1 { return true }

        if ownLetters - profile.count(.latin) <= 0 {
            // Latin letters, ordinary digits or signs: English knows better.
            guard hasOwnDigits else { return true }
            // "৪" is a four and looks like an 8. No number mixes the two kinds.
            if hasPlainDigits { return english.confidence >= 70 }
            return latin.letters > 0 ? english.confidence >= 70 : own.confidence < 75 && english.confidence >= own.confidence + margin
        }
        if latin.letters == 0 {
            // "ጊ540" for "1,540".
            return hasPlainDigits && scalars.count - ownLetters >= 2 && english.confidence >= 85
        }
        guard isCleanWord(english.text) else { return false }
        // Junk mixes letters with digits and signs.
        if ownLetters < 2 || ownLetters * 10 < scalars.count * 7 {
            return english.confidence >= own.confidence + (english.confidence < englishMinimum ? margin * 2 : margin)
        }
        // In place of a proper word English sees "aly", "sicse" or "QOBSEES", and is sure of the short ones.
        let isAllCapitals = english.text == english.text.uppercased(), first = english.text.first
        if isAllCapitals { return (2...3).contains(latin.letters) && ownLetters <= 5 && english.confidence >= 85 && own.confidence < 75 }
        guard latin.letters >= 4 else { return false }
        return first?.isUppercase == true
            ? english.confidence >= 85 && own.confidence < (english.confidence > 92 ? 75 : 60) : english.confidence >= 90 && own.confidence < 50
    }

    /// Letters, with a hyphen, a dot or digits at most: "Wi-Fi", "s.pdf", "MP3". Not "Sid)" or "Sesi2l".
    private static func isCleanWord(_ text: String) -> Bool {
        let core = text.drop { "(\"“‘".contains($0) }.reversed().drop { ".,:;?!)\"”’".contains($0) }.reversed()
        guard core.allSatisfy({ $0.isLetter || $0.isNumber || "-.@/_’'&+".contains($0) }) else { return false }
        // Digits stand at one end.
        let digits = core.drop { !$0.isNumber }
        guard !digits.isEmpty, core.first?.isNumber == false else { return core.first?.isNumber == false }
        return digits.allSatisfy { $0.isNumber || ".-".contains($0) }
    }

    static func isLatinOrNumber(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { $0.value < 0x250 || "–—’‘“”•…€₹".unicodeScalars.contains($0) }
            && text.unicodeScalars.contains { $0.properties.isAlphabetic || isDigit($0) }
    }

    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool { ("0"..."9").contains(scalar) }
    private static func isLatinWord(_ word: ReadWord) -> Bool { ScriptProfile(word.text).dominant == .latin }
    private static func isNumber(_ word: ReadWord) -> Bool {
        !isLatinWord(word) && word.text.unicodeScalars.contains(where: isDigit)
    }

    /// Latin words inside a right-to-left line are read from left to right among themselves.
    private static func withLatinRuns(_ words: [ReadWord]) -> [ReadWord] {
        var result: [ReadWord] = [], run: [ReadWord] = []
        func close() {
            result += run.sorted { $0.left < $1.left }
            run = []
        }
        for word in words {
            if isLatinWord(word) {
                // "27.3 GB" shows as "GB 27.3" and "Windows 11" as "Windows 11": a unit follows its number.
                if let last = run.last, isNumber(last), ScriptProfile(word.text).letters <= 2 { close() }
                run.append(word)
            } else {
                if !isNumber(word) || !run.allSatisfy(isNumber) { close() }
                if isNumber(word) { run.append(word) } else { result.append(word) }
            }
        }
        close()
        return result
    }
}

/// The same letters can be written in several ways. Tesseract's models use old or odd ones, which a
/// translator knows less well and which look wrong when copied.
public enum ReadTextRepair {
    private static let replacements: [(String, String)] = [
        // Malayalam: the final forms as letters of their own, since Unicode 5.1, and today's au sign.
        ("ണ്\u{200D}", "ൺ"), ("ന്\u{200D}", "ൻ"), ("ര്\u{200D}", "ർ"), ("ല്\u{200D}", "ൽ"), ("ള്\u{200D}", "ൾ"),
        ("\u{0D4C}", "\u{0D57}"),
        // The sign for "micro" instead of the Greek letter.
        ("µ", "μ"),
        // Bengali: no vowel sign follows a vowel letter like this, but it does follow অ.
        ("আ্যা", "অ্যা"),
    ]

    /// Persian and Urdu have their own yeh and kaf, which look like the Arabic ones.
    private static let persian: [(String, String)] = [("ي", "ی"), ("ى", "ی"), ("ك", "ک"), ("ة", "هٔ")]
    /// One letter each on today's keyboards. The model writes the two parts.
    private static let lao: [(String, String)] = [("\u{0ECD}\u{0EB2}", "\u{0EB3}"), ("ຫມ", "ໝ"), ("ຫນ", "ໜ"), ("ຫົົ", "ໝົ")]

    public static func repaired(_ text: String, as language: LanguageTag? = nil) -> String {
        // Direction marks say nothing here: the letters already do.
        var scalars = text.unicodeScalars.filter { scalar in
            ![0x200E...0x200F, 0x202A...0x202E, 0x2066...0x2069].contains { $0.contains(scalar.value) }
        }.map { $0 }
        // By scalar, because Swift's strings don't find a part of a syllable.
        let more = switch language?.languageCode {
        case "fa": persian
        case "ur": Array(persian.dropLast())
        case "lo": lao
        default: [(String, String)]()
        }
        for (old, new) in replacements + more {
            let old = Array(old.unicodeScalars), new = Array(new.unicodeScalars)
            var index = 0
            while index + old.count <= scalars.count {
                if Array(scalars[index..<(index + old.count)]) == old { scalars.replaceSubrange(index..<(index + old.count), with: new) }
                index += 1
            }
        }
        // Greek has one accent since 1982. The model still sees the many older ones.
        if language?.languageCode == "el" {
            var letters: [Unicode.Scalar] = []
            for scalar in String(String.UnicodeScalarView(scalars)).decomposedStringWithCanonicalMapping.unicodeScalars {
                switch scalar.value {
                case 0x300, 0x301, 0x313, 0x314, 0x342: if letters.last != "\u{301}" { letters.append("\u{301}") }
                case 0x345: break
                default: letters.append(scalar)
                }
            }
            scalars = letters
        }
        // Malayalam's old digits look like two final letters. Nobody writes them behind a letter.
        for index in scalars.indices.dropFirst() where (0x0D05...0x0D7F).contains(scalars[index - 1].value)
            && scalars[index - 1].properties.numericType == nil
        {
            if scalars[index] == "\u{0D6F}" { scalars[index] = "ൻ" }
            if scalars[index] == "\u{0D6A}" { scalars[index] = "ർ" }
        }
        var repaired = String.UnicodeScalarView()
        repaired.append(contentsOf: scalars)
        return String(repaired).precomposedStringWithCanonicalMapping
    }
}

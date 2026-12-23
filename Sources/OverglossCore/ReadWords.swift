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
    /// The same when the other one is a proper word: the English model sees "aly" in many a Persian word.
    static let marginOverWord = 30

    /// Whether it is worth asking the English model: something looks like Latin letters or digits, or was hard to read.
    public static func needsEnglish(_ words: [ReadWord]) -> Bool {
        words.contains { $0.confidence < 80 || $0.text.unicodeScalars.contains { $0.isASCII && $0.properties.isAlphabetic || isDigit($0) } }
    }

    /// `own` is in reading order, and the result too.
    public static func merge(own: [ReadWord], english: [ReadWord], isRightToLeft: Bool) -> [ReadWord] {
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

    private static func beats(_ english: ReadWord, _ own: ReadWord) -> Bool {
        let profile = ScriptProfile(own.text), latin = ScriptProfile(english.text).letters
        let ownLetters = profile.letters - profile.count(.latin)
        let hasOwnDigits = own.text.unicodeScalars.contains { !$0.isASCII && $0.properties.numericType != nil }
        if ownLetters == 0 {
            // Latin letters, ordinary digits or signs: English knows better.
            guard hasOwnDigits else { return true }
            // "৪" is a four and looks like an 8.
            return latin > 0 ? english.confidence >= 70 : own.confidence < 75 && english.confidence >= own.confidence + margin
        }
        // What the English model isn't sure of is still good enough in place of junk.
        let needed = english.confidence < englishMinimum ? margin * 2 : margin
        // Junk mixes letters with digits and signs. In place of a proper word English sees "aly" or "88".
        let isJunk = own.text.unicodeScalars.contains { ($0.isASCII || $0.properties.numericType != nil) && !".,:;?!".unicodeScalars.contains($0) }
        if isJunk || ownLetters < 2 { return english.confidence >= own.confidence + needed }
        if latin == 0 || (latin <= 3 && ownLetters >= 3) {
            return own.confidence < 30 && english.confidence >= 90 && english.text == english.text.uppercased()
        }
        return english.confidence >= own.confidence + (own.confidence >= 50 ? marginOverWord : needed)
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
    ]

    public static func repaired(_ text: String) -> String {
        // Direction marks say nothing here: the letters already do.
        var scalars = text.unicodeScalars.filter { scalar in
            ![0x200E...0x200F, 0x202A...0x202E, 0x2066...0x2069].contains { $0.contains(scalar.value) }
        }.map { $0 }
        // By scalar, because Swift's strings don't find a part of a syllable.
        for (old, new) in replacements {
            let old = Array(old.unicodeScalars), new = Array(new.unicodeScalars)
            var index = 0
            while index + old.count <= scalars.count {
                if Array(scalars[index..<(index + old.count)]) == old { scalars.replaceSubrange(index..<(index + old.count), with: new) }
                index += 1
            }
        }
        var repaired = String.UnicodeScalarView()
        repaired.append(contentsOf: scalars)
        return String(repaired).precomposedStringWithCanonicalMapping
    }
}

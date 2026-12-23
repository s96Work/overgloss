import Foundation

/// How wrong a reading is, counted in characters.
struct ReadingScore {
    private(set) var wrong = 0, characters = 0, lines = 0, exact = 0
    private(set) var numbers = 0, rightNumbers = 0

    mutating func add(_ expected: String, _ got: String) {
        let one = Self.normal(expected), other = Self.normal(got)
        let distance = Self.distance(one, other)
        wrong += min(distance, one.count)
        characters += one.count
        lines += 1
        if distance == 0 { exact += 1 }
        for number in Self.numbers(in: expected) {
            numbers += 1
            if Self.numbers(in: got).contains(number) { rightNumbers += 1 }
        }
    }

    static func + (left: ReadingScore, right: ReadingScore) -> ReadingScore {
        var sum = left
        sum.wrong += right.wrong
        sum.characters += right.characters
        sum.lines += right.lines
        sum.exact += right.exact
        sum.numbers += right.numbers
        sum.rightNumbers += right.rightNumbers
        return sum
    }

    /// In percent.
    var rate: Double { characters == 0 ? 0 : Double(wrong) / Double(characters) * 100 }
    var text: String { lines == 0 ? "-" : String(format: "%.1f", rate) }

    static func numbers(in text: String) -> [String] {
        // The digits of other scripts count too: a wrong one is as bad.
        text.split { !($0.unicodeScalars.contains { $0.properties.numericType == .decimal } || ".,/%".contains($0)) }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,/")) }
            .filter { $0.contains { $0.isNumber } }
    }

    /// Marks that show nothing and kinds of spaces and quotes don't count. Code points, because a wrong
    /// vowel sign is one mistake and not a whole syllable.
    static func normal(_ text: String) -> [Unicode.Scalar] {
        let joined = text.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return joined.unicodeScalars.filter { $0.properties.generalCategory != .format }.map { "’‘ʼ".unicodeScalars.contains($0) ? "'" : $0 }
    }

    private static func distance(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar]) -> Int {
        var row = Array(0...b.count)
        for i in a.indices {
            var diagonal = row[0]
            row[0] = i + 1
            for j in b.indices {
                let next = min(row[j + 1] + 1, row[j] + 1, diagonal + (a[i] == b[j] ? 0 : 1))
                diagonal = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }
}

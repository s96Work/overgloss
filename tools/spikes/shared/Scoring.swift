import Foundation

nonisolated func normal(_ text: String) -> String {
    let kept = text.precomposedStringWithCanonicalMapping.unicodeScalars.filter { $0.properties.generalCategory != .format }
    return String(String.UnicodeScalarView(kept)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

/// Edit distance over Unicode code points, as in ocr_scripts.py.
nonisolated func distance(_ a: String, _ b: String) -> Int {
    let a = Array(a.unicodeScalars), b = Array(b.unicodeScalars)
    var previous = Array(0...b.count)
    for i in 0..<a.count {
        var current = [i + 1]
        for j in 0..<b.count {
            current.append(min(previous[j + 1] + 1, current[j] + 1, previous[j] + (a[i] == b[j] ? 0 : 1)))
        }
        previous = current
    }
    return previous[b.count]
}

/// Digits, joined by the signs that belong to them: "27.3", "1,540", "3:45".
nonisolated func numbers(_ text: String) -> [String] {
    text.matches(of: /[0-9]+(?:[.,:\/][0-9]+)*/).map { String($0.output) }
}

struct Score: Sendable {
    var errors = 0, length = 0, errorsNoSpaces = 0, lengthNoSpaces = 0, lines = 0, exact = 0, numbersRight = 0, numberLines = 0
    mutating func add(expected: String, got: String) {
        let e = normal(expected), g = normal(got)
        let e2 = e.filter { $0 != " " }, g2 = g.filter { $0 != " " }
        errors += distance(e, g); length += e.unicodeScalars.count
        errorsNoSpaces += distance(e2, g2); lengthNoSpaces += e2.unicodeScalars.count
        lines += 1; exact += e == g ? 1 : 0
        if !numbers(e).isEmpty { numberLines += 1; numbersRight += numbers(e) == numbers(g) ? 1 : 0 }
    }
    var text: String {
        String(format: "%5.1f%% wrong, %5.1f%% ignoring spaces, %d of %d lines exact, numbers right in %d of %d",
               100 * Double(errors) / Double(max(1, length)), 100 * Double(errorsNoSpaces) / Double(max(1, lengthNoSpaces)),
               exact, lines, numbersRight, numberLines)
    }
}

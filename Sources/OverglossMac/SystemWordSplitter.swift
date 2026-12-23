import Foundation
import NaturalLanguage
import OverglossCore

/// Finds words in Chinese, Japanese, Thai and other scripts without spaces, with the system's word lists.
public struct SystemWordSplitter: WordSplitting {
    public init() {}

    public func boundaries(in text: String) -> Set<Int>? {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var found: Set<Int> = []
        // Ranges come in order, so each is counted from the one before.
        var index = text.startIndex, count = 0
        func offset(of place: String.Index) -> Int {
            count += text.distance(from: index, to: place)
            index = place
            return count
        }
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            found.insert(offset(of: range.lowerBound))
            found.insert(offset(of: range.upperBound))
            return true
        }
        return found
    }
}

import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossCore

/// A white picture with rows of marks that look like words to a line finder, for tests without a font.
public struct DrawnLines: PixelSource {
    public let image: GrayImage

    /// Every box is filled with letters: rings and stems with gaps between them, words of five.
    public init(width: Int, height: Int, lines: [CGRect], ink: UInt8 = 0, paper: UInt8 = 255) {
        var pixels = [UInt8](repeating: paper, count: width * height)
        for box in lines {
            let high = Int(box.height), wide = max(4, high * 6 / 10), stroke = max(1, high / 8), gap = max(2, high / 6)
            var x = Int(box.minX), number = 0
            while x + wide <= Int(box.maxX) {
                for row in 0..<high {
                    for column in 0..<wide {
                        let isEdge = column < stroke || (number % 3 != 1 && column >= wide - stroke)
                        let isBar = row < stroke || (number % 2 == 0 && row >= high - stroke)
                        if isEdge || isBar { pixels[(Int(box.minY) + row) * width + x + column] = ink }
                    }
                }
                number += 1
                x += wide + (number % 5 == 0 ? gap * 3 : gap)
            }
        }
        image = GrayImage(width: width, height: height, pixels: pixels)
    }

    public var size: CGSize { image.size }
    public func gray() -> GrayImage? { image }
    public func cropped(to rect: CGRect) -> (any PixelSource)? { nil }
    public func patch(in rect: CGRect, maxSide: Int) -> PixelPatch? {
        image.cropped(to: rect).map { part in
            PixelPatch(
                width: part.width, height: part.height,
                colors: part.pixels.map { PixelColor(red: Double($0) / 255, green: Double($0) / 255, blue: Double($0) / 255) })
        }
    }
}

/// A line reader whose answers a test decides.
public actor FakeLineReader: LineReading {
    public typealias Answer = @Sendable (GrayImage, LanguageTag) async throws -> [ReadWord]
    private let states: [LanguageTag: LineReaderState]
    private let answer: Answer
    private let confirmed: Set<String>
    /// The languages lines were read in, one entry for each line and language.
    public private(set) var calls: [LanguageTag] = []

    public init(_ states: [String: LineReaderState], confirms confirmed: Set<String> = [], answer: @escaping Answer) {
        self.states = Dictionary(uniqueKeysWithValues: states.map { (LanguageTag(bcp47: $0.key), $0.value) })
        self.answer = answer
        self.confirmed = confirmed
    }

    public func state(of language: LanguageTag) -> LineReaderState { states[language] ?? .unsupported }

    public func confirms(_ latin: String, on line: GrayImage) -> Bool { confirmed.contains(latin) }

    public func read(_ line: GrayImage, as language: LanguageTag) async throws -> [ReadWord] {
        calls.append(language)
        return try await answer(line, language)
    }
}

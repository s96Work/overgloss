import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// One line as the OCR engine returned it.
public struct TextLine: Sendable, Equatable {
    public let text: String
    /// In the picture's pixels, origin top left.
    public let box: CGRect
    public let confidence: Float
    /// The OCR engine's own idea of the language.
    public let languageHint: LanguageTag?
    public let isVertical: Bool
    /// The OCR engine's own idea of whether the sentence goes on in the next line. Nil when it can't tell.
    public let continuesOnNextLine: Bool?
    public var colors: TextColors?
    public var appearance: TextAppearance?

    public init(
        text: String, box: CGRect, confidence: Float = 1, languageHint: LanguageTag? = nil,
        isVertical: Bool = false, continuesOnNextLine: Bool? = nil, colors: TextColors? = nil,
        appearance: TextAppearance? = nil
    ) {
        self.text = text
        self.box = box
        self.confidence = confidence
        self.languageHint = languageHint
        self.isVertical = isVertical
        self.continuesOnNextLine = continuesOnNextLine
        self.colors = colors
        self.appearance = appearance
    }

    /// Some of the words, with the place they have in the picture.
    func part(_ text: String, _ box: CGRect) -> TextLine {
        TextLine(text: text, box: box, confidence: confidence, languageHint: languageHint, isVertical: isVertical, colors: colors)
    }
}

/// A source language and how we came to it.
public struct LanguageGuess: Sendable, Equatable {
    public enum Origin: String, Sendable {
        case user, appRule, script, detector, context, unknown
    }

    public let language: LanguageTag?
    /// From 0 to 1.
    public let confidence: Double
    public let origin: Origin

    public init(language: LanguageTag?, confidence: Double, origin: Origin) {
        self.language = language
        self.confidence = confidence
        self.origin = origin
    }

    public static let unknown = LanguageGuess(language: nil, confidence: 0, origin: .unknown)
}

/// A paragraph, label or heading: what gets translated as one piece.
public struct TextBlock: Identifiable, Sendable, Equatable {
    /// Unique within one job, and kept when a later OCR batch leaves the block unchanged.
    public var id: Int
    /// Which of the job's pictures it is in.
    public let image: Int
    public let lines: [TextLine]
    /// The lines joined, with hyphenation repaired.
    public let text: String
    /// In the picture's pixels.
    public let box: CGRect
    public var source: LanguageGuess

    public init(
        id: Int, image: Int = 0, lines: [TextLine], text: String, box: CGRect,
        source: LanguageGuess = .unknown
    ) {
        self.id = id
        self.image = image
        self.lines = lines
        self.text = text
        self.box = box
        self.source = source
    }

    public var isVertical: Bool { lines.first?.isVertical ?? false }

    /// The height of a typical line, in the picture's pixels.
    public var lineHeight: CGFloat {
        let sizes = lines.map { $0.isVertical ? $0.box.width : $0.box.height }.sorted()
        return sizes.isEmpty ? box.height : sizes[sizes.count / 2]
    }

    public var colors: TextColors? { lines.first?.colors }
}

/// One result from the OCR engine. Later batches add lines or replace earlier ones.
public struct RecognitionBatch: Sendable {
    public let added: [TextLine]
    /// Earlier lines in the same place as one of these boxes are dropped.
    public let replacedBoxes: [CGRect]

    public init(added: [TextLine], replacedBoxes: [CGRect] = []) {
        self.added = added
        self.replacedBoxes = replacedBoxes
    }

    /// The boxes of lines right below each other overlap a little, so touching isn't enough.
    public func replaces(_ line: TextLine) -> Bool { replacedBoxes.contains { $0.isInSameRow(as: line.box) } }
}

public protocol TextRecognizing: Sendable {
    func supportedLanguages() async -> [LanguageTag]
    /// `hint` holds the languages the user said they read, most likely first.
    func recognize(_ image: CapturedImage, hint: [LanguageTag]) -> AsyncThrowingStream<RecognitionBatch, any Error>
}

/// Decides when a picture should be enlarged before reading it.
public enum OCRScaling {
    /// Text lower than this many pixels is read better at double size. Start value.
    public static let smallTextHeight: CGFloat = 20
    static let largestSide: CGFloat = 8192

    public static func factor(lineHeights: [CGFloat], imageSize: CGSize) -> CGFloat {
        guard !lineHeights.isEmpty else { return 1 }
        let median = lineHeights.sorted()[lineHeights.count / 2]
        guard median < smallTextHeight, max(imageSize.width, imageSize.height) * 2 <= largestSide else {
            return 1
        }
        return 2
    }
}

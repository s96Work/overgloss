import Foundation

/// One line to read. The picture travels beside it, as plain bytes: dark text on white, one byte a pixel.
public struct ReadLineRequest: Codable, Sendable, Equatable {
    public let width: Int
    public let height: Int
    /// The ID of the model to read it with.
    public let model: String

    public init(width: Int, height: Int, model: String) {
        self.width = width
        self.height = height
        self.model = model
    }
}

public struct ReadLineResult: Codable, Sendable, Equatable {
    public struct Word: Codable, Sendable, Equatable {
        public let text: String
        /// From 0 to 100.
        public let confidence: Int
        /// Edges in the picture's pixels.
        public let left: Int
        public let right: Int

        public init(text: String, confidence: Int, left: Int, right: Int) {
            self.text = text
            self.confidence = confidence
            self.left = left
            self.right = right
        }
    }

    /// In reading order. Empty when nothing was read.
    public let words: [Word]
    public init(words: [Word]) { self.words = words }

    public var text: String { words.map(\.text).joined(separator: " ") }
}

/// The helper's reading side, seen from the app. Everything it throws is a `HelperFailure`.
public protocol ReadingConnection: Sendable {
    /// Gives the helper a model. It arrives as an open file.
    func loadReadingModel(_ file: FileHandle, id: String) async throws
    /// Throws `noModel` when the helper doesn't have the model, or no longer.
    func readLine(_ request: ReadLineRequest, pixels: Data) async throws -> ReadLineResult
    /// For a helper that hangs.
    func quit()
}

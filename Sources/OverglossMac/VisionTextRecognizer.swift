import CoreGraphics
import Foundation
import OverglossCore
import Vision

/// Reads text with Apple Vision, on the device.
public struct VisionTextRecognizer: TextRecognizing {
    public init() {}

    public func supportedLanguages() async -> [LanguageTag] {
        RecognizeTextRequest().supportedRecognitionLanguages.map { LanguageTag(bcp47: $0.minimalIdentifier) }
    }

    public func recognize(
        _ image: CapturedImage, hint: [LanguageTag]
    ) -> AsyncThrowingStream<RecognitionBatch, any Error> {
        AsyncThrowingStream { output in
            let task = Task {
                do {
                    guard let pixels = image.source as? CGImagePixels else { throw OverglossError.readingFailed }
                    output.yield(RecognitionBatch(added: try await Self.lines(in: pixels, hint: hint)))
                    output.finish()
                } catch {
                    output.finish(throwing: OverglossError.wrapping(error, as: .readingFailed))
                }
            }
            output.onTermination = { _ in task.cancel() }
        }
    }

    static func lines(in pixels: CGImagePixels, hint: [LanguageTag]) async throws -> [TextLine] {
        let request = makeRequest(hint: hint)
        let first = try await perform(request, on: pixels.image, scale: 1)
        let factor = OCRScaling.factor(lineHeights: first.map(\.box.height), imageSize: pixels.size)
        guard factor > 1, let larger = pixels.enlarged(by: factor) else { return first }
        try Task.checkCancellation()
        let second = try await perform(request, on: larger, scale: factor)
        // Now and then the larger picture loses a line that the first one had.
        return second + first.filter { line in !second.contains { $0.box.intersects(line.box) } }
    }

    /// Detects the language itself; the languages the user reads come first in the list. Chinese leads them: behind
    /// Japanese or Korean, Vision takes 对 for 対 and 这 for 送. Japanese, Korean and English are read as well as before.
    static func makeRequest(hint: [LanguageTag]) -> RecognizeTextRequest {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        request.minimumTextHeightFraction = 0
        let supported = request.supportedRecognitionLanguages
        let known = supported.map { LanguageTag(bcp47: $0.minimalIdentifier) }
        let wanted = (hint.filter { $0.languageCode == "zh" } + hint.filter { $0.languageCode != "zh" }).compactMap { LanguageMatcher.variant(of: $0, in: known) }
        let languages = wanted.compactMap { tag in known.firstIndex(of: tag).map { supported[$0] } }
        if !languages.isEmpty { request.recognitionLanguages = languages }
        return request
    }

    private static func perform(
        _ request: RecognizeTextRequest, on image: CGImage, scale: CGFloat
    ) async throws -> [TextLine] {
        let size = CGSize(width: image.width, height: image.height)
        return try await request.perform(on: image, orientation: nil).compactMap { observation in
            guard let best = observation.topCandidates(1).first else { return nil }
            // Vision has a field for the direction, but it was always empty on macOS 26.
            let isVertical =
                observation.textDirection == .topToBottom
                || VerticalText.isColumn(best.string, observation.boundingBox.toImageCoordinates(size, origin: .upperLeft))
            let box =
                (isVertical ? nil : levelBox(of: observation, in: size))
                ?? observation.boundingBox.toImageCoordinates(size, origin: .upperLeft)
            return TextLine(
                text: best.string,
                box: CGRect(
                    x: box.minX / scale, y: box.minY / scale, width: box.width / scale, height: box.height / scale),
                confidence: best.confidence,
                isVertical: isVertical,
                continuesOnNextLine: observation.shouldWrapToNextLine)
        }
    }

    /// Vision tilts its boxes a little even around level text, and the upright box around a tilted one
    /// is much too tall. This is the same box turned level; nil when the text really is at an angle.
    private static func levelBox(of observation: RecognizedTextObservation, in size: CGSize) -> CGRect? {
        let corners = [observation.topLeft, observation.topRight, observation.bottomRight, observation.bottomLeft]
            .map { $0.toImageCoordinates(size, origin: .upperLeft) }
        func length(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }
        let width = (length(corners[0], corners[1]) + length(corners[3], corners[2])) / 2
        let height = (length(corners[0], corners[3]) + length(corners[1], corners[2])) / 2
        guard width > 0, height > 0, abs(corners[1].y - corners[0].y) < 0.1 * width,
            corners[1].x > corners[0].x
        else { return nil }
        let middle = CGPoint(
            x: corners.reduce(0) { $0 + $1.x } / 4, y: corners.reduce(0) { $0 + $1.y } / 4)
        return CGRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height)
    }
}

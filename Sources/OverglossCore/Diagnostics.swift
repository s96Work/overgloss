import Foundation

/// The only things that may be logged: counts, times and codes. There is no case that
/// could hold screen text, a translation or an error description.
public enum DiagnosticEvent: Sendable, Equatable {
    case captured(images: Int, milliseconds: Int)
    case read(lines: Int, blocks: Int, milliseconds: Int)
    case firstTranslation(milliseconds: Int)
    case finished(translated: Int, failed: Int, milliseconds: Int)
    case problem(code: String)
    case cancelled
    /// A request of the downloader: where to, how it ended, how much came.
    case request(host: String, status: Int, milliseconds: Int, bytes: Int64)
    case modelLoaded(id: String, milliseconds: Int)
    case modelSpeed(id: String, tokensPerSecond: Double)
    /// An answer of the local AI that a check turned down. The code says which check.
    case answerRejected(check: String)
    case helperStopped
    /// Live mode ended, or paused.
    case live(changes: Int, readings: Int, translations: Int, milliseconds: Int)

    public var line: String {
        switch self {
        case .captured(let images, let ms): "captured images=\(images) ms=\(ms)"
        case .read(let lines, let blocks, let ms): "read lines=\(lines) blocks=\(blocks) ms=\(ms)"
        case .firstTranslation(let ms): "first-translation ms=\(ms)"
        case .finished(let translated, let failed, let ms):
            "finished translated=\(translated) failed=\(failed) ms=\(ms)"
        case .problem(let code): "problem code=\(code)"
        case .cancelled: "cancelled"
        case .request(let host, let status, let ms, let bytes): "request host=\(host) status=\(status) ms=\(ms) bytes=\(bytes)"
        case .modelLoaded(let id, let ms): "model-loaded id=\(id) ms=\(ms)"
        case .modelSpeed(let id, let speed): "model-speed id=\(id) tokens-per-second=\(Int(speed.rounded()))"
        case .answerRejected(let check): "answer-rejected check=\(check)"
        case .helperStopped: "helper-stopped"
        case .live(let changes, let readings, let translations, let ms):
            "live changes=\(changes) readings=\(readings) translations=\(translations) ms=\(ms)"
        }
    }
}

public protocol DiagnosticLogging: Sendable {
    func record(_ event: DiagnosticEvent)
}

public struct NoLog: DiagnosticLogging {
    public init() {}
    public func record(_ event: DiagnosticEvent) {}
}

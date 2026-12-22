import Foundation
import OverglossCore
import Translation

/// Owns every `TranslationSession`. The class is not `Sendable`, so sessions are made and used
/// here, and only plain text leaves.
///
/// Sessions are reused per language pair. A cancelled or failed one is thrown away:
/// after `cancel()`, every later request on it fails.
actor AppleSessions {
    struct Result: Sendable {
        let id: Int
        let text: String
    }
    typealias Results = AsyncThrowingStream<Result, any Error>

    private struct Key: Hashable {
        let source: LanguageTag
        let target: LanguageTag
    }

    private var idle: [Key: [TranslationSession]] = [:]
    private var busy: [UUID: TranslationSession] = [:]

    /// Ending the consumer of the results cancels the session behind them.
    nonisolated func translate(_ segments: [TranslationSegment], _ pair: ApplePair) -> Results {
        Results { output in
            guard !segments.isEmpty else { return output.finish() }
            let ticket = UUID()
            let task = Task { await self.run(segments, pair, ticket, output) }
            output.onTermination = { reason in
                guard case .cancelled = reason else { return }
                task.cancel()
                Task { await self.cancel(ticket) }
            }
        }
    }

    private func run(
        _ segments: [TranslationSegment], _ pair: ApplePair, _ ticket: UUID, _ output: Results.Continuation
    ) async {
        guard !Task.isCancelled else { return output.finish(throwing: CancellationError()) }
        let key = Key(source: pair.source, target: pair.target)
        let session =
            idle[key]?.popLast()
            ?? TranslationSession(installedSource: pair.source.appleLanguage, target: pair.target.appleLanguage)
        busy[ticket] = session
        defer { busy[ticket] = nil }
        let requests = segments.map {
            TranslationSession.Request(sourceText: $0.text, clientIdentifier: String($0.id))
        }
        do {
            for try await response in session.translate(batch: requests) {
                guard let id = response.clientIdentifier.flatMap(Int.init) else { continue }
                output.yield(Result(id: id, text: response.targetText))
            }
            guard !Task.isCancelled else { return output.finish(throwing: CancellationError()) }
            idle[key, default: []].append(session)
            output.finish()
        } catch {
            output.finish(throwing: Task.isCancelled ? CancellationError() : error)
        }
    }

    private func cancel(_ ticket: UUID) { busy[ticket]?.cancel() }
}

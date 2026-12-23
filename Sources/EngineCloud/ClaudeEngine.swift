import Foundation
import OverglossCore

/// Claude over the Messages API, with the user's own key. One request for each source language of a capture.
///
/// It never picks another model, and never retries what the user would pay for twice.
public final class ClaudeEngine: TranslationEngine {
    public let id = EngineID.claude
    public let privacy = PrivacyTier.cloud(provider: "Anthropic")
    public let needsSourceLanguage = false
    public let usesTerms = true

    public let model: CloudModel
    private let key: @Sendable () async throws -> CloudKey
    private let transport: any CloudTransport
    private let log: any DiagnosticLogging
    private let used: @Sendable (CloudModel, CloudUsage.Count) -> Void
    private let pause: Duration

    /// `used` hears about every request that went out, whatever came back.
    public init(
        model: CloudModel, key: @escaping @Sendable () async throws -> CloudKey, transport: any CloudTransport,
        log: any DiagnosticLogging = NoLog(), pause: Duration = .seconds(1), used: @escaping @Sendable (CloudModel, CloudUsage.Count) -> Void = { _, _ in }
    ) {
        self.model = model
        self.key = key
        self.transport = transport
        self.log = log
        self.pause = pause
        self.used = used
    }

    public var version: String { "\(model.rawValue)/\(ClaudeRequest.version)" }

    /// Claude has no list of languages, so nothing is ruled out. The checks look at every answer.
    public func support(from source: LanguageTag?, to target: LanguageTag) async -> PairSupport { .ready }

    /// Sent while a key is set up, instead of anything from the screen.
    public static let testSentence = "Save your changes before closing."

    /// Tries the key with one fixed sentence and returns its translation.
    public func test(into target: LanguageTag) async throws -> String {
        // A sentence that is in the target language already would prove nothing.
        let target = target.isSameLanguage(as: .english) ? LanguageTag.korean : target
        let job = TranslationJob(source: .english, target: target, segments: [TranslationSegment(id: 1, text: Self.testSentence)])
        for try await block in translate(job) where block.isFinal { return block.text }
        try Task.checkCancellation()
        throw OverglossError.cloud(.badAnswer)
    }

    public func translate(_ job: TranslationJob) -> AsyncThrowingStream<TranslatedBlock, any Error> {
        AsyncThrowingStream { output in
            let work = Task {
                do {
                    try await self.run(job, output)
                    output.finish()
                } catch {
                    output.finish(throwing: error)
                }
            }
            output.onTermination = { _ in work.cancel() }
        }
    }

    private func run(_ job: TranslationJob, _ output: AsyncThrowingStream<TranslatedBlock, any Error>.Continuation) async throws {
        guard !job.segments.isEmpty else { return }
        let sheet = Sheet(job)
        guard sheet.characters <= ClaudeRequest.maxCharacters else {
            throw OverglossError.cloud(.tooMuchText(limit: ClaudeRequest.maxCharacters))
        }
        let body = try ClaudeRequest(model: model, source: job.source, target: job.target, blocks: sheet.blocks, terms: sheet.terms).body()
        let key = try await key()
        try Task.checkCancellation()

        let answers = try await answers(to: body, key, characters: sheet.characters) { block in
            // Only shown for now. It counts once the whole answer turned out to be fine.
            if case .success(let result) = sheet.check(block) {
                output.yield(TranslatedBlock(id: result.id, text: result.text, isFinal: false))
            }
        }
        var texts: [Int: String] = [:], twice: Set<Int> = []
        for answer in answers {
            switch sheet.check(answer) {
            case .success(let result):
                // Two answers for one block: nobody knows which one is right.
                if texts.updateValue(result.text, forKey: result.id) != nil { twice.insert(result.id) }
            case .failure(let rejected): log.record(.answerRejected(check: rejected.reason))
            }
        }
        for segment in job.segments where !twice.contains(segment.id) {
            if let text = texts[segment.id] { output.yield(TranslatedBlock(id: segment.id, text: text)) }
        }
        if !twice.isEmpty || texts.count < job.segments.count { throw OverglossError.cloud(.badAnswer) }
    }

    // MARK: - Asking

    /// Asks, and asks once more when the server was busy for a moment and said nothing yet.
    private func answers(
        to body: Data, _ key: CloudKey, characters: Int, _ wrote: (ClaudeRequest.Block) -> Void
    ) async throws -> [ClaudeRequest.Block] {
        let first = try await ask(body, key, characters, wrote)
        guard case .refused(let status, let problem) = first else { return try first.blocks() }
        guard let wait = wait(after: status) else { throw OverglossError.cloud(problem) }
        try await Task.sleep(for: wait)
        return try await ask(body, key, characters, wrote).blocks()
    }

    private enum Outcome {
        case answered([ClaudeRequest.Block])
        case refused(CloudStatus, CloudProblem)

        func blocks() throws -> [ClaudeRequest.Block] {
            switch self {
            case .answered(let blocks): return blocks
            case .refused(_, let problem): throw OverglossError.cloud(problem)
            }
        }
    }

    /// Nil when the user should decide instead: nobody waits longer than a few seconds for an overlay.
    private func wait(after status: CloudStatus) -> Duration? {
        guard status.shouldRetry != false, status.code == 429 || status.code >= 500 else { return nil }
        guard let seconds = status.retryAfter else { return status.code == 429 ? nil : pause }
        return (0...5).contains(seconds) ? max(pause, .seconds(seconds)) : nil
    }

    private func ask(
        _ body: Data, _ key: CloudKey, _ characters: Int, _ wrote: (ClaudeRequest.Block) -> Void
    ) async throws -> Outcome {
        var stream = ClaudeStream(), status: CloudStatus?, refusal = Data(), wasSent = true
        // Also when the user closed the overlay: the request went out.
        defer {
            if wasSent {
                used(model, CloudUsage.Count(requests: 1, characters: characters, inputTokens: stream.inputTokens, outputTokens: stream.outputTokens))
            }
        }
        do {
            for try await part in transport.send(body, key: key) {
                switch part {
                case .started(let started): status = started
                case .data(let data) where status?.code == 200: for block in try stream.add(data) { wrote(block) }
                case .data(let data): if refusal.count < 1 << 16 { refusal.append(data) }
                }
            }
        } catch {
            if status == nil, error as? OverglossError == .cloud(.offline) { wasSent = false }
            throw error
        }
        try Task.checkCancellation()
        guard let status else { throw OverglossError.cloud(.unavailable) }
        guard status.code == 200 else { return .refused(status, ClaudeFailure.problem(status, body: refusal, model: model)) }
        return .answered(try stream.finish())
    }
}

/// One job as it is sent: secrets taken out, blocks numbered from 1.
private struct Sheet: Sendable {
    let blocks: [ClaudeRequest.Block]
    let terms: [GlossaryTerm]
    let characters: Int
    private let job: TranslationJob
    private let redacted: [RedactedText]

    struct Rejected: Error { let reason: String }

    init(_ job: TranslationJob) {
        var redactor = Redactor()
        let redacted = job.segments.map { redactor.redact($0.text) }
        self.job = job
        self.redacted = redacted
        blocks = redacted.enumerated().map { ClaudeRequest.Block(id: $0.offset + 1, text: $0.element.text) }
        // A term can be, or hold, one of the secrets. Then it stays here as well.
        var seen: Set<GlossaryTerm> = []
        terms = zip(job.segments, redacted).flatMap { segment, sent in
            segment.terms.filter { sent.text.contains($0.term) && Self.isHarmless($0) && seen.insert($0).inserted }
        }
        characters = redacted.reduce(0) { $0 + $1.text.count } + terms.reduce(0) { $0 + $1.term.count + $1.translation.count }
    }

    private static func isHarmless(_ term: GlossaryTerm) -> Bool {
        var redactor = Redactor()
        return redactor.redact(term.term).count + redactor.redact(term.translation).count == 0
    }

    /// The same rules as for the local AI, on the text with everything back in place.
    func check(_ answer: ClaudeRequest.Block) -> Result<TranslatedBlock, Rejected> {
        guard job.segments.indices.contains(answer.id - 1) else { return .failure(Rejected(reason: "id")) }
        let segment = job.segments[answer.id - 1]
        guard let restored = redacted[answer.id - 1].restore(answer.text) else { return .failure(Rejected(reason: "marker")) }
        let text = AnswerCheck.tidy(restored, for: segment.text)
        let check = AnswerCheck(
            source: segment.text, target: job.target, background: ClaudeRequest.instructions, language: job.source, terms: segment.terms)
        if let problem = check.problem(with: text, isComplete: true) { return .failure(Rejected(reason: problem.rawValue)) }
        return .success(TranslatedBlock(id: segment.id, text: text))
    }
}

import Foundation
import HelperCore
import OverglossCore

/// Hy-MT3 in the helper process. One request for each block, so that one block can't spoil another.
public final class LlamaEngine: TranslationEngine {
    public let id = EngineID.hyMT3
    public let privacy = PrivacyTier.onDevice
    public let needsSourceLanguage = false

    private let shelf: ModelShelf
    private let session: ModelSession
    private let log: any DiagnosticLogging

    public init(shelf: ModelShelf, session: ModelSession, log: any DiagnosticLogging = NoLog()) {
        self.shelf = shelf
        self.session = session
        self.log = log
    }

    public var version: String { "\(shelf.inUse?.id ?? "none")/\(PromptBuilder.version)" }

    public func support(from source: LanguageTag?, to target: LanguageTag) async -> PairSupport {
        guard HyLanguages.canTranslate(from: source, to: target) else { return .unsupported }
        return shelf.inUse == nil ? .needsDownload : .ready
    }

    public var usesTerms: Bool { true }
    public func usesContext(for text: String) -> Bool { PromptBuilder.isShort(text) }

    public func missing(from source: LanguageTag?, to target: LanguageTag) async -> OverglossError {
        .aiModelMissing(from: source, to: target, bytes: ModelCatalog.small.bytes)
    }

    /// Loads the model while the text is still being read.
    public func prepare() async {
        guard let model = shelf.inUse else { return }
        try? await session.prepare(model)
    }

    /// Translates a sentence and returns the speed in tokens a second.
    public func measureSpeed(of model: AIModel) async throws -> Double {
        guard let target = HyLanguages.entry(for: .korean) else { throw OverglossError.engineFailed }
        let sentence = "The update is ready to install. Save your work first, because the computer has to restart. This takes about five minutes."
        do {
            let result = try await session.generate(PromptBuilder(model: model, target: target).plain(sentence), with: model) { _ in }
            guard let speed = result.tokensPerSecond else { throw OverglossError.engineFailed }
            log.record(.modelSpeed(id: model.id, tokensPerSecond: speed))
            return speed
        } catch let failure as HelperFailure {
            throw error(for: failure, model)
        }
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
        guard HyLanguages.canTranslate(from: job.source, to: job.target), let target = HyLanguages.entry(for: job.target) else {
            throw OverglossError.unsupportedPair(from: job.source ?? job.target, to: job.target)
        }
        guard let model = shelf.inUse else { throw await missing(from: job.source, to: job.target) }
        let work = Work(prompts: PromptBuilder(model: model, target: target), language: job.source, session: session, log: log)
        do {
            for segment in job.segments {
                let text = try await work.translate(segment) { output.yield(TranslatedBlock(id: segment.id, text: $0, isFinal: false)) }
                // Without an answer the original stays, and the overlay says so.
                if let text { output.yield(TranslatedBlock(id: segment.id, text: text)) }
            }
        } catch let failure as HelperFailure {
            try Task.checkCancellation()
            throw error(for: failure, model)
        }
    }

    private func error(for failure: HelperFailure, _ model: AIModel) -> any Error {
        switch failure {
        case .cancelled: CancellationError()
        case .lowMemory: OverglossError.lowMemory(canUseSmallerModel: shelf.hasSmaller(than: model))
        default: OverglossError.engineFailed
        }
    }
}

/// The tries for one text: ask, check, ask once more in another way, then give up.
private struct Work: Sendable {
    let prompts: PromptBuilder
    let language: LanguageTag?
    let session: ModelSession
    let log: any DiagnosticLogging

    typealias Update = @Sendable (String) -> Void

    func translate(_ segment: TranslationSegment, _ update: @escaping Update) async throws -> String? {
        let pieces = PromptBuilder.pieces(of: segment.text)
        if pieces.count == 1 { return try await whole(segment.text, segment.context, segment.terms, update) }
        return try await joined(pieces, segment.terms, update)
    }

    /// First with the glossary's terms or, for a label, with what stands around it. The makers have no prompt for
    /// both. Then without either.
    private func whole(_ text: String, _ context: [String], _ terms: [GlossaryTerm], _ update: @escaping Update) async throws -> String? {
        let background = PromptBuilder.isShort(text) ? context : []
        let asked = DateNames.spelledOut(text, language)
        var problem: AnswerProblem?
        for attempt in 0...1 {
            let isFirst = attempt == 0
            let wanted = isFirst ? terms : []
            let used = isFirst && terms.isEmpty ? background : []
            let request =
                !wanted.isEmpty
                ? prompts.withTerms(asked, wanted)
                : used.isEmpty ? prompts.plain(asked, seed: UInt32(attempt)) : prompts.withBackground(asked, used)
            let check = AnswerCheck(source: text, target: prompts.target.tag, background: used, language: language, terms: wanted)
            switch try await ask(request, check, update) {
            case .success(let answer): return answer
            case .failure(let failed): problem = failed.problem
            }
        }
        // "%@" is translated by going around it.
        guard problem == .placeholder else { return nil }
        return try await joined(
            Placeholders.split(text).map { piece in
                switch piece {
                case .text(let text), .placeholder(let text): text
                }
            }, terms, update, keeping: Set(Placeholders.all(in: text)))
    }

    private struct Rejected: Error { let problem: AnswerProblem }

    private func ask(_ request: GenerateRequest, _ check: AnswerCheck, _ update: @escaping Update) async throws
        -> Result<String, Rejected>
    {
        let result: GenerateResult
        do {
            result = try await session.generate(request, with: prompts.model) { text in
                let text = AnswerCheck.tidy(text, for: check.source)
                if !text.isEmpty, !check.leaks(text), !AnswerCheck.isLooping(text) { update(text) }
            }
        } catch HelperFailure.tooLong {
            log.record(.answerRejected(check: "context"))
            return .failure(Rejected(problem: .tooLong))
        }
        let answer = AnswerCheck.tidy(result.text, for: check.source)
        guard let problem = check.problem(with: answer, isComplete: result.isComplete) else { return .success(answer) }
        log.record(.answerRejected(check: problem.rawValue))
        return .failure(Rejected(problem: problem))
    }

    /// Translates pieces one after the other and puts them together with the original's spaces.
    private func joined(
        _ pieces: [String], _ terms: [GlossaryTerm], _ update: @escaping Update, keeping kept: Set<String> = []
    ) async throws -> String? {
        var done = ""
        for piece in pieces {
            let start = piece.prefix(while: \.isWhitespace)
            let inside = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !kept.contains(piece), Translatable.isWorthTranslating(inside) else {
                done += piece
                continue
            }
            let before = done + start
            guard let text = try await whole(inside, [], terms.filter { GlossaryIndex.has($0, in: inside) }, { update(before + $0) }) else { return nil }
            done = before + text + piece.dropFirst(start.count + inside.count)
        }
        return done
    }
}

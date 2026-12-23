import Foundation
import HelperCore
import OverglossCore

/// Keeps the helper going: loads the model when a request finds none, starts again after a crash,
/// ends a helper that hangs, and measures the speed.
public actor ModelSession {
    public struct Times: Sendable {
        /// Nothing written for this long means that the helper hangs. Start value.
        public var silence: Duration = .seconds(60)
        public var loading: Duration = .seconds(120)
        public init() {}
    }

    /// Question and answer together. The model can do this much.
    static let contextTokens = 8192

    private let helper: any HelperConnection
    private let shelf: ModelShelf
    private let times: Times
    private let log: any DiagnosticLogging
    private let onSpeed: @Sendable (String, Double) -> Void
    private var loading: (id: String, task: Task<Void, any Error>)?
    /// Tokens and seconds of the last answers, by model.
    private var measured: (id: String, tokens: Double, seconds: Double)?

    public init(
        helper: any HelperConnection, shelf: ModelShelf, times: Times = Times(), log: any DiagnosticLogging = NoLog(),
        onSpeed: @escaping @Sendable (String, Double) -> Void = { _, _ in }
    ) {
        self.helper = helper
        self.shelf = shelf
        self.times = times
        self.log = log
        self.onSpeed = onSpeed
    }

    /// Loads ahead of the first request, so that it doesn't have to wait.
    public func prepare(_ model: AIModel) async throws {
        if let loading, loading.id == model.id { return try await loading.task.value }
        let task = Task { try await self.load(model) }
        loading = (model.id, task)
        defer { if loading?.id == model.id { loading = nil } }
        try await task.value
    }

    private func load(_ model: AIModel) async throws {
        guard let path = shelf.file(of: model), let file = try? FileHandle(forReadingFrom: path) else {
            throw HelperFailure.noModel
        }
        defer { try? file.close() }
        let spec = ModelSpec(id: model.id, contextTokens: Self.contextTokens)
        let helper = helper
        let report = try await withLimit { _ in try await helper.load(file, spec) } isOver: { [times] in $0 > times.loading }
        if report.milliseconds > 0 { log.record(.modelLoaded(id: model.id, milliseconds: Int(report.milliseconds))) }
    }

    public func release() async { await helper.unload() }

    func generate(_ request: GenerateRequest, with model: AIModel, wrote: @escaping @Sendable (String) -> Void) async throws
        -> GenerateResult
    {
        var crashes = 0, loads = 0
        while true {
            do {
                try Task.checkCancellation()
                let helper = helper
                let result = try await withLimit { progress in
                    try await helper.generate(request) {
                        progress.mark()
                        wrote($0)
                    }
                } isOver: { [times] in $0 > times.silence }
                measure(result, model)
                return result
            } catch HelperFailure.noModel where loads < 2 {
                loads += 1
                try await prepare(model)
            } catch HelperFailure.stopped where crashes < 1 && !Task.isCancelled {
                // Once can be bad luck. Twice is probably this text.
                crashes += 1
                log.record(.helperStopped)
            }
        }
    }

    private func measure(_ result: GenerateResult, _ model: AIModel) {
        guard result.newTokens >= 10, result.writeMilliseconds > 0 else { return }
        // Older answers count less and less.
        let old = measured?.id == model.id ? measured : nil
        let tokens = (old?.tokens ?? 0) * 0.8 + Double(result.newTokens - 1)
        let seconds = (old?.seconds ?? 0) * 0.8 + result.writeMilliseconds / 1000
        measured = (model.id, tokens, seconds)
        onSpeed(model.id, tokens / seconds)
    }

    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var last = ContinuousClock.now
        func mark() { lock.withLock { last = .now } }
        var silence: Duration { ContinuousClock.now - lock.withLock { last } }
    }

    /// Runs `work`, and ends the helper when it stays silent for too long. The request then fails with `stopped`.
    private func withLimit<Value: Sendable>(
        _ work: @escaping @Sendable (Progress) async throws -> Value, isOver: @escaping @Sendable (Duration) -> Bool
    ) async throws -> Value {
        let progress = Progress(), helper = helper
        let watchdog = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(200))
                if isOver(progress.silence) { return helper.quit() }
            }
        }
        defer { watchdog.cancel() }
        return try await work(progress)
    }
}

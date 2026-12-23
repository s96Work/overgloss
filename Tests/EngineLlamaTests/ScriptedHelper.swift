import Foundation
import HelperCore
import OverglossCore

@testable import EngineLlama

/// A helper that answers from a script and can crash, hang or run out of memory.
final class ScriptedHelper: HelperConnection, @unchecked Sendable {
    typealias Answer = @Sendable (GenerateRequest, _ call: Int, _ wrote: @Sendable (String) -> Void) async throws -> String

    private let lock = NSLock()
    private var loaded: String?
    private var requestsSoFar: [GenerateRequest] = []
    private var loadCount = 0, quitCount = 0
    private let answer: Answer
    private let loadFailure: HelperFailure?

    init(loadFailure: HelperFailure? = nil, answer: @escaping Answer = ScriptedHelper.echo) {
        self.loadFailure = loadFailure
        self.answer = answer
    }

    var requests: [GenerateRequest] { lock.withLock { requestsSoFar } }
    var loads: Int { lock.withLock { loadCount } }
    var quits: Int { lock.withLock { quitCount } }

    /// "[Korean] text", word by word. Good enough to pass the checks.
    static let echo: Answer = { request, _, wrote in
        let text = "가나: \(source(of: request))"
        var shown = ""
        for word in text.split(separator: " ", omittingEmptySubsequences: false) {
            try await Task.sleep(for: .milliseconds(1))
            shown += (shown.isEmpty ? "" : " ") + word
            wrote(shown)
        }
        return text
    }

    static func source(of request: GenerateRequest) -> String { request.measured }

    func crash() { lock.withLock { loaded = nil } }

    func health() async throws -> HelperHealth { HelperHealth(processID: 1, isSandboxed: true, modelID: lock.withLock { loaded }, open: 0) }

    func load(_ file: FileHandle, _ spec: ModelSpec) async throws -> LoadReport {
        try await Task.sleep(for: .milliseconds(5))
        if let loadFailure { throw loadFailure }
        lock.withLock {
            loadCount += 1
            loaded = spec.id
        }
        return LoadReport(milliseconds: 5, isOnGPU: false)
    }

    func generate(_ request: GenerateRequest, wrote: @escaping @Sendable (String) -> Void) async throws -> GenerateResult {
        let call = try lock.withLock {
            guard loaded == request.modelID else { throw HelperFailure.noModel }
            requestsSoFar.append(request)
            return requestsSoFar.count
        }
        do {
            let text = try await answer(request, call, wrote)
            return GenerateResult(
                text: text, isComplete: true, promptTokens: 10, newTokens: 21, firstMilliseconds: 5, writeMilliseconds: 500)
        } catch is CancellationError {
            throw HelperFailure.cancelled
        } catch HelperFailure.stopped {
            crash()
            throw HelperFailure.stopped
        }
    }

    func unload() async { crash() }

    func quit() {
        lock.withLock {
            quitCount += 1
            loaded = nil
        }
    }
}

/// An engine with a scripted helper and an empty file as its model.
struct TestBench {
    let helper: ScriptedHelper
    let engine: LlamaEngine
    let shelf: ModelShelf
    let session: ModelSession
    let log = RecordingEvents()

    init(_ helper: ScriptedHelper = ScriptedHelper(), hasModel: Bool = true, times: ModelSession.Times = ModelSession.Times(), onSpeed: @escaping @Sendable (String, Double) -> Void = { _, _ in }) {
        self.helper = helper
        shelf = ModelShelf(advisor: ModelAdvisor(memory: 16))
        if hasModel { shelf.update(files: [ModelCatalog.small.id: URL(fileURLWithPath: "/dev/null")], chosen: nil, speeds: [:]) }
        session = ModelSession(helper: helper, shelf: shelf, times: times, log: log, onSpeed: onSpeed)
        engine = LlamaEngine(shelf: shelf, session: session, log: log)
    }

    func run(_ segments: [TranslationSegment], from source: LanguageTag? = .english, to target: LanguageTag = .korean) async throws
        -> (finals: [Int: String], partials: [String])
    {
        var finals: [Int: String] = [:], partials: [String] = []
        for try await block in engine.translate(TranslationJob(source: source, target: target, segments: segments)) {
            if block.isFinal { finals[block.id] = block.text } else { partials.append(block.text) }
        }
        return (finals, partials)
    }

    func run(_ text: String, context: [String] = []) async throws -> String? {
        try await run([TranslationSegment(id: 1, text: text, context: context)]).finals[1]
    }
}

final class RecordingEvents: DiagnosticLogging, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [DiagnosticEvent] = []
    var lines: [String] { lock.withLock { stored.map(\.line) } }
    func record(_ event: DiagnosticEvent) { lock.withLock { stored.append(event) } }
}

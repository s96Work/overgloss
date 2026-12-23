import Foundation

/// A loaded model. All calls come from one queue, one at a time.
public protocol NativeModel: AnyObject {
    var isOnGPU: Bool { get }
    /// `wrote` gets each new piece of text. `shouldStop` is asked often, also while the question is read.
    func generate(
        _ request: GenerateRequest, shouldStop: @escaping () -> Bool, wrote: @escaping (String) -> Void
    ) throws -> GenerateResult
}

/// The helper's work: loads a model, runs one request after the other, stops them when asked,
/// and gives the memory back when nobody needs it.
public final class ModelHost: @unchecked Sendable {
    public typealias Opener = @Sendable (FileHandle, ModelSpec) throws -> any NativeModel

    public struct Times: Sendable {
        /// Without requests for this long, the model is released. Start value.
        public var idle: Duration = .seconds(300)
        /// The same when the Mac is short of memory. Not at once, because the next block of the same
        /// screen usually follows within a moment.
        public var idleUnderPressure: Duration = .seconds(5)
        /// Text is passed on this often at most.
        public var update: Duration = .milliseconds(60)

        public init() {}
    }

    private struct State {
        /// Used on the queue only; the ID is for everybody.
        var model: (any NativeModel)?
        var modelID: String?
        /// Requests that wait or run.
        var tickets: Set<UUID> = []
        var cancelled: Set<UUID> = []
        /// Cancelled before the request itself arrived, or after it was answered. Only the last few matter.
        var early: [UUID] = []
        var lastUse = ContinuousClock.now
        /// Counts memory emergencies. A request from before one is stopped.
        var emergencies = 0
        var isUnderPressure = false
    }

    private let queue = DispatchQueue(label: "app.overgloss.helper.model", qos: .userInitiated)
    private let lock = NSLock()
    private var state = State()
    private let open: Opener
    private let times: Times

    public init(times: Times = Times(), open: @escaping Opener) {
        self.times = times
        self.open = open
    }

    public var health: HelperHealth {
        let (id, count) = lock.withLock { (state.modelID, state.tickets.count) }
        let isSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
        return HelperHealth(
            processID: ProcessInfo.processInfo.processIdentifier, isSandboxed: isSandboxed, modelID: id, open: count)
    }

    // MARK: - Loading

    /// Replaces the model in use. Does nothing when it is already this one.
    public func load(
        _ file: FileHandle, _ spec: ModelSpec, done: @escaping @Sendable (Result<LoadReport, HelperFailure>) -> Void
    ) {
        queue.async { [self] in
            if let model = lock.withLock({ state.modelID == spec.id ? state.model : nil }) {
                return done(.success(LoadReport(milliseconds: 0, isOnGPU: model.isOnGPU)))
            }
            release()
            let start = ContinuousClock.now
            do {
                let model = try open(file, spec)
                lock.withLock {
                    state.model = model
                    state.modelID = spec.id
                    state.lastUse = .now
                }
                scheduleRelease()
                done(.success(LoadReport(milliseconds: (ContinuousClock.now - start) / .milliseconds(1), isOnGPU: model.isOnGPU)))
            } catch {
                let isShort = lock.withLock { state.isUnderPressure }
                done(.failure(isShort ? .lowMemory : error as? HelperFailure ?? .loadFailed))
            }
        }
    }

    public func unload(done: @escaping @Sendable () -> Void = {}) {
        queue.async { [self] in
            release()
            done()
        }
    }

    /// On the queue.
    private func release() {
        // Freed outside the lock: giving back gigabytes takes a moment.
        let old = lock.withLock {
            defer { (state.model, state.modelID) = (nil, nil) }
            return state.model
        }
        withExtendedLifetime(old) {}
    }

    private func scheduleRelease() {
        let wait = lock.withLock { state.isUnderPressure ? times.idleUnderPressure : times.idle }
        queue.asyncAfter(deadline: .now() + wait / .seconds(1)) { [weak self] in
            guard let self else { return }
            // A request since then has scheduled its own release.
            let isIdle = lock.withLock { state.tickets.isEmpty && ContinuousClock.now - state.lastUse >= wait }
            if isIdle { release() }
        }
    }

    // MARK: - Memory

    /// `isCritical` stops the work in progress and frees the model right away. A warning waits for a pause.
    public func memoryPressure(isCritical: Bool) {
        lock.withLock {
            state.isUnderPressure = true
            if isCritical { state.emergencies += 1 }
        }
        if isCritical { unload() } else { scheduleRelease() }
    }

    public func memoryIsFine() { lock.withLock { state.isUnderPressure = false } }

    // MARK: - Writing

    public func generate(
        _ ticket: UUID, _ request: GenerateRequest, wrote: @escaping @Sendable (String) -> Void,
        done: @escaping @Sendable (Result<GenerateResult, HelperFailure>) -> Void
    ) {
        let emergencies = lock.withLock {
            state.tickets.insert(ticket)
            if state.early.contains(ticket) { state.cancelled.insert(ticket) }
            return state.emergencies
        }
        queue.async { [self] in
            let result = run(ticket, request, emergencies, wrote)
            lock.withLock {
                state.tickets.remove(ticket)
                state.cancelled.remove(ticket)
                state.lastUse = .now
            }
            scheduleRelease()
            done(result)
        }
    }

    /// Soon: a model stops at its next token.
    public func cancel(_ ticket: UUID) {
        lock.withLock {
            if state.tickets.contains(ticket) { state.cancelled.insert(ticket) } else { state.early = state.early.suffix(15) + [ticket] }
        }
    }

    private func run(
        _ ticket: UUID, _ request: GenerateRequest, _ emergencies: Int, _ wrote: @escaping (String) -> Void
    ) -> Result<GenerateResult, HelperFailure> {
        func reasonToStop() -> HelperFailure? {
            lock.withLock {
                if state.cancelled.contains(ticket) { return .cancelled }
                return state.emergencies == emergencies ? nil : .lowMemory
            }
        }
        if let reason = reasonToStop() { return .failure(reason) }
        guard let model = lock.withLock({ state.modelID == request.modelID ? state.model : nil }) else {
            return .failure(.noModel)
        }
        var text = "", lastUpdate: ContinuousClock.Instant?
        do {
            let result = try model.generate(request, shouldStop: { reasonToStop() != nil }) { [times] piece in
                text += piece
                let now = ContinuousClock.now
                if let lastUpdate, now - lastUpdate < times.update { return }
                lastUpdate = now
                wrote(text)
            }
            if let reason = reasonToStop() { return .failure(reason) }
            return .success(result)
        } catch {
            return .failure(reasonToStop() ?? error as? HelperFailure ?? .failed)
        }
    }
}

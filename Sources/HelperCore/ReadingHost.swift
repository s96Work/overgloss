import Foundation

/// A reader with its models loaded. Used by one thread at a time.
public protocol NativeReader: AnyObject {
    /// `isRaw` takes the line as it is, without looking for words in it first.
    func read(width: Int, height: Int, pixels: Data, isRaw: Bool) -> ReadLineResult
}

extension NativeReader {
    /// For some perfectly clear lines the usual way gives nothing, and the raw one does.
    public func read(width: Int, height: Int, pixels: Data) -> ReadLineResult {
        let result = read(width: width, height: height, pixels: pixels, isRaw: false)
        return result.words.isEmpty ? read(width: width, height: height, pixels: pixels, isRaw: true) : result
    }
}

/// The helper's reading work: keeps the models it was given, and reads several lines at once.
///
/// It shares the process with `ModelHost` and nothing else. Reading has its own threads, so it never waits
/// for a translation that is being written.
public final class ReadingHost: @unchecked Sendable {
    /// Makes a reader from a model's name ("ben") and content.
    public typealias Opener = @Sendable (String, Data) throws -> any NativeReader

    private struct State {
        var models: [String: Data] = [:]
        /// Readers nobody uses right now, by the ID of their model.
        var free: [String: [any NativeReader]] = [:]
        /// Counts how often everything was given back. A reader from before isn't kept.
        var round = 0
        var open = 0
        var lastUse = ContinuousClock.now
    }

    /// Larger than any line on a screen.
    static let largestPicture = 32_000_000

    private let queue = OperationQueue()
    private let lock = NSLock()
    private var state = State()
    private let open: Opener
    private let idle: Duration

    /// `idle`: after this long without a line, models and readers are released. Start value.
    public init(lines: Int = 4, idle: Duration = .seconds(300), open: @escaping Opener) {
        queue.name = "app.overgloss.helper.reading"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = max(1, min(lines, ProcessInfo.processInfo.activeProcessorCount))
        self.idle = idle
        self.open = open
    }

    /// The part of a model's ID in front of its revision: "ben" of "ben@e12c65a".
    static func name(of id: String) -> String { String(id.prefix { $0 != "@" }) }

    public func load(_ file: FileHandle, id: String) -> Result<Bool, HelperFailure> {
        if lock.withLock({ state.models[id] != nil }) { return .success(true) }
        try? file.seek(toOffset: 0)
        guard let data = try? file.readToEnd(), !data.isEmpty else { return .failure(.loadFailed) }
        lock.withLock {
            state.models[id] = data
            state.lastUse = .now
        }
        scheduleRelease()
        return .success(true)
    }

    public func read(
        _ request: ReadLineRequest, pixels: Data, done: @escaping @Sendable (Result<ReadLineResult, HelperFailure>) -> Void
    ) {
        guard request.width > 0, request.height > 0, request.width <= Self.largestPicture,
            request.height <= Self.largestPicture, request.width * request.height <= Self.largestPicture,
            pixels.count == request.width * request.height
        else { return done(.failure(.failed)) }
        queue.addOperation { [self] in done(run(request, pixels)) }
    }

    private func run(_ request: ReadLineRequest, _ pixels: Data) -> Result<ReadLineResult, HelperFailure> {
        let (waiting, round) = lock.withLock {
            state.open += 1
            return (state.free[request.model]?.popLast(), state.round)
        }
        defer {
            lock.withLock {
                state.open -= 1
                state.lastUse = .now
            }
            scheduleRelease()
        }
        do {
            let reader: any NativeReader
            if let waiting { reader = waiting } else {
                guard let data = lock.withLock({ state.models[request.model] }) else { throw HelperFailure.noModel }
                reader = try open(Self.name(of: request.model), data)
            }
            let result = reader.read(width: request.width, height: request.height, pixels: pixels)
            lock.withLock { if state.round == round { state.free[request.model, default: []].append(reader) } }
            return .success(result)
        } catch {
            return .failure(error as? HelperFailure ?? .failed)
        }
    }

    /// Frees everything. The app sends the models again when it needs them.
    public func release() {
        let old = lock.withLock {
            defer {
                state.models = [:]
                state.free = [:]
                state.round += 1
            }
            return state.free
        }
        withExtendedLifetime(old) {}
    }

    private func scheduleRelease() {
        DispatchQueue.global().asyncAfter(deadline: .now() + idle / .seconds(1)) { [weak self] in
            guard let self else { return }
            let isIdle = lock.withLock { state.open == 0 && ContinuousClock.now - state.lastUse >= idle }
            if isIdle { release() }
        }
    }
}
